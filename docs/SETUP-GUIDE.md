# Home Server Setup Guide (Beginner-Friendly)

> **Audience**: Someone with basic Linux comfort (can run commands, edit files) but
> new to Docker, self-hosting, Cloudflare, and infrastructure-as-code.
>
> **Goal**: A working, secure home server running Immich (photos), Pi-hole (ad
> blocking), Uptime Kuma (monitoring), with encrypted off-site backups and
> remote access — all managed from this repository.
>
> **Cost**: ~$0.60/month for backups (Backblaze B2, <100 GB). Everything else
> runs on hardware you already own. Cloudflare Tunnel is free.

---

## Table of Contents

1. [What You'll Need](#what-youll-need)
2. [Concepts in 2 Minutes](#concepts-in-2-minutes)
3. [Phase 0: Prepare the Server (Security Baseline)](#phase-0-prepare-the-server-security-baseline)
4. [Phase 1: Clone & Configure This Repo](#phase-1-clone--configure-this-repo)
5. [Phase 2: Cloudflare Tunnel (Remote Access)](#phase-2-cloudflare-tunnel-remote-access)
6. [Phase 3: Start the Services](#phase-3-start-the-services)
7. [Phase 4: Pi-hole as LAN DNS (Optional but Recommended)](#phase-4-pi-hole-as-lan-dns-optional-but-recommended)
8. [Phase 5: Backups & Monitoring](#phase-5-backups--monitoring)
9. [Phase 6: Verify Everything Works](#phase-6-verify-everything-works)
10. [Ongoing Maintenance](#ongoing-maintenance)
11. [Troubleshooting Cheat Sheet](#troubleshooting-cheat-sheet)

---

## What You'll Need

### Hardware
- A Linux server (old laptop, mini PC, Raspberry Pi 4/5, or desktop) running
  **Ubuntu 24.04+** or **Debian 12+**. This guide assumes Ubuntu 24.04.
- **Wired Ethernet connection** to your router (Wi-Fi works but is less
  reliable for a server — DNS and backups need stability).
- A domain name you own (e.g., `yourdomain.com`) — ~$12/year at Namecheap,
  Cloudflare, Porkbun, etc.

### Accounts (all free tiers)
- **Cloudflare** account (for DNS + Tunnel)
- **Backblaze B2** account (for encrypted backups)

### Time
- ~2–3 hours for first-time setup (much less if you're familiar with Docker).

---

## Concepts in 2 Minutes

| Component | What It Does | Why It Matters |
|-----------|--------------|----------------|
| **Docker** | Runs apps in isolated containers | Keeps Immich, Pi-hole, etc. separate and reproducible |
| **Docker Compose** | Defines all containers in one file | `docker compose up` starts everything |
| **Cloudflare Tunnel** | Secure HTTPS tunnel from your server to Cloudflare | No open router ports, free TLS, works behind CGNAT |
| **Pi-hole** | DNS sinkhole (blocks ads/trackers at the network level) | Protects all LAN devices (TVs, IoT, guests) |
| **Immich** | Self-hosted Google Photos alternative | Your photos, your hardware, no AI training |
| **restic + B2** | Encrypted, deduplicated backups to Backblaze | ~$0.60/mo, you hold the encryption key |
| **Uptime Kuma** | Monitoring dashboard + alerts | Know when something breaks |

**The key insight**: Your server only makes **outbound** connections (to
Cloudflare, to B2). No inbound ports opened on your router. This is why it's
secure and works behind carrier-grade NAT.

---

## Phase 0: Prepare the Server (Security Baseline)

> **Do this first.** Docker publishes ports that bypass UFW. Harden the host
> *before* starting any containers.

### 0.1 Install Ubuntu Server (if not already done)
Download Ubuntu Server 24.04 LTS, flash to USB (Rufus / BalenaEtcher), boot
the server, install with defaults. Create a user (e.g., `<USER>`).

### 0.2 Connect via Wired Ethernet
Plug an Ethernet cable from the server to your router. **Disable Wi-Fi** on
the server (or unplug it) so it only uses the wired connection.

```bash
# Verify you're on Ethernet (not Wi-Fi)
ip -brief address
# Look for UP on enp... or eth... (wired), DOWN on wlp... (Wi-Fi)
```

**Why wired?** DNS (Pi-hole) and backups need a stable, low-latency
connection. Wi-Fi drops cause DNS outages for the whole LAN.

### 0.3 Set a Static LAN IP (DHCP Reservation)
1. Find your server's MAC address:
   ```bash
   ip link show | grep -A1 "enp\|eth" | grep link/ether
   ```
2. Log into your router (Google Home app → Wi-Fi → Settings → Advanced
   Networking → DHCP IP reservations).
3. Reserve an IP for that MAC (e.g., `192.168.1.10`). **Write this down** —
   it's your `<SERVER_LAN_IP>`.

**Why static?** Pi-hole is the LAN DNS server. If its IP changes, every
device on your network loses DNS.

### 0.4 Install Docker & Docker Compose
```bash
sudo apt update && sudo apt install -y docker.io docker-compose-plugin git curl
sudo usermod -aG docker $USER
newgrp docker   # or log out/in
docker compose version   # should print v2.x
```

**Security note**: The `docker` group is root-equivalent. Only add trusted
users.

### 0.5 Install Helper Tools
```bash
sudo apt install -y restic smartmontools jq gettext chrony
```
- `restic`: backups
- `smartmontools`: disk health (SMART)
- `jq`: JSON parsing (used by scripts)
- `gettext`: provides `envsubst` for rendering Cloudflare config
- `chrony`: time synchronization (critical for TLS, restic, logs)

### 0.6 Configure Time Synchronization
```bash
sudo systemctl enable --now chrony
chronyc tracking   # verify "Reference ID" shows a valid source
```

**Why?** TLS certificates, restic repository integrity, and log correlation
all require accurate time.

### 0.7 Add Swap (Prevents OOM Kills)
```bash
# Create 4 GB swap file (adjust for your RAM; 2x RAM is a good rule)
sudo fallocate -l 4G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
```

**Why?** Immich ML and restic can spike memory. Swap prevents the OOM killer
from taking down containers.

### 0.8 Harden SSH & Host Firewall (Before Docker)
```bash
# 1. SSH server: install if missing (fresh Ubuntu Server may ship only the
#    client — symptom: "can't read /etc/ssh/sshd_config" / "Unit ssh.service
#    not found"). Skip this whole step if you only use the local console.
sudo apt install -y openssh-server

# 2. SSH: disable password auth, use keys only.
#    WARNING: set up key-based login FIRST (ssh-copy-id from your client,
#    test in a NEW terminal) and keep your current session open — disabling
#    password auth before keys work will lock you out.
#    Use a drop-in (Ubuntu 24.04 pattern); 00- sorts first and sshd uses
#    the first obtained value, so this wins over cloud-init defaults.
sudo tee /etc/ssh/sshd_config.d/00-hardening.conf > /dev/null <<'EOF'
PasswordAuthentication no
PubkeyAuthentication yes
EOF
sudo sshd -t   # validate config — must print nothing
sudo sshd -T | grep -iE 'passwordauthentication|pubkeyauthentication'  # verify effective values
sudo systemctl reload ssh

# 2. UFW: default deny, allow SSH + LAN services
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow ssh
# Allow LAN access to Pi-hole DNS, Immich, Uptime Kuma (Docker bypasses UFW;
# the DOCKER-USER rules in Phase 5.8 are the real control, but this is defense in depth)
sudo ufw allow from 192.168.1.0/24 to any port 53 proto udp
sudo ufw allow from 192.168.1.0/24 to any port 53 proto tcp
sudo ufw allow from 192.168.1.0/24 to any port 2283 proto tcp
sudo ufw allow from 192.168.1.0/24 to any port 3001 proto tcp
sudo ufw allow from 192.168.1.0/24 to any port 443 proto tcp
sudo ufw enable

# 3. Verify
sudo ufw status verbose
```

**Why now?** Docker's published ports bypass UFW via DNAT. These UFW rules
are defense in depth; the real control is the DOCKER-USER chain (Phase 5.8).

---

## Phase 1: Clone & Configure This Repo

### 1.1 Clone the Repository
```bash
cd ~
git clone https://github.com/<YOUR-GITHUB>/home-server.git
cd home-server
```

### 1.2 Create Your Environment File
```bash
cd compose
cp .env.example .env
chmod 600 .env
```

### 1.3 Fill in `.env` (Required Values)

Open `.env` in your editor (`nano .env`) and replace **every** `CHANGEME_*`
value. Here's what each one means:

| Variable | What to Put | How to Generate |
|----------|-------------|-----------------|
| `CLOUDFLARE_TUNNEL_ID` | From Cloudflare (Phase 2) | Leave blank for now |
| `DB_USERNAME` | Postgres username | `postgres` (default) |
| `DB_PASSWORD` | Postgres password | `openssl rand -base64 32` |
| `DB_DATABASE_NAME` | Postgres database name | `immich` (default) |
| `REDIS_PASSWORD` | Valkey/Redis password | `openssl rand -base64 32` |
| `JWT_SECRET` | Immich auth secret | `openssl rand -base64 32` |
| `FTLCONF_webserver_api_password` | Pi-hole admin password (v6) | `openssl rand -base64 32` |
| `PIHOLE_DNS_UPSTREAMS` | Upstream DNS (semicolon-separated) | `9.9.9.9;1.1.1.1` (Quad9 + Cloudflare) |
| `PIHOLE_PRIVACY_LEVEL` | Log anonymization (0–3) | `1` (anonymize client IPs) |
| `UPTIME_KUMA_PUSH_TOKEN` | From Uptime Kuma (Phase 5.7) | Leave blank for now |
| `AWS_ACCESS_KEY_ID` | Backblaze B2 Key ID | From Backblaze (Phase 5.1) |
| `AWS_SECRET_ACCESS_KEY` | Backblaze B2 Application Key | From Backblaze (Phase 5.1) |
| `RESTIC_REPOSITORY` | B2 repo URL | `s3:https://s3.us-west-004.backblazeb2.com/immich-backup` |
| `RESTIC_PASSWORD` | Restic encryption password | `openssl rand -base64 32` — **SAVE THIS SECURELY** |
| `IMMICH_DATA_DIR` | Where Immich data lives on host | `/home/<USER>/immich-data` |
| `SERVER_LAN_IP` | Your static LAN IP from Phase 0.3 | `192.168.1.10` |
| `LAN_SUBNET` | Your LAN in CIDR | `192.168.1.0/24` |
| `DOMAIN` | Your domain | `yourdomain.com` |
| `TZ` | Your timezone | `America/Los_Angeles` |

**Critical**: `RESTIC_PASSWORD` **cannot be recovered if lost**. Save it in
your password manager AND print a copy for your offline backup.

### 1.4 Create Data Directories
```bash
mkdir -p ~/immich-data/{library,upload,profile,backups,postgres,redis,pihole/{etc,dnsmasq},uptime-kuma,model-cache}
```

---

## Phase 2: Cloudflare Tunnel (Remote Access)

This gives you `https://photos.yourdomain.com` and `https://status.yourdomain.com`
without opening any router ports.

### 2.1 Move Your Domain to Cloudflare
1. Create a free Cloudflare account.
2. Add your domain (`yourdomain.com`).
3. At your domain registrar (Namecheap, GoDaddy, etc.), change the
   nameservers to the two Cloudflare provides.
4. Wait for DNS propagation (can take a few minutes to 24 hours).

### 2.2 Create the Tunnel (Locally-Managed, Credentials-File Mode)

> **Why locally?** Dashboard-created tunnels use a *token* and are managed
> remotely — there is no `credentials.json` to download for them. This repo
> uses credentials-file mode (GitOps: ingress lives in
> `compose/cloudflared-config.yml`), where `cloudflared tunnel create`
> generates the JSON locally. If you already created a dashboard tunnel
> named `immich-tunnel`, delete it first (Zero Trust → Networks → Tunnels
> → ⋯ → Delete) to avoid name confusion.

1. Log in (opens your browser — pick your account + domain; creates
   `~/.cloudflared/cert.pem`):
   ```bash
   mkdir -p ~/.cloudflared
   docker run --rm -it --user "$(id -u):$(id -g)" -e HOME="$HOME" -v "$HOME/.cloudflared:$HOME/.cloudflared" \
     cloudflare/cloudflared tunnel login
   ```
   > **fish shell?** Use `--user (id -u):(id -g)` (no `$`, no quotes) instead
   > of `"$(id -u):$(id -g)"`. `$HOME` and `\` line continuation work the same.

2. Create the tunnel (prints the Tunnel ID and writes
   `~/.cloudflared/<TUNNEL_ID>.json` — **this file is your credentials.json**):
   ```bash
   docker run --rm -it --user "$(id -u):$(id -g)" -e HOME="$HOME" -v "$HOME/.cloudflared:$HOME/.cloudflared" \
     cloudflare/cloudflared tunnel create immich-tunnel
   ```
> **Permission denied (`open /home/nonroot/.cloudflared` or writing
> cert.pem)?** Do not use `-e HOME=/home/nonroot` with a mapped host UID:
> cloudflared resolves `/home/nonroot` to the image's `nonroot` passwd user
> (uid 65532 in current `cloudflare/cloudflared:latest` — verify with
> `docker image inspect cloudflare/cloudflared:latest --format '{{.Config.User}}'`)
> and refuses to open the directory as your host UID, even on a
> world-writable directory. Mirroring your host `$HOME` (above) avoids
> that passwd lookup. The `--user "$(id -u):$(id -g)"` flag maps your host
> UID in — keep it on both commands, and `-e HOME="$HOME"` is required:
> with a mapped UID there is no passwd entry, so `HOME` defaults to `/`
> and cloudflared tries to create `/.cloudflared` (`mkdir /.cloudflared:
> permission denied` means this flag is missing). Run `login` first and verify
> `~/.cloudflared/cert.pem` exists before `create` — without it, create
> fails with "Error locating origin cert".
> **Already chowned to 65534:65534 (older guide) or still denied?** Neither
> your user nor uid 65532 can write a 65534-owned directory ("others" have
> no write permission). Restore ownership to yourself and keep both flags:
> `sudo chown -R "$(id -u):$(id -g)" ~/.cloudflared && chmod 700 ~/.cloudflared`,
> then re-run the `login` command above.
> (Alternative, not recommended: `sudo chown -R 65532:65532 ~/.cloudflared`,
> drop `--user`, and use `-e HOME=/home/nonroot` with mount
> `/home/nonroot/.cloudflared` — files are then owned by 65532 and harder
> to inspect/copy as your user.)

3. Install it where compose expects it (gitignored, never committed) and
   record the Tunnel ID in `.env` as `CLOUDFLARE_TUNNEL_ID`:
   ```bash
   cp ~/.cloudflared/<TUNNEL_ID>.json ~/home-server/compose/tunnel-credentials.json
   sudo chown 65532:65532 ~/home-server/compose/tunnel-credentials.json
   sudo chmod 600 ~/home-server/compose/tunnel-credentials.json
   ```
   The `chown` is required: the compose `cloudflared` container runs as
   uid 65532 (`nonroot`) and refuses a credentials file owned by your
   host user (`couldn't read tunnel credentials ... permission denied`
   crash-loop; `chmod 644` does not fix it — ownership must match).
   Afterwards the file is owned by 65532, so inspect/copy it with `sudo`.
4. Ingress is defined in `compose/cloudflared-config.yml` (rendered in
   §2.3) — no dashboard Public Hostnames needed for locally-managed tunnels.
   **Do not** use the dashboard's Networks → Tunnels → *Add a public
   hostname* ("published application") screen for this tunnel: it fails
   with "Failed to add published application" because dashboard ingress
   editing only works for remotely-managed (token) tunnels. Skip that
   screen entirely — ingress is the config file (step 4 table), DNS is
   step 6 below:

   | Hostname | Service |
   |----------|---------|
   | `photos.yourdomain.com` | `http://immich_server:2283` |
   | `status.yourdomain.com` | `http://uptime-kuma:3001` |

5. **Do not** add a Cloudflare Access policy for `photos.yourdomain.com`
   (breaks Immich mobile background sync). **Do** add one for
   `status.yourdomain.com` — do step 6 (DNS) first. Cloudflare renamed
   this section; current labels (older UI in parentheses):
   - Go to the Zero Trust dashboard (`one.dash.cloudflare.com`), then
     **Access controls → Applications** (formerly Access → Applications).
     If you cannot find it, use the dashboard search bar for "Applications".
   - **Create application** (formerly "Add an application") → **Self-hosted**
   - Application name: e.g. `Uptime Kuma Status` (required in current UI)
   - Application domain: subdomain `status`, domain `<DOMAIN>`
     (two fields in current UI, one hostname field in older UI)
   - Click **Continue** at the bottom of that form — the policy form is
     on the *next* screen, not the application-details screen (if
     Continue is disabled, the Application name field is empty). Then
     Add a policy: name e.g. `Allow my email`, action **Allow**,
     Include rule: selector **Emails**, value = your email address.
     Login uses One-time PIN (email OTP) when that login method is
     enabled (Zero Trust → Settings → Authentication → Login methods →
     One-time PIN; on by default for new accounts).
   - Save / Create.

6. Create the DNS records (required — the ingress file alone does not
   create DNS; this adds proxied CNAMEs `photos.<DOMAIN>` and
   `status.<DOMAIN>` pointing at your tunnel). First make sure `DOMAIN`
   in `compose/.env` is your real domain, not the `yourdomain.com`
   placeholder. Fish users: use the `--user (id -u):(id -g)` form from
   step 1.
   ```bash
   docker run --rm -it --user "$(id -u):$(id -g)" -e HOME="$HOME" -v "$HOME/.cloudflared:$HOME/.cloudflared" \
     cloudflare/cloudflared tunnel route dns immich-tunnel photos.<DOMAIN>
   docker run --rm -it --user "$(id -u):$(id -g)" -e HOME="$HOME" -v "$HOME/.cloudflared:$HOME/.cloudflared" \
     cloudflare/cloudflared tunnel route dns immich-tunnel status.<DOMAIN>
   ```
   Expected: "Added CNAME ...". An error mentioning the zone/account
   means the domain is not yet active on the Cloudflare account you
   logged in with (nameservers not yet pointing at Cloudflare).

### 2.3 Render the Tunnel Config
The template `cloudflared-config.yml.example` (tracked in Git) uses
`${VAR}` placeholders; render it to `cloudflared-config.yml`
(**gitignored** — it contains your real domain, never commit it).
`envsubst` reads **shell environment variables, not `.env`** — export
them first, or they will be replaced with empty strings:
```bash
cd ~/home-server/compose
# bash/zsh:
export DOMAIN="$(grep '^DOMAIN=' .env | cut -d= -f2-)"
export CLOUDFLARE_TUNNEL_ID="$(grep '^CLOUDFLARE_TUNNEL_ID=' .env | cut -d= -f2-)"
# fish instead:
set -x DOMAIN (grep '^DOMAIN=' .env | string replace 'DOMAIN=' '')
set -x CLOUDFLARE_TUNNEL_ID (grep '^CLOUDFLARE_TUNNEL_ID=' .env | string replace 'CLOUDFLARE_TUNNEL_ID=' '')
envsubst < cloudflared-config.yml.example > cloudflared-config.yml
cat cloudflared-config.yml
```
Verify the rendered file has your actual tunnel ID and domain (no
`${...}` left, no empty `photos.` hostname). If `DOMAIN` is still the
`yourdomain.com` placeholder in `.env`, fix it first and re-render.

### 2.4 Optional: Tailscale On-Demand Exit Node

**What this is:** an optional second remote-access path (Design 007). Your
services (Immich, Pi-hole, Vaultwarden) do **not** need Tailscale — they keep
working over LAN + Cloudflare Tunnel exactly as before, whether Tailscale is
up or down. Tailscale here is only for when *you* want your phone's internet
traffic to exit through this server (e.g. untrusted Wi-Fi, travel): turn it on
in the phone's Tailscale app when wanted, turn it off when done. The server
node just needs to be available; nothing connects unless you ask it to.

> **Phone VPN-slot warning:** Android/iOS allow only one VPN app at a time.
> While Tailscale is connected on the phone, your DNS-filtering app
> (NextDNS/AdGuard/RethinkDNS) must be off — and it resumes automatically
> when you turn Tailscale off. While Tailscale is on, set a filtering DNS
> endpoint in the Tailscale admin console (DNS settings) if you want
> filtering to continue during those sessions.

1. Enable IP forwarding (persisted across reboots; exit nodes need both):

```bash
printf '%s\n' 'net.ipv4.ip_forward = 1' 'net.ipv6.conf.all.forwarding = 1' | sudo tee /etc/sysctl.d/99-tailscale-forward.conf
sudo sysctl -p /etc/sysctl.d/99-tailscale-forward.conf
```

2. Start the node as an exit node. If the CLI complains about non-default
   flags, re-run including exactly the flags it lists (this preserves your
   existing prefs, e.g. Tailscale SSH):

```bash
sudo tailscale up --advertise-exit-node --accept-dns=false --ssh
```

3. In the Tailscale admin console (`login.tailscale.com`): **Machines** →
   this server → **Edit route settings** → enable the exit node
   (`0.0.0.0/0`, `::/0`) if it is pending approval. Also **disable key
   expiry** for this machine (⋯ menu) so the always-available node doesn't
   drop off after ~180 days, and restrict exit-node use to your own devices
   with ACLs/tags (e.g. tag the server `tag:home-server`).

4. On the phone: install the Tailscale app, sign in with the same account,
   and toggle it on + select this server as exit node **only when wanted**.

5. Verify: phone on cellular (Wi-Fi off), Tailscale on with exit node
   selected → `curl https://ifconfig.me` shows your home IP. Then turn
   Tailscale off and confirm Immich/Pi-hole/Vaultwarden still work via
   LAN/tunnel (they never depended on Tailscale).

**Optional — LAN subnet routes:** add
`sudo tailscale up --advertise-routes=<LAN_SUBNET>` (plus console approval)
so the phone can also reach LAN devices directly while connected. Not
required for the exit node; skip unless wanted.

**Why not a Docker container?** A `tailscale/tailscale` container can be an
exit node only with host networking + kernel TUN (root-equivalent anyway),
and would require disabling the host daemon. See Design 007 §3.

---

## Phase 3: Start the Services

### 3.1 Create Docker Networks

`compose.yaml` declares these networks as `external: true`, so they must
exist on the host first. The commands are idempotent — skip any that
already exist (on a host where the live projects under
`/home/<USER>/docker-compose/…` are running, these networks already
exist; only create the missing ones).

```bash
docker network create immich_default
docker network create uptime-kuma_default
docker network create pihole_default
docker network create vaultwarden_default
docker network create uptime-kuma_kuma_network
```

**Why external networks?** Compose uses `external: true` so networks persist
across `docker compose down/up` and isolate service groups (e.g., Postgres
is on `immich_backend`, not shared with `cloudflared`).

Notes:
- `vaultwarden_default` is the Vaultwarden service network (Design 005).
- `uptime-kuma_kuma_network` is the live Uptime Kuma project's network
  (the live Kuma runs under `/home/<USER>/docker-compose/uptime-kuma`
  and defines its own `kuma_network`); the repo's compose file attaches
  `cloudflared` to it so the tunnel can resolve the live Kuma container
  (status.<DOMAIN> would 502 otherwise).
- On this host, `immich_default` and `pihole_default` are also created
  automatically by the live Compose projects; `uptime-kuma_default`
  was created manually per this section.

> **⚠️ Live-deployment drift warning (SECURITY-REVIEW-2026-12-09 C1):**
> On the current host, Immich/Kuma/Pi-hole run from separate compose
> projects under `/home/<USER>/docker-compose/…`, **not** from this
> repo's `compose/compose.yaml` (only `cloudflared` runs from the repo
> file). This Phase 3 is the fresh-install path. **Never run
> `docker compose up` from this repo against a host with a live stack
> until the C1 source-of-truth migration is done** — it would start a
> second stack with template secrets and an empty database. For live
> updates use `scripts/docker-autoupdate.sh` (Ongoing Maintenance).
> Pre-flight before any `up`: `grep -E 'CHANGEME' compose/.env` must
> print nothing (replace every placeholder first — `${VAR:?}` guards
> only reject *empty* values, not `CHANGEME…` templates, M2).

### 3.2 Pull Images First
```bash
cd ~/home-server/compose
docker compose pull
```
This ensures you get the exact digest-pinned versions from `compose.yaml`.

### 3.3 Start Everything
```bash
docker compose up -d
```

### 3.4 Wait for Healthy (max 2 minutes)
```bash
for i in {1..24}; do
  if docker compose ps --format '{{.Status}}' | grep -q unhealthy; then
    echo "Some containers unhealthy, checking logs..."
    docker compose ps
    break
  fi
  if docker compose ps --format '{{.Status}}' | grep -qv "healthy\|running"; then
    sleep 5
    continue
  fi
  echo "All containers healthy!"
  break
done
```

### 3.5 Test Local Access
- Immich: `http://<SERVER_LAN_IP>:2283` → create admin account
- Pi-hole: `https://<SERVER_LAN_IP>/admin` → login with `FTLCONF_webserver_api_password`
  - **Note**: Port 80 (HTTP) is intentionally not published for security.
    Use HTTPS (`443`). The cert is self-signed — accept the browser warning.
  - **Optional friendly LAN name**: add a Pi-hole Local DNS record
    (`dns.hosts`: `<SERVER_LAN_IP> pihole.<DOMAIN>`, via Settings → Local DNS
    or `PATCH /api/config/dns/hosts`) so LAN devices using Pi-hole for DNS
    can use `https://pihole.<DOMAIN>/admin`. LAN-only by design: it does
    not resolve via public DNS and is NOT routed through the tunnel —
    never expose the Pi-hole UI remotely without Cloudflare Access.
- Uptime Kuma: `http://<SERVER_LAN_IP>:3001` → create admin account

### 3.6 Test Remote Access (from phone on cellular, Wi-Fi off)
- `https://photos.yourdomain.com` → Immich login
- `https://status.yourdomain.com` → Cloudflare Access email OTP → Uptime Kuma

### 3.7 Immich Mobile App Setup
1. Install **Immich** app on Android/iOS.
2. Sign in using `https://photos.yourdomain.com` (works anywhere, even with
   your DNS-filtering VPN active).
3. Enable **Automatic URL Switching** in Immich App Settings → **Networking**:
   - Add your home Wi-Fi SSID(s).
   - **Local Server URL**: `http://<SERVER_LAN_IP>:2283`
   - **External Server URL**: `https://photos.yourdomain.com`
   - *Result*: Fast local uploads at home (no 100 MB Cloudflare limit),
     seamless HTTPS access away from home.

---

## Phase 4: Pi-hole as LAN DNS (Optional but Recommended)

This makes Pi-hole the DNS resolver for **all devices on your LAN** (TVs,
IoT, guests). Your phones with DNS-filtering VPNs will bypass it (that's
fine — they're already protected).

### 4.1 Verify Pi-hole Works
```bash
dig @<SERVER_LAN_IP> example.com +short
# Should return an IP
dig @<SERVER_LAN_IP> doubleclick.net +short
# Should return 0.0.0.0 (blocked)
# Test AAAA (IPv6) blocking too:
dig @<SERVER_LAN_IP> doubleclick.net AAAA +short
# Should return 0.0.0.0 or :: (blocked), not a real IPv6 address
```

### 4.2 Configure Google Router Custom DNS
1. Google Home app → **Wi-Fi** → **Settings** → **Advanced Networking** →
   **DNS**.
2. Switch from **Automatic** to **Custom**.
3. **Primary DNS**: `<SERVER_LAN_IP>` (e.g., `192.168.1.10`)
4. **Secondary DNS**: **Leave blank** (adding a public DNS leaks queries).
5. Save. The router may take 30–60 seconds to apply.

### 4.3 Test from a LAN Device
On a laptop/phone on home Wi-Fi (no VPN):
```bash
nslookup doubleclick.net
# Should return 0.0.0.0
```
Check Pi-hole Query Log (admin UI) — you should see queries from your
router's IP.

### 4.4 Emergency Rollback (if something breaks)
Google Home app → Wi-Fi → Settings → Advanced Networking → DNS →
**Automatic** → Save. Then toggle Wi-Fi on affected devices to force DNS
renewal.

---

## Phase 5: Backups & Monitoring

### 5.1 Backblaze B2 Setup
1. Create a Backblaze B2 account.
2. **Buckets** → **Create a Bucket** → Private → name it `immich-backup`.
3. **Enable Object Lock** on the bucket (Backblaze dashboard → Bucket
   Settings → Object Lock → Enable). This prevents *anyone* (including a
   compromised host) from deleting backup history.
4. **App Keys** → **Add Application Key** → name `home-server-backup` →
   **Read/Write/List/Delete** → **Create**.
5. Copy `keyID` and `applicationKey` → put in `.env` as
   `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`.
6. **Create a SECOND key** for restores only: **Read/List** only. Store
   this offline (password manager + printed).

### 5.2 Configure Restic on the Host
```bash
sudo mkdir -p /etc/restic
sudo tee /etc/restic/b2.env > /dev/null <<'EOF'
AWS_ACCESS_KEY_ID=<your-keyID>
AWS_SECRET_ACCESS_KEY=<your-applicationKey>
RESTIC_REPOSITORY=s3:https://s3.us-west-004.backblazeb2.com/immich-backup
RESTIC_PASSWORD=<your-RESTIC_PASSWORD-from-.env>
IMMICH_DATA_DIR=/home/<USER>/immich-data
EOF
sudo chmod 600 /etc/restic/b2.env
sudo chown root:root /etc/restic/b2.env
```

> **Live-layout installs (M4):** if Immich/Pi-hole/Kuma run from the
> live projects under `/home/<USER>/docker-compose/…` (not this repo's
> layout), point `IMMICH_DATA_DIR` at the live Immich upload root and
> edit the path list in `systemd/restic-immich.service` to match:
> live `library/` once (it contains `upload/`, `profile/`, `backups/`),
> live Pi-hole `etc-pihole/`, live Kuma `data/`, plus the rendered
> `cloudflared-config.yml`. Fix the service's dump pre-check glob to
> the real dump dir (`library/backups/*.sql.gz`). Verify with
> `restic snapshots` + a one-file test restore before enabling timers
> — a green timer over empty scaffold dirs is the failure mode to avoid.

### 5.3 Create Restic Service User
```bash
sudo useradd --system --home-dir /var/lib/restic --shell /usr/sbin/nologin restic-backup
sudo mkdir -p /var/lib/restic
sudo chown restic-backup:restic-backup /var/lib/restic
```

### 5.4 Initialize Restic Repository (as the service user)
```bash
# Password comes from /etc/restic/b2.env via systemd - never in argv/history:
sudo systemd-run --pipe --wait -p User=restic-backup -p EnvironmentFile=/etc/restic/b2.env restic init --repository-version 2
```

**Why not `sudo -E`?** The `-E` flag preserves *all* environment variables
into root's environment. The service correctly uses `EnvironmentFile` as the
`restic-backup` user.

### 5.5 Install Systemd Backup Units
```bash
cd ~/home-server
sudo cp systemd/restic-immich.service systemd/restic-immich.timer \
         systemd/restic-check-monthly.service systemd/restic-check-monthly.timer \
         systemd/smartctl-check.service systemd/smartctl-check.timer \
         /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now restic-immich.timer smartctl-check.timer restic-check-monthly.timer
```

### 5.6 Configure SMART Monitoring
```bash
# First, find your primary disk:
lsblk -d -o NAME,MODEL,SIZE
# Example output: nvme0n1  Samsung SSD 970 EVO  500G
# Use that name (e.g., /dev/nvme0n1)

sudo tee /etc/default/smartctl-check > /dev/null <<'EOF'
PRIMARY_DISK=/dev/nvme0n1   # <-- CHANGE THIS to your disk from lsblk
UPTIME_KUMA_PUSH_TOKEN=<from Uptime Kuma Phase 5.7>
SERVER_LAN_IP=192.168.1.10
EOF
sudo chmod 600 /etc/default/smartctl-check
```

### 5.7 Set Up Uptime Kuma Monitors (Do This Before SMART)
1. Open `http://<SERVER_LAN_IP>:3001` → login.
2. **Add Monitor** → **Push** → name `SMART Disk Health` → Heartbeat 25h
   → Save → copy the push URL token → put in `/etc/default/smartctl-check`
   and `.env` as `UPTIME_KUMA_PUSH_TOKEN`.
3. **Add Monitor** → **HTTP** → `https://photos.yourdomain.com/api/server/ping`
   → name `Immich Remote` → Save.
4. **Add Monitor** → **DNS** → Hostname `example.com`, DNS Resolve
   Server `<SERVER_LAN_IP>` (change from the `1.1.1.1` default), Port 53,
   Record Type `A` → name `Pi-hole DNS` → Save.
5. **Add Monitor** → **HTTP** → `https://status.yourdomain.com` → name
   `Uptime Kuma Remote` → Save (this goes through Cloudflare Access).

### 5.8 Install Firewall Persistence (DOCKER-USER Rules)

Order matters (M3): set the script path **and** your real LAN subnet
*before* enabling the unit — a wrong subnet DROP would take LAN
DNS/services down, and the script now refuses `--apply` without
`LAN_SUBNET` set.

```bash
# 1. Install unit with your username substituted:
sed "s/<USER>/$USER/" ~/home-server/systemd/firewall-pihole.service | sudo tee /etc/systemd/system/firewall-pihole.service >/dev/null
# 2. Set your LAN subnet via drop-in:
sudo systemctl edit firewall-pihole.service
#    [Service]
#    Environment=LAN_SUBNET=<LAN_SUBNET>   # e.g. 192.168.1.0/24 - your real CIDR
sudo systemctl daemon-reload
# 3. Test manually first, then verify from a LAN client (DNS + UIs load):
sudo LAN_SUBNET=<LAN_SUBNET> ~/home-server/scripts/firewall-pihole.sh --apply
sudo iptables -L DOCKER-USER -n -v
# 4. Only then enable persistence:
sudo systemctl enable --now firewall-pihole.service
```

---

### 5.9 Phone Notifications with ntfy (Optional)

Self-hosted [ntfy](https://ntfy.sh) for phone notifications from server jobs
(backup failures, SMART alerts, auto-update failures) — Design 008. LAN-only
(no tunnel ingress, no public endpoint); Uptime Kuma push monitors (§5.7)
remain the dead-man's-switch record. On the current host ntfy already runs
live from `~/docker-compose/ntfy/`; the repo `compose.yaml` service is the
target state (C1 drift applies).

1. Render the config (contains your real LAN IP — gitignored, like
   `cloudflared-config.yml`): copy `compose/ntfy-config.yml.example` to
   `compose/ntfy-config.yml` and set `base-url` to
   `http://<SERVER_LAN_IP>:8090` using `SERVER_LAN_IP` from `compose/.env`.
   Keep `auth-default-access: deny` — with the default (`read-write`) an
   empty auth database is fully open to anonymous publish/subscribe.

2. Create the data directory and start the service:

```bash
mkdir -p <IMMICH_DATA_DIR>/ntfy
cd compose && docker compose up -d ntfy
```

3. Create users (interactive password prompts — run these yourself):

```bash
docker compose exec -it ntfy ntfy user add --role=admin <ADMIN_USER>
docker compose exec -it ntfy ntfy user add <PHONE_USER>
docker compose exec ntfy ntfy access <PHONE_USER> home-server rw
```

Store the admin credentials only in your live `.env` (600) / password
manager — never commit them.

4. Phone: install the ntfy app, add server `http://<SERVER_LAN_IP>:8090`,
   subscribe to topic `home-server` with the phone user. Away from home it
   works over the optional Tailscale subnet route (§2.4) — ntfy is never
   required for any service to function.

5. Test (the `env` prefix form works in bash and fish):

```bash
env NTFY_BASE_URL=http://<SERVER_LAN_IP>:8090 NTFY_USER=<ADMIN_USER> NTFY_PASSWORD=<password> scripts/ntfy-test.sh "test notification"
```

Verify: phone receives it; anonymous publish is denied
(`curl -X POST -d x http://<SERVER_LAN_IP>:8090/home-server` -> 403).

---

## Phase 6: Verify Everything Works

| Test | Command / Action | Expected |
|------|------------------|----------|
| Immich local | `http://<SERVER_LAN_IP>:2283` | Login page |
| Immich remote | `https://photos.yourdomain.com` (phone on cellular) | Login page |
| Pi-hole blocks ads | `dig @<SERVER_LAN_IP> doubleclick.net` | `0.0.0.0` |
| Pi-hole blocks AAAA | `dig @<SERVER_LAN_IP> doubleclick.net AAAA` | `0.0.0.0` or `::` |
| Pi-hole DNS from LAN | `nslookup example.com` (on laptop) | Resolves |
| Uptime Kuma local | `http://<SERVER_LAN_IP>:3001` | Dashboard |
| Uptime Kuma remote | `https://status.yourdomain.com` (email OTP) | Dashboard |
| Backup runs | `sudo systemctl start restic-immich.service` | Completes without error |
| SMART check | `sudo systemctl start smartctl-check.service` | Reports PASSED |
| Tunnel health | Cloudflare Zero Trust → Tunnels → `immich-tunnel` | "Healthy" |
| ntfy test notification | `scripts/ntfy-test.sh` with admin env (§5.9) | Phone receives it; anonymous publish 403 |

---

## Ongoing Maintenance

| Task | Frequency | How |
|------|-----------|-----|
| **OS updates** | Weekly | `sudo apt update && sudo apt upgrade -y` (reboot if kernel) |
| **Immich/Kuma updates** | Daily automatic (04:00) | `docker-autoupdate.timer` pulls + recreates immich-server/machine-learning/uptime-kuma only; logs: `journalctl -u docker-autoupdate` |
| **Other Docker images** | Monthly | Dependabot opens PRs → review → merge → `docker compose pull && docker compose up -d` (Pi-hole, cloudflared, Postgres are never auto-updated) |
| **Backup verification** | Monthly | Automatic (`restic-check-monthly.timer` runs `restic check --read-data`) |
| **Secret rotation** | Annually | Follow `docs/secret-rotation.md` |
| **Disk health** | Continuous | Uptime Kuma alerts on SMART failure |
| **Tunnel health** | Continuous | Uptime Kuma alerts on HTTP/DNS failure |
| **Docker cleanup** | Monthly | `docker image prune --filter "until=168h"` (dangling only — never `-a`: keep previous Immich/Kuma images for rollback, see runbook docker-autoupdate) |

### Automatic Daily Updates (Immich + Uptime Kuma)
One-time install (needs sudo), then Immich and Uptime Kuma update
themselves daily at 04:00 — within their current major version tags
(`:v3` / `:2`) only. **Gate:** enable the timer only after the restic
backup in Phase 5 is verified working (an Immich update's DB migration
cannot be undone). See `docs/runbooks/docker-autoupdate.md`:
```bash
sudo cp scripts/docker-autoupdate.sh /usr/local/bin/docker-autoupdate.sh
sudo chmod +x /usr/local/bin/docker-autoupdate.sh
sed "s/<USER>/$USER/" systemd/docker-autoupdate.service | sudo tee /etc/systemd/system/docker-autoupdate.service >/dev/null
sudo cp systemd/docker-autoupdate.timer /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now docker-autoupdate.timer
```

### Upgrading Components
See `docs/upgrade-procedure.md` for step-by-step Immich, Pi-hole, cloudflared,
Postgres upgrades. **Always back up first** (`sudo systemctl start
restic-immich.service`).

### Disaster Recovery
See `docs/disaster-recovery.md` for full host loss, ransomware, tunnel loss,
etc. **Print the "Offline Backup Checklist"** and keep it with your printed
`RESTIC_PASSWORD`.

---

## Troubleshooting Cheat Sheet

| Symptom | Likely Cause | Fix |
|---------|--------------|-----|
| `docker compose up` fails with "variable not set" | Missing value in `.env` | Fill all `CHANGEME_*` in `compose/.env` |
| Immich remote shows 502/504 | Tunnel down or Immich not healthy | `docker compose ps`, `docker logs cloudflared` |
| Pi-hole not blocking | Router DNS not applied or Secondary DNS set | Google Home app → DNS → Secondary blank |
| Backup fails "wrong password" | `RESTIC_PASSWORD` mismatch | Check `/etc/restic/password` vs `.env` |
| `dig @<IP> example.com` times out | Pi-hole container down or firewall | `docker compose ps pihole`, `sudo iptables -L DOCKER-USER` |
| Cloudflare Access blocks Immich mobile | Access policy on `photos.` | Remove Access policy from `photos.yourdomain.com` |
| "No space left on device" | Disk full (logs, backups) | `docker system prune -a`, check `df -h` |
| Mobile app won't sync on cellular | Tunnel down or wrong URL | Verify `https://photos.yourdomain.com` in browser |
| `envsubst` not found | `gettext` not installed | `sudo apt install -y gettext` |

---

## Where to Get Help

- **This repo's docs**: `docs/SECURITY-REVIEW.md`, `docs/upgrade-procedure.md`,
  `docs/disaster-recovery.md`, `docs/runbooks/`
- **Immich**: https://immich.app/docs
- **Pi-hole**: https://docs.pi-hole.net
- **Cloudflare Tunnel**: https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/
- **restic**: https://restic.readthedocs.io
- **Backblaze B2**: https://www.backblaze.com/b2/docs/

---

## Security Reminders

- **Never commit `.env`** — it's in `.gitignore`.
- **`RESTIC_PASSWORD` is irrecoverable** — password manager + printed copy.
- **B2 Object Lock** — enable on the bucket (Backblaze dashboard) so a
  compromised host can't delete backup history.
- **Cloudflare Access on `status.yourdomain.com`** — keep it; don't add it
  to `photos.yourdomain.com`.
- **Docker group = root access** — only trusted users in `docker` group.

---

## Appendix: Verify Your LAN_SUBNET

The firewall script, service, and `.env.example` default to `192.168.1.0/24`.
**Verify yours**:

```bash
ip -br a | grep UP | grep -v lo
# Example: enp3s0   UP   192.168.0.42/24  -> your subnet is 192.168.0.0/24
```

If yours differs, update **all three places**:
1. `compose/.env` → `LAN_SUBNET=192.168.0.0/24`
2. `systemd/firewall-pihole.service` → `Environment=LAN_SUBNET=192.168.0.0/24`
3. `scripts/firewall-pihole.sh` default (or pass at runtime: `LAN_SUBNET=192.168.0.0/24 scripts/firewall-pihole.sh --apply`)

---

*You made it! 🎉 Your photos are now on your hardware, your network blocks
ads for every device, and your data is encrypted off-site for pennies a
month. Welcome to self-hosting.*