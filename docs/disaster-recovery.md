# Disaster Recovery

This document describes how to recover the home server from various failure
scenarios. **Read this before you need it.**

> **⚠️ Live-deployment drift warning (SECURITY-REVIEW-2026-12-09 C1/M4):**
> Live services run from `/home/<USER>/docker-compose/…`, not this
> repo's `compose/compose.yaml` (only `cloudflared` does). Paths,
> usernames, and compose commands below describe the repo layout;
> translate them to the live layout (see the live-path notes in
> SETUP-GUIDE §5.2) before executing during an incident. Never start
> the repo stack against a host whose live stack was merely stopped.

## Recovery Order (Critical)

If the entire host is lost (disk failure, theft, ransomware), restore in
this exact order:

1. **Pi-hole config** (`/etc/pihole`, `/etc/dnsmasq.d`) — LAN DNS must work
   before anything else can resolve.
2. **Cloudflare Tunnel credentials** (`tunnel-credentials.json`) — without
   this, remote access is gone; recreating the tunnel requires Cloudflare
   dashboard access.
3. **Immich PostgreSQL database** — the source of truth for all metadata.
4. **Immich library** (`library/`, `upload/`, `profile/`) — the actual photos.
5. **Uptime Kuma data** (`/app/data`) — monitoring config/history.
6. **Restic config** (`/etc/restic/b2.env`, containing `RESTIC_PASSWORD`)
   — to resume backups. (There is no separate password file.)

---

## Scenario 1: Single Container Failed (e.g., Immich DB Corruption)

**Symptoms**: Immich web UI shows errors, `docker logs immich_postgres`
shows corruption, or `pg_isready` fails.

**Recovery**:
```bash
# 1. Stop Immich services
docker compose -f compose/compose.yaml stop immich_server immich_machine_learning

# 2. Restore latest DB dump from restic (dumps are in IMMICH_DATA_DIR/backups)
# Find the latest snapshot with a dump
sudo systemd-run --pipe --wait -p User=restic-backup -p EnvironmentFile=/etc/restic/b2.env restic snapshots --path "${IMMICH_DATA_DIR}/backups" --last 1
# Restore the dump to a temp location
sudo systemd-run --pipe --wait -p User=restic-backup -p EnvironmentFile=/etc/restic/b2.env restic restore latest --target /tmp/restore --include "${IMMICH_DATA_DIR}/backups"
# Find the newest .sql.gz
LATEST_DUMP=$(ls -t /tmp/restore${IMMICH_DATA_DIR}/backups/*.sql.gz | head -1)
# Restore into Postgres (container must be running)
docker compose -f compose/compose.yaml start immich_postgres
# POSTGRES_USER / POSTGRES_DB from your .env (repo defaults: immich / immich)
gunzip -c "$LATEST_DUMP" | docker exec -i immich_postgres psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"

# 3. Restart Immich
docker compose -f compose/compose.yaml start immich_server immich_machine_learning
# Verify
curl -f http://<SERVER_LAN_IP>:2283/api/server/ping
```

---

## Scenario 2: Host Disk Failure / Full Host Loss

**Prerequisites** (must be prepared *before* disaster):
- B2 bucket with Object Lock enabled (C3) — history cannot be deleted.
- Separate restore-only B2 key stored offline (password manager + printed).
- `tunnel-credentials.json` backed up offline (not in restic — M2).
- This document printed or accessible offline.

**Recovery on a fresh Ubuntu 26.04 host**:

1. **Base OS**:
   ```bash
   sudo apt update && sudo apt install -y docker.io docker-compose-plugin \
     restic smartmontools curl wget gnupg
   sudo usermod -aG docker $USER
   newgrp docker
   ```

2. **Clone this repo** (public, no secrets):
   ```bash
   git clone https://github.com/<owner>/home-server.git
   cd home-server
   ```

3. **Restore Pi-hole config** (from restic — added in H6):
   ```bash
   # Create data dir
   sudo mkdir -p /home/<USER>/immich-data/pihole/etc /home/<USER>/immich-data/pihole/dnsmasq
   sudo chown -R $USER:$USER /home/<USER>/immich-data
   # Restore Pi-hole config
   sudo systemd-run --pipe --wait -p User=restic-backup -p EnvironmentFile=/etc/restic/b2.env restic restore latest --target / --include "/home/<USER>/immich-data/pihole"
   ```

4. **Restore Cloudflare Tunnel credentials**:
   ```bash
   # Place the offline-backed-up tunnel-credentials.json
   cp /path/to/offline/tunnel-credentials.json compose/
   # Render cloudflared-config.yml (gitignored) from the tracked template
   envsubst < compose/cloudflared-config.yml.example > compose/cloudflared-config.yml
   ```

5. **Create required networks** (external in compose):
   ```bash
   docker network create immich_default
   docker network create uptime-kuma_default
   docker network create pihole_default
   ```

6. **Create `.env` from template** (fill in all `CHANGEME_*`):
   ```bash
   cp compose/.env.example compose/.env
   chmod 600 compose/.env
   # EDIT compose/.env with real values
   ```

7. **Start Pi-hole first** (LAN DNS for everything else):
   ```bash
   docker compose -f compose/compose.yaml up -d pihole
   # Verify
   dig @<SERVER_LAN_IP> example.com +short
   ```

8. **Start cloudflared** (remote access for the rest):
   ```bash
   docker compose -f compose/compose.yaml up -d cloudflared
   # Verify tunnel healthy in Cloudflare dashboard
   ```

