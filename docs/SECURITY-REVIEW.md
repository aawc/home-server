# Security Review: Home Server Repository

- **Date**: 2026-12-08
- **Reviewer**: Cybersecurity / DevOps-security expert subagent, claims verified by the main agent against the repo and live read-only host audit
- **Scope**: Entire repository at `c6ba350` + Design 002 execution commits (`740ae48`…`744db0a`): `AGENTS.md`, `README.md`, `DECISIONS.md`, `.gitignore`, `docs/REVIEW.md`, `docs/design/001…`, `docs/design/002…`, `compose/`, `systemd/`, `scripts/`
- **Companion docs**: [`REVIEW.md`](./REVIEW.md) (general repo review), [`design/002-pihole-router-dns.md`](./design/002-pihole-router-dns.md) Appendix A (Pi-hole-specific findings F1–F10, already fixed repo-side)

> **Status (updated 2026-12-09)**: Remediation largely applied repo-side
> (atomic commits `e3da5a2`..`3ef96ff` plus live LAN-bind hardening).
> Per-finding status is tracked in the Remediation Status section of
> [`SECURITY-REVIEW-2026-12-09.md`](./SECURITY-REVIEW-2026-12-09.md).
> Still open (user/sudo/dashboard-gated): C1 live migration, C3 B2 Object
> Lock, restic/timer live installs, external dead-man account. Items
> already corrected in Design 002 (Docker-vs-`ufw`, Pi-hole v5/v6 drift,
> plain upstreams/DNSSEC, rogue-DHCP `67`) are referenced only where they
> extend to other services.

---

## Executive Summary

The design *intent* is sound: outbound-only Cloudflare Tunnel (no router port-forwards), client-side-encrypted off-site backups, LAN-only DNS filtering, secret hygiene via `.gitignore`/`.env.example`, and a design-first/decision-logged workflow. `gitleaks detect` over git history finds no leaked secrets.

The risk is in the **artifacts**, which have drifted from both the design docs and the live host:

1. **Repo ≠ live** — applying `compose/compose.yaml` today would downgrade Immich/Kuma/Valkey/Pi-hole majors (C1).
2. **Fail-open configuration** — unset env vars silently become blank passwords and `0.0.0.0` port binds (H1).
3. **Live exposure bypasses the tunnel protections** — Immich/Kuma/Pi-hole admin are published on `0.0.0.0` on the LAN, outside Cloudflare Access/WAF (C2).
4. **Backups are destructible by the host they protect** — one read/write/delete B2 key + daily prune, no immutability (C3).
5. **Claimed automation does not exist** — Dependabot/Renovate/CI/gitleaks are documented as the update strategy but no config is in the repo (H4).

**Fix C1–C3 and H1–H4 before any public push or `docker compose up` from this repo.**

---

## Strengths (verified)

- `.gitignore` + `.env.example` placeholders; no secrets in tracked files; `gitleaks` clean over history (run 2026-12-08, 16 commits).
- Outbound-only Cloudflare Tunnel; no router port-forwards; tunnel credentials/config mounted read-only; native `cloudflared tunnel healthcheck`.
- Pi-hole repo-side (post-002): LAN-IP binds, DHCP explicitly off, `privacyLevel=1`, independent `cloudflared` DNS.
- `restic` client-side AES-256 encryption; single-bucket B2 key guidance; `chmod 600 root:root` documented for `/etc/restic/b2.env`; timers `Persistent=true` + randomized delay; partial systemd hardening (`NoNewPrivileges`, `PrivateTmp`, `ProtectSystem=strict`).
- Read-only audit/verify scripts; dry-run default in `firewall-pihole.sh`; design-first + decision-log discipline.

---

## Critical

### C1. Repo compose ≠ live deployment — applying it is a downgrade/data-loss event
- **Evidence**: `compose/compose.yaml` pins Immich `v1.115.0`, Uptime Kuma `1.23.16`, Valkey `8-alpine`, Pi-hole `2025.11.0` (with an in-file "verify this tag exists" comment). Live host runs Immich `v3`, Kuma `2`, Valkey `9`, Pi-hole v6.6.1 (`docker ps`, Design 001 §2.1, Design 002 §2.1).
- **Threat**: Operator runs `docker compose up` from the repo → Immich DB schema downgrade/migration failure, lost monitoring config, Pi-hole config incompatibility.
- **Fix**: Reconcile compose from live `docker inspect` (image digests) *before* any apply; pin `image@sha256:…`; add a prominent "never apply blindly — diff vs live first" warning to `README.md`/`compose.yaml` header; test restores/upgrades on a clone.

