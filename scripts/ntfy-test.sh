#!/usr/bin/env bash
# Send a test notification to the self-hosted ntfy server (Design 008),
# or reuse as a notify helper from other scripts.
#
# Required env:
#   NTFY_BASE_URL   e.g. http://<SERVER_LAN_IP>:8090 (no trailing slash)
# Optional env:
#   NTFY_TOPIC      topic to publish to (default: home-server)
#   NTFY_USER       ntfy user (admin for publish); with NTFY_PASSWORD uses
#   NTFY_PASSWORD   HTTP basic auth. Store in the live .env (600) only —
#                   never commit real credentials.
#
# Usage:
#   env NTFY_BASE_URL=http://<SERVER_LAN_IP>:8090 \
#       NTFY_USER=<admin> NTFY_PASSWORD=<password> \
#       scripts/ntfy-test.sh "backup failed on server"
#
# The env-prefix form works in both bash and fish. Exits non-zero on any
# HTTP error (e.g. 403 when credentials are missing/wrong — anonymous
# publish is denied by auth-default-access: deny, Design 008).
set -euo pipefail

log() { echo "[ntfy-test] $*"; }

if [[ -z "${NTFY_BASE_URL:-}" ]]; then
    echo "NTFY_BASE_URL is required (e.g. http://<SERVER_LAN_IP>:8090)" >&2
    exit 2
fi

topic="${NTFY_TOPIC:-home-server}"
message="${*:-ntfy-test: notification test from $(hostname) at $(date -Is)}"

auth_args=()
if [[ -n "${NTFY_USER:-}" ]]; then
    auth_args=(-u "${NTFY_USER}:${NTFY_PASSWORD:-}")
fi

log "publishing to ${NTFY_BASE_URL}/${topic}"
curl -fsS -m 10 \
    "${auth_args[@]}" \
    -H "Title: Home Server" \
    -d "${message}" \
    "${NTFY_BASE_URL}/${topic}" >/dev/null
log "ok: notification sent to topic '${topic}'"
