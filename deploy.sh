#!/usr/bin/env bash
# Uso habitual: ./deploy.sh  (comprueba digest GHCR, pull solo si cambió, up)
# Forzar descarga: ./deploy.sh full
set -euo pipefail

DEPLOY_DIR="${NILO_DEPLOY_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
CRED="${DEPLOY_DIR}/credentials.env"
COMPOSE_FILE="${DEPLOY_DIR}/compose.yaml"
PROJECT="${COMPOSE_PROJECT:-nilo-node}"
HEALTH_TIMEOUT_SEC="${HEALTH_TIMEOUT_SEC:-120}"

log() { printf '[nilo-deploy] %s\n' "$*"; }
warn() { printf '[nilo-deploy] WARN: %s\n' "$*" >&2; }
die() { printf '[nilo-deploy] ERROR: %s\n' "$*" >&2; exit 1; }

if [[ "${1:-}" == "full" ]]; then
  export NILO_FORCE_PULL=1
  shift
fi
if [[ "${1:-}" == "check" ]]; then
  die "«./deploy.sh check» ya no hace falta: ./deploy.sh comprueba GHCR y solo baja la imagen si cambió; ./deploy.sh full fuerza el pull."
fi

install_systemd=0
uninstall_systemd=0
foreground=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --install-systemd) install_systemd=1; shift ;;
    --uninstall-systemd) uninstall_systemd=1; shift ;;
    --foreground) foreground=1; shift ;;
    *) die "Unknown option: $1 (véase DEPLOY_GUIA.md)" ;;
  esac
done

docker compose version >/dev/null 2>&1 || die "docker compose plugin required"
[[ -f "${CRED}" ]] || die "Missing ${CRED} — run ./configure.sh"
[[ -f "${COMPOSE_FILE}" ]] || die "Missing ${COMPOSE_FILE} — run ./bootstrap.sh"

# shellcheck disable=SC1090
set -a
source "${CRED}"
set +a

[[ -n "${NILO_NODE_IMAGE:-}" ]] || die "NILO_NODE_IMAGE empty in credentials.env"

ghcr_digest() {
  docker manifest inspect "${NILO_NODE_IMAGE}" 2>/dev/null | python3 -c "
import sys, json
try:
    m = json.load(sys.stdin)
    d = m.get('Descriptor') or {}
    print(d.get('digest', '') or '')
except Exception:
    print('')
" 2>/dev/null || true
}

local_image_has_digest() {
  local want="$1"
  local local_digest=""
  docker image inspect "${NILO_NODE_IMAGE}" >/dev/null 2>&1 || return 1
  local_digest="$(docker image inspect "${NILO_NODE_IMAGE}" --format '{{join .RepoDigests \" \"}}' 2>/dev/null || true)"
  [[ -n "${want}" && "${local_digest}" == *"${want}"* ]]
}

image_pull_needed() {
  if [[ "${NILO_FORCE_PULL:-0}" == "1" ]]; then
    echo "yes"
    return
  fi
  if [[ "${NILO_SKIP_PULL:-0}" == "1" ]]; then
    echo "no"
    return
  fi
  local want_digest=""
  want_digest="$(ghcr_digest)"
  if local_image_has_digest "${want_digest}"; then
    echo "no"
  else
    echo "yes"
  fi
}

if [[ -z "${NILO_HOST_INSTALL_DIR:-}" || "${NILO_HOST_INSTALL_DIR}" == "." ]]; then
  export NILO_HOST_INSTALL_DIR="${DEPLOY_DIR}"
else
  export NILO_HOST_INSTALL_DIR
fi

mkdir -p "${DEPLOY_DIR}/config"
if [[ ! -f "${DEPLOY_DIR}/config/nilo-node.yaml" ]]; then
  if [[ -f "${DEPLOY_DIR}/config/nilo-node.example.yaml" ]]; then
    cp "${DEPLOY_DIR}/config/nilo-node.example.yaml" "${DEPLOY_DIR}/config/nilo-node.yaml"
    log "Created config/nilo-node.yaml from example"
  else
    warn "config/nilo-node.yaml missing — edita config/ o vuelve a ejecutar bootstrap"
  fi
fi

cd "${DEPLOY_DIR}"
DC=(docker compose -p "${PROJECT}" --env-file "${CRED}" -f "${COMPOSE_FILE}")

