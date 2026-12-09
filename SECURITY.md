# Security Policy

## Supported Versions

This repository tracks a single home-server deployment. Security fixes are
applied to the `main` branch as they are discovered. There are no long-term
support branches.

## Reporting a Vulnerability

If you discover a security issue in this repository's configuration, scripts,
or documentation, please report it **privately** by emailing the maintainer
at the address in the GitHub profile (or open a private GitHub Security
Advisory). Do not file a public issue for active vulnerabilities.

## Scope

This policy covers:
- Docker Compose service definitions (`compose/compose.yaml`)
- Systemd service/timer units (`systemd/`)
- Shell scripts (`scripts/`)
- Design documents and their implementation guidance

It does **not** cover upstream software vulnerabilities (Immich, Pi-hole,
cloudflared, etc.) — track those via their respective projects.

## Security Review

A whole-repo cybersecurity review was performed on 2026-12-08 and is
documented in [`docs/SECURITY-REVIEW.md`](./docs/SECURITY-REVIEW.md).
Critical/High findings (C1–C3, H1–H8) are being remediated via the normal
design-doc + atomic-commit workflow. See the remediation roadmap in that
document.

## Secret Hygiene

- All secrets are provided via `.env` files (gitignored) or systemd
  `EnvironmentFile` (mode 600, owned by the service user).
- `.env.example` files contain only `CHANGEME_*` placeholders.
- `gitleaks` runs in CI and as a pre-commit hook; history is clean as of
  2026-12-08.
- Never commit `tunnel-credentials.json`, `*.key`, `*.pem`, `*.sql.gz`,
  `id_*`, `*.kdbx`, or runtime data directories.

## Threat Model Summary

| Asset | Threat | Mitigation |
|-------|--------|------------|
| Immich photos/DB | Ransomware / host compromise | restic AES-256 + B2 Object Lock (C3), separate restore-only key |
| LAN DNS | Open resolver / amplification | LAN-IP binds + DOCKER-USER (C2), no 67/123 publication |
| Remote access | Credential leak / tunnel hijack | Cloudflare Tunnel (outbound-only), Access on admin UIs (H7) |
| Backup integrity | Host compromise deletes B2 | B2 Object Lock + split keys (C3) |
| Supply chain | Malicious image / stale vulns | Digest pins, Dependabot, CI validation (H4) |

## Trust Boundary: Docker Access

Anyone who can run `docker inspect` (docker group, sudo) can read
container environment secrets and mounted secret files — treat
docker-group membership as root-equivalent and restrict it
accordingly. Secrets in container env/argv (e.g. Redis
`--requirepass`, the SMART push URL while curl runs, immich-go
`--api-key`) are visible to that trust boundary by design; file-based
secrets (600 env files, mounted credentials) are preferred wherever
the upstream supports them.

## Disclosure

The maintainer will coordinate disclosure with affected upstream projects
if a vulnerability is found in this repository's configuration that
extends to them.
