# Security Review: Home Server Repository + Live Deployment (2026-12-09)

- **Date**: 2026-12-09
- **Reviewer**: Senior DevOps / cybersecurity review (read-only)
- **Scope**: Repository at `d72b934` (git `main`, clean tree) **and** the live host
  deployment (containers `immich_server`, `immich_machine_learning`,
  `immich_postgres`, `immich_redis`, `uptime-kuma`, `pihole`, `cloudflared`;
  live compose projects outside the repo under `/home/<USER>/docker-compose/{immich-app,uptime-kuma,pihole}/`)
- **Companions**: `docs/SECURITY-REVIEW.md` (2026-12-08, findings C1–C3/H1–H8/M1–M10/L1–L7),
  `docs/REVIEW.md` (2026-12-08, at `c69e137`)
- **Method**: Read-only only — `docker ps/inspect/images/network`, `ss -tlnp/-ulnp`,
  `ls -l/stat` (permissions/ownership only), `systemctl list-timers/status`,
  `git log/status/check-ignore`, `gitleaks detect`, `curl -sI` to the public
  hostnames in the rendered tunnel config, file reads. No container, file, or
  system state was modified; no `sudo` was used; no secret values are printed
  anywhere in this document (existence/permissions/ownership/length-class only).
  Real LAN IPs, domains, usernames, tunnel IDs, and the operator account name
  are redacted as `<SERVER_LAN_IP>`, `<DOMAIN>`, `<USER>`, `<LAN_SUBNET>`.
- **Checks that could not be run** (need root/`sudo`, dashboard, or credentials
  not available to this review): `ufw status`, `iptables -L DOCKER-USER`,
  full `sshd -T`, Backblaze B2 Object Lock / key-scope verification, Cloudflare
  WAF/Access policy export, Immich registration/2FA settings (authenticated
  API), Google-router DNS cutover state, restic restore drill (restic is not
  installed), `shellcheck` (not installed on host). Items depending on these
  are marked *unverified* rather than asserted.

> **Status**: Review only — nothing was fixed by this document. Each finding
> gives the exact change to make. Prior-review IDs are cited where a finding
> is a residual/regression of `docs/SECURITY-REVIEW.md` (2026-12-08).

---

## Executive Summary

**Overall posture: the repo has been hardened substantially since 2026-12-08,
but the live host has not followed it — and the newest feature (daily
auto-update) is about to automate the riskiest operation (unattended Immich
DB migrations) before the off-site backup that makes it recoverable exists.**

Verified good news: the repo compose now fails closed on empty variables,
is digest-pinned, `cap_drop: [ALL]` + `no-new-privileges` + logging/resource
limits everywhere, LAN-IP-bound, and segmented (`immich_backend`); gitleaks
is clean over all 51 commits; no real LAN IP, domain, or operator username
exists in tracked files; Cloudflare Access really does protect
`status.<DOMAIN>` (live `302` to the Access login); SSH is pubkey-only;
OS unattended upgrades are enabled/active. The one service actually running
from the repo compose — `cloudflared` — runs with its hardening applied.

The problem is drift, in three layers:

1. **Repo ≠ live, again.** Live Immich/Kuma/Pi-hole still run from separate
   compose projects outside the repo with floating tags, `0.0.0.0` publishes,
   root users, and no hardening. A manual update run on 2026-12-09 already
   moved the live Immich/Kuma images *past* the repo's 2026-12-08 digest
   pins, so the repo pins are stale within 24 hours. The repo `.env` still
   contains template (`CHANGEME…`) secrets, and the repo data directory is
   an empty scaffold — yet `docs/SETUP-GUIDE.md` Phase 3,
   `docs/upgrade-procedure.md`, and `docs/disaster-recovery.md` all instruct
   the operator to deploy/upgrade/restore with `docker compose -f
   compose/compose.yaml`. Following those docs on this host is a
   downgrade/conflicting-stack/empty-database event (C1).
2. **Auto-update before backup.** `scripts/docker-autoupdate.sh` +
   `systemd/docker-autoupdate.*` (HEAD `d72b934`) will, once installed,
   pull and recreate Immich/Kuma daily as root. Immich updates run
   forward-only DB migrations. Restic Phase 5 is **not done**: no
   `/etc/restic/`, no restic/smartctl/firewall/autoupdate timers installed
   (`systemctl` — units not found). The only backups today are Immich's
   local daily DB dumps on the same disk — world-readable (H2). Installing
   the timer as-is converts a bad upstream release into potentially
   unrecoverable data loss (C2), and the script itself trusts Docker labels
   and user-writable compose paths with no allowlist, health verification,
   or failure alerting (H4).
3. **Live exposure bypasses the tunnel protections.** Immich (2283), Kuma
   (3001), and Pi-hole (53/80/443) are published on `0.0.0.0` + `[::]` live,
   so any LAN/Wi-Fi/IoT/guest device reaches the Immich login, the Kuma
   login, and the Pi-hole admin over cleartext HTTP, completely outside
   Cloudflare Access/WAF. Docker DNAT bypasses `ufw`, and the `DOCKER-USER`
   persistence unit is both uninstalled and broken as shipped (wrong path,
   wrong default subnet) (H1, M3). No WAN port-forward was evidenced from
   the host, which is why H1 is High rather than Critical — but the
   Access/WAF layer the design relies on does not exist on the LAN path.

### Top 3 risks

1. **C1/C2 — Unattended forward-only migrations with no off-site backup,
   driven from a repo compose that no longer matches live.** One documented
   command (`docker compose -f compose/compose.yaml up -d`) or one bad
   daily pull can downgrade, fork, or irreversibly migrate the photo DB.
2. **H1+H2 — LAN-wide bypass + world-readable secrets.** `0.0.0.0` admin
   surfaces plus `664`/`644` secret files (live `.env`, literal Pi-hole
   password, full DB dumps, Kuma DB and its pre-reset backup) mean any
   local user/process or compromised LAN device can read credentials and
   the entire Immich database dump.
3. **H4 — Root auto-update trusting labels.** The systemd service runs as
   root with zero hardening, discovers its targets from container labels,
   and executes `docker compose` against user-writable files under
   `/home/<USER>/…`. Label/path injection or a silently failed run
   (daemon down ⇒ exit 0) is a privilege-boundary and availability problem.

**Do not install `docker-autoupdate.timer` until C2/H4 are addressed, and
do not run any repo-compose `up`/`pull` for Immich/Kuma/Pi-hole until C1 is
reconciled.** Everything else is fixable in the order given in the roadmap.

---

## Strengths verified (evidence-based)

- **Secret hygiene in Git**: `gitleaks detect` over history — 51 commits,
  no leaks. Tracked-file IP scan finds only placeholders/public resolvers
  (`192.168.1.10`, `192.168.1.0/24`, `1.1.1.1`, `9.9.9.9`, `127.0.0.1`); no
  real LAN IP, no real domain, no operator username in tracked files.
  `git check-ignore -v` confirms `compose/.env`, `compose/tunnel-credentials.json`,
  and rendered `compose/cloudflared-config.yml` are ignored; only
  `.example` templates are tracked. Prior H8 is closed repo-side
  (`.gitignore:38-50` now covers `id_*`, `*.sql.gz`, `*.log`, `*secret*`,
  `*.kdbx`, Immich data subdirs).
- **Repo compose fail-closed (empty-var case)**: `docker compose
  --env-file /tmp/empty.env config` fails with `required variable … is
  missing` for every secret and every `${SERVER_LAN_IP}` bind. Prior H1 is
  closed for *empty* values (see M2 for the placeholder hole).
- **Repo compose hardening**: digest pins (`compose.yaml:83,132,158,194,228,283`),
  `cap_drop: [ALL]` + `no-new-privileges:true` on all services,
  `x-logging` 10m×3 everywhere, `deploy.resources` limits (verified honored
  live for `cloudflared`: memory/pids/CPU applied in `docker inspect`),
  LAN-IP-only binds (`:104,253-255,293`), Pi-hole v6 with DHCP explicitly
  off and `privacyLevel` env, internal `immich_backend` network
  (`:322-324`), single-mode `cloudflared` (credentials-file only, mounts
  `:ro`, `read_only: true`). Prior H3/H5/M1/M6/M10 are closed *in the repo file*.
- **Live `cloudflared` is the hardened exception**: running from the repo
  compose (project label `compose`, config path in repo), `cap_drop: [ALL]`,
  `read_only: true`, `no-new-privileges`, pids/memory/CPU limits, user
  `nonroot`, credentials/config mounted `:ro`, no `TUNNEL_TOKEN` in env keys.
  Tunnel connections registered (QUIC, 4 conns in `docker logs --tail`).
- **Cloudflare Access verified live**: `curl -sI https://status.<DOMAIN>/`
  → `HTTP/2 302` to `…cloudflareaccess.com/cdn-cgi/access/login/…`;
  `https://photos.<DOMAIN>/` → `200` (Immich login, no Access by design).
- **Host SSH**: `PasswordAuthentication no`, `PubkeyAuthentication yes`
  (`/etc/ssh/sshd_config.d/00-hardening.conf`); `~/.ssh` dir `700`, private
  keys `600`, `authorized_keys` `600`.
- **Secret file permissions (the good ones)**: repo `compose/.env` `600`;
  repo `tunnel-credentials.json` `600` owned by uid `65532` (the documented
  `nonroot` workaround — container can read, operator cannot without sudo);
  `~/.cloudflared/` dir `700`, credentials copy `400`, `cert.pem` `600`;
  Pi-hole `tls.pem` `600`, `cli_pw` `640`.
- **OS patching**: `unattended-upgrades` enabled + active; `apt-daily*`
  timers present.
- **CI/supply-chain basics**: Dependabot is actually merging
  `github-actions` PRs (checkout v4→v7, gitleaks-action v2→v3 in git log);
  `security.yml` runs gitleaks (full history), `docker compose config -q`,
  and `bash -n` on all scripts; `.pre-commit-config.yaml` wires gitleaks +
  `check-yaml`. Prior H4 is partially closed (see M8 for the gaps).
- **Restic/SMART units (repo-side)**: dedicated `User=restic-backup`,
  required `EnvironmentFile` (no `-` prefix, no shell `source`),
  `--retry-lock` instead of `unlock`, `CacheDirectory`/`StateDirectory`,
  `gzip -t` dump pre-check, monthly full `restic check`, optional
  healthchecks.io dead-man hooks. Prior H6/M4/M5 are closed *in the unit files*.
