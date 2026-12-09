#!/usr/bin/env bash
# Post-cutover verification for Design 002 Phase 3. Run FROM a LAN client
# (laptop on home Wi-Fi, no VPN / no Private DNS) after pointing the Google
# router's Custom DNS at Pi-hole. Read-only; prints PASS/FAIL per check.
# Usage: scripts/verify-lan-dns.sh <SERVER_LAN_IP> [ROUTER_IP]
set -uo pipefail

SERVER_LAN_IP="${1:?usage: verify-lan-dns.sh <SERVER_LAN_IP> [ROUTER_IP]}"
ROUTER_IP="${2:-}"
pass=0; fail=0
ok()   { echo "PASS: $*"; pass=$((pass+1)); }
bad()  { echo "FAIL: $*"; fail=$((fail+1)); }

echo "== LAN DNS verification (Design 002 Phase 3) =="
echo "Pi-hole: ${SERVER_LAN_IP}   Router: ${ROUTER_IP:-unknown}"
echo

# 1. Normal resolution via Pi-hole directly
r=$(dig @"${SERVER_LAN_IP}" example.com +short +time=3 2>/dev/null | head -1)
[ -n "$r" ] && ok "direct Pi-hole query resolves example.com ($r)" || bad "direct Pi-hole query failed"

# 2. Ad/tracker domain blocked
r=$(dig @"${SERVER_LAN_IP}" doubleclick.net +short +time=3 2>/dev/null | head -1)
[ "$r" = "0.0.0.0" ] && ok "doubleclick.net blocked (0.0.0.0)" || bad "doubleclick.net NOT blocked (got: ${r:-empty})"

# 3. AAAA for blocked domain must not bypass via IPv6 resolver
r=$(dig @"${SERVER_LAN_IP}" doubleclick.net AAAA +short +time=3 2>/dev/null | head -1)
case "$r" in ""|"0.0.0.0"|"::"|"::1") ok "AAAA blocked/sinkholed (${r:-empty})";; *) bad "AAAA bypass? got $r — check IPv6 DNS leak";; esac

# 4. Default resolver (what this client actually uses) resolves + blocks
r=$(dig example.com +short +time=3 2>/dev/null | head -1)
[ -n "$r" ] && ok "system resolver resolves example.com" || bad "system resolver broken — check client DNS settings"
r=$(dig doubleclick.net +short +time=3 2>/dev/null | head -1)
[ "$r" = "0.0.0.0" ] && ok "system resolver blocks doubleclick.net (Pi-hole in path)" || bad "system resolver does NOT block (got: ${r:-empty}) — client may bypass LAN DNS (DoH/Private DNS/VPN?) or router DNS not applied yet"

# 5. Show which resolver this client is configured to use
echo
echo "-- Client resolver configuration (inspect for bypass) --"
if command -v resolvectl >/dev/null; then resolvectl status 2>/dev/null | grep -E 'Current DNS|DNS Servers' | head -6
elif command -v scutil >/dev/null; then scutil --dns 2>/dev/null | grep -E 'nameserver\[[0-9]+\]' | head -6
else echo "(use ipconfig /all on Windows, or Settings > Wi-Fi > DNS on mobile)"; fi

[ -n "$ROUTER_IP" ] && echo && echo "Reminder: check Pi-hole Query Log — note whether source is ${ROUTER_IP} (router forwarding) or per-client IPs (DHCP-handed). Record which mechanism your router uses (Design 002 §2.2.6)."

echo
echo "Result: ${pass} passed, ${fail} failed"
[ "$fail" -eq 0 ]
