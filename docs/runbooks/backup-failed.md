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
| Lock | Wait for `--retry-lock` (service retries 3×5 min). Only if no backup is running (`systemctl status`): stop the service, then `sudo -u restic-backup restic unlock` — never unlock a live backup |
| Wrong password | Verify `RESTIC_PASSWORD` in `/etc/restic/b2.env` matches the repo password (password manager) |
| Network | `curl -I https://s3.<region>.backblazeb2.com` |
| B2 key | Rotate key (see `docs/secret-rotation.md` section 2) |
| Object Lock | Locked buckets reject deletes by design — `forget --prune` needs a separate retention/admin key; never give the backup-write key delete rights on a locked bucket |

## Escalation

If backup fails 2+ consecutive days: trigger manual backup
`sudo systemctl start restic-immich.service`, monitor logs. If unrecoverable,
init new repo (see `docs/secret-rotation.md` section 1).
