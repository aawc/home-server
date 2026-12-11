# Design Document 004: Backup Strategy — Local Restic First, Google Photos as Secondary Source

- **Status**: Proposed (owner approval pending — integrates and critiques an external LLM proposal dated 2026-12-10)
- **Date**: 2026-12-10
- **Supersedes**: [`003-backup-strategy-review.md`](./003-backup-strategy-review.md) (kept for history; see Section 1 for what changed and why)
- **Related**: [`001-immich-remote-access-and-backup.md`](./001-immich-remote-access-and-backup.md) Section 5, [`docs/disaster-recovery.md`](../disaster-recovery.md)

### Implementation Progress
- [ ] Owner decision: approve staged sequence in Section 2 (local first, off-site trigger, Google secondary)
- [ ] Phase 1: local restic repo on external HDD + mount guard + daily backup (unit changes in Section 10)
- [ ] Phase 2: restore proof (file + database + video spot-check)
- [ ] Phase 3: off-site copy live (rotating second drive OR Hetzner BX21) — deadline trigger in Section 2
- [ ] Phase 4: Google Photos completeness verification (Section 6) — secondary source only

---

## 1. Critique of the external proposal (2026-12-10)

The external proposal ("Design Document 004: Local Restic + Google Photos") recommends: automated encrypted restic to a local 4 TB HDD as primary backup, existing Google Photos copies as additional recovery source, no cloud subscription, second off-site drive as a future improvement.

**Verdict: adopt the mechanics, reject the conclusion that local + Google is sufficient.** The proposal is unusually honest about Google's limits (its Sections 8 and 13), but its own executive summary then treats the strategy as settled. It is not: as written it is Option B from Design 003 (single on-site drive), which 003 explicitly said not to choose alone.

| Proposal element | Disposition |
| :--- | :--- |
| Google labeled "additional recovery source, not a backup" (S1, S8) | **Adopt** — matches 003 S6; proposal's verification checklist (S8.2) and account-independence review (S8.3: shared recovery email/phone, reused passwords, shared sessions) are better than 003's bullets. Integrated in Section 6. |
| Mount-only-when-needed + never back up to an empty dir on the primary SSD (S5.1, S7.2) | **Adopt** — critical and missing from the current B2-oriented unit. Integrated in Section 4. |
| Threat matrix (S9.1), credential independence (S9.2) | **Adopt** — consistent with 003 S8. |
| PostgreSQL logical dumps coordinated with media backup (S6.2) | **Adopt with correction** — use Immich's built-in scheduled dumps (already in restic scope), not ad-hoc `pg_dump`; see Section 5. |
| Retention 14 daily / 8 weekly / 12 monthly (S5.3) | **Adopt with correction** — prune weekly, not after every backup, on USB HDD. See Section 4. |
| "No cloud subscription planned" + second drive as undated "future improvement" (S1, S4.3) | **Reject as written** — leaves the house-fire/theft gap open indefinitely. Replaced by a dated trigger in Section 2, Phase 3. |
| Phase order: Takeout exports first, hardware second (S12) | **Reject** — back up what exists now first. Takeout import is migration, not backup. See Section 2. |
| Daily automated backup AND drive disconnected after backup (S7.1 vs S7.3) | **Contradiction** — an unplugged drive fails every daily timer. Resolved explicitly in Section 4. |
| Cost table: B2 only (S11.2) | **Incomplete** — omits Hetzner BX21 flat rate from 003 Option E, which halves the subscription being avoided at ~2 TB. Corrected in Section 8. |
| Capacity: "4 TB provides room" (S4.2) | **Optimistic, no numbers** — corrected in Section 4. |
| Backup scope generic ("identify directories", S6.1) | **Too vague for this deployment** — concrete paths from `compose/compose.yaml` in Section 3. |

## 2. Integrated decision — staged sequence

Do not debate the second drive or the cloud until a restore has been proven. Sequence:

