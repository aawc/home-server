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

The temporary password lives in a `600` file and is mounted into the
one-off container — never echoed, never in argv/env/history.

1. Generate the temp password into a `600` file (fish: same commands):
   ```bash
   umask 077
   python3 -c 'import secrets; print(secrets.token_hex(10))' > /tmp/kuma-newpw
   chmod 600 /tmp/kuma-newpw
   ```
2. Stop Kuma so the WAL DB is checkpointed and consistent:
   ```bash
   docker stop uptime-kuma
   ```
3. Back up and update the hash in one root one-off container (the data
   dir is often root-owned, so host-side `cp`/sqlite writes fail with
   permission errors — that is expected, use the container). The node
   script reads the password from the mounted file:
   ```bash
   docker run --rm -u root --entrypoint node \
     -v /tmp/kuma-newpw:/run/secrets/newpw:ro \
     -v <KUMA_DATA_DIR>:/app/data <KUMA_IMAGE> -e \
     'const fs=require("fs"); fs.copyFileSync("/app/data/kuma.db","/app/data/kuma.db.bak-pre-reset"); console.log("backup ok"); const pw=fs.readFileSync("/run/secrets/newpw","utf8").trim(); require("/app/server/password-hash.js").generate(pw).then(h=>{const sqlite3=require("/app/node_modules/@louislam/sqlite3").verbose(); const db=new sqlite3.Database("/app/data/kuma.db"); db.run("UPDATE user SET password=? WHERE id=1",[h],function(e){console.log("err:",e,"changes:",this.changes); db.close();});});'
   ```
   Expect `backup ok` and `changes: 1`. If the sqlite module path
   differs, find it: `docker exec uptime-kuma sh -c 'ls -d /app/node_modules/@louislam/*sqlite* /app/node_modules/*sqlite* 2>/dev/null'`
   (adjust the `require(...)` path accordingly).
4. Start Kuma and verify the hash matches before using the temp
   password (same one-off mounted-file pattern as step 3; `docker exec`
   cannot add mounts):
   ```bash
   docker start uptime-kuma
   docker run --rm -u root --entrypoint node \
     -v /tmp/kuma-newpw:/run/secrets/newpw:ro \
     -v <KUMA_DATA_DIR>:/app/data <KUMA_IMAGE> -e \
     'const fs=require("fs"); const pw=fs.readFileSync("/run/secrets/newpw","utf8").trim(); const sqlite3=require("/app/node_modules/@louislam/sqlite3").verbose(); const db=new sqlite3.Database("/app/data/kuma.db"); db.get("SELECT password FROM user WHERE id=1",(e,row)=>{const ph=require("/app/server/password-hash.js"); console.log("verify:", ph.verify(pw,row.password)); db.close();});'
   ```
   Expect `verify: true`.
5. Read the temp password from the file (editor/clipboard), log in,
   **change it immediately** (Settings → Change Password), and store
   the new password in a password manager. Changing it closes the
   exposure window for the temp value.
6. **Mandatory cleanup**: delete the temp-password file and the
   pre-reset DB backup (it contains the old password hash):
   ```bash
   rm /tmp/kuma-newpw
   docker exec -u root uptime-kuma rm /app/data/kuma.db.bak-pre-reset
   ```
   If you must keep the backup, `chmod 600` it instead and record where
   it lives — never leave it `644` in the data dir.
