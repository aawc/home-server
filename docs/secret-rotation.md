# Secret Rotation Procedures

This document describes how to rotate each secret used by the home server.
Rotate immediately if a secret is suspected compromised; otherwise, rotate
on a schedule (e.g., annually).

## Rotation Order

Rotate in this order to avoid lockout:

1. **Restic encryption password** (`RESTIC_PASSWORD`)
2. **Backblaze B2 application keys** (backup-write + restore-only)
3. **Cloudflare Tunnel credentials** (`tunnel-credentials.json`)
4. **Postgres password** (`DB_PASSWORD`)
5. **Valkey/Redis password** (`REDIS_PASSWORD`)
6. **Immich JWT secret** (`JWT_SECRET`)
7. **Pi-hole admin password** (`WEBPASSWORD`)
8. **Uptime Kuma push token** (`UPTIME_KUMA_PUSH_TOKEN`)

---

## 1. Restic Encryption Password

**Impact**: Changing this makes ALL existing backups unreadable. Only rotate
if the password itself is compromised. Otherwise, create a NEW repository
with a new password and retire the old one after the retention period.

**Procedure**:
```bash
# 1. Create new B2 bucket with Object Lock
# 2. Generate new password
openssl rand -base64 32
# 3. Write the new password + repository into /etc/restic/b2.env
#    (sudoedit, 600 - never export secrets in your shell history/argv)
# 4. Initialize new repo (password read from the env file by systemd):
sudo systemd-run --pipe --wait -p User=restic-backup -p EnvironmentFile=/etc/restic/b2.env restic init
# 5. Run first backup
sudo systemctl start restic-immich.service
# 6. Update /etc/restic/b2.env (RESTIC_PASSWORD lives inside it)
# 6. Keep old repo until its snapshots expire (12 months), then delete
```

---

## 2. Backblaze B2 Application Keys

**Two keys**: backup-write (Read/Write/List/Delete — for daily prune) and
restore-only (Read/List — for manual restores). Rotate independently.

**Backup-write key**:
```bash
# 1. In Backblaze dashboard: App Keys -> Add Application Key
#    Name: "home-server-backup-$(date +%F)"
#    Bucket: <your-bucket>
#    Type: Read/Write/List/Delete
# 2. Update /etc/restic/b2.env:
#    AWS_ACCESS_KEY_ID=<new-keyID>
#    AWS_SECRET_ACCESS_KEY=<new-applicationKey>
# 3. Test (password from env file via systemd - never sudo -E)
sudo systemd-run --pipe --wait -p User=restic-backup -p EnvironmentFile=/etc/restic/b2.env restic snapshots
# 4. Delete old key in Backblaze dashboard
```

**Restore-only key**: same but Type = Read/List only. Store offline.

---

## 3. Cloudflare Tunnel Credentials

**Impact**: Losing `tunnel-credentials.json` requires recreating the tunnel
and updating DNS. Rotate if the JSON file is exposed.

**Procedure**:
```bash
# 1. Cloudflare Zero Trust -> Networks -> Tunnels -> immich-tunnel
# 2. Delete the tunnel (this revokes the credentials)
# 3. Create a new tunnel, download new credentials.json
# 4. Place at compose/tunnel-credentials.json (gitignored)
# 5. Re-render cloudflared-config.yml with new tunnel ID
envsubst < compose/cloudflared-config.yml.example > compose/cloudflared-config.yml
# 6. Restart cloudflared
docker compose -f compose/compose.yaml up -d cloudflared
# 7. Verify tunnel healthy in Cloudflare dashboard
```

---

## 4. Postgres Password (`DB_PASSWORD`)

**Impact**: Requires coordinated restart of Postgres + Immich server.

**Procedure**:
```bash
# 1. Generate new password
openssl rand -base64 32
# 2. Update in Postgres (inside container)
docker exec -i immich_postgres psql -U postgres -c "ALTER USER postgres PASSWORD '<new>';"
# 3. Update compose/.env (DB_PASSWORD)
# 4. Restart affected services
docker compose -f compose/compose.yaml up -d --no-deps immich_postgres immich_server immich_machine_learning
# 5. Verify
curl -f http://localhost:2283/api/server/ping
```

---

## 5. Valkey/Redis Password (`REDIS_PASSWORD`)

**Procedure**:
```bash
# 1. Generate new password
openssl rand -base64 32
# 2. Update compose/.env (REDIS_PASSWORD)
# 3. Restart Redis + Immich
docker compose -f compose/compose.yaml up -d --no-deps immich_redis immich_server immich_machine_learning
# 4. Verify healthcheck passes
docker compose -f compose/compose.yaml ps
```

---

## 6. Immich JWT Secret (`JWT_SECRET`)

**Impact**: Invalidates all existing user sessions (users must log in again).

**Procedure**:
```bash
# 1. Generate new secret
openssl rand -base64 32
# 2. Update compose/.env (JWT_SECRET)
# 3. Restart Immich server
docker compose -f compose/compose.yaml up -d --no-deps immich_server
# 4. Users re-authenticate on next app open
```

---

## 7. Pi-hole Admin Password (`WEBPASSWORD`)

**Procedure**:
```bash
# 1. Generate new password
openssl rand -base64 32
# 2. Update compose/.env (WEBPASSWORD)
# 3. Restart Pi-hole
docker compose -f compose/compose.yaml up -d --no-deps pihole
# 4. Verify admin UI login at https://<SERVER_LAN_IP>/admin
```

---

## 8. Uptime Kuma Push Token (`UPTIME_KUMA_PUSH_TOKEN`)

**Procedure**:
```bash
# 1. In Uptime Kuma UI: Monitoring -> Push -> edit the SMART monitor
# 2. Regenerate token (or delete/recreate monitor)
# 3. Update /etc/default/smartctl-check (UPTIME_KUMA_PUSH_TOKEN)
# 4. Test
sudo systemctl start smartctl-check.service
sudo journalctl -u smartctl-check.service -n 20
```

---

## Post-Rotation Checklist

- [ ] All services healthy (`docker compose ps`, `systemctl status`)
- [ ] Immich mobile app works (home Wi-Fi + cellular)
- [ ] Pi-hole blocks `doubleclick.net`
- [ ] Cloudflare tunnel healthy
- [ ] Uptime Kuma monitors green
- [ ] Restic backup runs successfully
- [ ] SMART check reports PASSED
- [ ] Update password manager entries
- [ ] Update printed offline backup (if applicable)