- **Local DB dumps exist**: Immich automatic dumps daily 2026-11-26 →
  2026-12-09 in `library/backups/` (~18.7 MB each, `v3.4.1-pg14.19` naming)
  — a same-disk safety net that predates any restic setup (but see H2).
- **Auto-update design intent**: label-based discovery of the *live*
  projects (correctly acknowledging repo≠live), `--no-deps` (Postgres/
  Redis/Pi-hole/cloudflared untouched), major-bound floating tags
  (`:v3`, `:2`), no prune (rollback images retained), `set -euo pipefail`.
  A manual run on 2026-12-09 recreated `immich_server`/`immich_machine_learning`/
  `uptime-kuma` and all came back `healthy` — the mechanism works; the
  guardrails around it are the problem (C2/H4).

### Prior-review verification summary

| Prior ID | Verdict today |
|---|---|
| C1 repo≠live pins | **Regressed** — pins reconciled 2026-12-08, stale again 2026-12-09 after live pull; live projects still separate floating-tag files → C1 below |
| C2 live `0.0.0.0` publishes | **Open live** (repo fixed) → H1 |
| C3 destructible backups | **Open** — restic not installed; Object Lock unverified → C2/M4 |
| H1 fail-open blanks | Closed for empty vars; **placeholder hole remains** → M2 |
| H2 secrets in env/argv | Partially open (repo + live) → M7/H3 |
| H3 cloudflared dual mode | **Closed** (repo + live verified) |
| H4 no supply-chain automation | Partially closed → M8 |
| H5 no hardening / flat network | Closed in repo; **open live** → H3 |
| H6 restic root/source/unlock | Closed in unit; runbook regressed → M5 |
| H7 Kuma Access out-of-repo | Access verified live; still dashboard-only → M10/L7 |
| H8 `.gitignore` gaps | **Closed** repo-side |
| M1 logging | Closed in repo; **open live** (unbounded `json-file` on 5/7 containers) → H3 |
| M2 backup coverage | Partially open (paths, tunnel creds, consistency) → M4 |
| M3 firewall brittleness | Partially open (unit broken, defaults wrong) → M3 |
| M4 SMART thin/token | Partially open (token in cmdline) → M7 |
| M5 monitoring SPOF | Open live (no external dead-man installed) → M10 |
| M6 Pi-hole `:80` | Closed in repo; **open live** → M1 |
| M7 import script | Partially open (argv key, unpinned binary) → M7 |
| M8 fingerprinting | Mostly closed; residual → L1 |
| M9 missing docs | **Closed** repo-side (quality issues → M4/M5/L4) |
| M10 fresh-start races | Mostly closed (guide creates networks; health conditions added) → L2 |
| L1–L7 | L1 closed, L2 closed, L5 closed in template; L3/L4/L6/L7 residual → L3/L4, M1 |

---

## Critical

### C1. Repo compose is not the live deployment — and is not safely deployable; docs still instruct applying it

- **Evidence**:
  - Live projects are separate files with floating tags:
    `/home/<USER>/docker-compose/immich-app/docker-compose.yml:15,38`
    (`immich-server:${IMMICH_VERSION:-release}`, live `IMMICH_VERSION` is
    the 2-char major `v3`), `uptime-kuma/docker-compose.yml:3` (`:2`),
    `pihole/docker-compose.yml:5` (`:latest`). Container labels confirm:
    `immich_server` project `immich` config
    `/home/<USER>/docker-compose/immich-app/docker-compose.yml`;
    `uptime-kuma` project `uptime-kuma` (its own file);
    `pihole` project `pihole` (its own file). Only `cloudflared` runs from
    the repo compose.
  - Repo digest pins no longer match live images (2026-12-09):
    `docker inspect` label `com.docker.compose.image` for
    `immich_server`/`immich_machine_learning`/`uptime-kuma` and
    `docker images --digests` (`:v3`, `:2` tags) all differ from the pins at
    `compose.yaml:83,132,283` reconciled on 2026-12-08. Containers were
    recreated 2026-12-09T06:38–06:39Z. (Postgres `bcf633…` and Valkey
    `418652…` pins still match live; Pi-hole repo pin `66c798…` matches the
    *current `:latest` tag* but the running Pi-hole container was created
    2026-11-15 from an older digest `52762e…`.)
  - Repo `compose/.env` (mode `600`, gitignored) still holds template
    secrets: every secret value classifies as `CHANGEME…` placeholder;
    `docker compose config` with it renders **7 `CHANGEME` occurrences**.
    Only network values (`SERVER_LAN_IP`, `DOMAIN`, `TZ`) differ from the
    example. Repo data dir `/home/<USER>/immich-data/` exists as empty
    scaffold dirs (`library/`, `postgres/`, `upload/`, … all empty, created
    2026-12-08) — live data is under the live project dirs.
  - Docs present repo compose as the deployment path with no drift warning:
    `docs/SETUP-GUIDE.md:404-412` (`docker compose pull` / `up -d` from
    `~/home-server/compose`), `docs/upgrade-procedure.md:44-50,78-81,98-116`
    (pull/up `-f compose/compose.yaml` per component),
    `docs/disaster-recovery.md:32,42-48,110-134` (stop/start/restore via
    repo compose into `/home/<USER>/immich-data`). The header warning at
    `compose.yaml:10-13` ("never apply blindly") is the only counterweight.
- **Impact**: Following the guide/upgrade/DR docs on this host either fails
  noisily (container-name/port collisions with the live stack) or, if the
  live stack is first stopped, starts a *second* stack with placeholder
  passwords (`CHANGEME…` satisfies `${VAR:?}`), stale/downgrade images, and
  an empty database in the scaffold dir — while the real library sits
  untouched in the live project dir. In a disaster (DR doc) this is exactly
  when an operator is most likely to run it verbatim. This is the prior
  C1, regressed within 24h because daily floating-tag pulls (C2) and
  digest pins in a file nobody deploys from cannot stay reconciled.
- **Concrete fix** (pick one source of truth; do not do both):
  1. *Preferred*: make the live projects the deployment and generate the
     repo compose from them (or vice versa) in one deliberate migration —
     move live data/env into the repo layout, recreate each service once
     from the repo file during a maintenance window, verify health +
     tunnel + a test photo upload, *then* delete/retire the outside-repo
     project dirs. Until that migration, add a banner to
     `SETUP-GUIDE.md` Phase 3, `upgrade-procedure.md`, and
     `disaster-recovery.md`: "Live services run from
     `/home/<USER>/docker-compose/…`, NOT this file. Repo compose is a
     target-state template. Never `up` it against this host until the
     migration in C1 is done."
  2. After any live pull/recreate, re-pin repo digests from
     `docker images --digests` in the same working session (the
     `upgrade-procedure.md:10-12` step) — and automate the check: a CI or
     host script that fails when repo pins ≠ live `docker inspect` image IDs.
  3. Never copy `.env.example` → `.env` and `up`: replace every `CHANGEME`
     first (see M2 for a guard).
- **Effort/risk**: Banner + pin refresh = trivial, zero risk. Full
  migration = medium effort, medium risk (one controlled recreate per
  service; tunnel uses container networks so host-port changes are safe,
  but DB/data paths must move intact — rehearse with the local dumps).

### C2. Daily auto-update runs forward-only DB migrations before any off-site backup exists

- **Evidence**:
  - `scripts/docker-autoupdate.sh:47-50` pulls `:v3`/`:2` and recreates
    `immich_server`, `immich_machine_learning`, `uptime-kuma` daily;
    `systemd/docker-autoupdate.timer` fires `04:00 ±30min`,
    `Persistent=true`. Runbook risk note (`docs/runbooks/docker-autoupdate.md`)
    itself states migrations "cannot be downgraded in place" and Phase 5
    restic "promptly" remains to be completed.
  - Live state 2026-12-09: `systemctl status docker-autoupdate.timer` →
    *Unit could not be found*; `/usr/local/bin/docker-autoupdate.sh` and
    `/etc/systemd/system/docker-autoupdate.*` absent (install pending
    sudo, as designed). Also absent: `restic-immich.timer`,
    `smartctl-check.timer`, `firewall-pihole.service`; `/etc/restic/`
    does not exist. Phase 5 (guide §496+) is therefore not implemented live.
  - A manual run already happened: `immich_server`/`immich_machine_learning`
    created 2026-12-09T06:38:58Z, `uptime-kuma` 06:39:25Z, with brief
    `connection refused` errors in `cloudflared` logs at 06:39 — i.e. the
    unattended path has effectively been exercised once with no
    pre-update off-site backup.
  - Only same-disk protection exists: Immich local dumps in
    `library/backups/` (daily, root-owned, `644` — see H2). No evidence of
    B2 Object Lock, split keys, or any restic snapshot (no repo configured
    on host; repo `.env` B2/restic values are placeholders).
- **Impact**: A bad Immich patch/minor release (migration bug, ML model
  breakage, Kuma v2.x regression) lands unattended within 24h, migrates
  the DB forward, and the only recovery points are same-disk dumps that
  share fate with the host (disk failure, ransomware, accidental deletion
  — and they are world-readable, H2). Daily `restic forget --prune`
  retention (7 daily, `systemd/restic-immich.service:32-43`) would then
  age out pre-update snapshots within a week if the failure goes unnoticed.
  Updating the monitor (Kuma) in the same run also means a bad Kuma update
  blinds the operator at the exact moment Immich may be broken.
- **Concrete fix**:
  1. **Gate the timer on backups**: do not `enable --now
     docker-autoupdate.timer` until (a) restic Phase 5 is installed with
     *live* paths (M4), (b) B2 Object Lock is verified enabled in the
     dashboard, (c) one manual `restic backup` + one file-level restore
     test succeed, and (d) the script takes/verifies a fresh local DB dump
     (or restic snapshot) immediately before recreating `immich_server`.
  2. Add post-update health verification + failure alerting to the script
     (H4 fix): poll `docker inspect .State.Health` / the Immich ping
     endpoint for N minutes; on failure, ping an external dead-man URL
     and exit non-zero (details in H4).
  3. Consider weekly instead of daily, or daily pull + recreate only on
     weekdays with a human reachable — record the decision in `DECISIONS.md`.
