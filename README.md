# Home Server

Infrastructure-as-Code, configuration templates, architecture decisions, and design documentation for a self-hosted Linux home server.

> **Security Notice**: This repository is intended to be safe for public GitHub hosting. **Never commit plaintext secrets, `.env` files, API tokens, or private keys.**

## Standing Conventions

All AI assistants and contributors should read [`AGENTS.md`](./AGENTS.md) before making changes:

- Every change is accompanied by a design document in [`docs/design/`](./docs/design/).
- Every decision is logged with a timestamp in [`DECISIONS.md`](./DECISIONS.md).
- All commits are independent and atomic.

## Repository Structure

```text
.
├── AGENTS.md                        # Universal LLM instructions
├── CLAUDE.md                        # Claude Code entry point
├── .cursorrules                     # Cursor entry point
├── .github/copilot-instructions.md  # GitHub Copilot entry point
├── DECISIONS.md                     # Timestamped Architecture Decision Log
├── README.md                        # This file
├── compose/                         # Docker Compose stack + .env.example + cloudflared config
├── systemd/                         # restic backup, SMART check, resolved drop-in templates
├── scripts/                         # Audit / verify / firewall / import helpers
└── docs/
    ├── design/                      # Architecture & feature design documents
    ├── REVIEW.md                    # Repository review (2026-12-08)
    └── SECURITY-REVIEW.md           # Cybersecurity review (2026-12-08)
```

## Design Documents

- [`001-immich-remote-access-and-backup.md`](./docs/design/001-immich-remote-access-and-backup.md) — **Approved**: Immich remote access (Cloudflare Tunnel) and low-cost off-site encrypted backup (`restic` + Backblaze B2). See the Implementation Progress checklist inside for current state.
- [`002-pihole-router-dns.md`](./docs/design/002-pihole-router-dns.md) — **Approved with expert-review corrections**: Configure the Docker Pi-hole instance as the primary LAN DNS resolver for the home Google router. Repo-side hardening implemented; physical cutover pending (see Implementation Progress inside).
- [`003-backup-strategy-review.md`](./docs/design/003-backup-strategy-review.md) — **Superseded by 004**: Backup strategy options and cost analysis (on-site SSD vs. off-site cloud). Retained as the analysis of record.
- [`004-backup-local-restic-google-photos.md`](./docs/design/004-backup-local-restic-google-photos.md) — **Proposed**: Local restic to external HDD first, proven restore second, off-site copy (rotating drive or Hetzner) on a 30-day deadline third; Google Photos as a verified secondary recovery source only.
- [`005-vaultwarden.md`](./docs/design/005-vaultwarden.md) — **Implemented**: Vaultwarden password manager (account + 2FA, signups locked, SMTP invites, tunnel at `vault.<DOMAIN>`).
- [`006-ai-harness-openrouter.md`](./docs/design/006-ai-harness-openrouter.md) — **Proposed**: Self-hosted AI harness via OpenRouter (LiteLLM gateway + Open WebUI, Android PWA). Owner approval + budget decision pending.
- [`007-tailscale-optional-exit-node.md`](./docs/design/007-tailscale-optional-exit-node.md) — **Approved**: Optional on-demand Tailscale exit node (host daemon); Pi-hole/Immich/Vaultwarden remain independent via LAN + Cloudflare Tunnel. Host activation pending owner `sudo` + console approval.
- [`008-ntfy-notifications.md`](./docs/design/008-ntfy-notifications.md) — **Implemented**: Self-hosted ntfy phone notifications (LAN-only, deny-by-default auth); owner user creation + phone subscription pending.