1. **Phase 1 — Local protection now.** Buy the 4 TB HDD, create a local restic repo (Section 4), back up the current library (377 MB today, growing) plus database dumps and config (Section 3). Daily, automated, mount-guarded. This is fast (no multi-day cloud upload at 2 TB) and protects against the common failures: accidental deletion, bad update, primary SSD death. **Update 2026-12-10 (Section 11): a found identical 1.8 TB disk makes Phase 1 start at $0 today; the 4 TB purchase is deferred behind a measured-size gate.**
2. **Phase 2 — Prove recoverability.** Restore one photo, one video, and the PostgreSQL dump into a scratch instance using the same pinned Postgres image as `compose/compose.yaml`; verify albums/users/metadata. A backup is only operational when it can be restored independently of the original server, its OS, and its credentials (003 S5 principle, retained).
3. **Phase 3 — Off-site copy, with a deadline.** Within 30 days of Phase 2 passing, exactly one of:
   - **Rotating second 4 TB HDD** stored off-site, swapped **weekly** (monthly rotation can lose a month of photos), or
   - **Hetzner Storage Box BX21** (~$7/mo flat, 5 TB tier) with `restic copy` replication and failure alerting per 003 Option C table.
   If neither happens, the owner has consciously accepted house-fire/theft loss of everything not in Google — record that acceptance in `DECISIONS.md`, do not let it happen by drift.
4. **Phase 4 — Google verification (parallel, not gating).** Run Section 6 checklist after Takeout exports complete. Google remains a secondary recovery source regardless of outcome.

## 3. Concrete backup scope (from compose/compose.yaml)

The deployment bind-mounts one host directory (`<IMMICH_DATA_DIR>`) to `/usr/src/app/upload`. Everything lives under it. Scope:

| Path (under `<IMMICH_DATA_DIR>`) | Back up? | Why |
| :--- | :--- | :--- |
| `library/` | Yes | Originals organized by Immich |
| `upload/` | Yes | Uploads incl. transcoded video, thumbs |
| `profile/` | Yes | Profile pictures |
| `backups/` | Yes | Immich built-in DB dumps (`*.sql.gz`) — see Section 5 |
| `pihole/etc/`, `pihole/dnsmasq/` | Yes | Pi-hole config (recovery order step 1) |
| `uptime-kuma/` | Yes | Monitor config/history |
| `postgres/` (raw data dir) | **No** | Live raw PG data is not a consistent backup; use dumps |
| `redis/` | **No** | Cache/queue state, regenerable |
| `model-cache/` | **No** | Downloaded ML models, regenerable (re-download on rebuild) |
| Repo files (`compose/`, `systemd/`, `scripts/`, docs) | Yes | Rebuild without the original server; secrets stay out (templates only) |
| `compose/tunnel-credentials.json`, rendered `cloudflared-config.yml` | Offline copy | Kept out of restic per disaster-recovery.md; store offline separately |
| `/etc/restic/*.env` | Offline copy | Contains repo password + keys; password also in password manager |

Thumbnails/transcodes are regenerable in principle, but regenerating at ~2 TB takes days of CPU; the first implementation favors completeness (proposal S6.4, adopted). Revisit exclusions only after a measured restore.

## 4. Local repository requirements

