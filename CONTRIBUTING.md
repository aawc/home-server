# Contributing

Thank you for considering a contribution! This repository manages a personal
home server, but the patterns and tooling may be useful to others.

## How to Contribute

1. **Read the standing instructions** — `AGENTS.md` is the canonical source
   for all conventions (design-first, decision logging, atomic commits,
   secret hygiene, PII sanitization).
2. **Open a design document first** — for any architectural or infrastructure
   change, create `docs/design/NNN-short-name.md` following the template in
   `docs/design/001-...`. Get approval before implementing.
3. **Atomic commits** — one logical change per commit, with a detailed
   multi-line message (what, why, context, validation).
4. **No secrets** — never commit `.env`, keys, tokens, credentials, or
   runtime data. Use `.env.example` templates with `CHANGEME_*` placeholders.
5. **Run pre-commit** — `pre-commit install` then `pre-commit run --all-files`
   before pushing (gitleaks, yaml, whitespace).
6. **CI must pass** — GitHub Actions runs gitleaks, compose config validation,
   and shell syntax checks on every PR.

## Code Style

- Shell: `bash -n` clean, ShellCheck-clean where practical, `set -euo pipefail`
- YAML: 2-space indent, no trailing whitespace
- Markdown: `markdownlint` clean (line length, heading style)
- Docker: digest pins, required vars `${VAR:?}`, LAN-IP binds, cap_drop

## Security

- Report vulnerabilities privately (see `SECURITY.md`)
- All secrets via `.env` (chmod 600) or systemd EnvironmentFile (mode 600)
- `gitleaks` runs in CI and pre-commit; history must stay clean

## Questions?

Open a GitHub Discussion or check `docs/SECURITY-REVIEW.md` for the threat
model and remediation roadmap.