- **Effort/risk**: Gate = process change, zero risk. Restic install +
  restore test = medium effort (sudo, dashboard), low risk. Script
  health-gate = small repo change, low risk.

---

## High

### H1. Live `0.0.0.0`/`[::]` publishes bypass Cloudflare Access/WAF and `ufw` (prior C2, live residual)

- **Evidence**:
  - `docker ps` 2026-12-09: `immich_server 0.0.0.0:2283->2283/tcp, [::]:2283`;
    `uptime-kuma 0.0.0.0:3001->3001/tcp, [::]:3001`;
    `pihole 0.0.0.0:53,80,443` (tcp+udp 53) on both `0.0.0.0` and `[::]`.
    `ss -tlnp` confirms host listeners on `0.0.0.0:2283,3001,443,80,53,22`
    and `[::]` equivalents. Live compose sources:
    `immich-app/docker-compose.yml:26` (`'2283:2283'`),
    `uptime-kuma/docker-compose.yml:7` (`"3001:3001"`),
    `pihole/docker-compose.yml:11-16` (`53/80/443` unbound).
  - Repo compose already fixes this (`${SERVER_LAN_IP:?}:2283` `:104`,
    `:3001` `:293`, Pi-hole LAN binds `:253-255`, no `:80`) — live has not
    been migrated (C1).
  - `firewall-pihole.service` is not installed (unit not found); current
    `DOCKER-USER` rules could not be verified (needs root — *check not run*).
    `ufw status` likewise needs root (*check not run*). Docker DNAT bypasses
    `ufw` regardless (Design 002 §4.4, correctly documented in repo).
  - Remote path verified good: `status.<DOMAIN>` → Access `302`;
    `photos.<DOMAIN>` → `200`. The bypass is LAN-side only.
- **Impact**: Any device on the LAN/Wi-Fi (IoT, guest network if not
  client-isolated, a compromised phone/IoT gadget) reaches the Immich
  login, the Kuma login (whose only remote protection is Access), and the
  Pi-hole admin/API over cleartext HTTP — no Access OTP, no WAF, no geo
  rules. Pi-hole DNS on all interfaces is an open resolver to the LAN
  (amplification/privacy exposure if the router ever forwards or the host
  is later exposed). Rated High, not Critical, because no WAN
  port-forward to these ports was evidenced from the host; if the router
  forwards any of them, re-rate Critical immediately.
- **Concrete fix** (in live compose files, then recreate one service at a
  time; tunnel traffic uses container networks, not host ports, so remote
  access is unaffected):
  ```yaml
  # immich-app:  - '<SERVER_LAN_IP>:2283:2283/tcp'
  # uptime-kuma: - '<SERVER_LAN_IP>:3001:3001/tcp'
  # pihole:      - '<SERVER_LAN_IP>:53:53/tcp' / udp, '<SERVER_LAN_IP>:443:443/tcp'  (drop :80, M1)
  ```
  Then install the fixed `DOCKER-USER` persistence (M3) as defense in
  depth, and verify from a LAN client + `ss -tlnp` that no `0.0.0.0:2283/3001/53/80/443`
  listeners remain. Longer term, `127.0.0.1`-only binds + tunnel-only
  access is even tighter (LAN Immich URL in the mobile app would need
  rethinking — guide §3.6 local-URL switching depends on LAN reachability).
- **Effort/risk**: Small edits; low risk with one-service-at-a-time
  recreate + `curl` checks. Needs a maintenance window only because
  recreates briefly interrupt service (observed 2026-12-09: seconds).

### H2. Live secret-bearing files are world/group-readable (`.env`, literal Pi-hole password, DB dumps, Kuma DB)

- **Evidence** (`stat`, 2026-12-09; owners real, unsandboxed):
  - `/home/<USER>/docker-compose/immich-app/.env` — `664 <USER>:<USER>`
    (group-writable, world-readable); contains `DB_PASSWORD` (see M9).
  - `/home/<USER>/docker-compose/pihole/docker-compose.yml` — `664`;
    `FTLCONF_webserver_api_password` is a **literal value in the file**
    (not a `${VAR}` reference; length-class only: 28 chars, lower+special).
    All live compose files are `664`.
  - `/home/<USER>/docker-compose/immich-app/library/backups/*.sql.gz` —
    14 files, `644 root:root`, ~18.7 MB each (full Immich DB dumps:
    users, password hashes, photo metadata). Parent dirs `755`.
  - `/home/<USER>/docker-compose/uptime-kuma/data/kuma.db`,
    `kuma.db-wal`, `kuma.db-shm`, and **`kuma.db.bak-pre-reset`** — all
    `644` (live compose sets `UMASK=0022`,
    `uptime-kuma/docker-compose.yml:12`). The `.bak-pre-reset` file is the
    leftover from `docs/runbooks/kuma-password-reset.md` step 3, whose
    step 5 ("protect it or delete it") was not completed.
  - Repo working tree: `compose/cloudflared-config.yml` (rendered, real
    domain + tunnel ID) — `664 <USER>:<USER>`. (Repo `compose/.env` is correctly
    `600`; `tunnel-credentials.json` correctly `600` uid `65532`.)
  - Contrast (good): `~/.cloudflared/` `700`, creds `400`, `cert.pem` `600`;
    Pi-hole `tls.pem` `600`; SSH keys `600`.
- **Impact**: Any local account or process (including a compromised
  container that gains host-path access, a rogue local user, or malware
  running as an unprivileged user) can read the Postgres password, the
  Pi-hole admin password, every Immich DB dump (offline cracking of user
  password hashes at leisure), and the Kuma DB including its password
  hash — plus the pre-reset Kuma DB whose hash may still be valid if the
  reset password was later reused/unchanged elsewhere. World-readable
  backups also defeat the purpose of encrypting the off-site copy.
- **Concrete fix**:
  ```bash
  chmod 600 /home/<USER>/docker-compose/immich-app/.env \
            /home/<USER>/docker-compose/pihole/docker-compose.yml \
            /home/<USER>/docker-compose/immich-app/docker-compose.yml \
            /home/<USER>/docker-compose/uptime-kuma/docker-compose.yml \
            /home/<USER>/git/hub/aawc/home-server/compose/cloudflared-config.yml
  chmod 600 /home/<USER>/docker-compose/uptime-kuma/data/kuma.db*   # after setting UMASK=0077 (below)
  rm /home/<USER>/docker-compose/uptime-kuma/data/kuma.db.bak-pre-reset   # once reset is confirmed working
  sudo chmod 600 /home/<USER>/docker-compose/immich-app/library/backups/*.sql.gz  # root-owned: sudo or docker exec
  sudo chmod 750 /home/<USER>/docker-compose/immich-app/library/backups
  ```
  Set `UMASK=0077` in the live Kuma compose (and add it to repo compose
  `uptime-kuma.environment`) so recreated DB files stay `600`. For future
  Immich dumps, fix at the source if possible (container umask) or add a
  `chmod` step to the dump/backup job — a one-off `chmod` will regress on
  tomorrow's dump. Move the Pi-hole password out of the compose file into
  a `600` env file referenced by `env_file:` (M9 rotation at the same time).
- **Effort/risk**: Trivial, low risk (root-run containers ignore mode bits
  for their own files; the operator account owns the rest). Root-owned
  dumps need one `sudo` command. Verify Kuma/Immich still healthy after.

### H3. Live containers run unhardened on a flat network; Redis has no auth; ML receives the DB password

