#!/usr/bin/env bash
# Google Takeout to Immich Import Script
# =============================================================================
# Uses immich-go to import Google Takeout exports with metadata preservation,
# album merging, and cross-account deduplication.
#
# Prerequisites:
#   - immich-go installed (https://github.com/simulot/immich-go)
#   - Immich server running and accessible
#   - API key generated in Immich (Administration -> API Keys)
#
# Usage:
#   1. Export Google Photos via Google Takeout (select "Google Photos" only)
#   2. Download the .zip parts into one directory per account
#      (immich-go reads .zip archives directly; .tgz must be extracted first)
#   3. Configure variables below or pass as environment variables
#   4. Run: ./import-google-takeout.sh
# =============================================================================

set -euo pipefail

# Configuration (override via environment variables)
IMMICH_URL="${IMMICH_URL:-http://<SERVER_LAN_IP>:2283}"  # LAN-direct import; Immich binds the LAN IP, not 127.0.0.1
# API key: prefer a 600 file (IMMICH_API_KEY_FILE) over env vars.
if [[ -n "${IMMICH_API_KEY_FILE:-}" ]]; then
    IMMICH_API_KEY="$(cat "$IMMICH_API_KEY_FILE")"
else
    IMMICH_API_KEY="${IMMICH_API_KEY:-CHANGEME_IMMICH_API_KEY}"
fi
TAKEOUT_DIR="${TAKEOUT_DIR:-$HOME/takeout}"
IMMICH_GO_BIN="${IMMICH_GO_BIN:-immich-go}"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log_info() { echo -e "${GREEN}[INFO]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

# Validate prerequisites
if ! command -v "$IMMICH_GO_BIN" &> /dev/null; then
    log_error "immich-go not found in PATH. Install from https://github.com/simulot/immich-go"
    exit 1
fi

# Optional integrity check: set IMMICH_GO_SHA256 to the expected digest
# of the pinned immich-go binary to enforce it at runtime.
if [[ -n "${IMMICH_GO_SHA256:-}" ]]; then
    actual=$(sha256sum "$IMMICH_GO_BIN" | awk '{print $1}')
    [[ "$actual" == "$IMMICH_GO_SHA256" ]] || { log_error "immich-go SHA256 mismatch (expected $IMMICH_GO_SHA256, got $actual)"; exit 1; }
fi

if [[ ! -d "$TAKEOUT_DIR" ]]; then
    log_error "Takeout directory not found: $TAKEOUT_DIR"
    exit 1
fi

if [[ "$IMMICH_API_KEY" == "CHANGEME_IMMICH_API_KEY" ]]; then
    log_error "IMMICH_API_KEY not set. Generate in Immich Administration → API Keys"
    exit 1
fi

log_info "Starting Google Takeout import to Immich"
log_info "Immich URL: $IMMICH_URL"
log_info "Takeout directory: $TAKEOUT_DIR"

# SECURITY (SECURITY-REVIEW M7): --api-key is visible in `ps` while running.
# Run on a trusted host, prefer a short-lived API key, revoke it afterwards.
# Pin immich-go: download a release binary, verify its SHA256, set IMMICH_GO_BIN.
# Import using immich-go (current CLI: --server, positional takeout paths).
# .zip parts are read directly; extracted Takeout* folders also work.
# .tgz archives are NOT supported by immich-go - extract those first.
# --include-unmatched: import files without JSON sidecars too (default
# skips them silently). Duplicates already on the server are skipped
# by default (--overwrite=false); albums sync by default (--sync-albums).
TAKEOUT_PATHS=()
shopt -s nullglob
TAKEOUT_PATHS=("$TAKEOUT_DIR"/*.zip "$TAKEOUT_DIR"/Takeout*)
if [[ ${#TAKEOUT_PATHS[@]} -eq 0 ]]; then
    log_error "No .zip parts or Takeout* folders found in $TAKEOUT_DIR"
    exit 1
fi
"$IMMICH_GO_BIN" upload from-google-photos \
    --server "$IMMICH_URL" \
    --api-key "$IMMICH_API_KEY" \
    --include-unmatched \
    --concurrent-tasks 4 \
    "${TAKEOUT_PATHS[@]}"

log_info "Import complete! Verify in Immich web UI."
log_warn "Remember: Do NOT use Google Photos 'Free up space' until you confirm all photos are in Immich."
