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

## Install (once, needs sudo)

```bash
sudo cp scripts/docker-autoupdate.sh /usr/local/bin/docker-autoupdate.sh
sudo chmod +x /usr/local/bin/docker-autoupdate.sh
sudo cp systemd/docker-autoupdate.service systemd/docker-autoupdate.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now docker-autoupdate.timer
systemctl list-timers docker-autoupdate.timer   # confirm next run ~04:00
```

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
