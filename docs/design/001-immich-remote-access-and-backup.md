# Design Document 001: Immich Remote Access & Low-Cost Off-Site Backup

- **Status**: Approved (Ready for Implementation)
- **Date**: 2026-12-07 (Approved 2026-12-08)

### Implementation Progress
- [x] Design document created, sanitized for public Git, and approved
- [x] Immich admin account initialized (`isInitialized: true`, `isOnboarded: true`)
- [ ] Phase 0: Install `smartmontools`, switch to wired Ethernet + router DHCP reservation, verify Immich automatic DB backups (wired Ethernet done 2026-12-09; rest pending)
- [x] Phase 1: Cloudflare DNS + `cloudflared` tunnel deployment (live 2026-12-09, both hostnames verified)
- [ ] Phase 2: Immich mobile apps (Android & iOS) + `immich-go` Google Takeout migration
- [ ] Phase 3: `restic` + Backblaze B2 off-site backup + `systemd` timer + restore drill
- [ ] Phase 4: Immich 2FA + second user account, Cloudflare WAF, Uptime Kuma monitors (Immich ping + SMART Push) (Kuma monitors partially created 2026-12-09; 2FA/WAF dashboard check pending, SECURITY-REVIEW-2026-12-09 L7)

---

## 1. Goal & Requirements

1. **Remote Photo Hosting (Immich)**: Host photos and videos on a home Linux server using Immich so two users can browse and back up photos from **Android and iOS** phones both at home and away from home.
2. **No Tailscale on Phones**: Both phones run a separate local "VPN" app to filter unsafe domains (e.g., NextDNS, AdGuard, RethinkDNS). Because Android and iOS only permit **one active VPN slot** at a time, Tailscale cannot be kept active on the phones.
3. **Domain Available**: The owner owns a domain name and can use it for HTTPS remote access.
4. **Ultra-Low-Cost Off-Site Backup**: Back up the photo library and Immich database to a remote server for as little dollar cost as possible, with client-side encryption.
5. **Coexistence with Multi-Account Google Photos**: Keep photos in Google Photos across multiple Google accounts as well, while using Immich as the unified, long-term personal archive and viewer across all of those accounts.

---

## 2. Current Environment & Assumptions

### 2.1 Observed Environment (Sanitized)

| Component | Observed State |
| :--- | :--- |
| **OS / Kernel** | Ubuntu 26.04.1 LTS (`x86_64`) |
| **CPU / GPU** | Multi-core x86_64 Intel CPU with hardware video acceleration (`/dev/dri/renderD128` present) |
| **Memory** | ~14 GiB RAM + 4 GiB swap |
| **Storage** | Single ~1.8 TiB `ext4` primary disk mounted on `/` (~1.7 TiB free, no RAID). Secondary ~238 GiB unmounted drive present. |
| **Network** | Connected over **Wi-Fi** on a private `/24` LAN (`<SERVER_LAN_IP>`); wired **Ethernet** interface is currently **DOWN**. |
| **Firewall / VPN** | Host firewall (`ufw`) is **active**. `tailscaled` is installed/active on the host. |
| **Docker** | Docker Engine + Docker Compose v5 installed. |
| **Existing Containers** | **Immich** (`immich_server:v3` on port `2283`, `immich_machine_learning:v3`, `immich_postgres`, `valkey/valkey:9`) deployed at `<IMMICH_DIR>`. **Pi-hole** (`pihole/pihole:latest`, live v6.6.1) publishing ports `53`, `80`, `443` (`67`/`123` exposed but unpublished; DHCP off — see Design 002). **Uptime Kuma** (`louislam/uptime-kuma:2`) on port `3001`. |

### 2.2 Assumptions

