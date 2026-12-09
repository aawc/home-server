#!/usr/bin/env bash
# Daily auto-update for the live Immich and Uptime Kuma containers.
#
# Discovers each target's compose project from container labels, pulls
# the latest image for the target services only, and recreates them
# (--no-deps: Postgres/Redis/Pi-hole/cloudflared are never touched).
# Image tags are floating majors (immich *:v3, kuma *:2), so daily
# pulls only ever move within the current major version.
#
# Install: see docs/runbooks/docker-autoupdate.md
set -euo pipefail

TARGETS=(immich_server immich_machine_learning uptime-kuma)

# Best-effort single-instance lock (fd opened read-only so the script
# works both as root (systemd) and as the docker-group user (manual run)).
touch /tmp/docker-autoupdate.lock 2>/dev/null || true
exec 9</tmp/docker-autoupdate.lock 2>/dev/null || true
flock -n 9 || { echo "[autoupdate] another run is in progress, exiting"; exit 0; }

declare -A PROJECT_SERVICES=() PROJECT_DIR=() PROJECT_CONFIG=()

for container in "${TARGETS[@]}"; do
    if ! docker inspect "$container" >/dev/null 2>&1; then
        echo "[autoupdate] skip: container not found: $container"
        continue
    fi
    workdir=$(docker inspect "$container" --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}')
    config=$(docker inspect "$container" --format '{{index .Config.Labels "com.docker.compose.project.config_files"}}')
    service=$(docker inspect "$container" --format '{{index .Config.Labels "com.docker.compose.service"}}')
    key="${workdir}|${config}"
    PROJECT_SERVICES["$key"]+="${service} "
    PROJECT_DIR["$key"]="$workdir"
    PROJECT_CONFIG["$key"]="$config"
    echo "[autoupdate] $container -> project=$workdir service=$service"
done

if [[ ${#PROJECT_SERVICES[@]} -eq 0 ]]; then
    echo "[autoupdate] no target containers found, nothing to do"
    exit 0
fi

for key in "${!PROJECT_SERVICES[@]}"; do
    services="${PROJECT_SERVICES[$key]}"
    echo "[autoupdate] pulling ${services}in ${PROJECT_DIR[$key]}"
    # shellcheck disable=SC2086 # word splitting of the service list is intended
    docker compose --project-directory "${PROJECT_DIR[$key]}" -f "${PROJECT_CONFIG[$key]}" pull $services
    echo "[autoupdate] recreating ${services}in ${PROJECT_DIR[$key]} (no-op if image unchanged)"
    # shellcheck disable=SC2086 # word splitting of the service list is intended
    docker compose --project-directory "${PROJECT_DIR[$key]}" -f "${PROJECT_CONFIG[$key]}" up -d --no-deps $services
done

echo "[autoupdate] done at $(date -Is)"