- **Filesystem/mount:** ext4 (or xfs) on the HDD, stable mount point (e.g. `/mnt/backup-hdd`), mounted via `/etc/fstab` by UUID.
- **Mount guard (mandatory):** the backup script must verify (a) the mount point is actually a mountpoint, and (b) a sentinel file exists on the external filesystem, before running restic. A missing/unmounted drive must fail loudly — never write a "successful" backup into an empty directory on the primary SSD (proposal S7.2, adopted).
- **Automation vs. disconnection — resolved:** the drive stays attached for the daily timer; the script unmounts it after a successful backup (and on failure, leaves it mounted for diagnosis but alerts). True air-gap (physical unplug) means weekly manual backups and a 7-day RPO; that trade-off is rejected for daily automation. Residual ransomware window exists only while mounted during the backup run; Phase 3 off-site copy is the real protection.
- **Encryption:** restic client-side encryption; password stored in a password manager + sealed offline copy, **not only** on the server (proposal S5.1/S9.2). Note honestly: automation requires the password on-host, so host-root compromise can still delete local history. Encryption protects confidentiality, not availability (003 S8).
- **Retention:** 14 daily / 8 weekly / 12 monthly (proposal S5.3), but **prune weekly** via a separate timer, not after every daily backup — prune repacks on a USB HDD are slow. A failed prune must fail the prune job's alert, not silently pass.
- **Capacity math (corrected):** a "4 TB" HDD is ~3.64 TiB usable. Source is ~2 TB originals **plus** Immich-generated thumbs/transcodes (budget +10-20%) **plus** DB dump churn, minus dedup/compression gains (photos/videos dedup poorly; do not count on savings). Headroom for history is roughly 1-1.5 TiB. Alert at 80% repo-disk usage; shrink retention before the disk fills (a full repo fails backups loudly, which is good — but only if monitored).
- **Integrity:** `restic check --read-data-subset` monthly (full read of 2 TB over USB takes hours; schedule off-peak), plus the quarterly restore test in Phase 2. Drive health via existing `smartctl-check` units pointed at the HDD.
- **Failure alerting:** every failure path (mount guard, dump, backup, prune, check) notifies via Uptime Kuma push / ntfy and the external dead-man (`HEALTHCHECKS_URL` pattern already in `systemd/restic-immich.service`).

## 5. PostgreSQL (corrected method)

- Use Immich's **built-in scheduled database backups** writing `backups/*.sql.gz` into the upload tree — already in restic scope in `systemd/restic-immich.service`, with a `gzip -t` integrity check before backup. Do not substitute ad-hoc `pg_dump`: the live database is Immich's custom Postgres (vectorchord/pgvectors, PG14, digest-pinned in `compose/compose.yaml`), and a dump restored into the wrong image/extensions can fail or silently lose vector data.
- **Coordination:** dump completes and verifies first, then restic backs up dump + media in the same run, so each snapshot is self-consistent. A failed/stale dump fails the backup job.
- **Restore test:** quarterly, restore the dump into a scratch container from the **same pinned image**, start Immich against it, verify representative albums/users/faces. Procedure: `docs/disaster-recovery.md` Scenario 1/2.

## 6. Google Photos — secondary source, verification required

Adopted from the proposal (S8.2/S8.3/S8.5), plus deployment-specific caveats:

- Verify per account after Takeout: counts and sizes plausible, videos present, JSON sidecars retained, files decode, date range covered, account recovery access confirmed.
- Review account independence: shared recovery email/phone, reused passwords, shared devices/sessions, quota headroom at original quality. Multiple accounts sharing one recovery path are one failure domain.
- Known Takeout behaviors that can make recovery incomplete: content in shared albums owned by others may not export as originals; Live/Motion Photos can split into still + video; edited versions vs. originals handling varies. Spot-check known items against the Immich import (003 Appendix A.6) rather than trusting counts alone.
- Google copies go **stale** once the bulk import is done, unless phones keep backing up to Google as well as Immich. Deletion can propagate via the phone if both sync. Never use Google "Free up space" until imports verify (003 A.6).
- Google Photos holds no Immich albums, sharing, face data, or database. It can rebuild a photo pile; it cannot rebuild Immich.

## 7. Answers to the proposal's review questions (S15)

