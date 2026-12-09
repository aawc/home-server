#!/usr/bin/env bash
# Restrict Docker-published Pi-hole ports to the LAN subnet (Design 002 §4.4).
#
# WHY: Docker-published ports bypass ufw on Ubuntu (Docker DNATs via its own
# iptables/nftables chains). ufw rules alone do NOT protect a published port.
# This script manages the DOCKER-USER chain, which Docker leaves for admin
# rules and which is evaluated before Docker's DNAT. Defense in depth:
#   1. compose binds Pi-hole ports to ${SERVER_LAN_IP} only (primary control)
#   2. ufw allows 53 only from ${LAN_SUBNET} (host stack)
#   3. DOCKER-USER rules below (published-port path)
#
# Usage:
#   scripts/firewall-pihole.sh                 # dry-run: print rules
#   scripts/firewall-pihole.sh --apply         # install rules (root required)
#   LAN_SUBNET=192.168.1.0/24 scripts/firewall-pihole.sh --apply
# Env: LAN_SUBNET (default 192.168.1.0/24 — override with your real subnet;
#      never commit the real value to Git, pass it at runtime only).
set -euo pipefail

LAN_SUBNET="${LAN_SUBNET:-192.168.1.0/24}"
APPLY=0
[ "${1:-}" = "--apply" ] && APPLY=1

RULES=(
  # Allow LAN -> Pi-hole DNS (tcp+udp) and admin UI, then drop everything else
  # destined to the published Pi-hole ports from non-LAN sources.
  "-A DOCKER-USER -i eth0 -s ${LAN_SUBNET} -p udp --dport 53 -j ACCEPT"
  "-A DOCKER-USER -i eth0 -s ${LAN_SUBNET} -p tcp --dport 53 -j ACCEPT"
  "-A DOCKER-USER -i eth0 -s ${LAN_SUBNET} -p tcp --dport 80 -j ACCEPT"
  "-A DOCKER-USER -i eth0 -s ${LAN_SUBNET} -p tcp --dport 443 -j ACCEPT"
  "-A DOCKER-USER -i eth0 ! -s ${LAN_SUBNET} -p udp --dport 53 -j DROP"
  "-A DOCKER-USER -i eth0 ! -s ${LAN_SUBNET} -p tcp --dport 53 -j DROP"
  "-A DOCKER-USER -i eth0 ! -s ${LAN_SUBNET} -p tcp --dport 80 -j DROP"
  "-A DOCKER-USER -i eth0 ! -s ${LAN_SUBNET} -p tcp --dport 443 -j DROP"
)

echo "LAN_SUBNET=${LAN_SUBNET}  mode=$([ "$APPLY" = 1 ] && echo APPLY || echo DRY-RUN)"
for r in "${RULES[@]}"; do echo "  iptables $r"; done

if [ "$APPLY" = 0 ]; then
  echo "(dry-run only — re-run with --apply as root to install)"
  exit 0
fi

[ "$(id -u)" = 0 ] || { echo "ERROR: --apply requires root (sudo)." >&2; exit 1; }
command -v iptables >/dev/null || { echo "ERROR: iptables not found." >&2; exit 1; }

# Ensure chain exists (Docker normally creates it; harmless if present).
iptables -N DOCKER-USER 2>/dev/null || true
for r in "${RULES[@]}"; do
  # Idempotent: skip if an identical rule already exists.
  if iptables -C $r 2>/dev/null; then
    echo "exists: $r"
  else
    iptables $r && echo "added:  $r"
  fi
done
echo "Done. Verify with: sudo iptables -L DOCKER-USER -n -v"
echo "NOTE: rules are runtime-only; persist via your firewall unit if desired (see Design 002 §4.4)."
