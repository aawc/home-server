# Design Document 008: ntfy Phone Notifications (Self-Hosted, LAN-Only)

- **Status**: Superseded 2026-12-14 (same day) — owner chose pure ntfy.sh (battery + simplicity); local service removed before any users were created. See DECISIONS 2026-12-14 second entry. Kept as analysis of record.
- **Date**: 2026-12-14
- **Related**: [`001-immich-remote-access-and-backup.md`](./001-immich-remote-access-and-backup.md) (phone VPN-slot constraint), [`007-tailscale-optional-exit-node.md`](./007-tailscale-optional-exit-node.md) (on-demand remote path), `docs/SECURITY-REVIEW.md` C2 (LAN-IP binds)

### Implementation Progress
- [x] Live install: `~/docker-compose/ntfy/` (compose + `config.yml` + `data/`), LAN-IP bind `<SERVER_LAN_IP>:8090`, digest-pinned `binwiederhier/ntfy` 2.38.4, healthy; `auth-default-access: deny` verified (anonymous publish -> 403, web UI -> 200)
- [x] Repo target state: service in `compose/compose.yaml`, `compose/ntfy-config.yml.example`, `scripts/ntfy-test.sh`, Setup Guide §5.9
- [ ] Owner: create admin user (`docker exec -it ntfy ntfy user add --role=admin <user>`) and phone user + topic grant (Setup Guide §5.9); store admin credentials in the live `.env` (600, never committed) for `scripts/ntfy-test.sh`
- [ ] Owner: subscribe phone app to `http://<SERVER_LAN_IP>:8090/home-server` on LAN; verify test notification; verify via Tailscale (subnet route, Design 007) when away
- [x] Superseded same day: live project and repo service removed; `scripts/ntfy-test.sh` repointed to ntfy.sh with required random topic
- [ ] Future: wire `docker-autoupdate.sh` / `smartctl-check` failure paths to ntfy publish (in addition to Kuma push)

---

## 1. Goal

Phone notifications from server jobs (backup failures, SMART alerts, auto-update failures) via a self-hosted [ntfy](https://ntfy.sh) server, without depending on a third-party push service and without exposing a public endpoint. Notifications are a convenience layer: Uptime Kuma push monitors remain the dead-man's-switch record.

## 2. Architecture

```mermaid
flowchart LR
    Jobs["Server scripts<br/>(curl publish, admin auth)"] -- "POST /home-server" --> Ntfy["ntfy container<br/>LAN-IP :8090, auth deny-by-default"]
    Phone["Phone app<br/>(phone user, rw on topic)"] -- "subscribe" --> Ntfy
    Phone -- "away: Tailscale subnet route (optional, Design 007)" --> Ntfy
```

- Live project mirrors the existing pattern: separate `~/docker-compose/ntfy/` with own compose + config + `data/` (auth DB, cache, attachments). Repo `compose/compose.yaml` carries the target-state service (data under `<IMMICH_DATA_DIR>/ntfy` — known C1-style drift, reconcile at migration).
- Image digest-pinned (2.38.4). Container runs as `1000:1000` with `cap_drop: ALL` + `no-new-privileges` (data dir owned by the host user; Docker's unprivileged-port range allows `:80` in-container).
- Own compose-managed network `ntfy_default` (named, not external): no other container joins it; clients reach ntfy via the published LAN port only.

## 3. Security decisions

1. **LAN-IP bind only** (`<SERVER_LAN_IP>:8090`) — never `0.0.0.0`, no tunnel ingress (SECURITY-REVIEW C2 pattern). Remote phone access is via LAN or the optional Tailscale subnet route (Design 007); ntfy is never required for any service.
2. **No Cloudflare Access / public hostname.** Access email-OTP breaks the mobile app's persistent subscription (same failure class as Vaultwarden, Design 005). ntfy's own auth is the control.
3. **Deny by default:** `auth-default-access: deny`. Verified live: anonymous publish returns 403. (With the default `read-write`, an empty auth DB is fully open — observed at install.) Admin user publishes from scripts; phone user gets `rw` on the single topic only.
4. **Credentials never committed:** admin/phone passwords live only in the live `.env` (600) / password manager; repo carries placeholders (`CHANGEME_*` pattern). `auth.db` is gitignored (`*.db`).
5. **No upstream proxy:** `upstream-base-url` unset — topics are local only; nothing is forwarded to ntfy.sh.

## 4. Verification

- `curl http://<SERVER_LAN_IP>:8090/` -> 200 (web UI); anonymous publish -> 403 (verified at install).
- `scripts/ntfy-test.sh` with admin credentials -> 200; phone app receives the test notification on LAN, and via Tailscale when away.
- Container `healthy` in `docker ps`; logs clean after recreate.