9. **Restore Immich DB + library from restic**:
   ```bash
   # Restore everything to the data dir
   sudo systemd-run --pipe --wait -p User=restic-backup -p EnvironmentFile=/etc/restic/b2.env restic restore latest --target / --include "/home/<USER>/immich-data"
   # Start Postgres + Redis
   docker compose -f compose/compose.yaml up -d immich_postgres immich_redis
   # Wait for healthchecks, then restore DB dump (see Scenario 1)
   # Then start Immich server + ML
   docker compose -f compose/compose.yaml up -d immich_server immich_machine_learning
   ```

10. **Start Uptime Kuma**:
    ```bash
    docker compose -f compose/compose.yaml up -d uptime-kuma
    ```

11. **Recreate restic service user + env files**:
    ```bash
    sudo useradd --system --home-dir /var/lib/restic --shell /usr/sbin/nologin restic-backup
    sudo mkdir -p /etc/restic
    # Place offline-backed-up /etc/restic/b2.env (600, contains RESTIC_PASSWORD)
    sudo chown restic-backup:restic-backup /etc/restic/*
    sudo chmod 600 /etc/restic/*
    ```

12. **Install systemd units + timers**:
    ```bash
    sudo cp systemd/*.service systemd/*.timer /etc/systemd/system/
    sudo systemctl daemon-reload
    sudo systemctl enable --now restic-immich.timer smartctl-check.timer
    ```

13. **Install firewall rules** (persist across reboot):
    ```bash
    # Per SETUP-GUIDE 5.8: substitute <USER> in the unit path and set
    # LAN_SUBNET via drop-in FIRST (script refuses --apply without it),
    # test manually, then enable:
    sed "s/<USER>/$USER/" systemd/firewall-pihole.service | sudo tee /etc/systemd/system/firewall-pihole.service >/dev/null
    sudo systemctl edit firewall-pihole.service   # Environment=LAN_SUBNET=<LAN_SUBNET>
    sudo systemctl daemon-reload && sudo systemctl enable --now firewall-pihole.service
    ```

14. **Verify everything**:
    - Immich on home Wi-Fi (local URL) and cellular (remote URL)
    - Pi-hole blocks `doubleclick.net`
    - Cloudflare tunnel healthy
    - Uptime Kuma monitors green
    - Restic backup runs manually: `sudo systemctl start restic-immich.service`

---

## Scenario 3: Restic Repository Corrupted / B2 Key Compromised

**If the B2 key is compromised** (host root access lost):
1. Immediately create a new B2 application key (restore-only or RW).
2. Create a new B2 bucket with Object Lock.
3. `restic init` to the new repo with a new password.
4. Update `/etc/restic/b2.env` (including `RESTIC_PASSWORD`).
5. Run a full backup: `sudo systemctl start restic-immich.service`.
6. Revoke the old B2 key.

**If restic repo is corrupted** (rare, but `restic check` fails):
1. Try `restic repair index` / `restic rebuild-index`.
2. If unrecoverable, treat as Scenario 2 (new repo, full backup).

---

## Scenario 4: Cloudflare Tunnel Credentials Lost

1. Log into Cloudflare Zero Trust → Networks → Tunnels → `immich-tunnel`.
2. Delete the old tunnel.
3. Create a new tunnel, download new `credentials.json`.
4. Update `compose/tunnel-credentials.json` and re-render `cloudflared-config.yml`.
5. `docker compose -f compose/compose.yaml up -d cloudflared`.
6. Update DNS records if tunnel ID changed (unlikely — same domain).

---

## Scenario 5: Ransomware on Host (Immich Data Encrypted)

**Assumptions**: B2 Object Lock is enabled (C3), restic password is safe
(offline), host is compromised but B2 is not.

1. **Do not pay**. Wipe the host (reinstall OS).
2. Follow Scenario 2 (full host loss) — the B2 history is immutable.
3. After restore, rotate all secrets (DB passwords, JWT secret, Pi-hole
   admin password, B2 keys).

---

## Local-Repository Variant (Design 004, pending implementation)

Design 004 adopts a local external-HDD restic repository as Phase 1
(Phase 3 adds an off-site copy). The scenarios above use the B2 env
file (`/etc/restic/b2.env`); for the local variant, substitute the
local env file and first verify the mount guard (mountpoint +
sentinel file) — never restore/backup against an unmounted empty
directory on the primary disk. Unit changes are tracked in Design
004 Section 10; until they land, treat B2 scenarios as canonical.

---

## Verification Checklist (Post-Recovery)

- [ ] `dig @<SERVER_LAN_IP> example.com +short` resolves
- [ ] `dig @<SERVER_LAN_IP> doubleclick.net +short` → `0.0.0.0`
- [ ] `curl -f https://photos.yourdomain.com/api/server/ping` → `{"res":"pong"}`
- [ ] `curl -f https://status.yourdomain.com` → Cloudflare Access challenge
- [ ] Immich mobile app works on home Wi-Fi (local) and cellular (remote)
- [ ] `sudo systemctl start restic-immich.service` completes successfully
- [ ] `sudo systemctl start smartctl-check.service` reports PASSED
- [ ] Uptime Kuma shows all monitors green
- [ ] `scripts/audit-pihole-dns.sh <SERVER_LAN_IP>` shows expected config

---

## Offline Backup Checklist (Prepare Now)

Store these **offline** (password manager + printed in a safe):
- [ ] `tunnel-credentials.json` (Cloudflare Tunnel identity)
- [ ] B2 **restore-only** application key
- [ ] `RESTIC_PASSWORD` (restic repo encryption password)
- [ ] `JWT_SECRET` (Immich auth)
- [ ] `DB_PASSWORD` (Postgres)
- [ ] `WEBPASSWORD` (Pi-hole admin)
- [ ] `CLOUDFLARE_TUNNEL_ID`
- [ ] This document (printed)

---

## Contact

If recovery fails, contact the maintainer (GitHub profile email) or
engage a professional incident-response firm for ransomware scenarios.
