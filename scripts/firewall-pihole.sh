#!/usr/bin/env bash
# Restrict Docker-published ports to the LAN subnet (Design 002 §4.4,
# SECURITY-REVIEW C2/M3).
#
# WHY: Docker-published ports bypass ufw on Ubuntu (Docker DNATs via its own
# iptables/nftables chains). ufw rules alone do NOT protect a published port.
# This script manages the DOCKER-USER chain, which Docker leaves for admin
# rules and which is evaluated before Docker's DNAT. Defense in depth:
#   1. compose binds published ports to ${SERVER_LAN_IP} only (primary control)
#   2. ufw allows the ports only from ${LAN_SUBNET} (host stack)
#   3. DOCKER-USER rules below (published-port path)
#
# Rules match on SOURCE SUBNET ONLY (no hardcoded interface name — the host
# may be on Wi-Fi/ethernet with any interface name; SECURITY-REVIEW M3).
#
# Usage:
#   scripts/firewall-pihole.sh                 # dry-run: print rules
#   scripts/firewall-pihole.sh --apply         # install rules (root required)
#   scripts/firewall-pihole.sh --remove        # remove rules (root required)
#   LAN_SUBNET=192.168.1.0/24 scripts/firewall-pihole.sh --apply
# Env: LAN_SUBNET (REQUIRED for --apply/--remove, no default — a guessed
#      subnet can DROP the real LAN; pass it at runtime via env/drop-in,
#      never commit the real value). Dry-run uses a <LAN_SUBNET> placeholder.
# Persistence: rules are runtime-only. To survive reboot, install a systemd
# unit that runs this script with --apply at boot (see docs/disaster-recovery.md).
set -euo pipefail

MODE="${1:-dry-run}"
if [ "$MODE" = "--apply" ] || [ "$MODE" = "--remove" ]; then
  : "${LAN_SUBNET:?ERROR: set LAN_SUBNET to your LAN CIDR first - refusing to ${MODE} with a guessed subnet}"
fi
LAN_SUBNET="${LAN_SUBNET:-<LAN_SUBNET>}"
if [ "$LAN_SUBNET" != "<LAN_SUBNET>" ] && ! printf '%s' "$LAN_SUBNET" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+$'; then
  echo "ERROR: LAN_SUBNET='$LAN_SUBNET' is not CIDR notation (a.b.c.d/prefix)" >&2; exit 1
fi

# Published ports to restrict: Pi-hole DNS/admin + Immich + Uptime Kuma (C2).
PORTS=(53 80 443 2283 3001)

build_rules() {
  local port proto
  for port in "${PORTS[@]}"; do
    for proto in udp tcp; do
      # DNS needs both; HTTP services are tcp-only — harmless to add both,
      # but keep it precise: 53 gets udp+tcp, the rest tcp only.
      if [ "$port" = 53 ] || [ "$proto" = tcp ]; then
        echo "DOCKER-USER -s ${LAN_SUBNET} -p ${proto} --dport ${port} -j ACCEPT"
        echo "DOCKER-USER ! -s ${LAN_SUBNET} -p ${proto} --dport ${port} -j DROP"
      fi
    done
  done
}

echo "LAN_SUBNET=${LAN_SUBNET}  mode=${MODE}"
mapfile -t RULES < <(build_rules)
for r in "${RULES[@]}"; do echo "  iptables ${r}"; done

case "$MODE" in
  dry-run)
    echo "(dry-run only — re-run with --apply as root to install, --remove to undo)"
    exit 0 ;;
  --apply|--remove) ;;
  *) echo "usage: $0 [--apply|--remove]" >&2; exit 2 ;;
esac

[ "$(id -u)" = 0 ] || { echo "ERROR: ${MODE} requires root (sudo)." >&2; exit 1; }
command -v iptables >/dev/null || { echo "ERROR: iptables not found." >&2; exit 1; }

iptables -N DOCKER-USER 2>/dev/null || true
for r in "${RULES[@]}"; do
  # Word-splitting of $r is intentional (each rule is a flat arg list);
  # disable SC2086 for this line only.
  # shellcheck disable=SC2086
  if [ "$MODE" = "--apply" ]; then
    if iptables -C $r 2>/dev/null; then echo "exists: $r"; else iptables $r && echo "added:  $r"; fi
  else
    if iptables -C $r 2>/dev/null; then iptables -D $r && echo "removed: $r"; else echo "absent:  $r"; fi
  fi
done
echo "Done. Verify with: sudo iptables -L DOCKER-USER -n -v"
