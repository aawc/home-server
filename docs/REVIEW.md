# Repository Review: Home Server Infrastructure

> **Superseded (2026-12-09):** historical review at commit `c69e137`. For
> current state see `docs/SECURITY-REVIEW.md` (2026-12-08 remediation) and
> `docs/SECURITY-REVIEW-2026-12-09.md` (latest expert review + remediation
> status).

**Review Date**: 2026-12-08  
**Reviewer**: AI Assistant  
**Scope**: All commits through `c69e137` (HEAD)

---

## Executive Summary

This is a well-structured, security-conscious repository for managing a self-hosted home server. The project demonstrates excellent practices:

- ✅ **Secret hygiene** enforced via `.gitignore` and `.env.example` templates
- ✅ **Design-first workflow** with numbered design documents
- ✅ **Decision logging** with ISO 8601 timestamps in `DECISIONS.md`
- ✅ **Atomic commits** — each commit represents a single logical change
- ✅ **Cross-LLM compatibility** via `AGENTS.md` + thin entry points
- ✅ **Public-repo safe** — no plaintext secrets, runtime data excluded

The repository is ready for public GitHub hosting and collaborative LLM-assisted development.

---

## Commit-by-Commit Analysis

### `f3664a1` — Repository Initialization & Cross-LLM Setup
**Strengths:**
- Comprehensive `AGENTS.md` with clear standing rules
- Proper `.gitignore` covering secrets, runtime data, OS artifacts
- Thin entry points (`CLAUDE.md`, `.cursorrules`, `.github/copilot-instructions.md`) all referencing `AGENTS.md`
- `DECISIONS.md` initialized with the first architectural decision

**Minor Suggestions:**
- Consider adding a `CONTRIBUTING.md` for human contributors (even if LLM-first)
- Add a `LICENSE` file (MIT/Apache-2.0 recommended for public IaC repos)

---

### `9167f96` — Design Doc 001: Immich Remote Access & Off-Site Backup
**Strengths:**
- Excellent problem framing with explicit environment assumptions (sanitized)
- Thorough alternatives analysis with decision matrix
- Clear mermaid architecture diagram
- Detailed step-by-step implementation guide
- Validation checklist for peer/LLM review
- Future work tracked out-of-scope

**Observations & Suggestions:**

| Area | Feedback |
|------|----------|
| **Version Pinning** | `cloudflare/cloudflared:latest` and `pihole/pihole:latest` use floating tags. Recommend pinning to specific versions (e.g., `cloudflare/cloudflared:2024.12.0`) with a documented upgrade process. |
| **Docker Compose File** | The design doc includes inline compose snippets but no actual `docker-compose.yml` or `compose.yaml` file exists in the repo. Consider adding a `compose/` directory with the actual compose files (referencing `.env` for secrets). |
| **Systemd Units** | The `restic-immich.service` and `.timer` units are described but not provided as installable unit files. Add them under `systemd/` for reproducibility. |
| **Cloudflare Tunnel Token** | The design mentions storing the token in `.env` but doesn't show the `.env.example` template. Add `compose/.env.example` with `CLOUDFLARE_TUNNEL_TOKEN=CHANGEME`. |
| **Uptime Kuma Push URL** | The push monitor token is a secret. Document the pattern for generating/storing it (e.g., `UPTIME_KUMA_PUSH_TOKEN` in `.env.example`). |
| **SMART Monitoring** | The daily `systemd` timer for `smartctl -H` is a good lightweight approach. Consider also logging full `smartctl -a` output weekly for trend analysis (disk temperature, reallocated sectors). |
| **restic Repository Initialization** | The `restic init` command should include `--repository-version 2` for better performance (default in restic 0.16+). |
| **Backup Verification** | The restore drill (Phase 3, Step 6) is excellent. Consider automating a monthly `restic check --read-data` via a separate systemd timer. |

---

### `d88aba3` — SMART Monitoring & Pi-hole Router DNS Tracking
**Strengths:**
- Good decision to separate Pi-hole router DNS into its own future design (atomic changes)
- Uptime Kuma Push monitor is a clever zero-container approach
- Notes the wired Ethernet prerequisite shared with future DNS work

**Suggestions:**
- The decision entry duplicates some content from Design Doc 001 (SMART monitoring via Uptime Kuma). Consider referencing the design doc instead of repeating details.
- Add a brief note on *why* Scrutiny is deferred (e.g., "adds container overhead; Push monitor sufficient for alerting").

