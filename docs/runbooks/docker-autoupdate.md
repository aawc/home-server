# Runbook: Daily Docker Auto-Update (Immich + Uptime Kuma)

**What it does**: `docker-autoupdate.timer` runs
`/usr/local/bin/docker-autoupdate.sh` daily at 04:00 (±30 min random
delay, `Persistent=true` so a missed run fires at next boot). The script
discovers each target container's live compose project from Docker
labels, pulls the latest image for **only** `immich-server`,
`immich-machine-learning`, and `uptime-kuma`, and recreates those
services (`--no-deps`). Postgres, Redis/Valkey, Pi-hole, and
`cloudflared` are **never** auto-updated or recreated by it.

**Guardrails**: live image tags are floating majors (`immich *:v3`,
`uptime-kuma:2`), so daily pulls move only within the current major
version — a future v4/v3-major jump requires a manual tag change.
Old images are not pruned by the script (rollback stays possible;
prune manually with the monthly `docker image prune` in the guide).

> **Risk note**: an Immich update runs DB migrations on first start and
> cannot be downgraded in place. Patch/minor updates within a major
> version are routinely safe, but complete the restic backup setup
> (guide Phase 5) promptly so a bad update is recoverable.
>
> **Gate (SECURITY-REVIEW-2026-12-09 C2/H4)**: do not enable the timer
> until (a) restic Phase 5 is installed against the live paths with one
> backup + one restore test verified, and (b) B2 Object Lock is enabled
> — unless you explicitly accept unrecoverable-update risk. The script
> itself fails loudly (non-zero + optional dead-man ping) and verifies
> container health after recreating, but it cannot undo a migration.

## Install (once, needs sudo)

```bash
sudo cp scripts/docker-autoupdate.sh /usr/local/bin/docker-autoupdate.sh
sudo chmod +x /usr/local/bin/docker-autoupdate.sh
# Service runs as your user (docker group), not root - substitute it in:
sed "s/<USER>/$USER/" systemd/docker-autoupdate.service | sudo tee /etc/systemd/system/docker-autoupdate.service >/dev/null
sudo cp systemd/docker-autoupdate.timer /etc/systemd/system/
# Optional dead-man ping (healthchecks.io or similar):
# sudo install -o "$USER" -m 600 /dev/null /etc/docker-autoupdate.env
#   then set HEALTHCHECKS_URL=https://hc-ping.com/<token> in it
sudo systemctl daemon-reload
sudo systemctl enable --now docker-autoupdate.timer
systemctl list-timers docker-autoupdate.timer   # confirm next run ~04:00
```

The installed script is a root-owned copy — after updating it in git,
re-copy it and compare `sha256sum` of repo vs installed copy to detect
drift. The script validates compose labels against an allowlist
(project dirs ending `/docker-compose/immich-app|uptime-kuma`, known
service names), refuses partial updates, waits on a lock instead of
silently skipping, and health-checks every target after recreating.

## Logs / manual run

```bash
journalctl -u docker-autoupdate -e               # timer run logs
sudo /usr/local/bin/docker-autoupdate.sh          # run once right now
docker ps                                         # confirm healthy after
```

## Disable

```bash
sudo systemctl disable --now docker-autoupdate.timer
```

## Rollback a bad update

1. Find the previous image ID (still on disk — script does not prune):
   `docker images <image-repo>` (compare Created dates).
2. Re-tag it as current and recreate just that service:
   ```bash
   docker tag <old-image-id> <image>:<tag>
   docker compose -f <live-compose-file> up -d --no-deps <service>
   ```
3. If the new version already ran DB migrations, a downgrade may fail
   schema checks — restore from restic backup instead
   (`docs/disaster-recovery.md`).
