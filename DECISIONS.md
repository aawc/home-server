# Architecture Decision Log (`DECISIONS.md`)

All significant architectural, tooling, security, and operational decisions for this home server are logged here in chronological order with ISO 8601 timestamps.

---

## 2026-12-07T23:20:00-08:00 — Repository Initialization & Cross-LLM Setup

- **Context**: Establish a version-controlled home-server repository that can be used automatically by any LLM assistant and safely hosted as a public GitHub repository.
- **Decision**:
  1. Standardize universal LLM instructions in `AGENTS.md`, with thin entry points in `CLAUDE.md`, `.cursorrules`, and `.github/copilot-instructions.md`.
  2. Enforce secret hygiene via `.gitignore` (blocking `.env`, keys, tokens, credentials JSON, and runtime data directories) and require `.env.example` templates for configuration.
  3. Require a design document in `docs/design/` for every change, timestamped decision entries in `DECISIONS.md`, and independent atomic commits.
- **Consequences**: Any LLM or contributor opening the repository immediately inherits the same guardrails, and no plaintext secrets or runtime photo/database files are tracked in Git.

---

## 2026-12-07T23:25:00-08:00 — Remote Access via Cloudflare Tunnel (`cloudflared`)

- **Context**: Need remote HTTPS access to Immich on the home server from Android and iOS phones that already occupy their single OS VPN slot with a DNS-filtering VPN app. Additionally, Pi-hole already binds ports `80` and `443` on the host, and opening router ports is undesirable.
- **Decision**: Use **Cloudflare Tunnel (`cloudflared`)** with the owner's domain (`photos.yourdomain.com`), combined with **Automatic URL Switching** in the Immich mobile apps (`http://<SERVER_LAN_IP>:2283` on home Wi-Fi, `https://photos.yourdomain.com` externally).
- **Alternatives Considered**:
  - Tailscale: Incompatible with keeping the phone's DNS-filtering VPN active simultaneously.
  - Router Port Forwarding (80/443) + Caddy: Conflicts with Pi-hole on 80/443, exposes home IP, fails behind CGNAT.
  - VPS + WireGuard + Reverse Proxy: Valid future upgrade if remote >100 MB video uploads become necessary, but adds cost and complexity.
- **Consequences**: Zero inbound ports opened, works behind CGNAT and alongside phone DNS VPNs, free TLS/WAF. Subject to Cloudflare Free's 100 MB per-request upload limit while away from home (mitigated by LAN URL switching at home).

---

## 2026-12-07T23:25:00-08:00 — Low-Cost Off-Site Backup via `restic` + Backblaze B2

- **Context**: The home server has a single primary OS/data disk with no RAID. Need an encrypted, ultra-low-cost off-site backup for Immich originals and PostgreSQL database dumps.
- **Decision**: Use **`restic`** (client-side AES-256 encryption, deduplication) backing up `library/`, `upload/`, `profile/`, and Immich's PostgreSQL `.sql.gz` dumps (excluding regenerable `thumbs/` and `encoded-video/`, and never copying live `postgres/` files) to **Backblaze B2** (~$0.006/GB/mo pay-as-you-go). Re-evaluate **Hetzner Storage Box BX11** (~$3.50/mo for 1 TB) once the library exceeds ~500 GB.
- **Alternatives Considered**:
  - Cloudflare R2: 10 GB free tier, but $0.015/GB/mo is 2.5x more expensive than B2 above ~50 GB.
  - AWS S3 Glacier Deep Archive: ~$1/TB/mo storage, but 180-day minimum, high retrieval fees, and incompatible with standard `restic prune`.
- **Consequences**: Minimal monthly cost (pennies/month for <100 GB), zero-knowledge encryption, automated daily snapshots. Requires safeguarding `RESTIC_PASSWORD` outside Git.

---

## 2026-12-07T23:38:00-08:00 — SMART Disk Monitoring & Separating Pi-hole Router DNS Scope

- **Context**: Need remote visibility into `smartmontools` disk health (given the single-disk setup) and to decide whether configuring the Docker Pi-hole as the Google router's DNS resolver belongs in Design Doc 001.
- **Decision**:
  1. Monitor SMART health via **Uptime Kuma's Push monitor** fed by a daily host `systemd` timer running `smartctl -H`, optionally exposing Uptime Kuma at `status.yourdomain.com` via `cloudflared` behind **Cloudflare Access** for remote HTTPS viewing. (Deferring Scrutiny unless full SMART attribute graphs are needed later.)
  2. Keep **Pi-hole + Google router DNS** out of Design Doc 001 and track it as a separate future design (`002-pihole-router-dns.md`).
- **Consequences**: Zero extra containers needed for disk health alerting, and Design Doc 001 remains focused and atomic while noting wired Ethernet as a shared prerequisite for future LAN DNS hosting.

---

## 2026-12-08T00:11:00-08:00 — Multi-Account Google Photos Coexistence & `immich-go`

- **Context**: Photos will continue to be backed up to Google Photos across multiple accounts while Immich serves as the unified, long-term personal archive and viewer across all accounts.
- **Decision**: Retain the `restic` + Backblaze B2 off-site backup for Immich's originals and PostgreSQL database dumps (despite Google Photos also holding copies), and use **`immich-go`** for historical Google Takeout imports.
- **Consequences**: Preserves full-resolution originals (even if Google Photos uses *Storage Saver*), unified multi-account albums/face tags, and EXIF/GPS metadata from Google Takeout `.json` sidecars, while avoiding duplicate imports. Requires verifying Immich sync completion before using Google Photos' *"Free up space"* on phones.

---

## 2026-12-08T00:30:00-08:00 — Design Doc 001 Approved & Repo Handoff Conventions

