# Design Document 003: Backup Strategy Review — On-Site SSD vs. Off-Site Cloud

- **Status**: Superseded by [`004-backup-local-restic-google-photos.md`](./004-backup-local-restic-google-photos.md) (2026-12-10) — retained as the cost/options analysis of record. Originally: Proposed (owner review — revised 2026-12-09 per expert critique; no decision taken yet)
- **Date**: 2026-12-09
- **Depends On**: [`001-immich-remote-access-and-backup.md`](./001-immich-remote-access-and-backup.md) Section 5 (restic + Backblaze B2 design, not yet installed)

### Implementation Progress
- [ ] Owner decision: backup strategy (this document)
- [ ] Install restic Phase 5 per chosen strategy (see SETUP-GUIDE 5.x)
- [ ] Google Takeout downloads started for all accounts (Appendix A)

---

## 1. Question

The current design backs up Immich to Backblaze B2 with `restic` for a
small monthly fee. Since the photos also exist across multiple Google
Photos accounts, is a **second SSD kept on-site** (one-time cost, no
monthly fee) a better deal? This document compares the options with
measured numbers from this server and recommends a path.

## 2. Measured facts (2026-12-09)

| Fact | Value |
| :--- | :--- |
| Primary disk | 1.8 TB USB SSD (Samsung T7 Touch), root filesystem, 73 GB used / 1.7 TB free |
| Internal NVMe | 256 GB (not used by this server) |
| Immich library today | ~377 MB (bulk Google import not done yet) |
| Library size after import | Owner estimate ~2 TB across accounts (unverified until Takeout exports report sizes) |
| Free space on primary disk | ~1.7 TB — **less than the estimated library**, so Takeout staging must be per-account (Appendix A.2) |
| Restic status | Binary installed; **no repo configured, no backup has run yet** |
| Google Photos | Copies exist in multiple accounts (sync service, not a backup — see Section 6) |

## 3. Options

### Option A — Backblaze B2 + restic (current design)

Encrypted, incremental, automated daily backups to an off-site bucket.

**Pros**
- Survives fire, theft, flood, and ransomware on the host (with B2
  Object Lock enabled, even a compromised server cannot delete history)
- **Object Lock caveat (staged, not day-one):** bucket defaults,
  per-object retention, and governance-vs-compliance mode interact
  with `restic prune`, which rewrites packs and deletes old objects.
  A retention period that outlives the packs prune wants to reclaim
  makes prune fail. Deploy a working, tested restic repo first;
  then enable Object Lock with a retention demonstrably compatible
  with the snapshot policy (e.g. 7-day retention with daily/weekly
  snapshot keeping), and verify prune still succeeds
- Client-side AES-256 encryption: Backblaze only ever sees ciphertext
- Deduplication + incremental: after the first upload, daily runs only
  send new photos and the latest DB dump
- Nothing to plug in, rotate, or remember — fully automatic

**Cons**
- Monthly fee forever (see cost table); restore egress can add cost
  (B2 gives free egress up to 3x stored data/month, or free via
  Cloudflare Bandwidth Alliance)
- Full restore needs internet bandwidth (at 500 GB over a typical home
  upload/download link, budget hours)
- Account/key management: lose the restic password = lose the backups

### Option B — Second SSD on-site (USB drive next to the server)

`restic` (or plain rsync) to a second USB SSD/HDD kept plugged in or
in a drawer at home. One-time cost (~$60-150 for 1-2 TB).

**Pros**
- No monthly fee, ever; break-even vs. B2 depends on library size
  (Section 4)
- Very fast restores (USB 3 speeds, no internet)
- Simple mental model; works during internet outages

**Cons**
- **Same building = same disaster**: fire, theft, flood, or a power
  surge takes both copies together. This is the classic false economy
  in home backups
- If left plugged in and mounted, ransomware/root compromise can
  encrypt or delete it too — protection requires unplugging after
  each backup (manual discipline, easily forgotten)
- Unpowered SSDs slowly lose data (NAND charge leakage; worse when
  old, full, or stored warm — plan on verifying yearly at best).
  Spinning HDDs are better shelf media but fragile in transit
- USB SSDs/drives fail without warning like any disk; a single copy
  on a single consumer drive is not an archive

### Option C — Hybrid: local SSD for speed + B2 for disaster (recommended)

`restic` backs up daily to a local second SSD (fast operational
restores: accidental deletions, bad updates), and `restic copy`
replicates snapshots to B2 (off-site disaster copy). Both repos are
encrypted with the same password.

**Pros**
- Best of both: minute-fast local restores + true off-site survival
- Local copy absorbs day-to-day incidents so B2 egress is rarely used
- If the local SSD dies, B2 still has everything (and vice versa)

