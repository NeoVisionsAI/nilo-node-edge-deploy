#!/usr/bin/env bash
# Host-side watchdog: ensure NILO-Node container responds to /health (mini PC / Cadiz deploy).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NILO_INSTALL_DIR="${NILO_INSTALL_DIR:-${SCRIPT_DIR}/..}"
COMPOSE_PROJECT="${COMPOSE_PROJECT:-nilo-node}"
COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.prod.yml}"
API_PORT="${API_PORT:-8080}"

log() { printf '[nilo-watch] %s\n' "$*"; }

if ! command -v docker >/dev/null 2>&1; then
  log "Docker no disponible"
  exit 1
fi

cd "${NILO_INSTALL_DIR}"

if curl -sf --max-time 5 "http://127.0.0.1:${API_PORT}/api/v1/health" >/dev/null; then
  exit 0
fi

log "API sin respuesta — levantando stack compose..."
docker compose -p "${COMPOSE_PROJECT}" -f "${COMPOSE_FILE}" up -d --remove-orphans

for i in $(seq 1 30); do
  if curl -sf --max-time 3 "http://127.0.0.1:${API_PORT}/api/v1/health" >/dev/null; then
    log "API recuperada"
    exit 0
  fi
  sleep 2
done

log "ERROR: API sigue sin responder tras docker compose up"
exit 1