- **Context**: Owner approved Design Doc 001, initialized the Immich admin account locally, and requested that all conversation state and conventions be persisted in repo files for seamless handoff to any LLM.
- **Decision**:
  1. Mark `001-immich-remote-access-and-backup.md` as **Approved** with an explicit **Implementation Progress** checklist tracking completed vs. pending phases.
  2. Codify PII/device sanitization rules, detailed multi-line commit messages, and `rg` (ripgrep) preference in `AGENTS.md`.
- **Consequences**: Any LLM opening the repository has the exact current state and conventions without needing prior chat history.

---

## 2026-12-08T17:37:00-08:00 — Design Doc 002: Pi-hole as Primary LAN DNS for Google Router

- **Context**: `README.md` referenced `002-pihole-router-dns.md` as planned work. Needed a complete design covering Google Wifi / Nest Wifi DNS behavior, single-point-of-failure risks, firewall/DNS loop hazards, and rollback.
- **Decision**:
  1. Keep DHCP on the Google router and configure its Custom DNS to point to `<SERVER_LAN_IP>:53` (accepting that Pi-hole logs will show queries originating from `<ROUTER_IP>` rather than per-client IPs, avoiding fragile DHCP workarounds).
  2. Require wired Ethernet + static DHCP reservation as a hard prerequisite, keep Pi-hole Conditional Forwarding disabled (no DNS loops), restrict `ufw` port `53` to `<LAN_SUBNET>`, and omit public secondary DNS (which leaks ads) in favor of a documented 30-second Google Home app rollback.
- **Consequences**: Protects all non-VPN LAN devices (TVs, IoT, laptops) with minimal operational complexity and clear recovery steps.


---

## 2026-12-08T12:00:00-08:00 — Cloudflare Tunnel GitOps: Version-Controlled Ingress Config

- **Context**: Expert review of Design Doc 001 identified that dashboard-only ingress management creates drift risk and no disaster recovery from code.
- **Decision**: Define Cloudflare Tunnel ingress rules in a version-controlled `compose/cloudflared-config.yml` (tracked in Git, mounted read-only), with `tunnel-credentials.json` stored securely outside Git. Dashboard management is deprecated in favor of GitOps.
- **Alternatives Considered**:
  - Dashboard-only: Simpler initial setup but no version control, no PR review, no disaster recovery from repo.
- **Consequences**: Ingress changes are reviewable, auditable, and redeployable from code. Requires managing `credentials.json` securely (gitignored).

---

## 2026-12-08T12:05:00-08:00 — Cloudflared Health Check: Native Command Over `wget`

- **Context**: The `cloudflare/cloudflared` image is distroless/minimal and lacks `wget`/`curl`, making the documented HTTP health check unreliable.
- **Decision**: Use `cloudflared tunnel healthcheck` (native subcommand, available in 2024.x+) as the Docker health check. Increase `start_period` to 60s for initial QUIC tunnel handshake.
- **Alternatives Considered**:
  - Install `curl` in custom image: Adds maintenance burden.
  - HTTP probe to `/ready`: Fails if `curl`/`wget` absent.
- **Consequences**: Reliable health checks without extra dependencies. Container marked healthy only when tunnel is fully connected.

---

## 2026-12-08T12:10:00-08:00 — WAF Geo-Blocking Travel Mitigation

- **Context**: Cloudflare WAF geo-blocking (allow only home country) locks out the owner when traveling internationally.
- **Decision**: Document two mitigations: (1) Pre-travel WAF allowlist update for destination country, or (2) Cloudflare Access **Service Tokens** for Immich mobile app — generate token in Zero Trust → Access → Service Auth, configure app to send `Authorization: Bearer <token>` header (bypasses WAF geo-block while maintaining protection).
- **Alternatives Considered**:
  - Disable geo-blocking when traveling: Reduces security posture.
  - Tailscale for travel: Conflicts with phone DNS-filtering VPN slot.
- **Consequences**: Maintains geo-blocking security while enabling legitimate travel access. Service Token approach is zero-touch once configured.

---

## 2026-12-08T12:15:00-08:00 — SMART Push Monitor URL for Containerized Uptime Kuma

- **Context**: The `systemd` timer on the host calling `http://127.0.0.1:3001` fails when Uptime Kuma runs in a container (port not published on host loopback).
- **Decision**: Use `http://<SERVER_LAN_IP>:3001` from host timers (requires Uptime Kuma port published on LAN interface) or `http://uptime-kuma:3001` from containerized timers. Document both patterns in Design Doc 001.
- **Alternatives Considered**:
  - Publish Uptime Kuma port 3001 on host: Works but exposes locally.
  - Run timer in a container: Adds complexity.
- **Consequences**: SMART monitoring works reliably regardless of deployment topology.

---

## 2026-12-08T12:20:00-08:00 — Pinned Image Tags for All Services

- **Context**: Design Doc 001 used `:latest` for Immich and other services; expert review flagged this as a breaking-change risk.
- **Decision**: Pin all Docker image tags to specific versions (e.g., `cloudflare/cloudflared:2024.12.0`, `immich-server:v1.115.0`, `pihole/pihole:2024.12`). Update via Dependabot/Renovate with automated PRs. Document version compatibility (Immich server major version must match mobile app).
- **Alternatives Considered**:
  - `:latest` with watchtower: Unpredictable upgrades, schema migration risks.
- **Consequences**: Predictable, reviewable upgrades. Mobile app version lockstep documented.


---

## 2026-12-08T17:42:00-08:00 — Design 002 Expert Review: Docker Bypass, v6 Drift & Encrypted Upstreams

