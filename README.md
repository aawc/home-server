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
