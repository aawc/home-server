# Upgrade Procedure

This document describes the safe upgrade process for all components of the
home server. **Always back up before upgrading** — see `docs/disaster-recovery.md`.

> **⚠️ Live-deployment drift warning (SECURITY-REVIEW-2026-12-09 C1):**
> Live Immich/Kuma/Pi-hole run from `/home/<USER>/docker-compose/…`
> projects, not this repo's `compose/compose.yaml` (only `cloudflared`
> does). The per-component `docker compose -f compose/compose.yaml`
> commands below apply to a fresh install from this repo. On a host
> with a live stack, upgrade via the live project files (or the daily
> `docker-autoupdate` timer) and re-pin the digests below from
> `docker images --digests` afterwards. Never `up` the repo stack
> against a live host until the C1 migration is done.

## General Principles

1. **Read release notes first** — especially for Immich (DB migrations),
   Pi-hole (v5→v6 config format change), and Postgres (major version).
2. **Pin by digest** — `compose/compose.yaml` uses `image@sha256:…`. To
   upgrade, fetch the new digest (`docker pull <image:tag> && docker images
   --digests`) and update the compose file in a single commit.
3. **Test on a clone** — if possible, spin up a test instance with a copy
   of the data before applying to production.
4. **One service at a time** — never upgrade Immich + Postgres + Pi-hole
   in the same maintenance window.

## Component-Specific Procedures

### Immich (Server + ML + Postgres + Redis)

**Frequency**: Monthly or when a security fix is released.

1. **Pre-flight**:
   ```bash
   # Verify current versions
   docker ps --format '{{.Names}} {{.Image}}' | grep immich
   # Check for pending DB migrations in release notes
   # Ensure restic backup completed successfully today
   systemctl status restic-immich.timer
   ```

2. **Backup** (mandatory):
   ```bash
   # Trigger an immediate backup
   sudo systemctl start restic-immich.service
   # Verify it succeeded
   sudo journalctl -u restic-immich.service -n 50
   ```

3. **Upgrade**:
   ```bash
   # Pull new images (get digests)
   docker compose -f compose/compose.yaml pull
   docker images --digests | grep immich
   # Update compose/compose.yaml with new digests (single commit)
   # Apply
   docker compose -f compose/compose.yaml up -d --no-deps immich_server immich_machine_learning
   # Verify health
   docker compose -f compose/compose.yaml ps
   curl -f http://localhost:2283/api/server/ping
   ```

4. **Post-upgrade**:
   - Check Immich web UI → Administration → System Info
   - Run a test upload from mobile app
   - Verify `cloudflared` tunnel still healthy

### Pi-hole

**Frequency**: Quarterly or when a security fix is released.

**Critical**: Pi-hole v5→v6 changed config format (`setupVars.conf` →
`pihole.toml`, env vars `PIHOLE_DNS_`/`WEBPASSWORD` → `FTLCONF_*`). The
repo compose already uses v6 vars (SECURITY-REVIEW C1 fix). Do NOT
downgrade to a v5 tag.

1. **Pre-flight**:
   ```bash
   # Backup Pi-hole config (not in restic scope by default — M2)
   docker exec pihole tar -czf - /etc/pihole /etc/dnsmasq.d > /tmp/pihole-config-$(date +%F).tgz
   # Verify current version
   docker exec pihole pihole -v
   ```

2. **Upgrade**:
   ```bash
   docker compose -f compose/compose.yaml pull pihole
   docker images --digests | grep pihole
   # Update compose/compose.yaml with new digest
   docker compose -f compose/compose.yaml up -d --no-deps pihole
   # Verify
   docker exec pihole pihole status
   dig @<SERVER_LAN_IP> example.com +short
   ```

3. **Post-upgrade**:
   - Check Settings → DNS (upstreams, DNSSEC, privacy level)
   - Verify query log shows expected traffic
   - Run `scripts/audit-pihole-dns.sh`

### cloudflared

**Frequency**: Monthly (auto-updates are disabled via `--no-autoupdate`).

1. **Upgrade**:
   ```bash
   docker compose -f compose/compose.yaml pull cloudflared
   docker images --digests | grep cloudflared
   # Update compose/compose.yaml
   docker compose -f compose/compose.yaml up -d --no-deps cloudflared
   # Verify
   docker compose -f compose/compose.yaml ps cloudflared
   # Check Cloudflare Zero Trust dashboard: tunnel shows "Healthy"
   ```

### Uptime Kuma

**Frequency**: Monthly.

1. **Upgrade**:
   ```bash
   docker compose -f compose/compose.yaml pull uptime-kuma
   docker images --digests | grep uptime-kuma
   # Update compose/compose.yaml
   docker compose -f compose/compose.yaml up -d --no-deps uptime-kuma
   # Verify
   curl -f http://localhost:3001
   ```

### Postgres (Immich custom image)

**Frequency**: Only when Immich requires it (major version bump).

1. **Pre-flight**: Full restic backup + manual DB dump verification.
2. **Upgrade**: Follow Immich's official migration guide exactly — this
   usually means a new `ghcr.io/immich-app/postgres:…` image tag.
3. **Post-upgrade**: Verify all Immich services healthy, run a test query.

### System Packages (Ubuntu, Docker, smartmontools, restic)

```bash
sudo apt update && sudo apt list --upgradable
# Review list; hold kernel if uptime is critical
sudo apt upgrade -y
# Reboot if kernel updated
```

## Rollback

If any upgrade breaks functionality:
1. Revert the compose digest change (`git revert <commit>`)
2. `docker compose -f compose/compose.yaml up -d --no-deps <service>`
3. If DB migrated, restore from restic (see `docs/disaster-recovery.md`)

## Post-Upgrade Checklist

- [ ] All containers `healthy` (`docker compose ps`)
- [ ] Immich mobile app works (home Wi-Fi + cellular)
- [ ] Pi-hole blocks `doubleclick.net` (`dig @<SERVER_LAN_IP> doubleclick.net`)
- [ ] Cloudflare tunnel healthy (Zero Trust dashboard)
- [ ] Uptime Kuma shows all monitors green
- [ ] Restic backup runs successfully next scheduled run
- [ ] No unexpected `ufw`/`iptables` changes
