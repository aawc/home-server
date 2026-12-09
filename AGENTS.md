# Home Server Repository — Universal LLM Instructions

This file provides standing instructions for **any** AI/LLM coding assistant working in this repository.

## Standing Rules

1. **Repository Scope & Public Visibility**
   - This repository manages the Infrastructure-as-Code (IaC), configuration, scripts, and documentation for the owner's Linux home server.
   - All files created or modified for this project must reside in this repository (never in `/tmp`, `~/.gemini`, or outside the workspace unless explicitly requested for live runtime data directories).
   - **NEVER store secrets in plaintext or PII/device-specific details.** Assume this repository will be pushed to a **public** GitHub repository.
     - Use `.env.example` templates with placeholder values (e.g., `CHANGEME_STRONG_PASSWORD`).
     - Keep actual `.env`, API tokens, tunnel credentials, SSH keys, and encryption passwords out of Git (enforced by `.gitignore`).
     - Do not commit hostnames, usernames, owner names, LAN IPs, network interface names, or exact hardware identifiers **in design docs, configs, or scripts**; use placeholders (e.g., `<SERVER_LAN_IP>`, `<IMMICH_DIR>`, `<PRIMARY_DISK>`). The LICENSE copyright line is an exception.

2. **Design-First Workflow**
   - Every architectural or infrastructure change must be accompanied by a design document in `docs/design/` (numbered sequentially, e.g., `001-immich-remote-access-and-backup.md`).
   - State observed machine/network assumptions explicitly in each design document before proposing changes.

3. **Decision Logging (`DECISIONS.md`)**
   - Every architectural, tooling, security, or configuration decision must be logged with an **ISO 8601 timestamp** in `DECISIONS.md`.
   - Include context, the decision made, alternatives considered, and consequences.

4. **Documentation Maintenance**
   - Keep `README.md`, `DECISIONS.md`, and `docs/design/` updated automatically whenever configurations, services, or workflows change.

5. **Atomic Git Commits & Tooling**
   - Always make **independent, atomic commits**—each commit should represent one logical change (e.g., repo scaffolding, a design doc, a single service configuration) with a clear subject line and a detailed multi-line body explaining what changed and why.
   - Never bundle unrelated changes into a single commit.
   - Before committing, verify `git status` and `git diff --cached` to ensure no secrets, PII, or runtime data are staged.
   - Prefer `rg` (ripgrep) over `grep` or `find` when searching files in the workspace.

## Repository Layout

- `AGENTS.md` — Universal instructions for all LLMs (canonical source).
- `CLAUDE.md`, `.cursorrules`, `.github/copilot-instructions.md` — Tool-specific entry points referencing `AGENTS.md`.
- `README.md` — Repository overview, server summary, and documentation index.
- `DECISIONS.md` — Timestamped Architecture Decision Log.
- `docs/design/` — Design documents for each feature or change.
- `skills/` — Agent skills (if present).
