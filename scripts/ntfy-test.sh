#!/usr/bin/env bash
# Send a test notification via ntfy.sh (Design 008, superseded: pure
# ntfy.sh — no local server), or reuse as a notify helper from other
# scripts.
#
# Required env:
#   NTFY_TOPIC      your secret topic. On ntfy.sh the topic IS the
#                   credential: use a long random value (e.g.
#                   `openssl rand -hex 16`), store it in your password
#                   manager / live env file (600), never commit it.
# Optional env:
#   NTFY_BASE_URL   default: https://ntfy.sh
#   NTFY_USER / NTFY_PASSWORD   only for an authenticated server
#
# Usage:
#   env NTFY_TOPIC=<random-topic> scripts/ntfy-test.sh "backup failed"
#
# The env-prefix form works in both bash and fish. Exits non-zero on
# any HTTP error. Keep message text generic — ntfy.sh stores messages
# for 12h; never put secrets, IPs, or hostnames in notifications.
set -euo pipefail

log() { echo "[ntfy-test] $*"; }

if [[ -z "${NTFY_TOPIC:-}" ]]; then
    echo "NTFY_TOPIC is required: use a long random topic (openssl rand -hex 16) and store it in your password manager" >&2
    exit 2
fi

base_url="${NTFY_BASE_URL:-https://ntfy.sh}"
message="${*:-ntfy-test: notification test from $(hostname) at $(date -Is)}"

auth_args=()
if [[ -n "${NTFY_USER:-}" ]]; then
    auth_args=(-u "${NTFY_USER}:${NTFY_PASSWORD:-}")
fi

log "publishing to ${base_url}/${NTFY_TOPIC}"
curl -fsS -m 10 \
    "${auth_args[@]}" \
    -H "Title: Home Server" \
    -d "${message}" \
    "${base_url}/${NTFY_TOPIC}" >/dev/null
log "ok: notification sent to topic '${NTFY_TOPIC}'"