**Cons**
- Pays both the one-time SSD cost and the B2 fee
- More moving parts: two repos, two retention policies, a backup
  job plus a replication (`restic copy`) job, and two health states
  to monitor. A local success with a silent B2 failure is the
  classic hybrid failure mode — it must alert, not pass quietly:

| Operation | Expected result |
| :--- | :--- |
| Local backup | Local recovery point created |
| Remote replication | Off-site recovery point created |
| Local backup failure | Alert |
| Remote replication failure | Alert + retry |
| Repository verification (`restic check`) | Scheduled (monthly full) |
| Restore test | Quarterly |

### Option D — Rotating USB drives, one kept off-site

Two USB drives: backup runs to drive 1 at home; monthly, swap it to a
trusted location (family member, workplace locker, safe deposit) and
bring drive 2 home. `restic` to whichever drive is attached.

**Pros**
- True off-site protection with zero monthly fees
- Encrypted with restic, so the off-site drive is safe to store elsewhere

**Cons**
- Depends on human discipline: forget swaps for a few months and your
  off-site copy is stale; drive in transit can be lost/damaged.
  Monthly rotation means a disaster can lose up to a month of new
  photos — rotate **weekly** if the data matters (at 2 TB, a weekly
  restic incremental over USB 3 is still only minutes-to-an-hour)
- Restore from the off-site drive requires physically fetching it
- Two drives to buy and track; still subject to shelf-life checks

### Option E — Other off-site services

| Service | Cost | Notes |
| :--- | :--- | :--- |
| Hetzner Storage Box BX11/BX21 | ~$3.50/mo flat/1 TB, ~$7/mo flat/5 TB | Best value at 500 GB+ (BX21 for ~2 TB); restic over SFTP (no append-only mode, no Object Lock equivalent); EU hosting; no egress fee |
| Cloudflare R2 | $0.015/GB/mo, 10 GB free tier | Zero egress fees; 2.5x B2 per GB — only wins for tiny libraries or restore-heavy use |
| Family/friend's spare NAS or old PC | Free (reciprocal) | restic over Tailscale/WireGuard; zero fees, but depends on their hardware, bandwidth, and goodwill; maintenance burden shifts to a relationship |
| Wasabi | $6.99/mo minimum | Free egress, but minimum fee loses to B2 below ~1 TB; 90-day minimum storage duration per object |
| S3 Glacier Deep Archive | ~$1/TB/mo | **Not recommended**: 12-48h restores, retrieval fees, 180-day minimums fight `restic prune` |

## 4. Cost comparison (storage only, restic deduplication ignored)

Assumptions: B2 at $6.95/TB/mo ($0.007/GB/mo) for the **repository**
size, assumed equal to source library size (worst case; dedup and
compression usually make the repo smaller, DB-dump churn and
retention make it larger). Excludes API transaction fees, egress
(B2 free egress is up to 3x average monthly stored data, not
unlimited), and any minimum-billing increments — verify at signup.
SSD figures are purchase price only; add replacement after failure
(consumer drives are consumables on a 3-5 year horizon), periodic
verification time, and capacity upgrades.

| Library size | B2 ($0.007/GB/mo, $6.95/TB) | Hetzner BX11 | 2 TB USB SSD (one-time) | B2 break-even vs. SSD |
| :--- | :--- | :--- | :--- | :--- |
| 100 GB | $0.70/mo ($8.40/yr) | $3.50/mo | ~$120 | ~14 years |
| 250 GB | $1.75/mo ($21/yr) | $3.50/mo | ~$120 | ~6 years |
| 500 GB | $3.50/mo ($42/yr) | $3.50/mo | ~$120 | ~3 years |
| 1 TB | $6.95/mo ($83/yr) | $3.50/mo | ~$120 | ~1.5 years |
| 2 TB (owner estimate) | $13.90/mo ($167/yr) | ~$7/mo (BX21, 5 TB) | ~$90 (4 TB HDD) / ~$250 (4 TB SSD) | <1 year vs. HDD |

Reading: at small library sizes B2 is so cheap that "avoiding monthly
fees" saves almost nothing while giving up off-site protection. At
~2 TB the economics flip on cost alone (B2 ~$167/yr vs. a ~$90 4 TB
HDD), **but** an on-site drive still does not replace the off-site
copy (Section 3, Option B cons) — and at 2 TB the flat-rate Hetzner
BX21 (~$7/mo) undercuts B2 by half. Two further 2 TB effects:
initial upload to any cloud takes **days** over a home uplink
(2 TB at 25 Mbps ≈ 7 days; at 100 Mbps ≈ 2 days), and a full cloud
restore is equally slow — which is what makes the local copy in
Option C operationally valuable at this size, not just cheap.

## 5. Recommendation — staged implementation

Do not debate the second SSD until the first off-site backup has
been successfully restored. Sequence:

