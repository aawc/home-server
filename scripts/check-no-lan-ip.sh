#!/bin/sh
# Block literal private LAN IPs in tracked files (AGENTS.md placeholder rule:
# use <SERVER_LAN_IP>, <ROUTER_IP>, <LAN_SUBNET> instead of real addresses).
# Documentation/example networks 192.168.0.0/24 and 192.168.1.0/24 are allowed.
# Stock gitleaks has no RFC1918 rule, so this check runs alongside it in
# pre-commit (.pre-commit-config.yaml) and CI (.github/workflows/security.yml).
set -eu

PATTERN='(10\.[0-9]+\.[0-9]+\.[0-9]+|192\.168\.[0-9]+\.[0-9]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]+\.[0-9]+)'

MATCHES=$(git grep -nE "$PATTERN" -- . ':!scripts/check-no-lan-ip.sh' \
  | grep -vE '192\.168\.(0|1)\.[0-9]+' || true)

if [ -n "$MATCHES" ]; then
  echo "ERROR: literal private LAN IP(s) in tracked files (use placeholders):" >&2
  echo "$MATCHES" >&2
  exit 1
fi
echo "OK: no literal private LAN IPs in tracked files"
