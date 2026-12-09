# Design Document 002: Pi-hole as Primary LAN DNS Resolver for Google Router

- **Status**: Approved with expert-review corrections — repo-side implementation complete; router cutover done 2026-12-09 (Phase 2), verification in progress (Phase 3)
- **Date**: 2026-12-08 (expert review + live read-only audit 2026-12-08)
- **Depends On**: [`001-immich-remote-access-and-backup.md`](./001-immich-remote-access-and-backup.md) (Phase 0 wired Ethernet prerequisite)

### Implementation Progress
- [x] Phase 0 (physical): Switch host to wired Ethernet + static DHCP reservation on Google router — **done** (host on wired `eno0`; reservation in place — LAN-IP binds depend on it)
- [x] Phase 1 (repo-side audit, 2026-12-08): Read-only live audit completed — see "Expert Review Findings" below. Live Pi-hole is **v6.6.1** (`:latest`), DHCP off, conditional forwarding off, plain-DNS upstreams (Quad9 + Cloudflare since 2026-12-09), DNSSEC on since 2026-12-09 hardening
- [x] Repo-side hardening: `compose/compose.yaml` Pi-hole service corrected to v6 (LAN-IP-bound ports, no `67`/`123`, DHCP explicitly off); `scripts/audit-pihole-dns.sh`, `scripts/verify-lan-dns.sh`, `scripts/firewall-pihole.sh`, `systemd/resolved-pihole.conf.example` added
- [x] Phase 2 (physical): Configure Google router Custom DNS to point to `<SERVER_LAN_IP>` — **done 2026-12-09 by operator**
- [x] Phase 3 (physical): Verify ad/tracker blocking, IPv6 behavior, and no DNS forwarding loops — **verified 2026-12-09**: `dig @<ROUTER_IP> doubleclick.net` returns `0.0.0.0` (blocked), normal domains resolve, 95/100 recent Pi-hole queries originate from `<ROUTER_IP>`. IPv6: the RDNSS-advertised IPv6 DNS is the router itself (inside the home `/64`); queries to it return `0.0.0.0`/`::` for ad domains and real IPs for normal domains — no IPv6 DNS leak. No forwarding loops (conditional forwarding off)
- [ ] Phase 4 (physical): Create Uptime Kuma DNS monitor **before** cutover, test emergency DNS rollback — **pending**

---

## 1. Goal & Requirements

1. **Network-Wide Ad & Malicious Domain Filtering**: Use the existing Docker **Pi-hole** container on the home server as the DNS resolver for the home **Google router** (Google Wifi / Nest Wifi) so all LAN devices (smart TVs, IoT devices, laptops, guest devices) benefit from DNS-level blocking.
2. **Coexistence with Existing Services**: Must not break Immich (`2283`), Uptime Kuma (`3001`), or `cloudflared` tunnel connectivity, and must respect the existing Pi-hole port bindings (`53`, `67`, `80`, `443`, `123`).
3. **Resilience & Clear Rollback**: Because DNS outages break internet usability for the entire household, the design must address single-point-of-failure risks and provide a fast rollback path.
4. **Repository Hygiene**: Keep all configuration templates sanitized (no plaintext Pi-hole admin passwords, no real LAN IPs, no router/network PII).

---

## 2. Current Environment & Assumptions

### 2.1 Observed Environment (Sanitized)

| Component | Observed State |
| :--- | :--- |
| **OS** | Ubuntu 26.04.1 LTS (`x86_64`) |
| **Network** | Host currently connected over **Wi-Fi** (`<SERVER_LAN_IP>`); wired **Ethernet** interface is **DOWN**. |
| **Firewall** | Host firewall (`ufw`) is **active**. |
| **Existing Pi-hole Container** | `pihole/pihole:latest` (live **v6.6.1**, FTL v6.9) running in Docker. Published on `0.0.0.0` + `[::]`: `53/tcp`, `53/udp`, `80/tcp`, `443/tcp`. Ports `67/udp` and `123/udp` are *exposed* in the container config but **not published** on the host (verified via `docker inspect` + `ss`). DHCP server `active = false`; conditional forwarding `revServers = []`; upstreams plain `1.1.1.1` + `8.8.8.8`; `dnssec = false`. |
| **Host DNS (`systemd-resolved`)** | `resolv.conf mode: uplink` (stub listener not in use); host DNS servers `1.1.1.1` + `8.8.8.8` — **independent of Pi-hole** (good fallback; do not "fix" by pointing the host solely at Pi-hole). |
| **Other Containers** | Immich (`2283`), Uptime Kuma (`3001`). |