---

### `c69e137` — Multi-Account Google Photos Coexistence
**Strengths:**
- Clear rationale for retaining `restic` + B2 backup despite Google Photos redundancy
- Good callout on `immich-go` for Takeout imports (metadata preservation, deduplication)
- Important warning about "Free up space" trap

**Suggestions:**
- This decision could benefit from a small addition to Design Doc 001 (Section 5.1 or 9) documenting the Google Takeout import workflow using `immich-go`, since it's a one-time migration step.
- Consider adding a `scripts/` directory with a helper script for the `immich-go` import (e.g., `scripts/import-google-takeout.sh` with placeholder paths).

---

## Structural & Operational Improvements

### 1. Add Missing Repository Files

| File | Purpose | Priority |
|------|---------|----------|
| `LICENSE` | Legal clarity for public repo | High |
| `CONTRIBUTING.md` | Human contributor guidelines | Medium |
| `compose/.env.example` | Template for all required secrets | High |
| `compose/compose.yaml` | Actual Docker Compose file (not just snippets) | High |
| `systemd/restic-immich.service` | Installable backup service unit | High |
| `systemd/restic-immich.timer` | Installable backup timer unit | High |
| `systemd/smartctl-check.service` | SMART health check service | Medium |
| `systemd/smartctl-check.timer` | SMART health check timer (daily) | Medium |
| `scripts/import-google-takeout.sh` | Helper for one-time migration | Low |

### 2. Directory Structure Proposal

```
home-server/
├── AGENTS.md
├── CLAUDE.md
├── .cursorrules
├── .github/copilot-instructions.md
├── DECISIONS.md
├── README.md
├── LICENSE                    # NEW
├── CONTRIBUTING.md            # NEW
├── .gitignore
├── compose/
│   ├── compose.yaml           # NEW - main compose file
│   ├── .env.example           # NEW - all secret placeholders
│   └── cloudflared/           # NEW - cloudflared-specific config if needed
├── systemd/
│   ├── restic-immich.service  # NEW
│   ├── restic-immich.timer    # NEW
│   ├── smartctl-check.service # NEW
│   └── smartctl-check.timer   # NEW
├── scripts/
│   └── import-google-takeout.sh # NEW
├── docs/
│   ├── design/
│   │   ├── 001-immich-remote-access-and-backup.md
│   │   └── 002-pihole-router-dns.md (planned)
│   └── REVIEW.md              # THIS FILE
└── skills/
    └── system/run-workflow/
```

### 3. Secret Management Checklist

The `.gitignore` is comprehensive, but verify these patterns are covered in practice:

- [ ] `compose/.env` (actual secrets) — ignored
- [ ] `compose/.env.example` (template) — tracked
- [ ] `cloudflared/*.json` (tunnel credentials) — ignored
- [ ] `/etc/restic/b2.env` (runtime, not in repo) — documented but not tracked
- [ ] Uptime Kuma push token — needs `.env.example` entry

### 4. Design Doc 001 Enhancements

| Section | Enhancement |
|---------|-------------|
| **2.1 Observed Environment** | Add `docker --version` and `docker compose version` for reproducibility |
| **3. System Architecture** | Show the `restic` → B2 flow with encryption boundary |
| **5.3 Backup Tooling** | Add `restic` version pin (e.g., `restic 0.17.x`) |
| **7. Phase 1** | Provide full `compose.yaml` instead of inline snippet |
| **7. Phase 3** | Provide full systemd unit file contents |
| **7. Phase 4** | Provide the exact `smartctl` systemd service/timer content |
| **8. Validation Checklist** | Add: "Can you restore a single file from B2?" "Does `restic check` pass?" |

### 5. Decision Log Improvements

- **Consistency**: Decision `2026-12-07T23:25:00-08:00` appears twice (remote access + backup). Consider splitting into two entries with distinct timestamps (even if same day) for traceability.
- **Cross-references**: Add design doc references (e.g., "See `docs/design/001-...`") in each decision entry.
- **Status field**: Consider adding a `Status: Accepted / Superseded / Deferred` field to each decision.

### 6. Testing & Validation

No automated validation exists yet. Consider adding:

- **Pre-commit hooks** (via `pre-commit` framework):
  - `check-yaml` for compose files
  - `check-json` for any JSON config
  - `detect-secrets` or `gitleaks` for secret scanning
  - `markdownlint` for docs