### C2. Live `0.0.0.0` publishes bypass Cloudflare protections; repo compose omits Immich/Kuma ports
- **Evidence**: Live Pi-hole on `0.0.0.0`+`[::]:53/80/443`; Immich `2283` and Kuma `3001` live-published on all interfaces (verified `ss`/`docker ps`). `compose.yaml` has no `ports:` for `immich_server`/`uptime-kuma` at all. Docker DNAT bypasses `ufw` (Design 002 §4.4 — the lesson has not been applied to 2283/3001).
- **Threat**: Any LAN/Wi-Fi/IoT/guest device reaches Immich, the Kuma login, and Pi-hole admin over cleartext HTTP, completely bypassing Cloudflare Access/WAF/geo-blocking.
- **Fix**: Bind `2283`/`3001` to `${SERVER_LAN_IP}` only (or `127.0.0.1` + tunnel-only access); extend `DOCKER-USER` rules (`scripts/firewall-pihole.sh`) to those ports; prefer HTTPS for admin UIs.

### C3. Backups are destructible by the host they protect
- **Evidence**: Single B2 application key with Read/Write (including delete, required by `restic prune`) stored on the host (`docs/design/001…` §5.3, `systemd/restic-b2.env.example`); daily `restic forget --prune` (`systemd/restic-immich.service`); no B2 Object Lock / immutable copy / append-only key.
- **Threat**: Ransomware or root compromise encrypts/deletes Immich data → subsequent backup runs prune the good snapshots within the 7-day retention; an attacker with host root can delete every B2 object.
- **Fix**: Enable B2 Object Lock (or a second immutable copy); separate keys (backup-write vs restore-read); lengthen monthly retention; alert on backup failure (M5).

---

## High

### H1. Fail-open blank variables
- **Evidence**: `"${SERVER_LAN_IP}:53:53/tcp"` with the variable unset becomes `:53:53` = `0.0.0.0` bind. Verified live: `docker compose config` with an empty env warns `variable is not set. Defaulting to a blank string` for `DB_PASSWORD`, `JWT_SECRET`, `WEBPASSWORD`, etc. — containers would start with empty passwords.
- **Fix**: Use required-variable syntax `${VAR:?error}` for every secret and for `${SERVER_LAN_IP:?}` on all port binds.

### H2. Secrets in env/argv, visible via `docker inspect`/`ps`/`/proc`
- **Evidence**: `TUNNEL_TOKEN`, `DB_PASSWORD`, `REDIS_PASSWORD`, `JWT_SECRET`, `POSTGRES_PASSWORD`, `FTLCONF_webserver_api_password` passed as environment; Valkey password in argv (`--requirepass`, `valkey-cli -a`) visible in process listings.
- **Fix**: Docker secrets / `env_file` (mode `600`) with `_FILE` variants where supported; at minimum document that `docker` group membership is root-equivalent and who may run `docker inspect`.

### H3. `cloudflared` dual auth modes + non-expanding config variables
- **Evidence**: `compose.yaml` sets both `--config`/`credentials-file` *and* `TUNNEL_TOKEN`. Token (remotely-managed) mode can silently override local ingress, defeating the GitOps decision (`DECISIONS.md` 2026-12-08T12:00). `compose/cloudflared-config.yml` uses `${CLOUDFLARE_TUNNEL_ID}`/`${DOMAIN}` in a mounted static file — `cloudflared` does **not** expand env vars in config files, so literal `${…}` values will likely fail validation.
- **Fix**: Pick one mode (credentials-file + rendered config via `envsubst` at deploy time, drop `TUNNEL_TOKEN`); validate with `cloudflared tunnel ingress validate` in CI.

### H4. No supply-chain automation despite claiming it
- **Evidence**: `DECISIONS.md` (2026-12-08T12:20) says "update via Dependabot/Renovate" — verified absent: no `.github/dependabot.yml`, `renovate.json`, `.github/workflows/`, `.pre-commit-config.yaml`, or gitleaks config (also recommended in `REVIEW.md`, still unimplemented). Floating `postgres:16-alpine`/`valkey:8-alpine`; stale `cloudflared:2024.12.0`; no digests/signing/vuln scanning.
- **Fix**: Dependabot/Renovate for Docker + Actions; gitleaks pre-commit + CI; `docker compose config` validation in CI; digest pinning.

### H5. Zero container hardening; flat network = lateral movement
- **Evidence**: No `cap_drop`, `read_only`, `no-new-privileges`, `user:`, or `pids_limit` on any service (grep-verified). `cloudflared` shares `immich_default` with Postgres/Valkey — compromise of the internet-facing tunnel container reaches the DB directly. `immich_machine_learning` reserves an NVIDIA GPU on an Intel-iGPU host (`/dev/dri/renderD128`, Design 001 §2.1) while `immich_server` has no `/dev/dri` passthrough — broken as written.
- **Fix**: `cap_drop: [ALL]` + minimal `cap_add`, `no-new-privileges:true`, non-root `user:` where supported; separate internal backend network (`internal: true`) for postgres/redis reachable only by `immich_server`; fix/remove the GPU reservation (use `/dev/dri` for Intel QSV).