### 2.2 Assumptions

1. **Router**: The home router is a Google router (Google Wifi / Nest Wifi) managed via the Google Home app.
2. **DHCP Remains on Google Router**: Google Wifi / Nest Wifi does not allow disabling its built-in DHCP server without switching to Bridge Mode (which disables mesh and advanced router features). Therefore, the Google router will continue to act as the LAN DHCP server, and Pi-hole will act strictly as the **DNS resolver** (Pi-hole's built-in DHCP server remains disabled despite `67/udp` being mapped).
3. **Phone DNS-Filtering VPNs**: Phones running local DNS-filtering VPN apps (e.g., NextDNS/AdGuard) use encrypted DNS (DoH/DoT) inside their local VPN tunnel and will continue to bypass LAN DNS—Pi-hole primarily protects all other LAN devices.
4. **Wired Ethernet Prerequisite**: The server will be moved from Wi-Fi to wired Ethernet with a static DHCP IP reservation on the Google router before pointing the router's DNS to it.
5. **Encrypted-DNS Bypass Scope**: Android Private DNS (DoT), iOS/macOS DoH profiles, Chrome/Firefox built-in DoH, and the phones' DNS-filtering VPN apps all bypass LAN DNS entirely. Pi-hole-via-router only protects clients that honor the router-provided resolver — set expectations accordingly; it is not network-wide in the absolute sense.
6. **Google Custom DNS Mechanism Must Be Verified Empirically**: Whether Google Wifi/Nest Wifi Custom DNS is handed to clients via DHCP or used only as the router's own upstream (forwarding) determines both the Pi-hole source-IP behavior and rollback propagation time. Phase 3 must observe the actual source IP in Pi-hole's query log rather than assuming either behavior. Some Google Home app versions may also require a Secondary DNS entry — if so, the leak trade-off in §4.1 applies unavoidably and must be documented, not silently accepted.

---

## 3. System Architecture

```mermaid
flowchart LR
    subgraph LAN["Home LAN (<LAN_SUBNET>)"]
        Devices["LAN Devices<br/>(TVs, Laptops, IoT)"]
        Router["Google Router<br/>(<ROUTER_IP>, DHCP Server)"]
        subgraph Host["Home Server (<SERVER_LAN_IP>, Wired Ethernet)"]
            Pihole["Pi-hole Container<br/>(:53 DNS, :80/:443 Web UI)"]
            Kuma["Uptime Kuma (:3001)<br/>(DNS Health Monitor)"]
        end
    end

    subgraph Internet["Public Internet"]
        Upstream["Upstream DNS<br/>(e.g., Quad9 9.9.9.9 / Cloudflare 1.1.1.1<br/>or local Unbound)"]
    end

    Devices -- "1. DNS Query (UDP/TCP 53)" --> Router
    Router -- "2. Custom Upstream DNS<br/>(<SERVER_LAN_IP>:53)" --> Pihole
    Pihole -- "3. Filtered Query" --> Upstream
    Kuma -. "Periodic DNS check" .-> Pihole
```

### How Google Router Custom DNS Works

On Google Wifi / Nest Wifi, setting **Custom DNS** in the Google Home app configures the **router's own upstream DNS** (not the DHCP Option 6 DNS server handed directly to clients):
- LAN clients continue to receive `<ROUTER_IP>` as their DNS server via DHCP.
- The Google router forwards DNS queries to `<SERVER_LAN_IP>:53` (Pi-hole).
- **Trade-off (if forwarding)**: In Pi-hole's query log, **all LAN requests will appear to originate from `<ROUTER_IP>`** rather than individual client IPs. (Per-client visibility on a Google router would require shrinking the router's DHCP pool to 1 IP and enabling Pi-hole's DHCP server—an advanced workaround that is **not** recommended initially due to fragility with Google Nest mesh.) **Verify empirically in Phase 3** — if clients receive `<SERVER_LAN_IP>` directly via DHCP, per-client logs work and rollback waits for lease renewal (see §4.7).

---

## 4. What to Be Wary Of (Risks & Gotchas)

1. **Single Point of Failure for Household Internet**:
   - If the home server reboots, loses Wi-Fi, or `pihole` crashes, **every device in the house loses DNS resolution** (the internet will appear "down").
   - **Mitigations**:
     - **Wired Ethernet + Static DHCP Reservation** is mandatory before enabling router-wide DNS.
     - Configure Docker `restart: unless-stopped` on the `pihole` container.
     - Do **not** add `1.1.1.1` or `8.8.8.8` as a "Secondary DNS" on the Google router expecting failover—routers and OSes often query Primary and Secondary in parallel/round-robin, which silently leaks ~20–50% of ads and trackers past Pi-hole. Instead, accept single-DNS with a fast 30-second manual rollback in the Google Home app (or later add a second Pi-hole on a Raspberry Pi / secondary device).
2. **DNS Forwarding Loop**:
   - If Pi-hole's **Conditional Forwarding** is enabled and pointed back at `<ROUTER_IP>`, while `<ROUTER_IP>`'s Custom DNS points to Pi-hole, reverse/local lookups can bounce infinitely between the router and Pi-hole, saturating CPU and logs.
   - **Mitigation**: Keep Conditional Forwarding **disabled** in Pi-hole when the Google router's upstream DNS points to Pi-hole.
3. **IPv6 DNS Leaks**:
   - If IPv6 is enabled on the Google router, the router may advertise your ISP's IPv6 DNS servers to clients via SLAAC/DHCPv6, causing IPv6-capable devices to bypass Pi-hole completely.
   - **Mitigation**: Either configure Pi-hole's IPv6 address in the Google router's Custom IPv6 DNS field (if static ULA/prefix is available) or verify whether IPv6 DNS bypasses Pi-hole during testing (`dig AAAA` / adblock test).
4. **Host `ufw` Firewall, Docker Port Publishing & `systemd-resolved`**:
   - `ufw` is active on the host. Ensure `ufw` explicitly allows `53/tcp` and `53/udp` **only from `<LAN_SUBNET>`** (never expose port `53` to the public internet—open DNS resolvers get abused in amplification DDoS attacks).
   - **Critical caveat — Docker bypasses `ufw`**: Ports published via Docker (`ports:` in compose) are DNAT'd through Docker's own iptables/nftables chains and **bypass `ufw` rules** on Ubuntu. `ufw allow from <LAN_SUBNET>` therefore does *not* protect a `0.0.0.0:53` publication. Defense in depth is mandatory: (a) bind published ports to the LAN IP only (`"${SERVER_LAN_IP}:53:53/udp"` etc. — done in `compose/compose.yaml`), **and** (b) restrict the `DOCKER-USER` chain (`scripts/firewall-pihole.sh`). Never publish Pi-hole on `0.0.0.0`/`[::]`.
   - Ubuntu's `systemd-resolved` stub listener binds `127.0.0.53:53` by default, which **coexists** with Pi-hole bound to `<SERVER_LAN_IP>:53` (different addresses) — do not disable it reflexively. Live audit (2026-12-08) shows this host already runs resolved in `uplink` mode with independent upstreams (`1.1.1.1` + `8.8.8.8`): host DNS works even if Pi-hole stops, which is exactly the desired fallback. **Never edit `/etc/resolv.conf` directly** (it is resolved-managed); configure upstreams via a drop-in such as `systemd/resolved-pihole.conf.example`, keeping host upstreams independent of Pi-hole so `apt` and `docker pull` still work if Pi-hole is down.
5. **Pi-hole `:latest` Image Tag, v5/v6 Drift & Admin Exposure**:
   - The live container runs `pihole/pihole:latest` (**v6.6.1**), while `compose/compose.yaml` previously pinned `2024.12` (v5) with mixed v5/v6 env vars (`PIHOLE_DNS_`/`WEBPASSWORD` are v5; `FTLCONF_LOCAL_IPV4` is v6) — applying that file would have downgraded/broken the live v6 config (`pihole.toml`). The compose service is now corrected to v6 (`FTLCONF_*` vars, pinned tag — verify the tag exists on Docker Hub before pulling). Pin a specific release tag and back up `/etc/pihole` (`pihole.toml`, gravity DB) before upgrading; v5→v6 changed config file, env vars, and the web UI.
   - Keep Pi-hole's Web UI (`:80`/`:443`) **LAN-only** (do not expose it via `cloudflared` without strong Cloudflare Access protection). Note `:80` is plain HTTP — the admin password/session crosses the LAN (and Wi-Fi) in cleartext. Prefer HTTPS (`443`, self-signed warning accepted on LAN) for admin sessions, bind both to `<SERVER_LAN_IP>` only, and never expose the UI to guest/IoT segments if the router supports isolation.
6. **Rogue-DHCP Risk from Port `67` (Do Not Publish)**:
   - Pi-hole's embedded DHCP server is (correctly) `active = false`, and the Google router owns DHCP. Publishing `67/udp` is therefore pure risk: if DHCP is ever accidentally enabled in Pi-hole, it becomes a rogue DHCP server racing the router and can hand out wrong gateways/DNS to the whole LAN. The corrected compose file does **not** publish `67` (or `123` — Pi-hole is not an NTP server; the live container merely *exposes* `123/udp` unpublished). Keep both unpublished.
7. **Unencrypted Upstreams & DNSSEC (Live Audit Finding)**:
   - Live upstreams are plain `1.1.1.1` + `8.8.8.8` over UDP/53 and `dnssec = false`: every household query is visible to the ISP/on-path observers and spoofable. Prefer, in order: (a) local recursive resolver (Unbound) — no third-party upstream sees queries; (b) encrypted upstream (DoT/DoH proxy); (c) plain upstream only as a documented interim. Enable DNSSEC validation (`dnssec = true` in `pihole.toml` / Settings → DNS) once upstreams support it, and verify with a DNSSEC test domain in Phase 3.
8. **Pi-hole State Is Not Backed Up; Log Growth Can Fill the Single Disk**:
   - `systemd/restic-immich.service` backs up Immich data only — Pi-hole's `pihole.toml`, gravity/blocklist DB, and FTL history are **not** in the off-site backup. Either extend the restic job or accept/document that Pi-hole rebuild-from-scratch is the recovery path. Bound log/DB growth (`FTLCONF_misc_maxDBdays` / Settings → System → Max DB days, log rotation) so query logging cannot fill the single 1.8 TiB disk and take Immich down with it. Pi-hole's query log is also a sensitive household browsing history — set the privacy level (`FTLCONF_misc_privacyLevel`) deliberately and treat FTL DB backups as sensitive.
9. **Container DNS Cascade Dependency**:
   - If host/container DNS ever points solely at Pi-hole, a Pi-hole outage cascades: `cloudflared` cannot resolve Cloudflare edge endpoints (tunnel dies), Immich cannot resolve external hosts, and `docker pull` fails. Keep host `systemd-resolved` upstreams independent (see §4.4) and give `cloudflared` explicit independent `dns:` servers in compose (done). Pi-hole itself must never use itself (or the router, which forwards to Pi-hole) as upstream — that is the §4.2 loop.
10. **Connectivity-Check & Router-Critical Domains**:
    - Blocklists commonly sink OS/router connectivity probes (`connectivitycheck.gstatic.com`, `clients3.google.com`, `msftconnecttest.com`, NTP/time domains). Symptoms mimic "internet down" (false captive-portal warnings) even when DNS works. During Phase 3, confirm the Google Home app still controls the router, time sync works, and Android/Windows connectivity indicators are sane; allowlist probe domains in Pi-hole if needed.
11. **Rollback Is Not Instant for Already-Leased Clients**:
    - Reverting the router to Automatic DNS takes effect immediately only for the router's own forwarding. Clients that received Pi-hole directly via DHCP (if that is the mechanism §2.2.6 verifies) keep using it until lease renewal / Wi-Fi rejoin, and cached answers live until TTL expiry. The "30-second rollback" is the *router change*, not instant household recovery — communicate this and, during an outage, also toggle client Wi-Fi to force renewal.
12. **Split-Horizon DNS for Immich (Optional)**:
   - Once Pi-hole is the LAN DNS, you *could* add a Local DNS record in Pi-hole (`photos.yourdomain.com -> <SERVER_LAN_IP>`), **only if** you also run a local TLS reverse proxy on `:443`. Since `:443` is already used by Pi-hole and Immich mobile apps already support **Automatic URL Switching** (`http://<SERVER_LAN_IP>:2283` on home Wi-Fi), **do not** add a Local DNS override for `photos.yourdomain.com` unless you later deploy a dedicated reverse proxy.

---

## 5. Step-by-Step Setup Instructions

### Phase 0: Pre-Flight (Wired Ethernet & Static IP)

1. Connect the home server to your Google router (or LAN switch) via **wired Ethernet**.
2. In the **Google Home app** → **Wi-Fi → Settings → Advanced Networking → DHCP IP reservations**, reserve `<SERVER_LAN_IP>` for the server's Ethernet MAC address.
3. Verify `ufw` allows LAN DNS traffic only — **and** that Docker-published ports are bound to `<SERVER_LAN_IP>` (Docker bypasses `ufw`, §4.4):
   ```bash
   sudo ufw allow from <LAN_SUBNET> to any port 53 proto udp
   sudo ufw allow from <LAN_SUBNET> to any port 53 proto tcp
   # Defense in depth for Docker-published ports (dry-run first, then --apply):
   scripts/firewall-pihole.sh            # prints the DOCKER-USER rules
   scripts/firewall-pihole.sh --apply    # installs them (root)
   ```
4. Verify host OS DNS does **not** depend solely on Pi-hole (so the host can still pull Docker images if Pi-hole is stopped). Do **not** edit `/etc/resolv.conf` (resolved-managed); check `resolvectl status` and, if needed, install `systemd/resolved-pihole.conf.example` as a drop-in keeping independent upstreams.
5. Run the read-only audit and save its output (sanitized) with your change notes:
   ```bash
   scripts/audit-pihole-dns.sh
   ```

### Phase 1: Audit Pi-hole Configuration

1. Open the Pi-hole Admin UI (`https://<SERVER_LAN_IP>/admin` preferred; `:80` is cleartext HTTP — §4.5). Live audit shows v6.6.1: config lives in `/etc/pihole/pihole.toml`, not v5 `setupVars.conf`.
2. Under **Settings → DNS** (v6):
   - Select upstreams per §4.7 preference order (Unbound / encrypted upstream preferred; plain Quad9/Cloudflare is interim-only). Live audit found plain `1.1.1.1` + `8.8.8.8` with `dnssec = false` — enable DNSSEC validation and record the choice.
   - Ensure **Conditional Forwarding / reverse servers** are empty (`revServers = []` in `pihole.toml` — verified live) to prevent DNS loops with the Google router (§4.2).
   - Ensure **DHCP is disabled** (`dhcp.active = false` — verified live) and ports `67`/`123` stay unpublished (§4.6).
   - Set privacy level and max DB retention deliberately (§4.8).
   - Interface settings: Pi-hole must accept queries arriving via Docker NAT from `<ROUTER_IP>`; "Permit all origins" is acceptable **only** because ports are LAN-IP-bound + `DOCKER-USER`-restricted (§4.4) — never on a `0.0.0.0` publication.
3. Verify Pi-hole responds to a test query from the host and another LAN machine:
   ```bash
   dig @<SERVER_LAN_IP> example.com +short
   ```

### Phase 2: Configure Google Router Custom DNS

1. Open the **Google Home app** → **Wi-Fi → Settings → Advanced Networking → DNS**.
2. Switch from **Automatic** to **Custom**.
3. Set **Primary DNS** to `<SERVER_LAN_IP>` (leave **Secondary DNS** blank if allowed, or note that adding a public secondary DNS will leak queries).
4. Save settings (the Google router may take 30–60 seconds to apply). Warn the household first: the change may briefly drop/reconnect clients, and if the app requires a Secondary DNS you must either accept the §4.1 leak trade-off explicitly or stop and reconsider (e.g., per-client Pi-hole assignment is not available on Google Wifi).
5. Note the exact time of the change in your change log — Phase 3/4 verification and any rollback are timed from here.

### Phase 3: Verification

1. From a laptop on the home Wi-Fi (with no VPN active), flush DNS cache and test:
   ```bash
   nslookup doubleclick.net
   ```
   Confirm it resolves to `0.0.0.0` (blocked by Pi-hole) and appears in Pi-hole's **Query Log** (coming from `<ROUTER_IP>`).
2. Test normal browsing, video streaming, and Immich mobile app connectivity.
3. Check for IPv6 DNS leaks using an online DNS leak test or `ipconfig /all` / `scutil --dns` / `resolvectl status` on client devices; also test `dig AAAA doubleclick.net` (should be blocked/sinkholed like A, not resolved via a bypassing IPv6 resolver). If IPv6 DNS bypasses Pi-hole and no static Pi-hole IPv6 is available, either disable IPv6 on the router (if unused) or document the leak as accepted residual risk — do not claim network-wide filtering.
4. Run `scripts/verify-lan-dns.sh` from a LAN client **and** confirm from inside the Uptime Kuma container's network namespace that `<SERVER_LAN_IP>:53` answers (the Phase 4 monitor depends on this path).
5. Confirm router-critical functions (§4.10): Google Home app control, time sync, OS connectivity indicators, Immich mobile app on home Wi-Fi (Automatic URL Switching local URL), and `cloudflared` tunnel health (remote `photos.` hostname from cellular).

### Phase 4: Monitoring & Emergency Rollback

1. **Uptime Kuma DNS Monitor (create BEFORE the Phase 2 cutover)**:
   - In Uptime Kuma (`http://<SERVER_LAN_IP>:3001`), add a **DNS** monitor targeting `<SERVER_LAN_IP>` (port `53`, resolving `example.com`) so you are alerted if Pi-hole stops resolving. Creating it before cutover proves the monitor path works while rollback is still trivial. Also alert on the `pihole` container healthcheck failing.
2. **Household Rollback**:
   - If the server is offline and household internet DNS is down: open the **Google Home app** → **Wi-Fi → Settings → Advanced Networking → DNS → Automatic** and save. Then toggle Wi-Fi on affected clients to force lease/DNS renewal (§4.11) — already-leased clients may otherwise keep querying the dead Pi-hole until renewal/TTL expiry.

---

## 6. Validation Checklist

- [ ] Host is on wired Ethernet with a static DHCP reservation before changing router DNS.
- [ ] `ufw` restricts port `53` to `<LAN_SUBNET>` only (not open to WAN) **and** Docker-published Pi-hole ports are bound to `<SERVER_LAN_IP>` only (Docker bypasses `ufw`) with `DOCKER-USER` rules installed via `scripts/firewall-pihole.sh`.
- [ ] Conditional Forwarding in Pi-hole is disabled (`revServers = []`; no DNS loop with `<ROUTER_IP>`).
- [ ] Pi-hole DHCP is disabled (`dhcp.active = false`) and ports `67`/`123` are **not** published (no rogue-DHCP risk).
- [ ] Host OS DNS (`systemd-resolved`) has non-Pi-hole upstreams so `docker` / `apt` still work if Pi-hole is stopped; `/etc/resolv.conf` was not hand-edited.
- [ ] Upstream choice recorded (Unbound/encrypted preferred over plain); DNSSEC validation enabled or explicitly deferred with reason.
- [ ] Pi-hole image pinned to a verified v6 tag (not `:latest`, not v5 `2024.12`); `/etc/pihole` backed up before any upgrade.
- [ ] Pi-hole privacy level + max DB retention set; Pi-hole config backup gap (§4.8) accepted or restic job extended.
- [ ] Uptime Kuma DNS monitor created and firing correctly **before** router cutover.
- [ ] Google Custom DNS mechanism verified empirically (source IP in query log); Secondary-DNS requirement, if any, documented.
- [ ] IPv6 DNS behavior tested (`dig AAAA`, client resolver inspection); leak fixed or accepted as residual risk.
- [ ] Router-critical domains OK (Google Home control, time sync, connectivity indicators, Immich local URL, tunnel health).
- [ ] Rollback rehearsed or at least walk-through timed, including client Wi-Fi toggle (§4.11).
- [ ] No plaintext Pi-hole passwords, real LAN IPs, or router PII are committed to Git.

---

## Appendix A: Expert Review Findings (2026-12-08)

Live read-only audit (`docker ps`/`inspect`/`exec`, `ss`, `resolvectl`, `dig`) against the sanitized environment in §2.1. Repo-side items are fixed in the commits that introduced this appendix; physical items remain in the phases above.

| # | Finding | Severity | Disposition |
| :--- | :--- | :--- | :--- |
| F1 | Repo compose pinned Pi-hole v5 (`2024.12`, v5 env vars) while live runs v6.6.1 (`pihole.toml`) — applying compose would downgrade/break config | **High** | Compose corrected to v6 `FTLCONF_*` vars + pinned tag; §4.5 |
| F2 | Docker-published ports bypass `ufw`; doc relied on `ufw` alone with `0.0.0.0` publications (open-resolver/amplification risk) | **High** | LAN-IP binds + `DOCKER-USER` script; §4.4, Phase 0 |
| F3 | Plain-DNS upstreams (`1.1.1.1`/`8.8.8.8`), `dnssec = false` — query privacy + spoofing exposure | Medium | §4.7 preference order (Unbound/encrypted), enable DNSSEC |
| F4 | `67/udp` treated as a binding to preserve — rogue-DHCP risk if Pi-hole DHCP ever enabled; `123/udp` is not a Pi-hole service | Medium | Neither port published; §4.6 |
| F5 | `/etc/resolv.conf` hand-edit advice conflicts with resolved-managed file; stub-listener guidance unnecessary (live: uplink mode, independent upstreams) | Medium | §4.4 corrected; drop-in template added |
| F6 | Google Custom DNS mechanism asserted without verification; possible mandatory Secondary DNS; rollback propagation overstated | Medium | §2.2.6, §4.11, Phase 2/3 verification steps |
| F7 | No Pi-hole config in restic backup scope; unbounded FTL DB/log growth on single disk; query log sensitivity | Medium | §4.8; retention/privacy settings in Phase 1 |
| F8 | Container DNS cascade (cloudflared/Immich depend on host DNS) unaddressed | Medium | Independent host upstreams + explicit `dns:` for cloudflared; §4.9 |
| F9 | Admin UI over cleartext HTTP on all interfaces | Low | LAN-IP bind, prefer HTTPS; §4.5 |
| F10 | Connectivity-check/router-critical domains, DoH/Private-DNS bypass scope, IPv6 mitigation vagueness | Low | §4.10, §2.2.5, Phase 3 tests |
