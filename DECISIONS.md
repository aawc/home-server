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