if [[ "${uninstall_systemd}" -eq 1 ]]; then
  [[ "${EUID}" -eq 0 ]] || die "sudo required for --uninstall-systemd"
  for u in nilo-node-vm.service nilo-node-container-watch.timer nilo-node-ssh-watch.timer; do
    systemctl disable "${u}" 2>/dev/null || true
    systemctl stop "${u}" 2>/dev/null || true
  done
  log "systemd units disabled"
  exit 0
fi

maybe_pull_image() {
  local img="${NILO_NODE_IMAGE}"
  if [[ "${NILO_FORCE_PULL:-0}" == "1" ]]; then
    log "Modo full: descargando ${img}…"
    "${DC[@]}" pull
    return
  fi
  if [[ "${NILO_SKIP_PULL:-0}" == "1" ]]; then
    log "NILO_SKIP_PULL=1 — reinicio sin comprobar GHCR"
    return
  fi
  log "Comprobando digest en GHCR (solo se descarga ~800 MB si hay imagen nueva)…"
  if [[ "$(image_pull_needed)" == "no" ]]; then
    local d=""
    d="$(ghcr_digest)"
    if [[ -n "${d}" ]]; then
      log "Imagen local ya coincide con GHCR (${d:0:19}…) — pull omitido"
    else
      log "Imagen local en uso — pull omitido (sin digest remoto; usa ./deploy.sh full si quieres forzar)"
    fi
    return
  fi
  log "Digest distinto o imagen ausente — descargando ${img}…"
  "${DC[@]}" pull
}

maybe_pull_image

log "Starting nilo-node..."
"${DC[@]}" up -d --remove-orphans

if [[ -x "${DEPLOY_DIR}/post-deploy.sh" ]]; then
  NILO_DEPLOY_DIR="${DEPLOY_DIR}" bash "${DEPLOY_DIR}/post-deploy.sh" || warn "post-deploy hook failed"
fi

deadline=$((SECONDS + HEALTH_TIMEOUT_SEC))
health_ok=0
while (( SECONDS < deadline )); do
  if curl -sf "http://127.0.0.1:8080/api/v1/health" >/dev/null 2>&1; then
    health_ok=1
    break
  fi
  sleep 2
done

if [[ "${health_ok}" -eq 1 ]]; then
  log "Health OK — http://127.0.0.1:8080/api/v1/health"
  log "Portal — http://127.0.0.1:8080/setup/ (AP: http://192.168.50.1:8080/setup/)"
else
  warn "Health not ready after ${HEALTH_TIMEOUT_SEC}s — check: docker logs nilo-node"
fi

install_resilience_watchdogs() {
  local systemd_src="${DEPLOY_DIR}/deploy/systemd"
  [[ -d "${systemd_src}" ]] || { warn "No deploy/systemd in ${DEPLOY_DIR} — ./update.sh scripts"; return 0; }
  for script in nilo-container-watch.sh nilo-ssh-watch.sh; do
    [[ -f "${DEPLOY_DIR}/scripts/${script}" ]] && chmod +x "${DEPLOY_DIR}/scripts/${script}"
  done
  local unit
  for unit in \
    nilo-node-container-watch.service \
    nilo-node-container-watch.timer \
    nilo-node-ssh-watch.service \
    nilo-node-ssh-watch.timer; do
    local src="${systemd_src}/${unit}"
    [[ -f "${src}" ]] || continue
    sed "s|/opt/nilo-node|${DEPLOY_DIR}|g" "${src}" >"/etc/systemd/system/${unit}"
  done
  systemctl daemon-reload
  systemctl enable --now nilo-node-container-watch.timer 2>/dev/null || true
  systemctl enable --now nilo-node-ssh-watch.timer 2>/dev/null || true
  log "Watchdogs host: nilo-node-*-watch.timer"
}

if [[ "${install_systemd}" -eq 1 ]]; then
  [[ "${EUID}" -eq 0 ]] || die "sudo required for --install-systemd"
  unit="/etc/systemd/system/nilo-node-vm.service"
  sed "s|@DEPLOY_DIR@|${DEPLOY_DIR}|g" "${DEPLOY_DIR}/nilo-node-vm.service" > "${unit}"
  systemctl daemon-reload
  systemctl enable nilo-node-vm.service
  systemctl start nilo-node-vm.service || true
  log "systemd: nilo-node-vm.service enabled"
  install_resilience_watchdogs
fi

if [[ "${foreground}" -eq 1 ]]; then
  "${DC[@]}" logs -f
fi