- **CI/CD** (GitHub Actions):
  - Validate compose file syntax: `docker compose config`
  - Lint markdown: `markdownlint-cli2`
  - Check for secrets: `gitleaks detect --source . --verbose`
  - Verify `.env.example` has all vars referenced in compose

### 7. Documentation Gaps

| Topic | Current State | Recommendation |
|-------|---------------|----------------|
| **Disaster Recovery** | Restore drill mentioned but not documented | Add `docs/disaster-recovery.md` with step-by-step restore from B2 |
| **Upgrade Procedure** | Not documented | Add `docs/upgrade-procedure.md` for Immich, cloudflared, Pi-hole, OS |
| **Secrets Rotation** | Not documented | Document how to rotate B2 key, Cloudflare tunnel token, restic password |
| **Monitoring Runbooks** | Uptime Kuma mentioned but no runbooks | Add `docs/runbooks/` for common alerts (tunnel down, backup failed, SMART warning) |

---

## Security Review

| Check | Status | Notes |
|-------|--------|-------|
| No plaintext secrets in Git | ✅ | `.gitignore` comprehensive |
| `.env.example` templates exist | ⚠️ | Not yet created — **create before public push** |
| Client-side encryption for backups | ✅ | `restic` AES-256 |
| TLS termination at Cloudflare edge | ⚠️ | Documented as known tradeoff |
| Cloudflare Access on admin UIs | ✅ | Planned for Uptime Kuma |
| 2FA/MFA on Immich | ✅ | Required in Phase 4 |
| Public registration disabled | ✅ | Required in Phase 4 |
| WAF geo-blocking | ✅ | Planned in Phase 4 |
| Single-disk failure risk | ⚠️ | Documented; monitor SMART; consider future RAID/secondary disk |

---

## Cost Optimization Notes

| Component | Current Choice | Monthly Cost (Est.) | Optimization |
|-----------|----------------|---------------------|--------------|
| Off-site Backup | Backblaze B2 | ~$0.60/mo (100 GB) | Optimal for <500 GB |
| Remote Access | Cloudflare Tunnel (Free) | $0 | Optimal |
| DNS | Cloudflare Free | $0 | Optimal |
| Monitoring | Uptime Kuma (self-hosted) | $0 | Optimal |
| Disk Health | `smartctl` + Push monitor | $0 | Optimal |

**Future inflection point**: At ~500 GB library, evaluate Hetzner Storage Box BX11 (~$3.50/mo for 1 TB) vs. B2 (~$3/mo). Document this decision in `DECISIONS.md` when reached.

---

## Prioritized Action Items

### Before Public GitHub Push (Critical)
1. [ ] Create `compose/.env.example` with all required placeholders
2. [ ] Create `LICENSE` file (MIT recommended)
3. [ ] Run `gitleaks detect --source .` to verify no secrets leaked
4. [ ] Verify `.gitignore` blocks all sensitive patterns (test with `git status --ignored`)

### High Value, Low Effort
5. [ ] Extract compose snippets from Design Doc 001 into `compose/compose.yaml`
6. [ ] Extract systemd units into `systemd/*.service` / `*.timer`
7. [ ] Pin Docker image tags in compose (replace `:latest`)
8. [ ] Add design doc reference links in `DECISIONS.md` entries

### Medium Term
9. [ ] Add pre-commit hooks + GitHub Actions CI
10. [ ] Create `docs/disaster-recovery.md`
11. [ ] Create `docs/upgrade-procedure.md`
12. [ ] Add `scripts/import-google-takeout.sh` helper

### Nice to Have
13. [ ] Add `CONTRIBUTING.md`
14. [ ] Create `002-pihole-router-dns.md` design doc when ready
15. [ ] Monthly `restic check --read-data` automation

---

## Conclusion

This repository exemplifies **infrastructure-as-code done right**: design-first, decision-logged, secret-safe, and LLM-friendly. The four commits show a clear, logical progression from scaffolding → core design → operational concerns → multi-account coexistence.

The primary gaps are **implementation artifacts** (compose files, systemd units, `.env.example`) that exist only as documentation snippets. Extracting these into version-controlled, installable files will make the repository immediately actionable for deployment and peer review.

**Recommendation**: Address the "Before Public GitHub Push" items first, then extract implementation artifacts. The repository will then be production-ready and an excellent reference for home-server IaC.

---

*This review was generated by an AI assistant analyzing the repository at commit `c69e137`. It is intended as constructive feedback for the repository maintainer.*