- **Context**: DevOps/security review of `002-pihole-router-dns.md` plus a read-only live audit (`docker inspect/exec`, `ss`, `resolvectl`, `dig`). Live Pi-hole is v6.6.1 on `:latest` with `pihole.toml`; repo compose pinned v5 (`2024.12`) with mixed v5/v6 env vars. Live upstreams are plain `1.1.1.1`/`8.8.8.8` with `dnssec = false`; ports published on `0.0.0.0`/`[::]`; host on Wi-Fi with resolved in uplink mode and independent DNS.
- **Decision**:
  1. Correct compose to Pi-hole v6 (`FTLCONF_*` vars, pinned verified tag), bind all published ports to `<SERVER_LAN_IP>` only, and do not publish `67`/`123` (DHCP stays off — no rogue-DHCP risk). `ufw` alone is not a control for Docker-published ports (Docker bypasses it); add `DOCKER-USER` rules via `scripts/firewall-pihole.sh`.
  2. Prefer Unbound/encrypted upstreams over plain UDP/53 and enable DNSSEC validation; record plain upstreams as interim-only.
  3. Keep host `systemd-resolved` upstreams independent of Pi-hole (drop-in template, never hand-edit `/etc/resolv.conf`); give `cloudflared` explicit independent `dns:` so a Pi-hole outage cannot cascade into a tunnel outage.
  4. Treat Google Custom DNS mechanism (DHCP-handed vs router-forwarded, possible mandatory Secondary DNS) and rollback propagation (lease/TTL) as verify-empirically items in Phases 2–3; create the Uptime Kuma DNS monitor before cutover.
- **Consequences**: Repo-side hardening is implemented and validated (`docker compose config`, live audit script run); physical steps (wired Ethernet, router DNS change, verification, rollback drill) remain pending and are tracked in Design 002's Implementation Progress. Pi-hole config backup gap and log-growth bounds are documented in Design 002 §4.8.


---

## 2026-12-08T18:00:00-08:00 -- LICENSE Copyright Holder & skills/ Directory

- **Context**: `SECURITY-REVIEW.md` (M8) noted the LICENSE contains a personal
  name ("Varun Khaneja") while `AGENTS.md` section 13 forbids committing owner
  names/PII. Also, `skills/system/run-workflow/SKILL.md` is vendored Zed
  agent tooling unrelated to infrastructure.