1. **Phase 1 — Off-site protection (immediately).** Configure restic
   with Backblaze B2 (or Hetzner BX21 if the ~2 TB estimate holds —
   flat ~$7/mo vs. B2 ~$14/mo; B2 has the more mature restic S3
   backend and Object Lock, Hetzner is SFTP-only). Back up Immich
   media **and PostgreSQL dumps** (Section 7) on a coordinated daily
   schedule, with failure notifications (Kuma push / dead-man).
2. **Phase 2 — Prove recoverability.** Test restoration: DB dump
   into a scratch Postgres, representative photos/videos restored,
   Immich pointed at the restored data. Document the procedure
   (disaster-recovery.md) so it works without the original server.
3. **Phase 3 — Immutability.** Evaluate B2 Object Lock: confirm
   retention/mode compatibility with restic prune and snapshot
   keeping, document behavior, then enable. (B2 only; Hetzner has
   no equivalent — weigh this in the Phase 1 provider choice.)
4. **Phase 4 — Local copy.** At ~2 TB this moves earlier than
   originally planned: a 4 TB local drive (~$90 HDD) serves as
   fast-restore repo **and** Takeout staging space (primary disk
   has only ~1.7 TB free). Add `restic copy` replication to B2
   with the alerting table in Option C.
5. **Phase 5 — Reassess economics.** Compare actual B2/Hetzner
   billing and repo growth vs. Section 4 estimates; switch
   providers or tiers if the estimate was off.

If avoiding subscriptions entirely is a hard requirement, choose
Option D (rotating drives, weekly rotation) instead of B — it is
the only no-fee option that still survives a house fire. Do not
choose B alone.

> A backup is only considered operational when it can be restored
> independently of the original server, its operating system, and
> its credentials. Backup completion alone is not proof of
> recoverability.

## 6. Why Google Photos does not change this

Google Photos holding copies in multiple accounts is **not** a
backup of the Immich archive:

- It is a sync service tied to accounts you can be locked out of
  (lost password, account suspension, inactivity deletion)
- Copies across multiple Google accounts still share failure modes:
  accidental deletion propagates by sync, one compromised/lost
  account may hold the only copy of some photos, and Google can
  change retention or service terms at any time
- Takeout is an **export mechanism, not an ongoing backup**: it is
  a one-time snapshot per request, and once the bulk import is done
  the Google copies go stale relative to the Immich library
- *Storage Saver* compression silently destroys original quality
- It does not contain Immich's consolidated timeline, albums, face
  tags, or the PostgreSQL database that ties originals to metadata
- "Free up space" on a phone deletes the local originals trusting
  the cloud copy — verify Immich imports first (Appendix A)

Keep the restic backup regardless of which option is chosen.

## 7. PostgreSQL: the database is half the backup

Immich is not just a photo directory. Albums, users, sharing,
asset metadata, face-recognition data, and library relationships
live in PostgreSQL. A filesystem-only backup can leave you with
2 TB of photos and no idea which album, person, or date each
belongs to.

- **Dump method:** scheduled logical dump with `pg_dump` (or
  Immich's built-in scheduled DB backups, which write
  `backups/*.sql.gz` into the upload tree — already in restic
  scope in `systemd/restic-immich.service`, with a `gzip -t`
  integrity check before backup)
- **Coordination:** dump first, verify, then back up dump + media
  in the same restic run, so every snapshot is self-consistent
- **Restore test:** quarterly, restore the dump into a scratch
  Postgres (Phase 2) — a restic "success" alone proves nothing
  about database restorability
- **Layout check:** confirm against the live deployment what must
  be included (library, upload, profile, DB dumps, Pi-hole/Kuma
  config, tunnel credentials) — do not assume one directory is
  the whole application

## 8. Credentials, monitoring, and operations

**Credential independence.** Encryption protects confidentiality,
not availability: root on the server can read the B2 key and the
restic password, then delete the off-site history. Require:

- Dedicated B2 application key scoped to the single backup bucket
  (never the account master key)
- Restic password stored in a password manager **and** a sealed
  offline copy — not only on the server it protects
- Separate admin identity for bucket/Object Lock settings
- Recovery tested from a separate machine (Phase 2)

**Operational requirements** (define before declaring done):

| Item | Requirement |
| :--- | :--- |
| Backup frequency | Daily (accept up to 24h of new photos lost in a disaster) |
| Retention | e.g. daily 7 / weekly 4 / monthly 12 (adjust to repo growth) |
| Monitoring | Push success + failure alerts (Kuma push monitor + external dead-man) |
| Integrity | `restic check` monthly full; daily subset check is noise — prefer monthly |
| Recovery time | Document expected full-restore duration per medium (local: minutes-hours; cloud at 2 TB: days) |
| Recovery docs | `docs/disaster-recovery.md` must work without the original server |
| Config backup | Compose files, `.env` templates, tunnel credentials in restic scope |
| Large files | Spot-check restored videos (multi-GB) in quarterly tests |

