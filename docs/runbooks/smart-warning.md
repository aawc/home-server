# Runbook: SMART Disk Health Warning

**Alert**: `smartctl-check.service` reports FAILED, or Uptime Kuma push
monitor shows DOWN with msg=FAILED.

## Diagnosis

```bash
# 1. Check full SMART output
sudo smartctl -a <PRIMARY_DISK>

# 2. Key attributes to watch:
#    - Reallocated_Sector_Ct (05) -- drive remapping bad sectors
#    - Current_Pending_Sector (C5) -- sectors waiting to be remapped
#    - Offline_Uncorrectable (C6) -- uncorrectable errors
#    - Temperature_Celsius (C2) -- sustained > 50C is concerning
```

## Actions

| Attribute | Action |
|-----------|--------|
| Reallocated > 0 | Monitor closely; plan disk replacement |
| Pending > 0 | Run `sudo smartctl -t long <DISK>`; if persists, replace |
| Temperature > 50C | Improve cooling; check fan/airflow |
| Any FAILED overall | **Replace disk immediately** -- single-disk SPOF |

## Replacement Procedure

1. Provision new disk (same or larger capacity)
2. `sudo rsync -aHAX /home/<USER>/immich-data/ /mnt/new-disk/`
3. Update `/etc/fstab` and `/home/<USER>/immich-data` mount
4. Reboot, verify all services healthy
5. Run `sudo systemctl start restic-immich.service` (full backup)
