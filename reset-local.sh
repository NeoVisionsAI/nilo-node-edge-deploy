#!/usr/bin/env bash
# Reinicio limpio del despliegue local (contenedor + secretos + YAML de ejemplo).
# Uso: cd ~/nilo-node && ./reset-local.sh
#      WIPE_DATA=1 ./reset-local.sh   # borra también el volumen Docker /data
set -euo pipefail

DEPLOY_DIR="${NILO_DEPLOY_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
CRED="${DEPLOY_DIR}/credentials.env"
YAML="${DEPLOY_DIR}/config/nilo-node.yaml"
EXAMPLE="${DEPLOY_DIR}/config/nilo-node.example.yaml"
COMPOSE="${DEPLOY_DIR}/compose.yaml"

log() { printf '[nilo-reset] %s\n' "$*"; }
die() { printf '[nilo-reset] ERROR: %s\n' "$*" >&2; exit 1; }

command -v docker >/dev/null || die "docker no instalado"

cd "${DEPLOY_DIR}"
[[ -f "${COMPOSE}" ]] || die "Falta compose.yaml — ejecuta ./bootstrap.sh"

if [[ "${WIPE_DATA:-0}" == "1" ]]; then
  log "Parando y eliminando contenedor + volumen nilo-data…"
  docker compose -p nilo-node --env-file "${CRED}" -f "${COMPOSE}" down -v 2>/dev/null \
    || docker compose -p nilo-node -f "${COMPOSE}" down -v 2>/dev/null \
    || docker rm -f nilo-node 2>/dev/null || true
else
  log "Parando contenedor (conservando volumen /data)…"
  docker compose -p nilo-node --env-file "${CRED}" -f "${COMPOSE}" down 2>/dev/null \
    || docker compose -p nilo-node -f "${COMPOSE}" down 2>/dev/null \
    || docker rm -f nilo-node 2>/dev/null || true
fi

if [[ -f "${EXAMPLE}" ]]; then
  cp "${EXAMPLE}" "${YAML}"
  log "YAML restablecido desde example → ${YAML}"
fi

rm -f "${CRED}"
log "credentials.env eliminado — se volverá a generar con configure.sh basic"

if [[ ! -x "${DEPLOY_DIR}/configure.sh" ]]; then
  die "Falta configure.sh"
fi

NONINTERACTIVE=1 bash "${DEPLOY_DIR}/configure.sh" basic

log "Levantando stack…"
bash "${DEPLOY_DIR}/update.sh"

log "Comprueba:"
log "  curl -sf http://127.0.0.1:8080/api/v1/health && echo OK"
log "  Portal: http://127.0.0.1:8080/setup/  (usuario/contraseña: nilonode por defecto)"