- **Evidence** (`docker inspect`, redacted env keys only, 2026-12-09):
  - `immich_server`, `immich_machine_learning`, `immich_postgres`,
    `immich_redis`, `uptime-kuma`, `pihole`: `user=''` (root default),
    `CapDrop=None`, `ReadonlyRootfs=False`, `SecurityOpt=None`,
    `PidsLimit=None`, `Memory=0`, `NanoCpus=0`. Only `cloudflared` has
    hardening (see Strengths). Log config `{}` (unbounded `json-file`) on
    all except `uptime-kuma`/`cloudflared` (10m×3).
  - Networks: `immich_default` contains `cloudflared`,
    `immich_machine_learning`, `immich_redis`, `immich_server`,
    `immich_postgres` — the internet-facing tunnel container can reach
    Postgres (5432) and Redis (6379) directly. Repo's internal
    `immich_backend` network does not exist live (`docker network inspect`
    → not found). Kuma is on `uptime-kuma_kuma_network`, not the repo's
    `uptime-kuma_default` (which currently contains only `cloudflared`;
    `cloudflared` is manually attached to both — see M6).
  - `immich_redis`: env keys only `PATH`, `VALKEY_VERSION`; cmd
    `valkey-server` with no `--requirepass` — **unauthenticated Redis**,
    reachable from every container on `immich_default`. (Repo compose
    requires a password but puts it in argv — M7.)
  - `immich_machine_learning` env keys include `DB_PASSWORD`,
    `DB_USERNAME`, `DB_DATABASE_NAME`, `UPLOAD_LOCATION` (live compose
    gives both Immich services the same `env_file: .env`) — the ML
    container does not need DB credentials.
  - `pihole` live `cap_add: [CAP_NET_ADMIN, CAP_SYS_NICE, CAP_SYS_TIME]`
    (repo: `NET_BIND_SERVICE, CHOWN, SETUID, SETGID` — different set,
    neither verified against the running v6 image's actual needs).
  - No `/dev/dri` device on live `immich_server` (repo adds it `:99-100`);
    ML has no GPU reservation live (repo correctly removed the NVIDIA
    reservation).
- **Impact**: Compromise of any one container (most plausibly the
  internet-facing `cloudflared` or the ML parser processing untrusted
  photo/video files) gives root-in-container with default capabilities,
  unbounded resources (fork/memory DoS on a single-disk host), unbounded
  logs (disk-fill), and direct network reachability to the database and
  an unauthenticated Redis. This is prior H5/M1, closed in the repo file
  but entirely open live.
- **Concrete fix**: Apply the repo hardening to the *live* compose files
  service-by-service, testing health after each: `cap_drop: [ALL]` +
  minimal `cap_add`, `security_opt: [no-new-privileges:true]`,
  `deploy.resources.limits` (pids/memory/cpus), `logging` 10m×3,
  `restart: unless-stopped`. Split env files: ML gets no `DB_*` vars.
  Enable Redis auth (`--requirepass` via env-file/secret, not argv where
  the image allows; at minimum match repo). Create `immich_backend`
  (`internal: true`), move `immich_postgres`/`immich_redis`/
  `immich_machine_learning` onto it, keep only `immich_server` +
  `cloudflared` on `immich_default` — this is a network migration:
  recreate Immich services in a window and verify tunnel + uploads.
  `read_only: true` per-service only after testing (Immich/ML/Pi-hole
  write to their data volumes and `/tmp` — add `tmpfs` where needed;
  `cloudflared` already proves the pattern).
- **Effort/risk**: Medium effort. Caps/limits/logging = low risk.
  Network segmentation + Redis auth = medium risk (breaks Immich↔DB/Redis
  wiring if done wrong; do it with the C1 migration, not ad-hoc).

### H4. `docker-autoupdate` runs as root trusting labels and user-writable paths, with silent failure modes — do not install as-is

- **Evidence** (`scripts/docker-autoupdate.sh`, `systemd/docker-autoupdate.service`):
  - Service has **no `User=`** (runs as root), **no hardening at all**
    (no `NoNewPrivileges`, `ProtectSystem`, `PrivateTmp`,
    `CapabilityBoundingSet` — contrast `restic-immich.service:53-55`,
    `smartctl-check.service:39+`). `ExecStart=/usr/local/bin/docker-autoupdate.sh`
    (`service:9`) is a *copy* of the repo script — repo updates do not
    propagate; drift between repo and installed copy is undetectable.
  - Discovery trusts labels verbatim (`script:28-30`): `working_dir`,
    `config_files`, `service` are interpolated unvalidated into
    `docker compose --project-directory "$workdir" -f "$config" pull $services`
    / `up -d --no-deps $services` (`:47,50`) as root. `$services` is
    intentionally word-split (`SC2086` disabled) — a crafted service label
    containing spaces injects extra compose flags. Missing labels yield
    the literal string `<no value>` as a path. `config_files` with
    multiple `-f` files (comma-separated label) breaks the single `-f`.
    The compose files it will execute as root live in user-writable dirs
    (`/home/<USER>/docker-compose/…`, `775`/`664`) — anyone/anything that
    can write those files or create a labelled container gets root code
    execution at 04:00. (The operator is already sudo+docker, so this is
    a boundary-hardening issue, not a claim of instant privilege gain —
    but a compromised unprivileged process that can write the compose
    file or talk to Docker crosses it.)
  - Lock (`script:17-19`): predictable `/tmp/docker-autoupdate.lock`,
    `touch` + `exec 9<… || true` + `flock -n 9 || exit 0`. If the lock
    file cannot be opened (e.g. pre-created by another user with hostile
    perms/symlink in sticky `/tmp`), the `exec` redirection failure path
    is fragile in bash and `flock` on a bad fd exits the script as
    "another run in progress" — a silent no-op reported to systemd as
    success. Contention also exits `0` with no retry/alert: a missed day
    is indistinguishable from a successful no-op day.
  - Failure masking: if Docker is down, every `docker inspect` fails,
    the loop `continue`s, `PROJECT_SERVICES` is empty, and the script
    prints "nothing to do" and **exits 0** (`:38-41`). A missing/renamed
    target container is likewise skipped silently (`:24-27`). If the
    second project fails mid-loop, `set -e` aborts with the first project
    already recreated — partial update, no rollback, no notification.
  - No post-update verification: after `up -d` the script echoes "done"
    (`:53`) without checking container health, the Immich ping endpoint,
    or tunnel reachability. A crash-looping Immich is a successful unit.
  - No allowlist: `TARGETS` (`:13`) is the only gate; any container
    *named* `immich_server` with attacker labels is trusted.
- **Impact**: When installed, this is a daily root cron job whose inputs
  (labels, compose files, image tags) are all mutable by less-privileged
  principals, whose failures are silent (exit 0 on daemon-down/contention/
  missing targets), and whose success is unverified (no health gate, no
  alert). Combined with C2, a bad or malicious image pull is deployed
  unattended and nobody is told.
- **Concrete fix** (repo change, before install):
  1. Run as the docker-group operator instead of root where possible:
     `User=<operator>` + `SupplementaryGroups=docker` in the service
     (the script already works as the docker user per its lock comment).
     If root is retained, add the full hardening block from
     `restic-immich.service` (`NoNewPrivileges`, `PrivateTmp`,
     `ProtectSystem=strict`, `ReadWritePaths=` only the lock dir) and
     install the script with a checksum/symlink from the repo instead of
     a copy (`ln -s` or a `systemd` `ExecStart` pointing at the repo path
     owned by the operator — then repo updates *are* the installed code,
     reviewed by git).
  2. Validate before executing: reject empty/`<no value>` labels; require
     `workdir`/`config` to match an allowlist
     (`/home/<USER>/docker-compose/immich-app`,
     `/home/<USER>/docker-compose/uptime-kuma`); require service names
     to match `^[a-z0-9_-]+$` and to be in the known set
     (`immich-server`, `immich-machine-learning`, `uptime-kuma`); pass
     services as a bash array (`"${services[@]}"`), never word-split.
  3. Fail loudly: daemon-down / zero targets found / any pull/up failure
     ⇒ exit non-zero + ping an external dead-man URL
     (`HEALTHCHECKS_URL` pattern already used in `restic-immich.service:44`);
     add `OnFailure=` in the timer/service. Contention ⇒ exit non-zero
     (or `flock -w 300` wait) so systemd retries/alerts.
  4. Verify after recreate: wait up to ~5 min for
     `immich_server`/`uptime-kuma` health (`docker inspect
     .State.Health.Status` == `healthy`) and `curl -fsS
     http://<SERVER_LAN_IP>:2283/api/server/ping`; on failure exit
     non-zero + alert (rollback itself stays manual per runbook).
  5. Lock hardening: use `flock -n /run/docker-autoupdate.lock -c …`
     style via systemd `LockFile=`/`ExecStart` fd, or
     `install -m 600` a root-owned lock file in a root-owned dir
     (`/var/lock/`) instead of predictable `/tmp` with `touch`.
- **Effort/risk**: Small-medium repo edit + service edit; low risk.
  Testing = manual run as the service user (already proven manually
  2026-12-09). This is a *pre-install* gate: effort now is far cheaper
  than after the timer is live.

---

## Medium

### M1. Live Pi-hole posture contradicts the repo: `:80` published, `dnssec=false`, `privacyLevel=0`, plain upstreams

- **Evidence**: Live `pihole` publishes `80/tcp` on `0.0.0.0`+`[::]`
  (`docker ps`; `pihole/docker-compose.yml:14`) — repo removed `:80`
  (`compose.yaml:251-255`, HTTPS-only). Live `/etc/pihole/pihole.toml`
  (read-only grep): `dnssec = false` (line 162), `privacylevel = 0`
  (line 1376 — full client-IP logging; repo sets
  `FTLCONF_misc_privacyLevel=${PIHOLE_PRIVACY_LEVEL:-1}` `:241`),
  `maxDBdays = 91` (line 816 — 91 days of household DNS history;
  repo compose sets no `maxDBdays` at all), `revServers = []` (good).
  Live upstreams are plain `1.1.1.1;8.8.8.8` over UDP/53
  (`pihole/docker-compose.yml:28`; repo example prefers Quad9/Unbound
  and warns plain is interim, `.env.example:54-55`).
- **Impact**: Cleartext admin/API on the LAN (compounds H1); every LAN
  client's DNS queries are visible to the ISP/on-path observers and
  spoofable (no DNSSEC validation, no encrypted transport); full-IP
  query logs retained 91 days on a single disk increase the sensitivity
  of the FTL DB (which is also outside any installed backup — M4).
  Prior F3/M6 residuals, live only.
- **Concrete fix**: In live Pi-hole settings (persisted in `pihole.toml`):
  set `dns.privacyLevel=1` (or 2), `dns.dnssec=true` after confirming
  upstreams support it, choose upstreams per Design 002 §4.7 (local
  Unbound preferred; else DoT/DoH proxy; plain only as documented
  interim), set `database.maxDBdays` deliberately (e.g. 30–91) and mirror
  it in repo compose as `FTLCONF_misc_maxDBdays`. Drop the `:80` publish
  live (H1 edit). Verify with `scripts/verify-lan-dns.sh` from a LAN client.
- **Effort/risk**: Small; low risk (DNSSEC `allow-unsigned` semantics —
  test resolution after enabling; rollback is one setting).

### M2. Placeholder `CHANGEME…` secrets satisfy `${VAR:?}` — fail-open via template copy

- **Evidence**: Repo `compose/.env` secrets are all template placeholders
  (length/class verified, values not printed); rendered config contains
  7 `CHANGEME` strings and `docker compose config -q` passes. CI
  (`security.yml:27-31`) renders the *template* env (sed only IP/path)
  and passes — by design for syntax validation, but it also proves a
  template-filled `.env` is a "valid" deployment env. Empty values do
  fail (verified), so prior H1 is half-closed.
- **Impact**: An operator (or a future agent) who copies
  `.env.example` → `.env`, fills only network values, and runs
  `docker compose up` (per guide Phase 3) starts Postgres/Redis/JWT/
  Pi-hole with *known, public* passwords from the tracked template.
  The `${VAR:?}` guard gives false confidence.
- **Concrete fix**: Add a pre-flight guard that rejects placeholders,
  e.g. in CI and in the guide's Phase 1.2: 
  `grep -E 'CHANGEME' compose/.env && echo "replace all CHANGEME values" && exit 1`
  before any `up`. Stronger: make secrets that long by construction —
  generate with `openssl rand -base64 32` into a `600` file *outside*
  the template flow, and document that `.env` must never contain
  `CHANGEME` at deploy time. CI's compose-config job should keep using
  the template (it has no secrets) but assert the rendered config is
  only used for `-q` validation, never deployed.
- **Effort/risk**: Trivial; zero risk. (Repo-only change + one guide line.)

### M3. Firewall persistence unit is broken as shipped and dangerous with defaults; not installed

- **Evidence**: `systemd/firewall-pihole.service:18`
  `ExecStart=/home/serveradmin/home-server/scripts/firewall-pihole.sh --apply`
  — wrong operator path on this host (guide §5.8:590-597 acknowledges a
  drop-in is needed, but the install steps `:583-587` enable the unit
  *before* that edit). `:21` `Environment=LAN_SUBNET=192.168.1.0/24` and
  `scripts/firewall-pihole.sh:27` default to `192.168.1.0/24`, which is
  **not** this host's LAN subnet (live subnet observed via `ss` differs;
  value redacted). Guide §702-713 lists the three places to change it,
  but Phase 5.8 install steps do not. Unit not installed live
  (`systemctl` — not found); current `DOCKER-USER` state unverifiable
  without root. Script positives: dry-run default, `--remove` added,
  source-subnet-only matching (prior `-i eth0` bug gone), ports include
  53/80/443/2283/3001 (`firewall-pihole.sh:31` — `:80` rule is moot once
  M1 drops the publish, harmless otherwise).