## 9. Decision needed from owner

- [ ] Provider: B2 (Object Lock path) vs. Hetzner BX21 (cheaper at ~2 TB, SFTP-only)
- [ ] Approve staged sequence in Section 5 (backup first, immutability Phase 3)
- [ ] Budget for local 4 TB drive (Phase 4 — also needed as Takeout staging at ~2 TB)
- [ ] If avoiding subscriptions entirely: Option D rotating drives instead

---

## Appendix A — Google Takeout download + immich-go import (metadata-preserving)

Goal: download every Google Photos account's originals **with
metadata** (timestamps, GPS, descriptions, albums) and import into
Immich deduplicated. Start exports immediately: Google takes hours
to days to prepare them, and download links expire after 7 days.

### A.1 Request the export (per Google account, in a browser)

1. Go to `takeout.google.com` signed in as the account
2. Click **Deselect all**, then tick **only Google Photos**
3. Scroll down: delivery = "Send download link via email", file type
   `.zip`, size 2 GB (parts are easier to download/resume)
4. **Create export**. Google emails you when ready (hours-days).
   Note the estimated size in the email — record it per account;
   this is the number that finalizes Section 4 costs.

### A.2 Download to the server (not a laptop)

1. From the email link (valid 7 days), download all parts to the
   server, e.g. `~/takeout/<account>/` — the server has ~1.7 TB free
2. Verify each zip: `unzip -t <file>` (or `zip -T`). **Space warning:**
   at ~2 TB total, the primary disk's ~1.7 TB free cannot hold all
   zips plus the imported library. Import **one account at a time**:
   download -> import -> verify -> delete that account's zips ->
   next account. Peak usage = library-so-far + current account.
   (The Phase 4 local drive, if bought early, removes this squeeze.)
3. No extraction needed for `.zip` parts — immich-go reads them
   directly. (`.tgz` archives are NOT supported by immich-go;
   extract those first and pass each extracted `Takeout*` folder,
   not their parent.) **Keep the `.json` sidecars** wherever they
   are — they carry titles, descriptions, geo data, and original
   timestamps that EXIF alone may lack. Do not rename files.

### A.3 Install immich-go (pinned + verified)

```bash
# Download a release binary from https://github.com/simulot/immich-go/releases
# (upstream is simulot/immich-go; immich-app/immich-go does not exist)
# Verify before use (repo script enforces this if IMMICH_GO_SHA256 is set):
sha256sum immich-go
# Put the verified binary on PATH or set IMMICH_GO_BIN to its full path
```

### A.4 Create a short-lived Immich API key

Immich web UI -> Administration -> API Keys -> create key for the
import. Save it to a mode-600 file on the server (never commit it):

```bash
# fish: create the file with your editor, then:
chmod 600 ~/.immich-api-key
```

Revoke the key in the Immich UI after all imports finish. (The key
appears in the process list while immich-go runs — acceptable on
this trusted host for a short-lived key; see SECURITY-REVIEW M7.)

### A.5 Import one account at a time

```bash
# From the repo root, per account (fish syntax):
set -x TAKEOUT_DIR ~/takeout/<account>
set -x IMMICH_API_KEY_FILE ~/.immich-api-key
set -x IMMICH_URL http://<SERVER_LAN_IP>:2283
./scripts/import-google-takeout.sh
```

The script runs `immich-go upload from-google-photos --server ...
--include-unmatched --concurrent-tasks 4 <takeout paths>`, which:

- Reads Takeout `.zip` archives directly (or extracted `Takeout*`
  folders) and matches photos to their `.json` sidecars
- Preserves EXIF timestamps/GPS and sidecar metadata (title,
  description, geo, creation time) — photos land on their correct
  timeline dates, not the import date
- Skips files already on the server by default (duplicate detection
  across accounts: the same photo in two accounts imports once)
- Syncs albums by default (`--sync-albums` is on)
- `--include-unmatched` matters: by default immich-go **skips files
  without JSON sidecars silently** — the script sets the flag so
  nothing is missed; verify counts in A.6 either way

### A.6 Verify before trusting it

1. Compare Immich counts per account import vs. Takeout file counts
   (count media files inside the zips: `unzip -l <part.zip> | wc -l`
   summed over parts, vs. Immich library count)
2. Spot-check: open a few old photos — confirm correct dates,
   locations on the map, and descriptions where present
3. Check a known duplicate (same photo in two accounts) appears once
4. Only after all accounts verify: consider Google Photos
   "Free up space" on phones — **never before**

### A.7 Cleanup

- Revoke the API key
- Delete extracted Takeout trees once imports verify (keep the zips
  until the first restic backup including the library succeeds)
