# Runbook: Restic Backup Failed

**Alert**: `systemctl status restic-immich.service` shows failed, or
Uptime Kuma push monitor for backup (if configured) is DOWN.

## Diagnosis

```bash
# 1. Check service logs
sudo journalctl -u restic-immich.service -n 100

# 2. Common errors:
#    - "unable to create lock" -> stale lock, restic-immich.service uses --retry-lock
#    - "repository does not exist" -> RESTIC_REPOSITORY wrong or bucket deleted
#    - "wrong password" -> RESTIC_PASSWORD mismatch
#    - "network error" -> B2 endpoint, DNS, or host connectivity
#    - "permission denied" -> B2 key permissions or Object Lock conflict
```

## Fixes

| Error | Fix |
|-------|-----|
| Lock | `sudo -u restic-backup restic unlock` (then retry) |
| Wrong password | Verify `/etc/restic/password` matches repo |
| Network | `curl -I https://s3.<region>.backblazeb2.com` |
| B2 key | Rotate key (see `docs/secret-rotation.md` section 2) |
| Object Lock | Ensure backup-write key has Delete permission |

## Escalation

If backup fails 2+ consecutive days: trigger manual backup
`sudo systemctl start restic-immich.service`, monitor logs. If unrecoverable,
init new repo (see `docs/secret-rotation.md` section 1).