- **Decision**:
  1. **LICENSE**: Keep the personal name for copyright validity (MIT requires
     a copyright holder). `AGENTS.md` section 13 is updated to clarify: "Do not
     commit hostnames, usernames, owner names, LAN IPs, network interface
     names, or exact hardware identifiers **in design docs, configs, or
     scripts**; the LICENSE copyright line is an exception."
  2. **skills/**: Remove `skills/system/run-workflow/` from the public repo.
     It is generic agent tooling, not infrastructure. If needed, it can be
     re-installed from the Zed registry.
- **Consequences**: LICENSE remains valid; repo no longer ships unrelated
  agent skills; AGENTS.md sanitization rule clarified.

---

## 2026-12-08T22:33:51-08:00 — Rendered Cloudflare Tunnel Config Is Gitignored

- **Context**: The guide rendered `compose/cloudflared-config.yml` in place
  over the tracked template, leaving the working tree permanently dirty with
  the real domain/tunnel ID and risking an accidental commit of deployment-
  specific values (AGENTS.md sanitization rule). The live container mounts
  the rendered file, so its on-disk content must not change.
- **Decision**: Track only `compose/cloudflared-config.yml.example`
  (placeholders); gitignore the rendered `compose/cloudflared-config.yml`
  (same pattern as `.env.example` → `.env`). Render with
  `envsubst < compose/cloudflared-config.yml.example > compose/cloudflared-config.yml`.
  Supersedes the template handling in the 2026-12-08 tunnel GitOps decision;
  ingress itself remains version-controlled via the template.
- **Consequences**: Rendered config can never be committed accidentally;
  fresh clones copy/render from the template; live container path/content
  unchanged (no recreate needed).

---

## 2026-12-08T22:38:22-08:00 — Daily Automatic Updates for Immich + Uptime Kuma

- **Context**: Live Immich (`*:v3`) and Uptime Kuma (`:2`) run from separate
  compose projects under the live deployment directory, not the repo
  compose. Manual monthly updates were easy to forget; Watchtower would
  need a persistent Docker-socket container.
- **Decision**: Daily systemd timer (04:00 ±30 min, persistent) running
  `scripts/docker-autoupdate.sh`, which discovers each target's live
  compose project from container labels, pulls only immich-server,
  immich-machine-learning, and uptime-kuma, and recreates them with
  `--no-deps`. Floating major tags bound auto-updates to the current
  major version. Postgres/Redis, Pi-hole, and cloudflared are excluded.
  Old images are retained for rollback (no prune in the script).
- **Consequences**: Immich/Kuma patch updates land unattended within
  ~24h of release; major-version jumps stay manual. Immich DB migrations
  on update are forward-only, so completing restic backups (Phase 5)
  promptly remains important. Logs via `journalctl -u docker-autoupdate`;
  disable with `systemctl disable --now docker-autoupdate.timer`.

---

## 2026-12-08T22:38:22-08:00 — Repo Compose Is a Target-State Template Until C1 Migration

- **Context**: SECURITY-REVIEW-2026-12-09 C1: live Immich/Kuma/Pi-hole run
  from separate floating-tag projects outside the repo; repo digest pins
  went stale within 24h of the 2026-12-09 live pull, repo `.env` still holds
  `CHANGEME` placeholders (which satisfy `${VAR:?}`), and guide/upgrade/DR
  docs instructed deploying the repo file against the live host.
- **Decision**: Until a deliberate source-of-truth migration (live data/env
  moved into repo layout, one controlled recreate per service), treat repo
  `compose.yaml` as a target-state template: drift banners in SETUP-GUIDE
  Phase 3, upgrade-procedure, and disaster-recovery; `CHANGEME` pre-flight
  grep before any `up`; re-pin digests from live images after every live
  pull (refreshed 2026-12-09: Immich/Kuma; cloudflared bumped
  2024.12.0 → 2026.12.0 digest-pinned, M6). Live updates go through the
  live projects / `docker-autoupdate.sh`, never repo `up`.
- **Consequences**: The documented footgun (second stack, placeholder
  secrets, empty DB) is blocked by warnings + pre-flight; pins are current
  as of 2026-12-09 but will drift again on the next live pull until the
  migration lands — re-pin in the same session as any live update.

---

## 2026-12-08T22:55:14-08:00 — Live LAN-Bind Hardening Applied; Repo Compose Stays Target-State

- **Context**: SECURITY-REVIEW C2/H1/H2 and SECURITY-REVIEW-2026-12-09
  H1/H2/M6. Live Immich/Kuma/Pi-hole published on 0.0.0.0 (bypassing
  Cloudflare Access/WAF and ufw via Docker DNAT), Pi-hole admin password
  was a literal in the live compose file, secret files were world-readable,
  and cloudflared was pinned to a stale 2024.12.0 image.
- **Decision**: Harden the LIVE projects in place (not the repo stack):
  bind 2283/3001/53/443 to the server LAN IP only, drop Pi-hole :80,
  move the Pi-hole password into a mode-600 .env and rotate it, chmod
  600 live env/compose files and the Kuma DB, restrict DB dumps to
  600 in a 750 directory, and bump live cloudflared to the digest-pinned
  2026.12.0. Repo compose remains the target-state template until the
  C1 migration (see previous entry); live updates flow through the live
  projects and docker-autoupdate.sh.
- **Consequences**: LAN/Wi-Fi/IoT devices can no longer reach admin UIs
  over cleartext HTTP on all interfaces; remote access still works via
  the tunnel (verified: photos pong, status Access 302). The server LAN
  IP must keep its DHCP reservation on the Google router or the binds
  break. Rendered cloudflared-config.yml must stay readable by uid
  65532 (644; it contains no secrets) - a 600 host-owned copy crash-loops
  the tunnel, and a stale bind mount needs --force-recreate to pick up
  permission changes. The pre-hardening Pi-hole backup containing the
  old literal password was deleted after verification.

---

## 2026-12-08T23:35:00-08:00 — Host DNS: Pi-hole First With Public Fallback

- **Context**: Host resolved via /etc/systemd/resolved.conf.d/pihole.conf
  (DNS=1.1.1.1 only), so host queries bypassed Pi-hole entirely
  (doubleclick.net resolved normally on the server itself while Pi-hole
  correctly returned 0.0.0.0 when queried directly). This was the
  Design 002 §4.4 posture: host independence from Pi-hole so apt/docker
  survive a Pi-hole outage.
- **Decision**: Host DNS becomes Pi-hole first with public fallback
  (DNS=<SERVER_LAN_IP> 1.1.1.1 in the resolved drop-in). systemd-resolved
  fails over to the public server if Pi-hole is unreachable, preserving
  the outage-resilience property at the cost of brief timeouts while
  Pi-hole is down. Repo template systemd/resolved-pihole.conf.example
  updated to match; live application needs one sudo sed + restart.
- **Consequences**: Host queries get the same filtering as LAN devices;
  a dead Pi-hole container adds seconds of delay per lookup until it
  restarts (restart: unless-stopped bounds this). LAN-wide filtering
  still depends on the Design 002 router DNS cutover.

---

## 2026-12-08T23:45:00-08:00 — Google Router DNS Cutover Completed (Design 002 Phase 2)

- **Context**: Design 002 Phase 2 required pointing the Google router's
  Custom DNS at the Pi-hole server so all LAN devices get filtering.
  Operator completed the cutover in the Google Home app on 2026-12-09.
- **Decision**: Accept cutover as done. Verified same day from the
  server: dig @<ROUTER_IP> doubleclick.net returns 0.0.0.0 (blocked by
  Pi-hole), example.com/google.com resolve normally, and 95/100 recent
  Pi-hole queries originate from <ROUTER_IP> (expected: Google router
  forwards all LAN DNS to Pi-hole, so per-client IPs are not visible).
- **Consequences**: All LAN devices using the router for DNS now get
  Pi-hole filtering, including resolution of the pihole.<DOMAIN> local
  record. Remaining Design 002 work: IPv6 DNS-leak verification
  (Phase 3) and rollback drill (Phase 4). Note the server host itself
  still bypasses Pi-hole until the resolved drop-in change from the
  previous entry is applied with sudo.

---

## 2026-12-08T23:55:00-08:00 — IPv6 DNS Leak Check Passed (Design 002 Phase 3 Complete)

- **Context**: Design 002 §4.3 warned IPv6 RDNSS/DHCPv6 could advertise
  ISP DNS to LAN clients, bypassing Pi-hole for AAAA queries.
- **Decision**: Accept Phase 3 as verified. The advertised IPv6 DNS
  (2601:... in the home /64) is the Google router itself, not ISP DNS:
  ad domains queried against it return 0.0.0.0 (A) / :: (AAAA), normal
  domains resolve. The router forwards both IPv4 and IPv6 DNS to
  Pi-hole, so no leak exists on this network.
- **Consequences**: No router IPv6 DNS change needed. Remaining
  Design 002 item is Phase 4 only (Kuma DNS monitor already exists
  from setup; emergency rollback procedure documented but not drilled).
  Devices with their own encrypted-DNS VPNs (e.g. phone filtering apps)
  still bypass LAN DNS by design.

---

## 2026-12-08T23:59:00-08:00 — Host DNS Pi-hole-First Applied Live

- **Context**: Previous entry (host DNS Pi-hole-first) was repo-side
  only; live application needed operator sudo.
- **Decision**: Operator applied DNS=<SERVER_LAN_IP> 1.1.1.1 in
  /etc/systemd/resolved.conf.d/pihole.conf and restarted
  systemd-resolved on 2026-12-09.
- **Consequences**: Verified live: host nslookup now shows
  Server: <SERVER_LAN_IP>, doubleclick.net blocked (0.0.0.0/::),
  example.com resolves. Host filtering now matches LAN devices;
  public fallback retained for Pi-hole outages.

---

## 2026-12-08T23:59:30-08:00 — LAN IP Leak in DECISIONS.md: Forward-Scrub + Guardrail

- **Context**: Commit b684627 (host-DNS-applied entry) contained the
  literal server LAN IP twice, violating the AGENTS.md placeholder
  rule. Expert subagent review: LOW exploitable risk (RFC1918,
  unroutable; subnet is the router-vendor default and guessable from
  repo contents) but a clear OPSEC/policy violation. The commit had
  already propagated to a GitHub Release/tag and the gh-pages branch
  (Pages site) via the auto-release/pages-sync workflows.
- **Decision**: Forward-scrubbed first (the GitHub main ruleset
  blocked force-pushes), deleted the bad tag/release and the
  gh-pages branch so pages-sync recreated it as a clean orphan.
  Then, after the operator disabled the main ruleset, history was
  rewritten: the leaked commit was replayed with placeholders (the
  interim scrub commit dropped), post-leak tags deleted, and main
  force-pushed. Verified: the literal IP no longer appears in any
  reachable history, tag, or Pages tree (git log -S clean).
- **Consequences**: Added scripts/check-no-lan-ip.sh (blocks literal
  RFC1918 addresses in tracked files, allowlisting the documentation
  example networks) wired into pre-commit and CI security.yml, since
  stock gitleaks has no private-IP rule. Verified the check passes on
  the clean tree and fails on a planted literal IP.

---

## 2026-12-10T01:47:47-08:00 — Backup Strategy: Local Restic First, Off-Site on a Deadline (Design 004)

- **Context**: An external LLM proposal (2026-12-10) recommended local
  restic to a 4 TB HDD plus existing Google Photos copies, with no
  cloud subscription and a second off-site drive as an undated future
  improvement. Reviewed against Design 003 and the live compose
  layout (`compose/compose.yaml`).
- **Decision**: Adopt the proposal's mechanics (mount guard, Google
  verification checklist, account-independence review, threat matrix)
  with corrections, recorded in Design 004 which supersedes Design
  003: (1) local restic first with mountpoint+sentinel guard and
  auto-unmount, weekly prune; (2) restore proof including PostgreSQL
  via Immich built-in dumps restored into the same pinned image;
  (3) off-site copy within 30 days of proven restore — rotating
  second HDD (weekly) or Hetzner BX21 — or an explicit recorded
  acceptance of house-fire/theft risk; (4) Google Photos as a
  verified secondary source only, never the plan. Concrete scope:
  library/upload/profile/backups + Pi-hole/Kuma config in restic;
  raw postgres/redis/model-cache excluded.
- **Consequences**: Design 003 marked superseded (analysis retained).
  Repo systemd units still target B2; local-variant unit changes are
  listed in Design 004 Section 10 and land after owner approval.
  Proposal flaws corrected: Takeout-first ordering, daily-backup vs.
  disconnected-drive contradiction, B2-only cost table (Hetzner
  halves the avoided fee at ~2 TB), optimistic capacity math.

---

## 2026-12-10T16:25:08-08:00 — Found 1.8 TB Disk: Phase 1 at $0, 4 TB Purchase Gated on Measured Size (Design 004 Addendum)

- **Context**: Owner found a second Samsung T7 Touch 1.8 TB USB SSD
  identical to the primary disk, already owned. Not yet attached or
  health-verified (host shows only the primary T7).
- **Decision**: Use the found disk as the Phase 1 local restic target
  immediately after SMART verification (health, power-on hours,
  percent used), ext4 format, and mount guard. Defer the 4 TB HDD
  purchase behind a capacity gate: measure the deduped library after
  the first Takeout account import (owner's ~2 TB figure is the
  pre-dedup cross-account sum and overstates Immich size).
  <=~1.4 TB deduped: 1.8 TB disk suffices with 7/4/12 retention.
  >=~1.6 TB: buy 4 TB, found disk demoted to staging. SSD shelf
  leakage risk mitigated by daily mounted use; never drawer-store
  unpowered as sole copy. Phase 3 off-site requirement unchanged.
- **Consequences**: Design 004 Section 11 addendum records the
  re-evaluation. Phase 1 cost drops to $0 and can start before the
  Takeout import. Remaining unknown is measured deduped size, gated
  after first import.

---

## 2026-12-10T16:26:55-08:00 — Little Cross-Account Overlap: 1.8 TB Disk Is Interim Only; Primary Fit at Risk (Design 004 Addendum)

- **Context**: Owner confirms little photo overlap between Google
  accounts, so the deduped Immich library ~= the ~2 TB cross-account
  sum (previous entry's capacity gate, third row).
- **Decision**: Found 1.8 TB disk serves as interim Phase 1 backup
  (until library outgrows ~1.4 TB) plus Takeout staging overflow;
  the 4 TB HDD purchase is back on as the final backup target.
  Flagged new risk: the primary 1.8 TB T7 (~1.6 TB free) cannot hold
  a ~2 TB library either — bulk import must not start until Takeout
  per-account sizes confirm the total and primary storage is sized.
- **Consequences**: Design 004 Section 11 gate updated. Next
  measurement: Takeout export email sizes per account. If confirmed
  ~2 TB, budget covers a larger primary disk as well as the 4 TB
  backup target.

---

## 2026-12-10T22:35:19-08:00 — Vaultwarden Installed LAN-Only; Tunnel After Account Lock-Down (Design 005)

- **Context**: Owner requested Vaultwarden password manager.
  Installed live at ~/docker-compose/vaultwarden/ following the
  existing per-project pattern: LAN-IP binds (8080 + 3012 websocket),
  own external network vaultwarden_default, SQLite data dir, image
  v1.37.5 digest-pinned in repo compose. First start crash-looped:
  image entrypoint execs as root and cap_drop ALL removes
  DAC_OVERRIDE, so root cannot write the user-owned bind mount.
  Fixed by running as 1000:1000 with cap_drop ALL retained; /alive
  verified healthy.
- **Decision**: Exposure sequence is LAN-only -> first account with
  strong password + TOTP 2FA -> SIGNUPS_ALLOWED=false -> tunnel
  ingress + DNS CNAME. No Cloudflare Access in front of the vault
  hostname (breaks mobile/desktop clients; Vaultwarden auth + 2FA
  is the control). ADMIN_TOKEN generated into live .env (600) and
  delivered to owner for password-manager storage.
- **Consequences**: Repo target state updated (compose service,
  .env.example placeholders, cloudflared template ingress, Design
  005). Pending owner actions: create account, then tunnel/DNS
  steps and restic-scope addition per Design 005 checklist.

---

## 2026-12-10T22:53:11-08:00 — Vaultwarden Account Created; Signups Locked, Tunnel Verified (Design 005 Complete)

- **Context**: First-account creation via SSH localhost tunnel failed
  twice (browser secure-context error on LAN IP, then web client
  "Insecure URL not allowed" on http://localhost:8080 with no request
  reaching server logs). Switched to tunnel HTTPS: DOMAIN restored
  to https://vault.<DOMAIN>, live ingress added, cloudflared
  recreated (photos tunnel verified still 200).
- **Decision**: Owner created account at https://vault.<DOMAIN>
  with TOTP 2FA immediately after DNS CNAME. SIGNUPS_ALLOWED=false
  set in live .env and container recreated; register endpoint
  verified 404, /alive 200 via tunnel and LAN.
- **Consequences**: Design 005 implemented. Remaining: owner client
  setup (phone app + browser extension server URL
  https://vault.<DOMAIN>, cellular test) and adding vaultwarden
  data to restic scope under Design 004.

---

## 2026-12-10T23:37:28-08:00 — Vaultwarden SMTP Configured (Gmail App Password); TZ America/Los_Angeles

- **Context**: Organization invite returned 200 but no email arrived;
  password-hint endpoint 400 "not configured". Root cause: no SMTP
  env vars. Owner added Gmail SMTP (smtp.gmail.com:587 STARTTLS App
  Password) to live .env; first recreate still showed no SMTP in
  container because compose only passes listed env vars.
- **Decision**: Add SMTP_* passthrough to live + repo compose
  (VAULTWARDEN_SMTP_* placeholders in .env.example; secret only in
  live .env files). Verified in container: host/port/security/from
  correct. Set Vaultwarden TZ=America/Los_Angeles (other services
  remain UTC). Invited users register despite SIGNUPS_ALLOWED=false
  via invitation token.
- **Consequences**: Invites/hints/verification mail now functional;
  owner to resend the pending organization invite and confirm
  delivery. Design 005 security decision 7 records the rationale.

---

## 2026-12-11T21:41:28-08:00 — AI Harness Design: LiteLLM + Open WebUI via OpenRouter (Design 006, Proposed)

- **Context**: Owner wants a self-hosted AI harness on this server
  using OpenRouter models, invocable from an Android app. Options
  compared in Design 006: Open WebUI, LibreChat, AnythingLLM, Khoj,
  LobeChat/Big-AGI, Dify/Flowise, OpenHands; access via PWA, native
  apps, or chat bots; LiteLLM as gateway.
- **Decision**: Recommend LiteLLM Proxy (virtual keys with spend
  caps + model allowlists; OpenRouter key server-side only) +
  Open WebUI (PWA on Android), LAN-only first, then tunnel at
  ai.<DOMAIN> with app-level auth (no Cloudflare Access, per
  Design 005 rationale). LibreChat is the upgrade path for deeper
  agents; Khoj only if a native Android app is the priority;
  coding-agent harness deferred to a separate Phase 3 review.
- **Consequences**: Design 006 proposed, no install yet. Pending
  owner: stack approval, OpenRouter key + monthly budget ceiling,
  scope confirmation (chat/tools vs coding agent).

---

## 2026-12-11T21:43:48-08:00 — OpenCode Evaluated: Preferred Phase 3 Coding Harness, Not a Chat Replacement

- **Context**: Owner asked why OpenCode was not considered. It was
  missed: Design 006 grouped coding harnesses as OpenHands-style
  Phase 3 without evaluating OpenCode (terminal coding agent:
  file/shell tools, MCP, OpenRouter support, opencode serve +
  web UI).
- **Decision**: Add OpenCode to Design 006 options as the preferred
  Phase 3 coding harness (light binary, no Docker-in-Docker),
  gated on sandboxing: dedicated Unix user, repo-confined workdir,
  no Docker socket or home secrets, LAN/SSH first, tunnel only
  behind Access + server password after explicit review. OpenCode
  does not replace LiteLLM + Open WebUI for phone chat (TUI-first,
  no mobile app, no per-key budgets, shell blast radius).
- **Consequences**: Design 006 options table + Phase 3 updated.
  Recommendation unchanged: chat stack first, OpenCode later if
  coding-on-server is wanted.

---

## 2026-12-11T21:47:09-08:00 — Android Constraint: Native App -> Self-Hosted Server -> OpenRouter (Khoj + LiteLLM)

- **Context**: Owner clarified: no on-phone-only clients; wants a
  native Android app talking to a self-hosted server, which in
  turn talks to OpenRouter. Design 006 Section 3 narrowed to:
  Khoj app + Khoj server, Chatbox + LiteLLM gateway, or Telegram
  bot + harness backend.
- **Decision**: Recommend Khoj Android app + self-hosted Khoj +
  LiteLLM (internal, virtual key) -> OpenRouter; only Khoj
  tunnel-exposed at khoj.<DOMAIN>, signups locked after first
  user. Chatbox + LiteLLM is the fallback if chat-only suffices
  (no server harness features). Open WebUI PWA remains fallback.
- **Consequences**: Design 006 gained the constrained comparison.
  Pending owner: confirm Khoj path (vs Chatbox simplicity),
  OpenRouter key + budget ceiling. Phase 1 install follows the
  Vaultwarden pattern once approved.

---

## 2026-12-11T21:48:01-08:00 — Khoj Rejected by Owner; Chatbox + LiteLLM Is the Native-App Path

- **Context**: Owner rejected Khoj. Remaining native Android app ->
  self-hosted server -> OpenRouter paths: Chatbox -> LiteLLM
  (gateway only), Chatbox -> Open WebUI API -> LiteLLM (partial
  harness, compatibility unverified), Telegram bot -> harness
  backend (prompts transit Telegram).
- **Decision**: Revised recommendation: Chatbox + LiteLLM
  (tunnel-exposed at ai.<DOMAIN> with virtual keys; LiteLLM admin
  protected by master key) if native app is the hard requirement
  and chat suffices. If harness features matter more, Open WebUI
  PWA + LiteLLM (internal) is the better system. No install until
  owner picks.
- **Consequences**: Design 006 constrained table updated (Khoj row
  marked rejected). Pending owner: Chatbox-gateway vs Open WebUI
  PWA priority call, OpenRouter key + budget ceiling.

---

## 2026-12-11T21:50:06-08:00 — Constraints Converge: Chatbox + LiteLLM (No Telegram, No Experiments)

- **Context**: Owner rejected Telegram path (prompts must not
  transit Telegram cloud) and the Chatbox -> Open WebUI API path
  (compatibility unverified; owner does not want experiments).
  Combined with earlier constraints (native Android app, server
  talks to OpenRouter, no Khoj, not on-phone-only), one option
  remains standing.
- **Decision**: Chatbox (Android) -> LiteLLM (tunnel-exposed at
  ai.<DOMAIN>, virtual-key auth, master key server-side only) ->
  OpenRouter (key server-side only). Both integrations documented
  and standard. Server is a gateway (budgets/allowlists/
  fallbacks/logging), not a full harness; Open WebUI can be added
  alongside later for browser use.
- **Consequences**: Design 006 constrained table updated with
  rejections recorded. Pending owner: monthly budget ceiling +
  OpenRouter key placement, then Phase 1 install.

---

## 2026-12-11T21:51:33-08:00 — Native App Softened to Preference: Open WebUI PWA + LiteLLM Restored as Primary

- **Context**: Owner clarified a native Android app is a slight
  preference, not non-negotiable. Hard constraints remain: no
  Khoj, no Telegram transit, no unverified integrations, server
  talks to OpenRouter, not on-phone-only.
- **Decision**: Primary recommendation reverts to Design 006
  Section 4: Open WebUI (Android PWA) + LiteLLM on internal
  network only -> OpenRouter (virtual keys, budgets, signups
  locked, tunnel at ai.<DOMAIN> with app-level auth). Chatbox +
  exposed LiteLLM kept as fallback if native app is insisted on.
- **Consequences**: Design 006 updated. Pending owner: confirm
  PWA-primary path, monthly budget ceiling, OpenRouter key
  placement; then Phase 1 install (LAN-only first).

---

## 2026-12-11T21:53:14-08:00 — AI Harness Design Parked (Owner Budget $0)

- **Context**: Owner set monthly budget for OpenRouter to $0 and
  instructed to keep Design 006 as a design for now.
- **Decision**: Park Design 006 (Open WebUI PWA + LiteLLM ->
  OpenRouter). No install, no API key, no tunnel changes.
  Revisit only if budget becomes > $0 or owner explicitly wants
  OpenRouter free-tier models (rate-limited, $0) later.
- **Consequences**: Design 006 status Parked; budget question
  answered in doc. All other constraints/decisions in Design 006
  remain of record for a future build.

---

## 2026-12-11T22:07:01-08:00 — Design 006 Revised: Two-App (Open WebUI + OpenCode), $0 Free Models Revive It

- **Context**: External LLM design doc integrated. Converges with
  prior analysis (Open WebUI general + OpenCode coding, LibreChat
  deferred) and adds: free-tier OpenRouter models (makes owner
  $0 budget viable), OpenCode in isolated Docker container,
  Cloudflare Access on coding UI, MCP research tools, phased
  two-app rollout. Server measured: 14 GiB RAM, 16 cores.
- **Decision**: Rewrite Design 006 crisp: Open WebUI (chat) +
  OpenCode container (coding, sandboxed, Access-mandatory) +
  LiteLLM gateway (virtual keys, free-model allowlist; real key
  never in coding container) -> OpenRouter free models.
  Alternatives table retains all rejections (Khoj, Telegram,
  Chatbox-API experiment, on-phone-only) and deferrals
  (LibreChat, unified UI as Phase 5). Status Proposed (design
  only, no install until owner go).
- **Consequences**: Design 006 supersedes parked version. Owner
  constraints from earlier entries remain in force and are
  recorded in the alternatives table.

---

## 2026-12-13T15:33:41-08:00 — Docker Networks (§3.1) Verified Idempotent; Guide Lists All External Networks

- **Context**: Setup Guide §3.1 listed only three networks with bare
  `docker network create` commands. On the live host all five networks
  declared `external: true` in `compose/compose.yaml` already exist:
  `immich_default` and `pihole_default` are Compose-owned default
  networks of the live projects under `/home/<USER>/docker-compose/…`,
  `uptime-kuma_kuma_network` is Compose-owned by the live Kuma project,
  and `uptime-kuma_default` / `vaultwarden_default` were created
  manually. Bare `create` therefore fails with "already exists" on the
  live host, and `vaultwarden_default` + `uptime-kuma_kuma_network`
  were omitted from §3.1 even though a fresh install needs them
  pre-created.
- **Decision**: No machine change — verified all five networks exist,
  all containers healthy, `cloudflared` attached to `immich_default`,
  `uptime-kuma_default`, `uptime-kuma_kuma_network`, and
  `vaultwarden_default`. Updated §3.1 to list all five external
  networks, state the commands are idempotent (skip existing ones),
  and document live-host origins plus why `cloudflared` attaches to
  `uptime-kuma_kuma_network`. No network was created, deleted, or
  recreated; the C1 drift warning is unchanged.
- **Consequences**: Fresh installs pre-create every external network
  the repo compose file requires; live-host operators skip existing
  networks instead of hitting errors. Network origin (manual vs
  Compose-owned) is irrelevant to `external: true` adoption. Revisit
  at C1 migration, when live Kuma joins `uptime-kuma_default` and the
  `uptime-kuma_kuma_network` attachment is removed (per the comment
  in `compose/compose.yaml`).

---

## 2026-12-13T15:42:32-08:00 — Tailscale On-Demand Exit Node (Optional; Services Stay Independent)

- **Context**: Owner asked for Tailscale available on this machine to
  connect through when wanted, explicitly not at all times, with
  Pi-hole/Immich/Vaultwarden set up so Tailscale is not required. The
  2026-12-07 decision rejected Tailscale on phones because an
  always-on Tailscale would displace the phones' DNS-filtering VPN
  (single OS VPN slot). Observed host state: `tailscaled` installed
  and systemd-enabled/active with a prior node identity (valid key),
  backend stopped; IPv4 forwarding on but unpersisted, IPv6
  forwarding off.
- **Decision**: Add Tailscale as an **optional, on-demand** exit node
  on the existing host daemon (Design 007): persist forwarding
  sysctls, `tailscale up --advertise-exit-node` preserving existing
  prefs, owner approves the route + disables key expiry + ACLs in the
  admin console, phone connects only when wanted. This supersedes
  only the phone-VPN premise of the 2026-12-07 entry; Cloudflare
  Tunnel remains the primary remote path and no service depends on
  Tailscale. Docker container variants rejected (see Design 007 §3).
- **Consequences**: Setup Guide §2.4 documents the optional path;
  host activation pending owner `sudo` + console approval (agent
  cannot sudo non-interactively). While Tailscale is connected on a
  phone, the local filtering VPN is off — mitigated by tailnet
  filtering-DNS settings; Pi-hole remains LAN-only by design.
  Revisit subnet-route advertising only if LAN-device access over
  Tailscale is wanted.

---

## 2026-12-14T00:19:58-08:00 — Self-Hosted ntfy for Phone Notifications (LAN-Only, Deny-by-Default)

- **Context**: Server jobs (backups, SMART, auto-update) alert via
  Uptime Kuma push only; owner wanted phone notifications via
  self-hosted ntfy.sh. Constraints: no public endpoint, no dependency
  for existing services, phone VPN-slot limits (Design 001/007).
- **Decision**: Run digest-pinned `binwiederhier/ntfy` 2.38.4 as a
  live Docker project (`~/docker-compose/ntfy/`) plus repo target
  service (Design 008): LAN-IP bind `:8090` only, no tunnel ingress,
  `auth-default-access: deny` (admin publishes, phone user rw on
  `home-server` topic), `scripts/ntfy-test.sh` helper. Alternatives
  rejected: ntfy.sh cloud (third-party topics/privacy), public tunnel
  hostname + Cloudflare Access (OTP breaks mobile subscriptions, cf.
  Design 005), Gotify (no advantage here).
- **Consequences**: Live container healthy; anonymous publish verified
  403 (default read-write was observed fully open at install). Owner
  must create admin/phone users interactively and subscribe the phone
  app; away-from-home delivery rides the optional Tailscale subnet
  route (Design 007). Wiring autoupdate/SMART failure paths to ntfy
  is future work; Kuma push remains the record.

---

## 2026-12-30T15:09:29-08:00 — Supersede Self-Hosted ntfy: Use ntfy.sh Directly

- **Context**: Design 008 (earlier today) installed a self-hosted,
  LAN-only ntfy. Owner pushback: (a) without a push relay, phone
  delivery needs a persistent connection — battery-hostile via
  tunnel, and always-on Tailscale re-creates the Design 001
  VPN-slot conflict; (b) with upstream forwarding to ntfy.sh for
  real FCM/APNs push, the local server is redundant — publishing
  straight to ntfy.sh is strictly simpler.
- **Decision**: Remove the local ntfy entirely (live project
  `~/docker-compose/ntfy/` and repo compose service/template) and
  use ntfy.sh directly: long random topic (`openssl rand -hex 16`)
  stored in the password manager, phone app subscribes on default
  ntfy.sh, `scripts/ntfy-test.sh` defaults to `https://ntfy.sh` with
  `NTFY_TOPIC` required. Design 008 superseded (kept as analysis of
  record). Removal happened before any users were created — no
  data or credentials lost.
- **Consequences**: No local service to maintain; instant OS-push
  delivery with no VPN on the phone. Accepted risks: topic name is
  the credential (unguessable + password manager), messages stored
  on ntfy.sh 12h (keep text generic — no secrets/IPs/hostnames),
  delivery needs working internet + third-party dependency
  (ntfy.sh). Kuma push monitors remain the dead-man's-switch
  record; ntfy.sh is the convenience layer.