1. **Local 4 TB + Google reasonable?** As Phase 1-2 only, yes. As the final state, no — see Phase 3 deadline.
2. **Residual Google risks?** Lockout/suspension, shared recovery paths, quota/policy changes, stale-after-import, deletion propagation. Section 6.
3. **Takeout incompleteness?** Shared-album originals, Live Photo splits, edit/original ambiguity. Verify by spot-check, not counts.
4. **Retention 14/8/12 on 4 TB / ~2 TB?** Workable with weekly prune and 80% alert; headroom is thinner than the proposal implies (Section 4).
5. **PG dump scheduling problems?** Generic `pg_dump` risks extension mismatch; use Immich built-in dumps + `gzip -t` + same-image restore tests (Section 5).
6. **Must-include components?** Section 3 table. Raw `postgres/` and `redis/` excluded deliberately.
7. **Ransomware protection for local repo?** Unmount-after-backup narrows the window; only the Phase 3 off-site copy (rotated drive or cloud) truly protects. Encryption alone does not.
8. **Rotating HDD vs. cloud subscription?** Rotating wins on cost, loses on labor/RPO (weekly discipline). At ~2 TB Hetzner BX21 (~$7/mo) undercuts B2 by half and removes the labor; break-even vs. a $90 drive is ~13 months before valuing owner time.
9. **Hidden costs/reliability?** Drive replacement on a 3-5 year horizon, verification labor, Google quota upsell pressure at original quality, USB HDD infant mortality — buy from manufacturer/retailer direct, keep receipt.
10. **Changes before approval?** This document: dated off-site trigger, corrected PG method, concrete scope, mount guard, weekly prune, honest capacity math.

## 8. Cost comparison (corrected, storage only)

Assumptions as in 003 S4 (repo size ~= source size, worst case; excludes API/egress fees — verify at signup).

| Library | B2 $6.95/TB/mo | Hetzner BX21 flat | 4 TB HDD one-time |
| :--- | :--- | :--- | :--- |
| 1 TB | $6.95/mo ($83/yr) | $3.50/mo (BX11) | ~$90 |
| 2 TB (estimate) | $13.90/mo ($167/yr) | ~$7/mo | ~$90 |

Reading: at 2 TB the avoided subscription is ~$84/yr (Hetzner), not ~$167/yr (B2). A $90 drive breaks even in ~13 months against Hetzner on cash alone, but adds rotation/verification labor and a weekly RPO. Either Phase 3 choice is defensible; drifting with neither is not.

## 9. Risks consciously accepted (owner sign-off)

- [ ] Until Phase 3 completes: fire/theft/flood can destroy primary + local backup together; recovery then depends on Google copies (incomplete metadata, unverified until Section 6 passes).
- [ ] Host-root compromise can delete local restic history (password must exist on-host for automation).
- [ ] Daily backup accepts up to 24h of new photos lost in a disaster; weekly rotation accepts up to 7 days for the off-site copy.
- [ ] Google account loss/suspension/quota changes are outside owner control.

## 10. Implementation checklist (after approval)

Repo-side unit changes needed (not yet implemented; current `systemd/restic-immich.service` targets B2):

- [ ] Parametrize or add a local variant: `RESTIC_REPOSITORY` pointing at the mounted HDD path; separate env file (e.g. `/etc/restic/local.env`, 600) — do not reuse the B2 env file.
- [ ] `ExecStartPre` mount guard: mountpoint check + sentinel file + latest-dump `gzip -t` (pattern already in current unit).
- [ ] Split prune into its own weekly service/timer; daily job = dump-verify + backup + subset check only.
- [ ] Auto-unmount on success (`ExecStopPost` or script tail), failure alerts via Kuma push + dead-man.
- [ ] `smartctl-check` coverage for the HDD serial; 80% capacity alert.
- [ ] Update `docs/disaster-recovery.md` with the local-repo restore variant (mount guard, local env file) alongside the existing B2 scenarios.
- [ ] Keep B2/Hetzner path documented as the Phase 3 alternative; do not delete `restic-b2.env.example` until the Phase 3 choice is made.

---

*Supersession note: Design 003 remains the cost/options analysis of record. Design 004 is the decision record: local restic first, restore proof second, off-site copy on a deadline third, Google Photos as a verified secondary source throughout.*

---

## 11. Addendum 2026-12-10 — Second identical 1.8 TB disk found