- **Impact**: Two failure modes: (a) installed verbatim ⇒ service fails
  (path not found), operator believes LAN restriction is active when it
  is not (compounds H1); (b) path fixed but subnet left at default ⇒
  `DOCKER-USER` ACCEPT only `192.168.1.0/24`, DROP everything else on
  53/443/2283/3001 — i.e. a self-inflicted LAN-wide DNS/service outage
  for the real subnet. Partial application is also possible: an invalid
  `LAN_SUBNET` fails mid-loop under `set -e`, leaving a half-written chain.
- **Concrete fix**: Ship the unit with a placeholder path
  (`/home/<USER>/home-server/scripts/firewall-pihole.sh`) and *no*
  default subnet (require `Environment=LAN_SUBNET=<LAN_SUBNET>` via
  drop-in, fail if unset — mirror the `${VAR:?}` pattern in the script:
  `LAN_SUBNET="${LAN_SUBNET:?set LAN_SUBNET to your LAN CIDR}"` with the
  dry-run printing the required value). Validate CIDR format before
  touching iptables. Reorder guide §5.8: edit path+subnet *first*, then
  `enable --now`, then verify `iptables -L DOCKER-USER` from a LAN client
  (test that a non-LAN source is dropped and LAN DNS still resolves).
  Install only together with H1 (binds are the primary control;
  `DOCKER-USER` is defense in depth).
- **Effort/risk**: Small repo edit; install needs sudo + a LAN test
  client. Risk is the outage mode above — mitigate by applying rules
  manually first (`--apply` with correct subnet), verifying, *then*
  enabling the unit.

### M4. Restic/upgrade/DR docs assume the repo layout, not the live layout — a by-the-book install backs up the wrong (empty) directories

- **Evidence**:
  - `systemd/restic-immich.service:31-41` backs up
    `${IMMICH_DATA_DIR}/{library,upload,profile,backups,pihole/etc,uptime-kuma}`
    and pre-checks `${IMMICH_DATA_DIR}/backups/*.sql.gz`. Live layout:
    dumps are in `…/immich-app/library/backups/*.sql.gz` (under the
    `UPLOAD_LOCATION` root, which itself contains `upload/`, `profile/`,
    `backups/` — backing up `library` *and* `upload`/`profile` duplicates
    or misses depending on `IMMICH_DATA_DIR`); Pi-hole config is
    `…/pihole/etc-pihole/` (not `pihole/etc`); Kuma data is
    `…/uptime-kuma/data/` (not `immich-data/uptime-kuma`). Repo scaffold
    `/home/<USER>/immich-data/{backups,library,…}` is empty — installed
    verbatim with the guide's example `IMMICH_DATA_DIR` (§5.2:519), the
    `gzip -t` pre-check finds no dump (service fails — loud, good) or,
    if a stray dump appears, restic backs up empty scaffold dirs while
    reporting success (silent, bad).
  - `docs/disaster-recovery.md` repeatedly uses `sudo -E restic …`
    (`:36,38,83,124`) — the exact `-E` pattern `SETUP-GUIDE.md:538-540`
    warns against — and references a phantom `/etc/restic/password`
    file (`:19,141-143,175`) that the service design does not use
    (password is `RESTIC_PASSWORD` in `b2.env`). Scenario 1 hardcodes
    `psql -U postgres -d immich` (`:43`) and `curl http://localhost:2283`
    (`:48`) — wrong usernames under repo env vars, wrong host under
    LAN-IP binds.
  - `docs/upgrade-procedure.md:29-50` gates upgrades on
    `restic-immich.timer` status — a timer that does not exist live (C2).
  - Tunnel credentials are (correctly) excluded from restic scope
    (DR `:58`, offline checklist `:225` unchecked) — but the only other
    copy is `~/.cloudflared/` on the same disk (M6), and the
    `restic-backup` user cannot read the `65532:600` repo copy, so even
    adding it to scope would fail without a perms redesign.
- **Impact**: Phase 5 completed "by the book" produces green timers
  backing up empty directories, discovered only during a real restore.
  DR executed verbatim restores into the wrong paths with the wrong DB
  user. This converts C2's missing backup into a false-confidence backup.
- **Concrete fix**: Rewrite the path lists against the *live* layout
  (or complete the C1 migration first, then the repo paths become true):
  restic scope = live `library/` (which contains upload/profile/backups),
  live `postgres/` *excluded* in favour of dumps (documented), live
  `etc-pihole/`, live Kuma `data/`, plus rendered
  `cloudflared-config.yml` (not the credentials JSON — keep that offline
  per DR checklist, and tick the checklist). Fix the `ExecStartPre`
  glob to the real dump dir. Replace every `sudo -E restic` in DR with
  `sudo -u restic-backup env …` / `EnvironmentFile`-based invocation
  consistent with the service, delete `/etc/restic/password` references,
  and parameterise the psql user/db from `.env`. Add a post-install
  verification step: `restic snapshots` + restore one dump to a temp dir
  + `gzip -t` + `restic check` before enabling timers.
- **Effort/risk**: Medium (docs + one unit path list). Low risk — no
  live change until Phase 5 install, which is gated on C2 anyway.

### M5. Runbooks/guide teach unsafe secret handling that contradicts the hardened units