1. **Phone VPN Slot**: The domain-filtering app on Android and iOS uses the OS's single VPN API, so remote access to Immich must work over standard HTTPS (`443`) without requiring a second VPN client.
2. **Domain Control**: The owner can update DNS nameservers (e.g., delegate to Cloudflare Free DNS) or manage DNS records for their domain.
3. **Router / ISP**: Opening inbound ports `80`/`443` on the home router is undesirable (and the ISP may use CGNAT or a dynamic IP). Furthermore, host ports `80` and `443` are already bound by Pi-hole.
4. **Library Size**: Total `/` usage is currently ~36 GiB, so the photo/video library is assumed to be small initially (< 100 GiB) and likely to grow to ~100 GiB–1 TiB over time.
5. **Existing Immich Data**: `<IMMICH_DIR>/{library,postgres,.env}` already contains live state and must be preserved—not overwritten.
6. **Multi-Account Google Photos**: Existing historical photos live across multiple Google Photos accounts (to be consolidated into Immich), and phones will continue backing up to both Google Photos and Immich.

---

## 3. System Architecture

```mermaid
flowchart LR
    subgraph Phones["Android & iOS Phones (with DNS-Filtering VPN)"]
        App["Immich Mobile App"]
    end

    subgraph Internet["Public Internet"]
        CF["Cloudflare Edge + WAF + TLS<br/>(photos.yourdomain.com)"]
        B2["Backblaze B2<br/>(Encrypted Restic Repo)"]
    end

    subgraph Home["Home LAN"]
        subgraph Host["Home Server (Ubuntu 26.04)"]
            CFD["cloudflared container<br/>(Outbound-only tunnel)"]
            Immich["immich_server :2283<br/>+ postgres + valkey + ML"]
            Restic["restic + systemd timer<br/>(Daily encrypted backup)"]
            Pihole["pihole :53/:80/:443"]
            Kuma["uptime-kuma :3001"]
        end
    end

    App -- "Away from home (HTTPS)" --> CF
    CF -- "Encrypted Tunnel" --> CFD
    CFD -- "http://immich_server:2283" --> Immich
    App -- "At home on Wi-Fi<br/>(http://&lt;SERVER_LAN_IP&gt;:2283)" --> Immich
    Restic -- "Client-side AES-256" --> B2
    Kuma -. "Health check" .-> Immich
```

---

## 4. Remote Access Design

### 4.1 Recommended Approach: Cloudflare Tunnel (`cloudflared`)

Run `cloudflared` in Docker on the home server and expose `photos.yourdomain.com` (Immich) and `status.yourdomain.com` (Uptime Kuma) through Cloudflare's Free plan.

**Why this fits the current setup best:**
- **Compatible with phone DNS-filtering VPNs**: Mobile apps connect to `https://photos.yourdomain.com` over standard HTTPS—no second VPN needed.
- **No port 80/443 conflict with Pi-hole**: Pi-hole currently binds `0.0.0.0:80` and `0.0.0.0:443` (hardening to LAN-IP-only binds tracked in Design 002 §4.4). `cloudflared` initiates an **outbound-only** connection to Cloudflare Edge and forwards traffic internally to `http://immich_server:2283` (via shared Docker network) or `http://uptime-kuma:3001`, requiring zero host port bindings.
- **Zero open router ports & CGNAT-proof**: `ufw` stays locked down and no port forwarding is needed on the home router.
- **Free TLS & Edge Security**: Automatic HTTPS certificates, DDoS mitigation, and Cloudflare WAF rules (country geo-blocking, rate-limiting, managed rulesets).
- **Home Wi-Fi Fast Path**: Immich's mobile app supports **Automatic URL Switching** (local URL `http://<SERVER_LAN_IP>:2283` when connected to your home Wi-Fi SSID, external URL `https://photos.yourdomain.com` otherwise). This gives full LAN speed at home and bypasses Cloudflare's upload size limit for large videos.
- **Single tunnel, multiple services**: One `cloudflared` instance can route multiple hostnames to different internal services (Immich, Uptime Kuma) via Cloudflare Tunnel ingress rules.

#### 4.1.1 Tunnel Architecture

