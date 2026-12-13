# Design Document 007: Tailscale On-Demand Exit Node (Optional)

- **Status**: Approved (owner request 2026-12-13); repo docs implemented, host activation pending owner `sudo` + admin-console approval (see Implementation Progress)
- **Date**: 2026-12-13
- **Related**: [`001-immich-remote-access-and-backup.md`](./001-immich-remote-access-and-backup.md) (phone VPN-slot constraint), DECISIONS 2026-12-07 (Cloudflare Tunnel as primary remote access), [`002-pihole-router-dns.md`](./002-pihole-router-dns.md) (Pi-hole LAN DNS)

### Implementation Progress
- [x] Observed host state (sanitized): `tailscaled` package installed, systemd unit enabled/active, prior node identity present with valid key, backend currently stopped; IPv4 forwarding on but unpersisted, IPv6 forwarding off; no Tailscale container or repo compose service
- [x] Repo: this design doc, Setup Guide §2.4, DECISIONS entry, README index
- [ ] Owner (host): persist forwarding sysctls, then `sudo tailscale up --advertise-exit-node --accept-dns=false --ssh` (preserve any other non-default flags the CLI lists)
- [ ] Owner (admin console): confirm exit-node route approved; disable key expiry for this infrastructure node; ACL-restrict exit-node use to owner devices
- [ ] Owner (phone): install Tailscale app, sign in, test exit node on cellular/untrusted Wi-Fi
- [ ] Verify independence: with Tailscale down, Immich/Pi-hole/Vaultwarden via LAN + Cloudflare Tunnel unaffected

---

## 1. Goal

Make Tailscale **available on-demand** on this server — so the owner can connect a phone through this machine (exit node) if/when wanted — while keeping Pi-hole, Immich, and Vaultwarden fully independent of Tailscale. No service may require Tailscale; Cloudflare Tunnel + LAN remain the primary paths (DECISIONS 2026-12-07 stands).

## 2. Architecture

```mermaid
flowchart LR
    Phone["Phone"]
    Phone -- "Tailscale ON + exit node<br/>(only when wanted)" --> TS["tailscaled (host)<br/>exit node"]
    TS -- "home internet egress" --> Internet["Internet"]
    Phone -- "Tailscale OFF (default)<br/>LAN direct / Cloudflare Tunnel" --> Svc["Immich / Pi-hole / Vaultwarden<br/>(unchanged)"]
```

- Server side is the existing host `tailscaled` (systemd). "Available when wanted" means the node is up and approved; the *phone* chooses when to connect. No router ports are opened (outbound UDP 41641 only, as today).
- Nothing routes *to* Tailscale by default: no service binds, DNS, or ingress changes. If `tailscaled` is stopped, all services behave exactly as before.

## 3. Decisions

1. **Optional/on-demand only; never required.** This supersedes only the "no Tailscale on phones" premise of Design 001 / DECISIONS 2026-12-07, which assumed always-on phone Tailscale. On-demand use does not conflict with the phone's DNS-filtering VPN because the two are never active simultaneously (filtering app resumes whenever Tailscale is off).
2. **Host daemon, not Docker.** Alternatives considered:
   - *Docker host-net container* (`tailscale/tailscale`, `network_mode: host`, `NET_ADMIN`/`NET_RAW`, `/dev/net/tun`, state volume): rejected — would require disabling the existing host daemon (both fight over `tailscale0`/UDP 41641), is root-equivalent anyway (host netns + `NET_ADMIN`), and the repo compose file is not the live source (C1 drift). Containerization would buy version pinning only.
   - *Docker bridge/userspace container*: rejected — cannot serve as a proper exit node (kernel TUN + host routing required).
   - *Manual WireGuard*: rejected — more maintenance, no ACLs/MagicDNS/key management.
3. **Preserve existing node prefs; add exit node only.** Re-run `tailscale up` with the previously set non-default flags named explicitly (currently Tailscale SSH on, `accept-dns=false`) plus `--advertise-exit-node`. No LAN subnet routes by default; advertising `<LAN_SUBNET>` is a documented optional add-on (Setup Guide §2.4), not part of the base setup.
4. **Phone DNS while connected:** tailnet DNS settings govern. Recommended: set a filtering resolver endpoint in the Tailscale admin console so filtering continues while Tailscale is on. Pi-hole is deliberately unchanged (LAN DNS only; not bound to the Tailscale IP) to keep services independent.
5. **Forwarding persisted:** `net.ipv4.ip_forward=1` and `net.ipv6.conf.all.forwarding=1` in `/etc/sysctl.d/99-tailscale-forward.conf` (IPv4 was on via Docker's boot-time setting, unpersisted; IPv6 was off and the CLI warns exit nodes misbehave without it). The UDP GRO throughput warning is noted as optional tuning, out of scope.
6. **Node hygiene (admin console, owner steps):** approve the exit-node route; disable key expiry for this always-available infrastructure node (finite keys otherwise drop it after ~180 days); ACL-restrict exit-node/subnet use to owner devices (tag the server, e.g. `tag:home-server`).

## 4. Verification

- `tailscale status`: backend Running, this node offers an exit node; phone (cellular, Wi-Fi off) with Tailscale on + exit node selected: `curl https://ifconfig.me` shows the home egress IP.
- Independence: `sudo tailscale down` (or stop the unit) — Immich (LAN + tunnel), Pi-hole LAN DNS, and Vaultwarden (LAN + tunnel) all still work; `docker ps` unchanged throughout.