**New fact:** the owner found a second Samsung T7 Touch 1.8 TB USB SSD, identical to the primary disk, already owned ($0 sunk cost). It is **not yet attached or verified** (host currently shows only the primary T7). Re-evaluation:

### What changes

- **Phase 1 starts today at $0.** No purchase blocker: attach, verify, format, mount-guard, first backup of the current library. The 4 TB HDD purchase is deferred, not cancelled.
- **SSD backup target is operationally better than HDD here:** prune, `restic check`, and restores over USB SSD are minutes instead of hours. The known SSD shelf risk (NAND charge leakage while unpowered, worse when old/full/warm) is mitigated by daily mounted use — this disk must never sit unpowered in a drawer for months as the only backup copy.
- **Identical model = minor correlated-failure risk** (same batch/firmware). Acceptable for Phase 1; Phase 3 off-site diversity matters more.

### Capacity gate — the 1.8 TB question

Restic repo size ~= deduped library + Immich-generated thumbs/transcodes (+10-20%) + churn x retention window. Photos/videos dedup poorly across *different* files, but the owner's ~2 TB estimate is the **pre-dedup sum across accounts** — the same photo in two accounts counts twice there and once in Immich. The deduped size is unknown until Takeout sizes/import counts are measured.

| Deduped library (measured) | 1.8 TB disk verdict |
| :--- | :--- |
| <= ~1.4 TB | **Fits.** Keep as Phase 1 target; retention 7 daily / 4 weekly / 12 monthly; alert at 75% disk usage. 4 TB purchase may never be needed. |
| ~1.4-1.6 TB | **Marginal.** Fits only with tight retention and low churn; buy the 4 TB and demote this disk to staging/rotation candidate. |
| >= ~1.6 TB (incl. the ~2 TB estimate) | **Does not fit** as sole backup (repo would exceed the disk before history). 4 TB purchase required; found disk becomes Takeout staging overflow only. |

**Gate update 2026-12-10:** owner confirms **little photo overlap between accounts**, so deduped size ~= cross-account sum ~= the ~2 TB estimate. The gate therefore resolves to the third row: **the 1.8 TB disk cannot be the final backup target.** Revised roles: found disk = interim Phase 1 backup (protects the library until it outgrows ~1.4 TB) + Takeout staging overflow; **4 TB HDD purchase is back on** as the final Phase 1 target. Confirm exact size from Takeout export emails (per-account GB reported before download) — if the measured total surprises below ~1.4 TB, the gate reopens.

**Primary-disk warning (new):** the primary T7 is also 1.8 TB with ~1.6 TB free. A ~2 TB deduped library **does not fit on the primary disk either** — the import would fill the root filesystem. If Takeout sizes confirm ~2 TB, storage planning must cover both disks: e.g. larger primary (4 TB SSD ~$250, or 4 TB HDD ~$90 accepting slower random access) **and** a 4 TB backup target. Do not start the bulk import until per-account sizes are known and the primary-fit question is answered.

**Gate procedure:** after the first account import, measure the deduped library (`du` on `<IMMICH_DATA_DIR>/library` + `upload`), extrapolate across remaining accounts, and apply the table. Do not guess from the 2 TB estimate.

### Sequencing with the import

1. Attach disk 2; verify health first (`smartctl -H`, power-on hours, percent used, media/data-integrity errors — it was "lying around" with unknown history/storage conditions). Fail = do not trust; fall back to buying the 4 TB.
2. Format ext4, stable mount by UUID, mount guard + sentinel (Section 4), Phase 1 backup of current library.
3. During Takeout import: stage zips on the primary disk per-account as planned (003 Appendix A.2); use disk 2 only as overflow staging if space bites, in a separate directory — never inside the restic repo path.
4. After import: apply the capacity gate. Phase 3 (off-site) is unchanged — a rotation pair of 1.8 TB disks only works if the library fits the gate's first row.

### Revised cost picture

Phase 1: **$0**. The ~$90 4 TB HDD becomes a conditional purchase decided by measurement, not an assumption. Everything else in Sections 2-10 stands.