```mermaid
flowchart LR
    subgraph Internet["Public Internet"]
        CF["Cloudflare Edge<br/>TLS Termination + WAF"]
    end

    subgraph Home["Home LAN"]
        subgraph Tunnel["cloudflared container"]
            direction TB
            Ingress["Ingress Rules"]
            ImmichRoute["photos.yourdomain.com
→ http://immich_server:2283"]
            KumaRoute["status.yourdomain.com
→ http://uptime-kuma:3001"]
        end
        Immich["immich_server :2283"]
        Kuma["uptime-kuma :3001"]
    end

    CF -- "Encrypted Tunnel (QUIC)" --> Ingress
    Ingress --> ImmichRoute --> Immich
    Ingress --> KumaRoute --> Kuma
```

#### 4.1.2 Cloudflare Access for Admin Interfaces

**Uptime Kuma** (`status.yourdomain.com`) should be protected by **Cloudflare Access** (Zero Trust → Access → Applications) with an email OTP or GitHub/Google OAuth policy. This allows remote HTTPS access to disk health dashboards without exposing the Uptime Kuma login page to the public internet.

**Immich** (`photos.yourdomain.com`) should **not** use Cloudflare Access (interactive login breaks mobile background sync). Instead, rely on:
- Immich's built-in authentication + **2FA/MFA** (required)
- Public registration **disabled** (Administration → Settings)
- Cloudflare WAF: geo-blocking (allow only your country) + rate limiting (e.g., 100 req/min /ip)

### 4.2 Alternatives Considered

| Option | Pros | Cons | Verdict |
| :--- | :--- | :--- | :--- |
| **Cloudflare Tunnel (`cloudflared`)** | Free, no open ports, works behind CGNAT, no Pi-hole port conflict, works with phone DNS VPN, multi-service ingress, Cloudflare Access for admin UIs | **100 MB per-request upload limit** on Free plan; Cloudflare terminates TLS at edge | **Recommended** (with LAN URL switching for >100 MB videos) |
| **Router Port Forward (80/443) + Caddy + DDNS** | No 100 MB limit, full end-to-end TLS | Exposes home IP, fails behind CGNAT, conflicts with Pi-hole on 80/443 | Not recommended |
| **Cheap VPS ($4/mo) or Oracle Free Tier + WireGuard + Caddy/Pangolin** | No 100 MB limit, hides home IP, works behind CGNAT | Extra server to maintain, $0–$5/mo cost | Best upgrade path if remote >100 MB video uploads become a hard requirement |

---

## 5. Low-Cost Off-Site Backup Design

### 5.1 What to Back Up (and What to Skip)

