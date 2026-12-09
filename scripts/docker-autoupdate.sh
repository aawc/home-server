#!/usr/bin/env bash
# Daily auto-update for the live Immich and Uptime Kuma containers.
#
# Discovers each target's compose project from container labels,
# validates labels against an allowlist, pulls the latest image for
# the target services only, recreates them (--no-deps), then verifies
# container health. Any failure exits non-zero (and pings
# $HEALTHCHECKS_URL/fail when configured) instead of failing silently.
# Postgres/Redis/Pi-hole/cloudflared are never touched. Image tags are
# floating majors (immich *:v3, kuma *:2), so pulls only ever move
# within the current major version.
#
# Install: see docs/runbooks/docker-autoupdate.md
set -euo pipefail

TARGETS=(immich_server immich_machine_learning uptime-kuma)
KNOWN_SERVICES=(immich-server immich-machine-learning uptime-kuma)
# Live compose dirs must end with one of these suffixes (allowlist).
ALLOWED_SUFFIXES=(/docker-compose/immich-app /docker-compose/uptime-kuma)

log() { echo "[autoupdate] $*"; }

ping_deadman() {
    # $1 = "" (success) or "/fail"
    if [[ -n "${HEALTHCHECKS_URL:-}" ]]; then
        curl -fsS -m 10 --retry 3 "${HEALTHCHECKS_URL}$1" >/dev/null 2>&1 || true
    fi
}

fail() {
    log "ERROR: $*"
    ping_deadman "/fail"
    exit 1
}

# Single-instance lock: wait up to 5 min for a previous run, then fail
# loudly (a skipped day must be visible, not a silent exit 0).
lockfile="${XDG_RUNTIME_DIR:-/var/tmp}/docker-autoupdate.lock"
exec 9>"$lockfile" || fail "cannot open lock file $lockfile"
flock -w 300 9 || fail "another autoupdate run is still in progress after 300s"

docker info >/dev/null 2>&1 || fail "docker daemon unreachable"

declare -A PROJECT_DIR=() PROJECT_CONFIG=()
errors=0

for container in "${TARGETS[@]}"; do
    if ! docker inspect "$container" >/dev/null 2>&1; then
        log "ERROR: target container missing: $container"
        errors=$((errors + 1))
        continue
    fi
    workdir=$(docker inspect "$container" --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}')
    config=$(docker inspect "$container" --format '{{index .Config.Labels "com.docker.compose.project.config_files"}}')
    service=$(docker inspect "$container" --format '{{index .Config.Labels "com.docker.compose.service"}}')

    # Reject empty / missing (<no value>) / multi-file labels.
    if [[ -z "$workdir" || -z "$config" || -z "$service" \
       || "$workdir" == "<no value>" || "$config" == "<no value>" \
       || "$service" == "<no value>" || "$config" == *,* ]]; then
        log "ERROR: invalid compose labels for $container (workdir=$workdir config=$config service=$service)"
        errors=$((errors + 1))
        continue
    fi

    # Allowlist: project dir suffix and service name.
    allowed=0
    for suffix in "${ALLOWED_SUFFIXES[@]}"; do
        case "$workdir" in
            *"$suffix") allowed=1 ;;
        esac
    done
    known=0
    for ks in "${KNOWN_SERVICES[@]}"; do
        [[ "$service" == "$ks" ]] && known=1
    done
    if [[ "$allowed" -ne 1 || "$known" -ne 1 || ! "$service" =~ ^[a-z0-9_-]+$ ]]; then
        log "ERROR: $container not allowlisted (workdir=$workdir service=$service)"
        errors=$((errors + 1))
        continue
    fi

    key="${workdir}|${config}"
    PROJECT_DIR["$key"]="$workdir"
    PROJECT_CONFIG["$key"]="$config"
    log "$container -> project=$workdir service=$service"
done

# Refuse partial updates: every target must be present and valid.
[[ "$errors" -eq 0 ]] || fail "$errors target(s) missing/invalid - refusing partial update"
[[ ${#PROJECT_DIR[@]} -gt 0 ]] || fail "no valid target projects discovered"

for key in "${!PROJECT_DIR[@]}"; do
    workdir="${PROJECT_DIR[$key]}"
    config="${PROJECT_CONFIG[$key]}"
    # Re-scan targets to build this project's service list as an array
    # (no word-splitting of unvalidated strings).
    services=()
    for container in "${TARGETS[@]}"; do
        c_workdir=$(docker inspect "$container" --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}')
        c_config=$(docker inspect "$container" --format '{{index .Config.Labels "com.docker.compose.project.config_files"}}')
        c_service=$(docker inspect "$container" --format '{{index .Config.Labels "com.docker.compose.service"}}')
        [[ "${c_workdir}|${c_config}" == "$key" ]] && services+=("$c_service")
    done
    log "pulling ${services[*]} in $workdir"
    docker compose --project-directory "$workdir" -f "$config" pull "${services[@]}" \
        || fail "pull failed in $workdir"
    log "recreating ${services[*]} in $workdir (no-op if image unchanged)"
    docker compose --project-directory "$workdir" -f "$config" up -d --no-deps "${services[@]}" \
        || fail "recreate failed in $workdir"
done

# Health gate: every target must report healthy (or running, for
# containers without a healthcheck) within 5 minutes.
for container in "${TARGETS[@]}"; do
    status="missing"
    for _ in $(seq 1 30); do
        status=$(docker inspect "$container" --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' 2>/dev/null || echo missing)
        case "$status" in
            healthy|running) break ;;
        esac
        sleep 10
    done
    case "$status" in
        healthy|running) log "$container OK ($status)" ;;
        *) fail "$container not healthy after 5 min (status: $status)" ;;
    esac
done

ping_deadman ""
log "done at $(date -Is)"