### H6. Restic service runs as root via shell-sourced env, with a lock race
- **Evidence**: `systemd/restic-immich.service` has no `User=` (runs as root), `EnvironmentFile=-…` (optional — a missing file is silently ignored), then `source /etc/restic/b2.env` as shell code three times (injection if any value contains shell metacharacters), `ExecStartPre=restic unlock` (removes locks — dangerous if a prior backup is still running), and `ProtectSystem=strict` + `ReadWritePaths=/etc/restic` only, which likely breaks restic's cache under `/root/.cache`.
- **Fix**: Dedicated `User=restic-backup`; drop `source` (use `EnvironmentFile` + `restic --repo`/`--password-file`); remove `unlock` (use `--retry-lock`); add `CacheDir`/`StateDirectory`, `TimeoutStartSec`.

### H7. Uptime Kuma exposure rests entirely on out-of-repo Cloudflare Access
- **Evidence**: `compose/cloudflared-config.yml` routes `status.${DOMAIN}` → Kuma with no in-repo Access/WAF definition (Design 001 §4.1.2 describes dashboard steps only).
- **Threat**: Access policy deleted/misconfigured during dashboard edits → Kuma login (no MFA in 1.x) publicly exposed; a repo redeploy will not restore it.
- **Fix**: Record the Access policy as code (Terraform/API export) or a checklist-verified runbook; bind Kuma `3001` per C2.

### H8. `.gitignore` gaps (verified with `git check-ignore`)
- **Evidence**: `id_rsa`/`id_ed25519` **not** ignored (only `*.key`); root-level `*.sql.gz` DB dumps not ignored unless under `backups/`; `*.log` ignored only via the operator's *global* `~/.gitignore`, not the repo's; Immich data subdirs `upload/`, `profile/`, `thumbs/`, `model-cache/` not listed; `*.kdbx` password databases not listed.
- **Fix**: Add `id_*`, `*.sql.gz`, `*.log`, `*secret*`, `*.kdbx`, and the Immich data subdirectories to the repo `.gitignore`; run `gitleaks` on history before going public (done 2026-12-08: clean).

---

## Medium

### M1. Unbounded logging (except cloudflared)
Only `cloudflared` has `logging:` limits; Immich/Pi-hole/Kuma/Postgres use default unbounded `json-file` on a single disk. Pi-hole `maxDBdays` unset (default ~365 days of household DNS history). **Fix**: `max-size`/`max-file` on every service; set `FTLCONF_misc_maxDBdays` deliberately.

### M2. Backup coverage/consistency gaps beyond Pi-hole (Design 002 §4.8)
Kuma's SQLite DB, `tunnel-credentials.json` (tunnel identity — loss means recreating the tunnel), and Pi-hole config are outside restic scope. Restic backs up live `library/upload/profile` plus Immich `.sql.gz` dumps with no dump-integrity check (`gzip -t`) or ordering guarantee — a photo uploaded between dump and file backup leaves DB/filesystem inconsistent. No automated restore test (manual drill only); daily `check --read-data-subset=5%` is costly noise vs a monthly full check. **Fix**: Extend restic scope or document rebuild-from-scratch per component; sequence dump→verify→backup; monthly restore-to-scratch drill timer.

### M3. Firewall script brittleness
`scripts/firewall-pihole.sh` hardcodes `-i eth0` (host is on Wi-Fi — rules silently no-op); unquoted `$r` word-splitting (ShellCheck SC2086); runtime-only (lost on reboot/Docker restart), no persistence unit or `--remove`; default `192.168.1.0/24` contradicts its own "never commit the real subnet" comment. **Fix**: Detect interface (`ip route get`), quote via arrays, ship a systemd unit to reapply at boot.

### M4. SMART check is thin and leaks its token
`smartctl-check.service` greps only `PASSED` (no temperature/reallocated-sector trending, no `smartd`); push token travels in a cleartext-HTTP URL query (visible in `ps`/logs); `|| true` masks push failures on the success path. **Fix**: Log key attributes, use HTTPS/localhost, fail loudly.

### M5. Monitoring SPOF: the monitor lives on the monitored host
Kuma, Immich, Pi-hole, and backups share one disk/host; if it dies, Kuma dies with it — push-monitor "missed heartbeat" alerts never fire. No external alerts for restic failure, disk-full, or tunnel health. **Fix**: External dead-man's switch (e.g., healthchecks.io or a Cloudflare health check on `photos.…`) for host-liveness + backup-success pushes.