Immich stores generated caches alongside originals. Even though photos also exist across Google Photos accounts, **Immich is your unified, full-resolution master archive** (Google Photos does not preserve Immich's consolidated multi-account timeline, albums, face tags, or original quality if any Google account uses *Storage Saver*). Backing up only essential data keeps cloud storage costs minimal:

- **MUST back up**:
  1. `UPLOAD_LOCATION/library/` (organized original photos/videos)
  2. `UPLOAD_LOCATION/upload/` (newly uploaded originals before/without storage template)
  3. `UPLOAD_LOCATION/profile/` (user profile assets)
  4. **PostgreSQL database dump** (e.g., `pg_dumpall` output or Immich's built-in `UPLOAD_LOCATION/backups/*.sql.gz`—**never** copy the live `postgres/` data directory while Postgres is running).
- **SKIP (regenerable by Immich)**:
  - `UPLOAD_LOCATION/thumbs/` (thumbnails)
  - `UPLOAD_LOCATION/encoded-video/` (transcoded playback videos)

### 5.2 Remote Storage Cost Comparison

*(Approximate public pricing; verify current rates before signup.)*

| Provider | Storage Cost | Egress / Restore Cost | Minimum / Catch | Best For |
| :--- | :--- | :--- | :--- | :--- |
| **Backblaze B2** | **~$0.006 / GB / mo** (~$6/TB/mo) | Free up to 3x stored data/mo (or $0 via Cloudflare Bandwidth Alliance) | Pay-as-you-go; tiny API call fees | **Best < 500 GB** (100 GB ≈ **$0.60/mo**, 250 GB ≈ **$1.50/mo**) |
| **Cloudflare R2** | $0.015 / GB / mo ($15/TB/mo) | **$0** | **10 GB/mo free tier**; 2.5x pricier than B2 per GB above ~50 GB | Tiny libraries (< 50 GB) |
| **Hetzner Storage Box (BX11)** | **~€3.20 / mo (~$3.50/mo) for 1 TB** | **$0** | Flat 1 TB minimum (pay ~$3.50 even if you only use 50 GB) | **Best ≥ 500 GB** (500 GB–1 TB for ~$3.50/mo) |
| **AWS S3 Glacier Deep Archive** | ~$0.00099 / GB / mo (~$1/TB/mo) | Expensive (~$0.02/GB + request fees), 12–48 hr restore | 180-day minimum storage; incompatible with standard `restic prune` | Archival only (high surprise-bill risk on restore) |

### 5.3 Backup Tooling: `restic` + Backblaze B2

- **Tool**: `restic` (single static binary, native S3/B2 support).
- **Security**: Client-side **AES-256** encryption before data leaves the home server. Backblaze only sees encrypted chunks.
- **Efficiency**: Content-defined deduplication + incremental snapshots (daily runs only upload new photos and the latest DB dump).
- **Automation**: Daily `systemd` service + timer (`restic-immich.service` / `restic-immich.timer`), plus retention policy (e.g., `--keep-daily 7 --keep-weekly 4 --keep-monthly 6`).

---

## 6. What to Be Wary Of (Risks & Gotchas)

1. **Cloudflare Free 100 MB Upload Limit**:
   - Cloudflare's Free plan rejects single HTTP requests larger than **100 MB** (`413 Payload Too Large`). Long 4K phone videos (> 100 MB) will fail to upload *while away from home*.
   - **Mitigation**: Configure Immich mobile app's **Automatic URL Switching** so large videos automatically upload over LAN (`http://<SERVER_LAN_IP>:2283`) as soon as the phone joins home Wi-Fi. If remote >100 MB video upload is mandatory, switch to a $0–$4/mo VPS + WireGuard reverse proxy instead of Cloudflare Tunnel.
2. **Cloudflare Terms of Service & TLS Termination**:
   - Cloudflare terminates TLS at its edge, meaning Cloudflare can technically inspect traffic inside the tunnel (though Immich authentication still protects your account). Serving massive volumes of non-HTML video through Cloudflare's free CDN can also brush against Cloudflare's self-serve ToS (Section 2.8) if abused, though typical personal family photo sync is low-volume.
3. **Cloudflare Access Breaks Mobile Background Sync**:
   - Do **not** place a standard interactive Cloudflare Access login gate (e.g., email OTP) in front of `photos.yourdomain.com`—it will block the iOS/Android Immich app's background API calls. Instead, rely on Immich's built-in authentication + **2FA/MFA**, disable public signup, and optionally add Cloudflare WAF geo-blocking (allow only your country) + rate limiting.
4. **Live PostgreSQL Directory Backups = Corruption**:
   - Never back up `<IMMICH_DIR>/postgres` directly while `immich_postgres` is running. Always back up Immich's generated database dumps (`UPLOAD_LOCATION/backups/`) or run `docker exec -t immich_postgres pg_dumpall -c -U postgres | gzip`.
5. **Single-Disk Hardware & Wi-Fi Connection**:
   - The server currently runs on Wi-Fi (wired Ethernet is down) and has a single 1.8 TiB ext4 disk with no RAID.
   - **Action**: Connect an Ethernet cable for stability and configure a static DHCP reservation on your router. Monitor disk health with `smartmontools` (`smartctl`).
6. **Losing the Restic Encryption Password**:
   - If you lose your `RESTIC_PASSWORD`, your off-site backup in Backblaze B2 is **permanently unrecoverable**. Store it in your password manager (and/or a printed emergency sheet)—never in this public Git repo.
7. **Existing Live Immich Deployment**:
   - Immich is already running at `<IMMICH_DIR>`. Do not recreate or wipe its volumes. Also note the `immich_server:v3` floating tag—pinning exact version tags (and reading release notes before upgrading) prevents surprise breaking schema changes.
8. **Exposed Service Security**:
   - Enable **2FA/MFA** on all user accounts, use long unique passwords, and verify user registration is disabled in Immich Administration settings.
9. **Running Google Photos + Immich Side-by-Side**:
   - **"Free up space" trap**: Using *Free up space* in the Google Photos mobile app deletes local photos from the phone. If Immich hasn't finished uploading them yet, Immich will miss them—always confirm Immich sync is complete first.
   - **Google Takeout metadata**: When importing historical photos from multiple Google accounts, never import raw Google Takeout zips directly (dates/locations live in `.json` sidecars). Use **`immich-go`** to merge sidecar metadata, preserve albums, and deduplicate across accounts.
   - **Original Quality vs. Storage Saver**: If any Google account uses *Storage Saver* (compressed), Immich holds the only full-resolution copy—making the `restic` + B2 backup essential.
   - **No two-way deletion sync**: Deleting a photo in Google Photos does not delete it in Immich (and vice versa).

---

## 7. Step-by-Step Setup Instructions

### Phase 0: Pre-Flight on the Home Server

1. **Switch to Wired Ethernet (Recommended)**:
   - Plug in an Ethernet cable and configure a DHCP reservation on your router so `<SERVER_LAN_IP>` stays fixed.
2. **Verify Existing Immich & Database Backups**:
   - Check `<IMMICH_DIR>/.env` to note your `UPLOAD_LOCATION` and `DB_USERNAME`.
   - In the Immich Web UI (`http://<SERVER_LAN_IP>:2283`), go to **Administration → Settings → Backup Settings** and verify automatic database backups are enabled (writes `.sql.gz` files to `UPLOAD_LOCATION/backups/`).
3. **Check Disk Health**:
   ```bash
   sudo apt-get update && sudo apt-get install -y smartmontools
   sudo smartctl -H <PRIMARY_DISK>
   ```

### Phase 1: Cloudflare DNS & Cloudflare Tunnel (`cloudflared`)

1. **Move Domain DNS to Cloudflare (Free Plan)**:
   - Create a free Cloudflare account and add your domain (`yourdomain.com`).
   - Update your domain registrar's nameservers to the two nameservers Cloudflare provides.
   - Enable **Automatic HTTPS Rewrites** and **Always Use HTTPS** in Cloudflare SSL/TLS settings.
2. **Create a Cloudflare Tunnel**:
   - Go to **Cloudflare Zero Trust** (free tier) → **Networks → Tunnels → Create a tunnel**.
   - Select **Cloudflared**, name it `immich-tunnel`, and copy the **Tunnel Token** (store it safely; never commit to Git).
3. **Configure Tunnel Ingress Rules via Version-Controlled `config.yml` (Recommended)**:
   - Create template `compose/cloudflared-config.yml.example` (tracked in Git); render it to `compose/cloudflared-config.yml` (gitignored, mounted read-only):
     ```yaml
     tunnel: <TUNNEL_ID>
     credentials-file: /etc/cloudflared/credentials.json
     ingress:
       - hostname: photos.yourdomain.com
         service: http://immich_server:2283
       - hostname: status.yourdomain.com
         service: http://uptime-kuma:3001
       - service: http_status:404
     ```
   - Obtain `<TUNNEL_ID>` from Cloudflare Zero Trust → Networks → Tunnels → `immich-tunnel` (Overview tab).
   - Download `credentials.json` from the same page (store securely; never commit to Git).
   - *Alternative*: Dashboard-managed ingress (Networks → Tunnels → Edit → Public Hostnames) works but creates drift risk — no GitOps, no disaster recovery from code.
   - **Rule 1**: Hostname `photos.yourdomain.com` → Service `http://immich_server:2283` (HTTP)
   - **Rule 2**: Hostname `status.yourdomain.com` → Service `http://uptime-kuma:3001` (HTTP)
   - **Catch-all**: `http_status:404` (reject unmatched hostnames)
4. **Protect Uptime Kuma with Cloudflare Access**:
   - Go to **Zero Trust → Access → Applications → Add an application** → **Self-hosted**.
   - Application Domain: `status.yourdomain.com`
   - Policy: **Email OTP** (send to your email) or **GitHub/Google OAuth** (if configured).
   - This secures the disk health dashboard without exposing Uptime Kuma's login page.
   - *Do not* add an Access policy for `photos.yourdomain.com` — it breaks Immich mobile background sync.
5. **Deploy `cloudflared` Container via Docker Compose**:
   - Use the project's `compose/compose.yaml` (see repository) which includes:
     - Pinned image tag (e.g., `cloudflare/cloudflared:2024.12.0` — update via Dependabot/renovate)
     - Health check endpoint (`http://localhost:2000/ready`)
     - Resource limits (CPU/memory)
     - Logging driver configuration
     - Shared Docker network `immich_default` for Immich, `uptime-kuma_default` for Uptime Kuma
   - The compose service references `${CLOUDFLARE_TUNNEL_TOKEN}` from `compose/.env` (excluded by `.gitignore`).
   - Example service definition:
     ```yaml
     services:
       cloudflared:
         image: cloudflare/cloudflared:2024.12.0
         container_name: cloudflared
         restart: unless-stopped
         command: tunnel --no-autoupdate --config /etc/cloudflared/config.yml run
         environment:
           - TUNNEL_TOKEN=${CLOUDFLARE_TUNNEL_TOKEN}
         networks:
           - immich_default
           - uptime-kuma_default
         volumes:
           - ./cloudflared-config.yml:/etc/cloudflared/config.yml:ro
           - ./tunnel-credentials.json:/etc/cloudflared/credentials.json:ro
         healthcheck:
           test: ["CMD", "cloudflared", "tunnel", "healthcheck"]
           interval: 30s
           timeout: 10s
           retries: 3
           start_period: 60s
         deploy:
           resources:
             limits:
               cpus: '0.5'
               memory: 128M
         logging:
           driver: "json-file"
           options:
             max-size: "10m"
             max-file: "3"
         # Optional: expose metrics for Prometheus scraping (bind to localhost only)
         # ports:
         #   - "127.0.0.1:2000:2000"

     networks:
       immich_default:
         external: true
       uptime-kuma_default:
         external: true
     ```
6. **Start and Verify**:
   - Ensure rendered `compose/cloudflared-config.yml` (from the `.example` template) and `compose/tunnel-credentials.json` exist (both gitignored).
   - Run `docker compose -f compose/compose.yaml up -d cloudflared`
   - Verify `https://photos.yourdomain.com` loads Immich from a phone on cellular data (Wi-Fi off).
   - Verify `https://status.yourdomain.com` prompts for Cloudflare Access email OTP.
   - Check tunnel health in Cloudflare Zero Trust → Networks → Tunnels → `immich-tunnel` (should show "Healthy" with connector count > 0).
   - Verify `docker compose -f compose/compose.yaml ps cloudflared` shows "healthy" status.

### Phase 2: Immich Mobile App Setup (Android & iOS)

1. Install the **Immich** app on both phones (ensure app version matches your server's major version — pin server image tag, e.g., `immich-server:v1.115.0`, and update mobile apps in lockstep).
2. Sign in using `https://photos.yourdomain.com` (works anywhere, even with your DNS-filtering VPN active).
3. Enable **Automatic URL Switching** in Immich App Settings → **Networking**:
   - Add your home Wi-Fi SSID(s).
   - Set **Local Server URL**: `http://<SERVER_LAN_IP>:2283`
   - Set **External Server URL**: `https://photos.yourdomain.com`
   - *Result*: Fast local uploads at home (and no 100 MB limit for 4K videos), seamless HTTPS access away from home.
4. **Consolidate Existing Google Photos Accounts (One-Time Migration)**:
   - Export each Google Photos account via **Google Takeout** and import using **`immich-go`** (`immich-go upload from-google-photos ...`), which merges `.json` sidecar EXIF/GPS/album metadata and deduplicates across accounts. Use Immich **Partner Sharing** between your and your wife's Immich accounts if you want separate logins with a shared view.

### Phase 3: Off-Site Encrypted Backups (`restic` + Backblaze B2)

1. **Create Backblaze B2 Bucket & Key**:
   - Sign up for Backblaze B2, create a **Private** bucket (e.g., `immich-offsite-backup`).
   - Create an **Application Key** restricted to that single bucket with Read/Write permissions. Note `keyID` and `applicationKey`.
2. **Install `restic` on the Server**:
   ```bash
   sudo apt-get update && sudo apt-get install -y restic
   ```
3. **Store Backup Credentials Safely (Outside Git)**:
   - Create `/etc/restic/b2.env` (`chmod 600`, owned by `root:root`) with:
     - `AWS_ACCESS_KEY_ID=<B2_keyID>`
     - `AWS_SECRET_ACCESS_KEY=<B2_applicationKey>`
     - `RESTIC_REPOSITORY=s3:https://s3.<your-b2-region>.backblazeb2.com/<your-bucket-name>`
     - `RESTIC_PASSWORD=<strong-random-password-saved-in-password-manager>`
4. **Initialize & Run First Backup**:
   ```bash
   set -a && source /etc/restic/b2.env && set +a
   sudo -E restic init
   sudo -E restic backup \
     <IMMICH_UPLOAD_LOCATION>/library \
     <IMMICH_UPLOAD_LOCATION>/upload \
     <IMMICH_UPLOAD_LOCATION>/profile \
     <IMMICH_UPLOAD_LOCATION>/backups
   ```
   *(Adjust paths to match your actual `UPLOAD_LOCATION` in `<IMMICH_DIR>/.env`, and verify Immich's DB backup folder is populated.)*
5. **Automate with `systemd` Timer**:
   - Create a daily `systemd` service & timer (`/etc/systemd/system/restic-immich.service` and `.timer`) that runs `restic backup` followed by `restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune`.
6. **Perform a Restore Drill**:
   - Test restoring a single photo and the `.sql.gz` DB dump to `/tmp/restore-test` using `restic restore latest --target /tmp/restore-test` to prove the backup works.

### Phase 4: Hardening & Monitoring

1. **Immich Account Security**:
   - Enable **2FA** on all user accounts.
   - Verify public registration is disabled.
2. **Cloudflare WAF (Free Tier)**:
   - Add a custom WAF rule in Cloudflare: block or challenge requests to `photos.yourdomain.com` where `ip.src.country` is not your home country.
   - **Travel mitigation**: Before traveling, either (a) add destination country to WAF allowlist, or (b) use Cloudflare Access with **Service Tokens** for the Immich mobile app — generate a token in Zero Trust → Access → Service Auth, configure the app to send `Authorization: Bearer <token>` header (bypasses WAF geo-block).
3. **Uptime Kuma (`http://<SERVER_LAN_IP>:3001`)**:
   - Add an HTTP monitor for `https://photos.yourdomain.com/api/server/ping` (returns `{"res":"pong"}`) to alert you if the tunnel or Immich goes down.
   - **SMART Disk Health Monitoring**: `smartctl` cannot be queried directly over HTTP on its own, so use one of these two patterns:
     - **Recommended (Zero extra containers — Uptime Kuma Push Monitor)**: Create a **Push** monitor in Uptime Kuma (with a 25-hour heartbeat interval) and run a daily `systemd` timer on the host that executes `smartctl -H <PRIMARY_DISK>`. On pass, it calls Uptime Kuma's push URL:
       - From host: `http://<SERVER_LAN_IP>:3001/api/push/<token>?status=up&msg=PASSED`
       - From container: `http://uptime-kuma:3001/api/push/<token>?status=up&msg=PASSED`
       You get alerted both if SMART fails *and* if the check stops running.
     - **Optional (Full SMART Web UI over HTTPS)**: Deploy **Scrutiny** (`ghcr.io/analogj/scrutiny`) if you want a visual dashboard of temperatures, wear levels, and SMART attributes.
   - **Remote HTTPS Access to Uptime Kuma**: Expose `status.yourdomain.com` -> `http://uptime-kuma:3001` through the same `cloudflared` tunnel, protected by **Cloudflare Access** (e.g., email OTP) so you can check both Immich and disk health remotely over HTTPS.

---

## 8. Validation Checklist (For Peer / LLM Review)

- [ ] Does remote access work on Android & iOS without disabling the phone's DNS-filtering VPN?
- [ ] Does `cloudflared` avoid port `80`/`443` conflicts with Pi-hole and avoid opening router ports?
- [ ] Is the 100 MB Cloudflare Free upload limit clearly accounted for (LAN URL switching)?
- [ ] Are live Postgres data files excluded in favor of consistent `pg_dump` / `backups/*.sql.gz` dumps?
- [ ] Are all secrets and PII/local network details kept out of Git?
- [ ] Is the off-site backup cost-minimized and client-side encrypted?
- [ ] Does `cloudflared` use a pinned image tag (not `:latest`)?
- [ ] Does `cloudflared` have a health check configured (native `cloudflared tunnel healthcheck`)?
- [ ] Does `status.yourdomain.com` (Uptime Kuma) require Cloudflare Access authentication?
- [ ] Does `photos.yourdomain.com` (Immich) **not** have Cloudflare Access (to allow mobile background sync)?
- [ ] Is Cloudflare WAF configured with geo-blocking + rate limiting for `photos.yourdomain.com`?
- [ ] Does the tunnel ingress route both `photos.yourdomain.com` → Immich and `status.yourdomain.com` → Uptime Kuma?
- [ ] Is tunnel ingress defined in version-controlled `compose/cloudflared-config.yml` (not dashboard-only)?
- [ ] Are `tunnel-credentials.json` and `cloudflared-config.yml` mounted read-only in compose?
- [ ] Is there a documented travel mitigation for WAF geo-blocking (allowlist or Service Tokens)?
- [ ] Does SMART push monitor use correct URL (`<SERVER_LAN_IP>:3001` from host, `uptime-kuma:3001` from container)?
- [ ] Can you restore a single file and the DB dump from the B2 backup (`restic restore`)?
- [ ] Does `restic check --read-data` pass (monthly data integrity verification)?
- [ ] Does `cloudflared` container show "healthy" status in `docker compose ps`?
- [ ] Is Immich server image pinned (e.g., `immich-server:v1.115.0`) matching mobile app version?

---

## 9. Future Planned Work (Out of Scope for This Design)

- **`002-pihole-router-dns.md` — Pi-hole as Primary LAN DNS for Google Router**: Configure the existing Docker Pi-hole container as the DNS resolver for the home Google router. Kept separate from this design to keep changes atomic; shares the **Phase 0 wired Ethernet** prerequisite (a LAN-wide DNS resolver should not depend on Wi-Fi). Repo-side hardening (v6 compose, LAN-IP binds, audit/verify/firewall scripts) is implemented; physical cutover pending — see Design 002 Implementation Progress.