- **Evidence**:
  - `docs/runbooks/backup-failed.md:24` prescribes
    `sudo -u restic-backup restic unlock` — the exact operation prior H6
    removed from the service (`--retry-lock` instead) because unlocking a
    live backup's lock risks corruption. Also references
    `/etc/restic/password` (M4) and advises ensuring the backup key "has
    Delete permission" (`:28` table) without the Object Lock caveat.
  - `docs/SETUP-GUIDE.md:534` `sudo -u restic-backup
    RESTIC_PASSWORD=<your-RESTIC_PASSWORD> restic init` — password in
    argv (visible in `ps`, saved in shell history). Same pattern in
    `docs/secret-rotation.md:34` (`export RESTIC_PASSWORD=…`) and
    `sudo -E restic snapshots` (`:60`).
  - `docs/runbooks/kuma-password-reset.md:21,31,42`: temp password
    `echo`ed to terminal scrollback, passed as `-e NEWPW=` to
    `docker run`/`docker exec` (visible via `docker inspect`/`/proc`
    for the container's life), and the pre-reset DB backup it creates
    is the live `644` artifact in H2.
- **Impact**: Operators following runbooks during incidents (stressed,
  copying from docs) leak the restic/Kuma credentials into history,
  process listings, and terminal logs — and may `unlock` a running
  backup. Incident-time docs are precisely where unsafe shortcuts do
  lasting damage.
- **Concrete fix**: backup-failed runbook: replace unlock advice with
  "check `systemctl status`/`journalctl`; if a stale lock from a dead
  run, wait for `--retry-lock` or stop the service first, then
  `restic unlock` only with no backup running — never while active".
  Guide/rotation: use `restic init` with the password from the `600`
  env file (`sudo -u restic-backup env $(cat …)` is still argv — prefer
  `RESTIC_PASSWORD_FILE` where supported, or a one-off systemd-run /
  `sudoedit`-then-`EnvironmentFile` flow; at minimum warn "this puts
  the password in shell history — clear with `history -c` / use
  `set +H` + leading-space trick" and never `-E`). Kuma runbook: read
  the temp password from a `600` file or stdin (`docker run -i` +
  `process.stdin`), do not `echo` it, and add a mandatory final step
  `chmod 600` + delete/protect the `.bak-pre-reset` file (or write the
  backup outside the data dir with `600`).
- **Effort/risk**: Trivial docs edits; zero risk. Do together with H2 cleanup.

### M6. `cloudflared` image is two years stale; tunnel credentials exist in two copies, one unreadable by the backup user; extra network attachment is undocumented

- **Evidence**:
  - Live + repo image `cloudflare/cloudflared:2024.12.0`
    (`compose.yaml:37` — comment still says "Not yet deployed live",
    stale since 2026-12-09 deployment). `docker images` shows this tag
    created ~24 months ago; a newer `cloudflare/cloudflared:latest`
    image (~5 days old) sits unused on the host. No digest pin for
    cloudflared in repo (tag-only, unlike every other service).
  - Two credential copies: repo `compose/tunnel-credentials.json`
    (`600`, uid `65532`) and `/home/<USER>/.cloudflared/<tunnel-id>.json`
    (`400`, operator-owned) plus `cert.pem` (`600`). Rotation/revocation
    must update both; DR offline checklist for the JSON is unchecked.
  - Live `cloudflared` networks: `immich_default`, `uptime-kuma_default`,
    **and** `uptime-kuma_kuma_network` (`docker inspect`). Repo compose
    lists only the first two (`:48-50`) and expects Kuma on
    `uptime-kuma_default`. Live Kuma is on `kuma_network`
    (`uptime-kuma/docker-compose.yml:13-14,27-29`), so tunnel→Kuma works
    only via the manual third attachment. Recreating either container
    from its compose file alone breaks `status.<DOMAIN>` routing.
  - Rendered ingress (`compose/cloudflared-config.yml`, redacted):
    `photos.<DOMAIN> → http://immich_server:2283`,
    `status.<DOMAIN> → http://uptime-kuma:3001`, catch-all `404` — correct
    targets, fragile network precondition.
- **Impact**: A 2024 tunnel client misses two years of fixes (the tunnel
  is the *only* remote-access path). Credential duplication invites
  stale-copy confusion during rotation (revoke in dashboard, forget one
  copy, tunnel down — or vice versa). The undocumented network
  attachment is a silent single point of failure for remote monitoring.
- **Concrete fix**: Pin a current `cloudflared` release by digest in
  repo compose (verify tag exists first, per the existing comment),
  recreate `cloudflared` in a window, verify both hostnames + Access
  redirect. Decide the Kuma network story in the C1 migration (either
  Kuma joins `uptime-kuma_default` per repo, or repo compose gains the
  `kuma_network` attachment with a comment) — document whichever is
  chosen in both files. Designate ONE credentials copy as canonical
  (repo `compose/`, `65532:600`), delete or offline-archive the
  `~/.cloudflared/` copy after verifying the tunnel runs without it,
  and tick the DR offline checklist (password-manager copy). If restic
  must back up the canonical copy, solve the `restic-backup`-cannot-read
  `65532:600` problem explicitly (group-read `65532:restic-backup 640`
  with a comment, or a root `ExecStartPre` copy step) — do not silently
  widen to `644`.
- **Effort/risk**: Small-medium. Image bump = low risk (tunnel reconnects
  in seconds; test both hostnames). Network/credential consolidation =
  medium, do with C1.

### M7. Residual secrets-in-env/argv (repo Redis, SMART token, import key)

- **Evidence**:
  - Repo `compose.yaml:199` `valkey-server --requirepass ${REDIS_PASSWORD}`
    and `:205` healthcheck `valkey-cli -a ${REDIS_PASSWORD}` — password
    in container argv, visible in `ps`/`docker inspect` (comment at
    `:197-198` acknowledges; prior H2). All other secrets
    (`DB_PASSWORD`, `JWT_SECRET`, `FTLCONF_webserver_api_password`,
    `POSTGRES_PASSWORD`) are env vars, inspectable by anyone with
    Docker access (operator is in `docker`+`sudo` groups — root-equivalent;
    documented nowhere as a trust boundary).
  - `systemd/smartctl-check.service:20-31`: push token is expanded by
    systemd into the `bash -c` argument (`curl http://…/api/push/${TOKEN}…`)
    — visible in `/proc/<pid>/cmdline` to all local users while running,
    bypassing the `600` env file. (Prior M4's "fails loudly" half is
    fixed; the token-in-URL/cmdline half is not.)
  - `scripts/import-google-takeout.sh`: `--api-key "$IMMICH_API_KEY"`
    in argv (comment acknowledges, M7 prior); `immich-go` resolved from
    `PATH` unpinned/unverified (comment advises pinning, code does not
    enforce). HTTPS default URL *is* fixed.
  - Live: Pi-hole password is env-inspectable *and* literal in a `664`
    file (H2/M9); ML container receives `DB_PASSWORD` (H3).
- **Impact**: Local-only disclosure (needs local/Docker access, which is
  already highly privileged on this host) — hence Medium, not High.
  The realistic attacker is a compromised container or a lesser local
  process reading host `/proc` or `docker inspect` output. SMART push
  token abuse is limited to fake up/down pushes.
- **Concrete fix**: Redis: use a `600` env/secret file with the image's
  supported mechanism (Valkey `--requirepass` via config file
  `requirepass` directive mounted `:ro`, or `REDIS_PASSWORD_FILE`-style
  entrypoint support — verify against `valkey:9` docs; healthcheck via
  `valkey-cli ping` with auth from the same file, or `CMD-SHELL` reading
  the file). SMART: pass the token via a `600` file read inside the
  script (`curl --data` / header from file, or push URL built in bash
  from a file *after* exec so argv never contains it — e.g.
  `TOKEN=$(cat /etc/default/smartctl-check.token)` inside the `bash -c`
  body with systemd passing only the file path). Import script: read
  the API key from a `600` file/env-file (`--api-key` alternatives in
  immich-go if available), and enforce a pinned `immich-go` binary +
  SHA256 check at script start. Document the Docker-group trust
  boundary in `SECURITY.md` ("anyone who can run `docker inspect` can
  read container env secrets; restrict group membership accordingly").
- **Effort/risk**: Small-medium; low risk (each is a localised change;
  test Redis auth + SMART push after).

### M8. CI/supply-chain gaps: major-tag pinning, no vuln scanning, stale pre-commit pins, Docker Dependabot unverified

- **Evidence**:
  - Action pinning is by major tag only and inconsistent:
    `security.yml` uses `actions/checkout@v7` + `gitleaks/gitleaks-action@v3`,
    while `auto-release.yml:20` and `pages-sync.yml:19,26` still use
    `actions/checkout@v4`. No SHA pinning anywhere (`grep uses:`).
    Dependabot *does* bump these (git log: PR #1 checkout-7, PR #2
    gitleaks-action-3 merged) — for `github-actions` only.
  - No vulnerability/SBOM scanning: no Trivy/Grype/OSV step in any
    workflow; `security.yml` is gitleaks + `compose config -q` +
    `bash -n` only. No `shellcheck` (not installed on host either;
    scripts carry intentional `SC2086` disables that CI never checks).
  - `.pre-commit-config.yaml` pins `gitleaks v8.21.2` and
    `pre-commit-hooks v4.6.0` (both old); Dependabot has no
    `pre-commit` ecosystem entry, so they will not be bumped.
  - `.github/dependabot.yml` configures `docker` weekly for `/compose`,
    but there is **no evidence in git history of a Docker Dependabot PR**
    (only github-actions PRs), and digest-pinned images in
    `compose.yaml` are exactly the case Dependabot Docker handles
    worst. Meanwhile the *live* floating tags (`:v3`, `:2`, `:latest`)
    moved on 2026-12-09 with no PR, no review, and no repo pin update —
    the auto-update path (C2) bypasses Dependabot entirely.
  - `auto-release.yml` (`contents: write`) tags/releases on every push
    to `main`; `pages-sync.yml` (`contents: write`) force-mirrors `main`
    to `gh-pages`. Permissions are scoped per-workflow (good), but there
    is no `concurrency:` guard and no environment protection.
- **Impact**: A compromised/moved major tag (`@v4`, `@v3`) executes in CI
  with `contents: write` on two workflows. Vulnerable base images in the
  digest pins are never scanned. The update story has two unreconciled
  halves (Dependabot PRs for a file that is not deployed; silent daily
  pulls for the deployment that is), so "reviewed updates" is currently
  true of neither path.
- **Concrete fix**: Pin all actions by full SHA (Dependabot
  `github-actions` keeps them current; enable it for `pre-commit` too
  and bump the two pre-commit pins). Add a vuln scan job (e.g. Trivy
  `image` scan of the pinned digests from `compose.yaml`, or
  `docker compose` + `trivy fs`) and `shellcheck` to `security.yml`.
  Verify Docker Dependabot actually opens PRs for `compose.yaml`
  digest pins (check GitHub UI / Dependabot insights; if unsupported,
  switch the pin-bump to a scheduled workflow script and say so in
  `dependabot.yml` comments). Reconcile with C2: either auto-update
  proposes pin PRs instead of pulling silently, or the runbook states
  plainly that Immich/Kuma patch updates are unreviewed by design.
  Add `concurrency: group: ${{ github.workflow }}` to both write workflows.
- **Effort/risk**: Small CI edits; low risk (SHA pinning needs the
  correct SHAs — Dependabot will maintain them). No live impact.

### M9. Weak live Postgres password (9 chars) and Pi-hole password stored as a literal

- **Evidence**: Live `/home/<USER>/docker-compose/immich-app/.env`
  `DB_PASSWORD` length-class only: **9 chars**, 3 character classes
  (upper/lower/digit, no special) — verified twice (sandboxed +
  unsandboxed). It differs from the repo template value (which is a
  placeholder, M2). Live Pi-hole admin password: literal in
  `pihole/docker-compose.yml:25` (28 chars, lower+special — length is
  fine, placement is not, H2), in a `664` file, and *different* from the
  repo `.env` placeholder. Repo compose correctly uses
  `${WEBPASSWORD:?}` (`compose.yaml:234`) — live does not follow it.
- **Impact**: The Postgres password protects the entire Immich database
  and is brute-forceable offline *if* an attacker obtains the DB or a
  dump (H2 makes dumps world-readable, compounding this). Online
  guessing is limited (Postgres is not host-published), hence Medium.
  The Pi-hole literal means rotating the password requires editing a
  world-readable compose file, and the value also sits in container env
  (inspectable) — two copies to rotate, one of them `664`.
- **Concrete fix**: Rotate both as one operation: generate
  `openssl rand -base64 32` values; set Postgres password via the live
  `.env` (now `600`, H2) + `ALTER USER` / container recreate per
  Immich's supported procedure (test with a dump first — C2 gate);
  move Pi-hole password to a `600` `env_file` (`FTLCONF_webserver_api_password`
  via file, compose references the file not the value); update the
  password manager + DR offline checklist. Record only the *rotation
  date* in `DECISIONS.md`, never the values.
- **Effort/risk**: Medium (DB password rotation touches Immich/Postgres
  wiring — rehearse, window required). Pi-hole move = small, low risk.

### M10. Monitoring/alerting SPOF remains live: no external dead-man switch installed, timers absent

- **Evidence**: `systemctl list-timers --all` shows only stock timers
  (apt, sysstat, fwupd, …) — no `restic-immich`, `smartctl-check`,
  `restic-check-monthly`, `firewall-pihole`, or `docker-autoupdate`
  units exist on the host. Repo units support an external dead-man
  (`HEALTHCHECKS_URL` in `restic-b2.env.example`, `ExecStartPost`/
  `ExecStopPost` in `restic-immich.service:44-45`) but it is optional
  and unconfigured (no `/etc/restic/b2.env` on host). Kuma monitors run
  on the same host/disk they monitor (prior M5); a dead host kills the
  notifier. `docker-autoupdate` has no failure ping (H4).
- **Impact**: Backup failures, SMART failures, tunnel death, and
  auto-update failures are all silent until a human opens the UI —
  which, for `status.<DOMAIN>`, requires the host/tunnel to be up.
  Combined with C2's 7-day prune retention, an unnoticed backup failure
  can age out good snapshots.
- **Concrete fix**: When Phase 5 is installed (C2/M4), set
  `HEALTHCHECKS_URL` to an external dead-man service for restic success
  *and* failure (`/fail` path already wired), add a host-liveness ping
  (same service, separate check) from a timer, and add the autoupdate
  failure ping (H4). Keep Kuma for LAN detail; treat the external
  service as the "host is alive and backing up" signal. Document the
  check URLs' secrecy (they are bearer tokens — `600` env files only).
- **Effort/risk**: Small once Phase 5 lands; needs an external account
  (free tier suffices) — user decision on provider.

---

## Low

### L1. Public-repo fingerprinting residual (prior M8, mostly accepted)

- **Evidence**: No real LAN IP/domain/operator username in tracked files
  (verified scan, Strengths). Residuals: `docs/design/001…:33-40` §2.1
  still lists exact OS/kernel, RAM/swap, disk sizes, `/dev/dri/renderD128`,
  Wi-Fi-down state, `tailscaled`; `docs/SETUP-GUIDE.md:75,226,519,590-591`
  and `systemd/firewall-pihole.service:18` use the example username
  `serveradmin` (a placeholder, but a concrete username in tracked
  files, against `AGENTS.md` §1's `<USER>` placeholder rule — M3 fixes
  the service file instance); `LICENSE` copyright holder name (explicit
  accepted exception, `DECISIONS.md:147-163`); git author identity in
  commit history (inherent to a public repo); `site/_config.yml:4`
  repository handle. `.env.example` TZ is now `UTC` (prior
  `America/Los_Angeles` claim is closed).
- **Impact**: Low. Fingerprinting aids targeted attacks marginally;
  the host's real identifiers (IP, domain, account name) are not exposed.
- **Fix**: Replace `serveradmin` with `<USER>` everywhere (M3 covers the
  service file); optionally generalise Design 001 §2.1 hardware rows
  ("~16 GiB RAM", "single-disk ext4") in a docs-only commit. Keep the
  LICENSE exception as decided.
- **Effort/risk**: Trivial; zero risk.

### L2. Repo compose runtime is untested except for `cloudflared`

- **Evidence**: Only `cloudflared` runs from repo compose live (labels).
  Repo `immich_server` healthcheck uses `wget --spider` (`compose.yaml:114`)
  — live upstream image uses its own `immich-healthcheck` script; whether
  `wget` exists in the pinned image is unverified. Repo
  `immich_machine_learning` has **no healthcheck** (live image provides
  `python3 healthcheck.py`). CI validates only `config -q` (syntax), never
  runtime. `deploy.resources` limits verified honored for `cloudflared`
  only (prior L7 mostly closed empirically).
- **Impact**: Low today (repo compose is not deployed, C1); becomes
  Medium the moment someone deploys it — unhealthy-but-running or
  healthy-but-unchecked services, `depends_on: service_healthy` waiting
  on a healthcheck that may never pass.
- **Fix**: During the C1 migration, test each repo healthcheck against
  the pinned images (`docker exec … wget …` / add ML healthcheck
  mirroring upstream `healthcheck.py`); record results in the migration
  commit. Until then, label repo healthchecks "untested" in a comment.
- **Effort/risk**: Small, during migration window only.

### L3. Audit script still prints hostname and guesses the target IP

- **Evidence**: `scripts/audit-pihole-dns.sh` header claims "sanitized
  findings" but echoes `Host: $(hostname)`; without an argument it
  guesses `SERVER_LAN_IP` from the first `hostname -I` address (warning
  added — prior L3 half-fixed; could still be a Docker/Tailscale address
  on a multi-homed host). Script is read-only (`docker exec` greps,
  `dig` probes) — verified.
- **Impact**: Low. Output saved "with change notes" could leak hostname
  into a tracked file if pasted carelessly.
- **Fix**: Drop the hostname echo (or gate behind `--verbose`), require
  the IP argument (fail if absent), and add a header reminder: "redact
  IPs/hostnames before committing output".
- **Effort/risk**: Trivial; zero risk.

### L4. Documentation nits and stale checklists

- **Evidence**: `docs/design/001…:9-13` progress checklist still shows
  Phase 1 (tunnel) unchecked though `cloudflared` is deployed and both
  hostnames answer (verified `curl -sI`); Phase 4 (2FA/WAF/Kuma monitors)
  unchecked with no live evidence either way (L7). Guide §3.2 numbering
  duplicated (`:402,409`); §5.1 step numbering skips 4 (`:500-505`);
  §2.3 `set -a; source .env` executes the env file as shell (operator's
  own file, but inconsistent with the guide's own anti-`source` stance
  for restic); `docs/runbooks/tunnel-down.md` uses a repo-relative
  compose path with no `cd`; `docs/REVIEW.md` (at `c69e137`) still
  states `.env.example` "Not yet created" etc. — historical, but reads
  as current to a new contributor/agent.
- **Impact**: Low individually; collectively they erode trust in the
  docs during incidents (M4/M5 are the consequential versions).
- **Fix**: Tick/annotate Design 001 phases from live evidence; fix
  numbering; replace `source .env` with `grep`-based export (the fish
  variant already does this); add `cd` to runbook commands; add a
  "superseded by SECURITY-REVIEW.md (2026-12-08) and the 2026-12-09
  review" banner to `REVIEW.md` instead of rewriting history.
- **Effort/risk**: Trivial docs commits; zero risk.

### L5. Image retention: auto-update never prunes; guide's prune would delete rollback images

- **Evidence**: `docker system df`: 13 images, 11.31 GB, **6.83 GB
  reclaimable**. Unused images present (`cloudflare/cloudflared:latest`,
  `alpine:latest`, `hello-world`). Autoupdate script intentionally does
  not prune (rollback, runbook). Guide maintenance (`SETUP-GUIDE.md:635`)
  prescribes monthly `docker image prune -a --filter "until=168h"` —
  which deletes the previous Immich/Kuma images the rollback procedure
  (`docker-autoupdate.md` rollback step 1) depends on, plus the unused
  `cloudflared:latest` confusion in M6.
- **Impact**: Low. Slow disk growth (~2.5 GB per retained Immich image
  on a ~1.8 TiB disk is not urgent); the prune command silently removes
  the documented rollback path.
- **Fix**: Prune policy: keep the last N (e.g. 2) images per repo,
  delete the rest monthly (`docker image prune` without `-a`, plus a
  targeted dangling cleanup); remove the `-a` from the guide or warn
  that it deletes rollback images. Delete the stray `hello-world`/
  `alpine`/`cloudflared:latest` images once M6 decides the cloudflared
  pin (keep `:latest` only if it becomes the pin).
- **Effort/risk**: Trivial; low risk (verify rollback image IDs first).

### L6. SSH listens on all interfaces; fail2ban inactive; `ufw` state unverified

- **Evidence**: `ss -tlnp`: `0.0.0.0:22` + `[::]:22`. Effective config
  (grep): `PasswordAuthentication no`, `PubkeyAuthentication yes` —
  good. `fail2ban` inactive; `ssh` active. `ufw status` needs root
  (*check not run*), so whether `22` is LAN-restricted by `ufw` is
  unknown. Tailscale is present on the host (UDP `41641` listeners in
  `ss -ulnp`; `tailscaled` per Design 001) — SSH may also be reachable
  via tailnet, which is fine if intended.
- **Impact**: Low. Pubkey-only SSH on a LAN is a reasonable posture;
  internet exposure depends on router forwards (unverified, H1 note).
  Fail2ban adds little with pubkey-only auth.
- **Fix**: With sudo, record `ufw status verbose` in the host notes;
  restrict `22` to `<LAN_SUBNET>` + tailnet interface in `ufw` if SSH
  from arbitrary LAN devices is not needed. Leave fail2ban off unless
  password auth is ever re-enabled. Re-check after any router change.
- **Effort/risk**: Trivial (one sudo check + optional rule); low risk
  (keep an existing session open while changing firewall rules).

### L7. Immich/Cloudflare app-level hardening unverified (registration, 2FA, WAF geo/rate-limit)

- **Evidence**: Design 001 Phase 4 (`2FA + second user, Cloudflare WAF,
  Kuma monitors`) is unchecked (`001…:13,389-393` checklist: WAF
  geo-blocking, Access on `status.` only, travel mitigation). Live
  verification in this review was limited to `curl -sI` headers
  (`photos.<DOMAIN>` `200`, `status.<DOMAIN>` Access `302`) — by
  instruction, no authenticated API calls. Whether Immich public
  registration is disabled, admin 2FA is enrolled, or WAF geo/rate
  rules exist on `photos.<DOMAIN>` is therefore **unknown**, not
  asserted either way. The checklist's staleness (Phase 1 unchecked
  but done, L4) means its unchecked boxes cannot be taken as evidence
  of absence.
- **Impact**: Low-to-Medium depending on actual state: `photos.<DOMAIN>`
  is internet-facing by design and relies solely on Immich auth (no
  Access, to allow mobile sync). Open registration or no-2FA admin
  would be High; WAF absence removes brute-force/geo friction.
- **Fix**: Operator checklist (dashboard/UI, 15 min): Immich Admin →
  Settings: registration **disabled**, admin 2FA enrolled, password
  login policy as intended; Cloudflare Zero Trust/WAF: confirm geo +
  rate-limit rules on `photos.<DOMAIN>` and the travel/service-token
  mitigation from Design 001 §4.1.2; export/record the Access policy
  for `status.<DOMAIN>` (screenshot or Terraform/API JSON in the
  password manager — prior H7 residual: today it exists only in the
  dashboard). Tick Design 001 Phase 4 boxes from evidence.
- **Effort/risk**: Small; zero risk (read-only dashboard checks).
  Needs human dashboard access — cannot be done from this review.

### L8. Minor live/repo drift nits

- **Evidence**: Live `restart: always` (Immich/Kuma/Pi-hole projects) vs
  repo `unless-stopped` — `always` resurrects manually stopped
  containers (e.g. during a C1 migration or incident). Live Pi-hole
  `TZ: 'Europe/London'` literal vs repo `${TZ:-UTC}` env. Live ML
  model cache is a named Docker volume (`immich_model-cache`) vs repo
  bind `${IMMICH_DATA_DIR}/model-cache:/cache` (`compose.yaml:138`) —
  migration must move cache contents or accept a re-download. Live
  Immich mounts `/etc/localtime:ro` (absent in repo; repo uses `TZ` env).
  Kuma live healthcheck uses `curl` (repo: `wget` — same unverified
  question as L2).
- **Impact**: Low. Each nit is a migration-time surprise, not a vuln.
- **Fix**: Fold into the C1 migration checklist: standardise on
  `unless-stopped`, one TZ source, decide cache/volume handling, keep
  or drop `/etc/localtime` deliberately.
- **Effort/risk**: Trivial, during migration.

---

## Remediation Roadmap (suggested order)

### P0 — Before installing the auto-update timer or running any repo-compose `up`

| # | Action | Type |
|---|---|---|
| 1 | Add drift banners to guide Phase 3 / upgrade / DR docs; refresh repo digest pins from live `docker images --digests`; add the `CHANGEME` pre-flight guard (C1, M2) | Repo-only, safe to auto-apply |
| 2 | Harden `docker-autoupdate.sh` + service per H4 (allowlist, validation, array passing, loud failures, health gate, dead-man ping, non-root or hardened root, repo-symlinked install) | Repo-only edit; install needs sudo later |
| 3 | Complete restic Phase 5 against **live** paths (M4): B2 Object Lock verified in dashboard, split keys, one backup + one restore test, `HEALTHCHECKS_URL` set (C2, M10) | Needs sudo + B2 dashboard (user) |
| 4 | `chmod 600` live secret files; delete/protect `kuma.db.bak-pre-reset`; set Kuma `UMASK=0077`; fix dump perms at source (H2) | Owner `chmod` safe now; root-owned dumps need sudo |
| 5 | Only then: `sudo cp` + `enable --now docker-autoupdate.timer`, watch first run | Needs sudo (user) |

### P1 — LAN exposure reduction

| # | Action | Type |
|---|---|---|
| 6 | Bind live 2283/3001/53/443 to `<SERVER_LAN_IP>`, drop Pi-hole `:80` (H1, M1) | Live compose edit + recreate; low risk, brief interruption |
| 7 | Fix firewall unit path/subnet defaults; apply `DOCKER-USER` manually, verify from LAN client, then enable unit (M3) | Repo edit + sudo install + LAN test |
| 8 | Pi-hole settings: `privacyLevel=1`, `dnssec=true`, upstream choice (Unbound/encrypted), `maxDBdays` in repo + live (M1) | Live settings; low risk, test DNS |

### P2 — Live hardening & credential rotation

| # | Action | Type |
|---|---|---|
| 9 | Apply caps/limits/logging/`no-new-privileges` to live services; split ML env file (remove `DB_*`); enable Redis auth (H3, M7) | Live compose edits, staged per service |
| 10 | Rotate Postgres password (9 chars) and move Pi-hole password to a `600` env file (M9, H2) | Maintenance window; rehearse with dump |
| 11 | `immich_backend` internal network migration (H3) — combine with C1 source-of-truth migration | Medium risk; window + verification |
| 12 | Bump `cloudflared` to a current digest-pinned release; consolidate credential copies; fix Kuma network story (M6) | Small; verify both hostnames after |

### P3 — Docs & CI quality

| # | Action | Type |
|---|---|---|
| 13 | Fix runbooks: remove `restic unlock` advice, password-in-argv flows, Kuma `NEWPW` handling (M5); fix DR `sudo -E`/phantom password file/psql user (M4) | Repo-only, safe to auto-apply |
| 14 | CI: SHA-pin actions, add shellcheck + vuln scan, bump pre-commit pins, verify Docker Dependabot, `concurrency:` guards (M8) | Repo-only, safe to auto-apply |
| 15 | Dashboard checklist: Immich registration/2FA, WAF geo/rate-limit, Access policy export (L7); tick Design 001 phases (L4) | User dashboard actions |

### P4 — Hygiene

| # | Action | Type |
|---|---|---|
| 16 | Fingerprint scrub (`serveradmin` → `<USER>`, Design 001 §2.1 generalisation) (L1); audit-script hostname/IP (L3); image prune policy (L5); SSH/ufw recording (L6); drift nits (L8) | Repo-only + one sudo check |

### Safe to auto-apply vs needs a human

- **Safe (repo-only, no live impact)**: P0.1 banners/guards, P0.2 script
  hardening (in repo), P3.13–14 docs/CI, P4 repo items. These can be
  prepared as commits for review without touching the host.
- **Needs user decision**: C1 source-of-truth (live projects vs repo
  migration), autoupdate cadence + run-as user (H4), backup-before-update
  gate strictness (C2), Pi-hole upstream choice (M1), LAN-bind vs
  localhost-only binds (H1), external dead-man provider (M10),
  fingerprint scrub depth (L1).
- **Needs sudo/physical/dashboard**: restic + timer installs (P0.3/P0.5),
  root-owned dump `chmod` (H2), `ufw`/`DOCKER-USER` install + verification
  (M3/L6), B2 Object Lock + key scopes (C2), Cloudflare WAF/Access export
  (L7), Google-router DNS cutover/verification (Design 002 Phase 2/3 —
  cutover completed by operator 2026-12-09 and verified same day:
  dig via router returns 0.0.0.0 for doubleclick.net, 95/100 recent
  Pi-hole queries originate from the router IP; IPv6 leak check pending).

---

*Verification note: live claims were re-verified read-only on 2026-12-09
(`docker ps/inspect/images/network`, `ss`, `stat`, `systemctl`,
`curl -sI`, `gitleaks`, `git check-ignore`, compose config rendering).
Repo claims cite file:line at `d72b934`. Items marked unverified
(`ufw`/iptables state, B2 Object Lock, WAF/Access policy contents,
Immich registration/2FA, router DNS state) require root, dashboard, or
authenticated access and should be re-checked at remediation time.*

---

## Remediation Status (2026-12-09, updated same day)

Status key: **Done** = fixed in repo and/or live and verified;
**Repo-only** = fixed in repo artifacts, live application pending the C1
migration or a sudo install; **Deferred-user** = needs the operator
(dashboard, sudo, account creation, or a maintenance-window decision);
**Accepted** = risk consciously retained and documented.

### This review (2026-12-09 findings)

| # | Status | Evidence |
|---|---|---|
| C1 repo/live drift | Repo-only | Drift banners + CHANGEME pre-flight + digest re-pins (`e3da5a2`); full source-of-truth migration Deferred-user (maintenance window) |
| C2 autoupdate before backups | Repo-only | Allowlist, flock, health gate, backup gate warnings (`4086b4e`); timer NOT enabled live until restic Phase 5 verified (Deferred-user sudo) |
| C3 restic install | Deferred-user | Units hardened repo-side (`cf8205f`); live install + B2 Object Lock + first backup/restore test pending |
| H1 live 0.0.0.0 binds | Done (live) | Immich/Kuma/Pi-hole rebound to LAN IP only, Pi-hole :80 dropped; verified with `ss` 2026-12-09 |
| H2 secret file perms | Done (live) | Live .env/compose files 600, Kuma DB 600, dumps 600 in 750 dir; Pi-hole password rotated into .env (600) |
| H4 autoupdate hardening | Repo-only | `4086b4e`; live timer install Deferred-user |
| M3 firewall unit | Repo-only | Placeholder user, required LAN_SUBNET (`e2185e3`); live install Deferred-user (sudo) |
| M4/M5 unsafe docs | Done (repo) | `cf8205f` (no unlock advice, no sudo -E, no password-in-argv) |
| M6 cloudflared stale pin | Done | Bumped to 2026.12.0 digest-pinned (`e3da5a2`), deployed live; old images removed |
| M8 CI hardening | Done (repo) | SHA-pinned actions, shellcheck, concurrency (`dc3cf04`) |
| L1-L5, M7 hygiene | Done (repo) | `3ef96ff`; L6 ufw recording and L7 dashboard checks Deferred-user |
| M9 Postgres password rotation | Deferred-user | Pi-hole half done (rotated); Postgres rotation needs a window + dump rehearsal |
| M10 dead-man provider | Deferred-user | Script supports HEALTHCHECKS_URL (`4086b4e`); account creation is the operator's |
| M8 Trivy scanning | Accepted/deferred | No verified pin available; Dependabot + digest pins + gitleaks in place |

### Earlier reviews (REVIEW.md, SECURITY-REVIEW.md 2026-12-08)

Implemented repo-side: LICENSE, CONTRIBUTING, compose/.env.example,
compose.yaml with digest pins and ${VAR:?} required vars (H1),
${SERVER_LAN_IP:?} binds (C2 repo half), single-mode cloudflared with
rendered config (H3, minus CI ingress-validate), Dependabot +
pre-commit + CI gitleaks/compose-config/shellcheck (H4), container
hardening anchors + internal backend network + /dev/dri fix (H5 repo
half), restic unit as dedicated user without shell-sourcing (H6 repo
half), .gitignore gaps (H8), logging limits + Pi-hole maxDBdays=30
(M1), monthly restic check timer + dump gzip -t + extended scope
(M2 repo half), firewall guards (M3 repo half), SMART attribute
logging + loud failures (M4), Pi-hole :80 dropped (M6), import script
key-file + optional checksum (M7), fingerprint scrub (M8, LICENSE
name kept as copyright exception), SECURITY.md + upgrade/DR/
secret-rotation docs (M9), network docs + health conditions (M10),
L1 noTLSVerify removed, L2 timer times fixed, L3 audit script, L5
resolved DNSOverTLS, L6 skills/ removed, L7 pids limits.

Not fully implemented: C1 live migration (see above), C3 B2 Object
Lock (Deferred-user), H2 Docker-secrets/_FILE variants (documented
600 env_file posture instead; Valkey --requirepass argv remains in
repo compose), H5 live application (rides on C1 migration), H6/M2/M5
live installs (sudo + user account), H7 Access-as-code (runbook +
live Access verified returning 302; no Terraform export), L4 dead
.env.example keys (UPTIME_KUMA_PUSH_TOKEN/RESTIC_* retained for the
non-compose systemd units that consume them), REVIEW.md DECISIONS
Status-field/duplicate-timestamp nits (cosmetic, not done).

Live verification 2026-12-09 after remediation: photos tunnel returns
pong, status returns Access 302, all listeners LAN-IP-only, gitleaks
clean over history (57 commits).