### M6. Pi-hole `:80` published alongside `:443`
Cleartext admin/API on the LAN; Design 002 says "prefer HTTPS" but compose still publishes both. **Fix**: Drop `:80` (or redirect), document self-signed-cert acceptance.

### M7. Import script secret handling
`scripts/import-google-takeout.sh` passes `--api-key` in argv (visible in `ps`); default `http://localhost:2283` cleartext; `immich-go` binary unpinned/unverified. **Fix**: Env/file-based key, HTTPS URL, pinned checksum-verified binary.

### M8. Public-repo fingerprinting vs `AGENTS.md` sanitization rule
`LICENSE` contains a full personal name ("Copyright (c) 2026 Varun Khaneja") — `AGENTS.md` §1 forbids committing owner names (owner decision: keep for copyright validity or switch to a handle). Docs disclose exact OS/kernel, GPU device, disk size, RAM, Wi-Fi-down state, `tailscaled`, container names/versions (Design 001 §2.1); `.env.example` defaults `TZ=America/Los_Angeles`, `192.168.1.0/24`; `smartctl-check.env.example` commits `/dev/nvme0n1`. **Fix**: Scrub to placeholders/generic TZ where the detail isn't operationally needed.

### M9. Missing operational/security docs
No `SECURITY.md`/disclosure contact, no upgrade procedure, disaster-recovery, or secret-rotation runbooks (flagged in `REVIEW.md`, still absent). No backup-before-upgrade step for Immich/Postgres anywhere. **Fix**: Add `SECURITY.md`, `docs/upgrade-procedure.md`, `docs/disaster-recovery.md` (restore order: Pi-hole → tunnel credentials → Immich DB → library).

### M10. Compose won't run fresh / startup races
`external: true` networks must pre-exist (creation undocumented); `depends_on` without `condition: service_healthy` despite healthchecks existing; `immich_server`/`immich_machine_learning` have no healthchecks. **Fix**: Document network creation or use compose-managed networks; add health conditions.

---

## Low

- **L1.** `noTLSVerify: true` on plain-HTTP cloudflared origins is a no-op/misleading — remove.
- **L2.** Timer header comments lie: they say 02:30/03:00, but `OnCalendar=daily` fires at midnight (`restic-immich.timer`, `smartctl-check.timer`).
- **L3.** `audit-pihole-dns.sh` derives the target from the first `hostname -I` address (could be Docker/Tailscale) and prints the hostname despite its "sanitized" claim.
- **L4.** Dead/duplicated secrets in `.env.example`: `UPTIME_KUMA_PUSH_TOKEN` and `RESTIC_*` are defined but unused by `compose.yaml` — encourages one mega-`.env` holding every credential. `compose/.env` `chmod 600` is never stated.
- **L5.** `resolved-pihole.conf.example`: no `DNSOverTLS=opportunistic`; commented `Domains=~.` leaves DHCP-DNS override ambiguous.
- **L6.** `skills/system/run-workflow/SKILL.md` is vendored generic agent tooling unrelated to infra — provenance/pinning undocumented; consider removing from a public infra repo.
- **L7.** Resource limits use only `deploy.resources.limits` with no `pids_limit`/`memswap` guards; verify Compose honors them outside Swarm on this Docker version, else add top-level `mem_limit`/`cpus`.

---

## Remediation Roadmap (suggested order)

| Priority | Items | Why first |
| :--- | :--- | :--- |
| P0 — before public push / any `compose up` | C1 (reconcile pins vs live), H1 (`${VAR:?}`), H8 (`.gitignore`), H4 (gitleaks in CI) | Prevents accidental downgrade, fail-open binds, and secret commits |
| P1 — exposure reduction | C2 (LAN-IP binds for 2283/3001 + DOCKER-USER), H3 (single cloudflared mode + rendered config), H7 (Access as code/runbook), M6 (drop `:80`) | Closes the LAN-bypass of tunnel protections |
| P2 — resilience | C3 (B2 Object Lock / split keys), H6 (restic unit hardening), M2 (backup scope + restore drills), M5 (external dead-man's switch) | Backups survive host compromise; failures are noticed |
| P3 — hardening | H2 (secrets handling), H5 (container hardening + network segmentation + GPU fix), M1/M3/M4/M7/M10, L1–L7 | Defense in depth, operability |
| P4 — process | H4 (Dependabot/Renovate + CI validation), M9 (`SECURITY.md`, upgrade/DR runbooks), M8 (fingerprint scrub) | Keeps the above from regressing |

---

*Verification note: Critical/High claims C1, C2, H1, H4, H5, H8 and M8 were re-verified by the main agent (`docker ps`/`ss`, `docker compose config` with empty env, `git check-ignore`, file reads) on 2026-12-08. Remaining items are subagent findings against the cited files/lines and should be re-checked at remediation time.*
