#!/usr/bin/env bash
# Read-only audit for Design 002 (Pi-hole as LAN DNS for the Google router).
# Prints sanitized findings: container/image/ports, DHCP + conditional-forwarding
# state, upstreams/DNSSEC, host resolver mode, and live DNS probes.
# Makes NO changes. Safe to run anytime; save output with change notes.
# Usage: scripts/audit-pihole-dns.sh [SERVER_LAN_IP]
set -uo pipefail

if [ $# -ge 1 ]; then
  SERVER_LAN_IP="$1"
else
  SERVER_LAN_IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
  echo "WARNING: no target argument given; guessed ${SERVER_LAN_IP} from hostname -I (may be a Docker/Tailscale address). Prefer: $0 <SERVER_LAN_IP>" >&2
fi
echo "== Pi-hole / LAN DNS audit (Design 002) =="
echo "Host: $(hostname)  Target: ${SERVER_LAN_IP}"
echo

echo "-- Containers (pihole) --"
docker ps --filter name=pihole --format '{{.Names}} | {{.Image}} | {{.Ports}} | {{.Status}}' 2>&1 || echo "docker unavailable"
echo

echo "-- Published host ports (must be LAN-IP-bound, never 0.0.0.0/[::] for 53) --"
docker inspect pihole --format '{{json .HostConfig.PortBindings}}' 2>&1 | head -c 800; echo
ss -lntup 2>/dev/null | grep -E ':(53|67|80|443|123)\b' || echo "(none of 53/67/80/443/123 listening)"
echo

echo "-- Pi-hole version + key config (v6: pihole.toml) --"
docker exec pihole pihole -v 2>&1 | head -4
docker exec pihole sh -c 'grep -E "upstreams|revServers|dnssec|privacyLevel" /etc/pihole/pihole.toml; sed -n "/\[dhcp\]/,/^\[/p" /etc/pihole/pihole.toml | grep -E "active ="' 2>&1 | head -20
echo "Expect: dhcp active=false, revServers=[], dnssec=true (or documented deferral)"
echo

echo "-- Host resolver (must NOT depend solely on Pi-hole) --"
resolvectl status 2>/dev/null | grep -E '^(Global|Current DNS|DNS Servers| *Protocols)' | head -12
echo

echo "-- Live probes against Pi-hole --"
echo -n "example.com      -> "; dig @"${SERVER_LAN_IP}" example.com +short +time=3 2>&1 | head -2 | tr '\n' ' '; echo
echo -n "doubleclick.net  -> "; dig @"${SERVER_LAN_IP}" doubleclick.net +short +time=3 2>&1 | head -2 | tr '\n' ' '; echo " (expect 0.0.0.0 = blocked)"
echo -n "AAAA doubleclick -> "; dig @"${SERVER_LAN_IP}" doubleclick.net AAAA +short +time=3 2>&1 | head -2 | tr '\n' ' '; echo " (expect blocked/sinkhole, not a real AAAA via bypass)"
echo
echo "Audit complete. No changes were made."
