# Design Document 005: Vaultwarden Password Manager

- **Status**: In progress (installed LAN-only 2026-12-10; account creation, signup lock-down, and tunnel exposure pending)
- **Date**: 2026-12-10
- **Related**: [`001-immich-remote-access-and-backup.md`](./001-immich-remote-access-and-backup.md) (tunnel pattern), `docs/SECURITY-REVIEW.md` C2/H5 (LAN binds, network segmentation)

### Implementation Progress
- [x] Live install: `~/docker-compose/vaultwarden/` (compose + `.env` 600 + `data/`), LAN-IP binds 8080/3012, own network `vaultwarden_default`, healthy (`/alive` OK)
- [x] Repo target state: digest-pinned service in `compose/compose.yaml`, placeholders in `compose/.env.example`, tunnel ingress in `cloudflared-config.yml.example`
- [ ] Owner creates first account via SSH tunnel to localhost (`ssh -L 8080:<SERVER_LAN_IP>:8080 <USER>@<SERVER_LAN_IP>`, then browse `http://localhost:8080`) — strong unique password + TOTP 2FA. **Required:** the web vault needs a secure context for the Subtle Crypto API; plain `http://<SERVER_LAN_IP>:8080` is rejected by browsers ("You are not using a secure context"). Localhost is a secure context; the tunnel keeps the instance unexposed during signup. Live `DOMAIN` is temporarily `http://localhost:8080` for this step (Vaultwarden rejects account creation when the configured HTTPS `DOMAIN` does not match the http://localhost session: "Insecure URL not allowed"); restore `DOMAIN=https://vault.<DOMAIN>` together with the signup lock-down below.
- [ ] Flip `SIGNUPS_ALLOWED=false` in live `.env`, recreate container
- [ ] Add `vault.<DOMAIN>` ingress to live rendered `cloudflared-config.yml`, join `vaultwarden_default` to `cloudflared` (recreate), create proxied DNS CNAME `vault` -> `<TUNNEL_ID>.cfargotunnel.com` in Cloudflare dashboard
- [ ] Verify remote login from phone (cellular, Wi-Fi off) + WebSocket sync
- [ ] Add Vaultwarden data dir to restic backup scope (Design 004 Section 3)

---

## 1. Goal

Self-hosted Bitwarden-compatible password manager (Vaultwarden, unofficial server) for household credentials, reachable from LAN and remotely via the existing Cloudflare Tunnel. No new public ports; no recurring cost.

## 2. Architecture

```mermaid
flowchart LR
    Phone["Phone / Browser"]
    Phone -- "HTTPS via tunnel" --> CF["Cloudflare Edge"]
    CF -- "vault.<DOMAIN>" --> Tunnel["cloudflared"]
    Tunnel -- "vaultwarden:80" --> VW["Vaultwarden<br/>(LAN-IP :8080, :3012 ws)"]
    Phone -- "LAN direct" --> VW
```

- Live project mirrors the existing pattern: separate `~/docker-compose/vaultwarden/` with own compose, `.env` (600), `./data` (SQLite), own external network `vaultwarden_default` (created with `docker network create`). Repo `compose/compose.yaml` carries the target-state service (data under `<IMMICH_DATA_DIR>/vaultwarden` — known C1-style drift, reconcile at migration).
- Image digest-pinned in repo compose (v1.37.5, pulled 2026-12-10); live file tracks the same digest after first pull.
- Container runs as `1000:1000` (data-dir owner) with `cap_drop: ALL`: the image entrypoint execs as root, and without `DAC_OVERRIDE` root cannot write a user-owned bind mount (observed crash-loop on `rsa_key.pem`, 2026-12-10).

## 3. Security decisions

1. **LAN-IP binds only** (`8080`, `3012` websocket) — never `0.0.0.0` (SECURITY-REVIEW C2). Remote path is the tunnel.
2. **No Cloudflare Access in front of `vault.<DOMAIN>`.** Access email-OTP breaks mobile/desktop client logins (no browser flow; would need per-client service tokens) and session expiry locks users out of their vault. Vaultwarden's own authentication is the control: strong master password + TOTP 2FA (authenticator app) required at account setup. Accepted risk: the login endpoint is internet-reachable through the tunnel — mitigated by Vaultwarden rate limiting defaults, signup lock-down (below), and tunnel-only exposure (no open ports, no direct origin IP).
3. **Signups locked down:** `SIGNUPS_ALLOWED=true` only until the first account exists, then `false` + recreate. Public registration on a password manager is never acceptable.
4. **Admin panel:** `ADMIN_TOKEN` (generated, stored in live `.env` 600 + password manager) protects `/admin`. Plaintext token accepted by Vaultwarden; Argon2 PHC hash is a future hardening step.
5. **Exposure order:** LAN-only first -> account + 2FA -> signups off -> tunnel ingress + DNS -> remote verification. Never expose a fresh instance with open signups.
6. **Backups:** `data/` (SQLite + `rsa_key.pem` + config) joins the Design 004 restic scope. Losing `rsa_key.pem` invalidates existing sessions/2FA challenges but not vault data; still back it up.

## 4. Verification

- `curl http://<SERVER_LAN_IP>:8080/alive` returns a timestamp (verified at install).
- Container healthcheck `healthy` in `docker ps`.
- Post-tunnel: phone on cellular logs in at `https://vault.<DOMAIN>`, creates/edits an item, desktop client syncs via websocket without errors.
