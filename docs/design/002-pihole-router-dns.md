# Design Document 002: Pi-hole as Primary LAN DNS Resolver for Google Router

- **Status**: Proposed (Ready for Validation)
- **Date**: 2026-12-08
- **Depends On**: [`001-immich-remote-access-and-backup.md`](./001-immich-remote-access-and-backup.md) (Phase 0 wired Ethernet prerequisite)

### Implementation Progress
- [ ] Phase 0: Switch host to wired Ethernet + static DHCP reservation on Google router
- [ ] Phase 1: Audit existing Docker Pi-hole configuration (`53/tcp`, `53/udp`, `80/tcp`, `443/tcp`, upstream DNS, `systemd-resolved`)
- [ ] Phase 2: Configure Google router Custom DNS to point to `<SERVER_LAN_IP>`
- [ ] Phase 3: Verify ad/tracker blocking, IPv6 behavior, and no DNS forwarding loops
- [ ] Phase 4: Document & test emergency DNS rollback procedure and Uptime Kuma DNS monitoring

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
| **Existing Pi-hole Container** | `pihole/pihole:latest` running in Docker, binding `0.0.0.0:53` (TCP/UDP), `67/udp` (DHCP), `80/tcp`, `443/tcp`, and `123/udp` (NTP). |
| **Other Containers** | Immich (`2283`), Uptime Kuma (`3001`). |

### 2.2 Assumptions

