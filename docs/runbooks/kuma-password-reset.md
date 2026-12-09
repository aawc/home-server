# Runbook: Uptime Kuma Password Reset

**Symptom**: Cannot log in to Uptime Kuma (forgotten admin password).
LAN direct access (`http://<SERVER_LAN_IP>:3001`) bypasses Cloudflare
Access, so this works regardless of tunnel/Access state.

## How Kuma stores passwords (verified on Kuma v2)

- `server/password-hash.js`: `generate()` = bcrypt (`$2a$...`, 60 chars,
  salt rounds 10); `verify()` also accepts legacy SHA1 hashes and
  upgrades them on login. **Never insert plaintext or SHA256 hashes.**
- Users live in the SQLite DB (`<KUMA_DATA_DIR>/kuma.db`, table `user`).
- Find the live data dir first — it may differ from repo compose:
  `docker inspect uptime-kuma --format '{{range .Mounts}}{{.Source}} -> {{.Destination}}{{"\n"}}{{end}}'`

## Procedure

1. Generate a temporary password (change it immediately after login):
   ```bash
   PW=$(python3 -c 'import secrets; print(secrets.token_hex(10))')
   echo "$PW"   # use this once, then change it in Kuma settings
   ```
2. Stop Kuma so the WAL DB is checkpointed and consistent:
   ```bash
   docker stop uptime-kuma
   ```
3. Back up and update the hash in one root one-off container (the data
   dir is often root-owned, so host-side `cp`/sqlite writes fail with
   permission errors — that is expected, use the container):
   ```bash
   docker run --rm -u root --entrypoint node -e NEWPW="$PW" \
     -v <KUMA_DATA_DIR>:/app/data <KUMA_IMAGE> -e \
     'const fs=require("fs"); fs.copyFileSync("/app/data/kuma.db","/app/data/kuma.db.bak-pre-reset"); console.log("backup ok"); require("/app/server/password-hash.js").generate(process.env.NEWPW).then(h=>{const sqlite3=require("/app/node_modules/@louislam/sqlite3").verbose(); const db=new sqlite3.Database("/app/data/kuma.db"); db.run("UPDATE user SET password=? WHERE id=1",[h],function(e){console.log("err:",e,"changes:",this.changes); db.close();});});'
   ```
   Expect `backup ok` and `changes: 1`. If the sqlite module path
   differs, find it: `docker exec uptime-kuma sh -c 'ls -d /app/node_modules/@louislam/*sqlite* /app/node_modules/*sqlite* 2>/dev/null'`
   (adjust the `require(...)` path accordingly).
4. Start Kuma and verify the hash matches before handing over the temp
   password:
   ```bash
   docker start uptime-kuma
   docker exec -e NEWPW="$PW" uptime-kuma node -e 'const sqlite3=require("/app/node_modules/@louislam/sqlite3").verbose(); const db=new sqlite3.Database("/app/data/kuma.db"); db.get("SELECT password FROM user WHERE id=1",(e,row)=>{const ph=require("/app/server/password-hash.js"); console.log("verify:", ph.verify(process.env.NEWPW,row.password)); db.close();});'
   ```
   Expect `verify: true`.
5. Log in with the temp password and **change it immediately**
   (Settings → Change Password), then store the new password in a
   password manager. The backup DB contains the old hash — protect it
   or delete it once the new password is confirmed working.