1. **Router**: The home router is a Google router (Google Wifi / Nest Wifi) managed via the Google Home app.
2. **DHCP Remains on Google Router**: Google Wifi / Nest Wifi does not allow disabling its built-in DHCP server without switching to Bridge Mode (which disables mesh and advanced router features). Therefore, the Google router will continue to act as the LAN DHCP server, and Pi-hole will act strictly as the **DNS resolver** (Pi-hole's built-in DHCP server remains disabled despite `67/udp` being mapped).
3. **Phone DNS-Filtering VPNs**: Phones running local DNS-filtering VPN apps (e.g., NextDNS/AdGuard) use encrypted DNS (DoH/DoT) inside their local VPN tunnel and will continue to bypass LAN DNS—Pi-hole primarily protects all other LAN devices.
4. **Wired Ethernet Prerequisite**: The server will be moved from Wi-Fi to wired Ethernet with a static DHCP IP reservation on the Google router before pointing the router's DNS to it.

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
- **Trade-off**: In Pi-hole's query log, **all LAN requests will appear to originate from `<ROUTER_IP>`** rather than individual client IPs. (Per-client visibility on a Google router would require shrinking the router's DHCP pool to 1 IP and enabling Pi-hole's DHCP server—an advanced workaround that is **not** recommended initially due to fragility with Google Nest mesh.)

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
4. **Host `ufw` Firewall & `systemd-resolved`**:
   - `ufw` is active on the host. Ensure `ufw` explicitly allows `53/tcp` and `53/udp` **only from `<LAN_SUBNET>`** (never expose port `53` to the public internet—open DNS resolvers get abused in amplification DDoS attacks).
   - Ubuntu's `systemd-resolved` binds `127.0.0.53:53` by default. Since Pi-hole is already running on `0.0.0.0:53`, verify `systemd-resolved` is properly configured (`DNSStubListener=no` or non-conflicting bind) so host OS DNS still works if the `pihole` container stops (host `/etc/resolv.conf` should point to a reliable upstream like `9.9.9.9` or `1.1.1.1`, **not** only to Pi-hole, so `apt` and `docker pull` still work if Pi-hole is down!).
5. **Pi-hole `:latest` Image Tag & Admin Exposure**:
   - Pinning `pihole/pihole:latest` can introduce breaking v5→v6 changes on watchtower/manual pulls. Pin a specific release tag and back up `etc-pihole/` before upgrading.
   - Keep Pi-hole's Web UI (`:80`/`:443`) **LAN-only** (do not expose it via `cloudflared` without strong Cloudflare Access protection).
6. **Split-Horizon DNS for Immich (Optional)**:
   - Once Pi-hole is the LAN DNS, you *could* add a Local DNS record in Pi-hole (`photos.yourdomain.com -> <SERVER_LAN_IP>`), **only if** you also run a local TLS reverse proxy on `:443`. Since `:443` is already used by Pi-hole and Immich mobile apps already support **Automatic URL Switching** (`http://<SERVER_LAN_IP>:2283` on home Wi-Fi), **do not** add a Local DNS override for `photos.yourdomain.com` unless you later deploy a dedicated reverse proxy.

---

## 5. Step-by-Step Setup Instructions

### Phase 0: Pre-Flight (Wired Ethernet & Static IP)

1. Connect the home server to your Google router (or LAN switch) via **wired Ethernet**.
2. In the **Google Home app** → **Wi-Fi → Settings → Advanced Networking → DHCP IP reservations**, reserve `<SERVER_LAN_IP>` for the server's Ethernet MAC address.
3. Verify `ufw` allows LAN DNS traffic only:
   ```bash
   sudo ufw allow from <LAN_SUBNET> to any port 53 proto udp
   sudo ufw allow from <LAN_SUBNET> to any port 53 proto tcp
   ```
4. Verify host OS `/etc/resolv.conf` does **not** depend solely on `127.0.0.1` (so the host can still pull Docker images if Pi-hole is stopped).

### Phase 1: Audit Pi-hole Configuration

1. Open the Pi-hole Admin UI (`http://<SERVER_LAN_IP>/admin`).
2. Under **Settings → DNS**:
   - Select your preferred upstream DNS (e.g., **Quad9 (filtered, DNSSEC)** or **Cloudflare**).
   - Ensure **Conditional Forwarding** is **unchecked** (prevents DNS loops with Google router).
   - Ensure **Interface settings** allow listening on the Docker/host interface (`Permit all origins` if needed behind Docker NAT, **only** while `ufw` restricts port `53` to `<LAN_SUBNET>`).
3. Verify Pi-hole responds to a test query from the host and another LAN machine:
   ```bash
   dig @<SERVER_LAN_IP> example.com +short
   ```

### Phase 2: Configure Google Router Custom DNS

1. Open the **Google Home app** → **Wi-Fi → Settings → Advanced Networking → DNS**.
2. Switch from **Automatic** to **Custom**.
3. Set **Primary DNS** to `<SERVER_LAN_IP>` (leave **Secondary DNS** blank if allowed, or note that adding a public secondary DNS will leak queries).
4. Save settings (the Google router may take 30–60 seconds to apply).

### Phase 3: Verification

1. From a laptop on the home Wi-Fi (with no VPN active), flush DNS cache and test:
   ```bash
   nslookup doubleclick.net
   ```
   Confirm it resolves to `0.0.0.0` (blocked by Pi-hole) and appears in Pi-hole's **Query Log** (coming from `<ROUTER_IP>`).
2. Test normal browsing, video streaming, and Immich mobile app connectivity.
3. Check for IPv6 DNS leaks using an online DNS leak test or `ipconfig /all` / `scutil --dns` on client devices.

### Phase 4: Monitoring & Emergency Rollback

1. **Uptime Kuma DNS Monitor**:
   - In Uptime Kuma (`http://<SERVER_LAN_IP>:3001`), add a **DNS** monitor targeting `<SERVER_LAN_IP>` (port `53`, resolving `example.com`) so you are alerted if Pi-hole stops resolving.
2. **30-Second Household Rollback**:
   - If the server is offline and household internet DNS is down: open the **Google Home app** → **Wi-Fi → Settings → Advanced Networking → DNS → Automatic** and save.

---

## 6. Validation Checklist

- [ ] Host is on wired Ethernet with a static DHCP reservation before changing router DNS.
- [ ] `ufw` restricts port `53` to `<LAN_SUBNET>` only (not open to WAN).
- [ ] Conditional Forwarding in Pi-hole is disabled (no DNS loop with `<ROUTER_IP>`).
- [ ] Host OS `/etc/resolv.conf` has a non-Pi-hole fallback so `docker` / `apt` still work if Pi-hole is stopped.
- [ ] No plaintext Pi-hole passwords, real LAN IPs, or router PII are committed to Git.
