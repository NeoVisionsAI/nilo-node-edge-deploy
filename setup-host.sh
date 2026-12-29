#!/usr/bin/env bash
# Primera instalación / actualización de host + NILO-Node por imagen GHCR (sin git clone).
# Patrón: bootstrap → configure (secretos) → deploy (pull) → WiFi AP + systemd opcional.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." 2>/dev/null && pwd || true)"

DEPLOY_DIR="${NILO_DEPLOY_DIR:-${HOME}/nilo-node}"
POE_IFACE="${POE_IFACE:-}"
SKIP_POE="${SKIP_POE:-0}"
NONINTERACTIVE="${NONINTERACTIVE:-0}"
INSTALL_SYSTEMD="${INSTALL_SYSTEMD:-1}"
FORCE_APT="${FORCE_APT:-0}"
FORCE_POE="${FORCE_POE:-0}"
POE_STATE_FILE="${POE_STATE_FILE:-${DEPLOY_DIR}/config/poe.env}"
NILO_BOOTSTRAP_REPO="${NILO_BOOTSTRAP_REPO:-${NILO_GHCR_REPO:-NeoVisionsAI/NILO-Node}}"
NILO_BOOTSTRAP_BRANCH="${NILO_BOOTSTRAP_BRANCH:-${NILO_GHCR_BRANCH:-main}}"

export NILO_DEPLOY_DIR="${DEPLOY_DIR}"

if [[ -f "${DEPLOY_DIR}/.nilo-bootstrap.env" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${DEPLOY_DIR}/.nilo-bootstrap.env"
  set +a
  NILO_BOOTSTRAP_REPO="${NILO_BOOTSTRAP_REPO:-NeoVisionsAI/NILO-Node}"
  NILO_BOOTSTRAP_BRANCH="${NILO_BOOTSTRAP_BRANCH:-main}"
fi

log() { printf '[nilo-setup] %s\n' "$*"; }
warn() { printf '[nilo-setup] WARN: %s\n' "$*" >&2; }
die() { printf '[nilo-setup] ERROR: %s\n' "$*" >&2; exit 1; }

[[ "${EUID}" -eq 0 ]] || die "Ejecuta como root: sudo $0"

system_packages_ready() {
  command -v docker >/dev/null 2>&1 \
    && command -v curl >/dev/null 2>&1 \
    && docker compose version >/dev/null 2>&1 \
    && command -v hostapd >/dev/null 2>&1 \
    && command -v dnsmasq >/dev/null 2>&1 \
    && command -v iw >/dev/null 2>&1 \
    && command -v ffmpeg >/dev/null 2>&1
}

install_apt_packages() {
  if [[ "${FORCE_APT}" != "1" ]] && system_packages_ready; then
    log "Paquetes de sistema OK — omitiendo apt (FORCE_APT=1 para reinstalar)"
    return 0
  fi
  log "Instalando paquetes del sistema..."
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  local required=(
    ca-certificates curl gnupg
    docker.io docker-compose-plugin
    hostapd dnsmasq iproute2 iw
    bluez lm-sensors ffmpeg network-manager
    python3 jq
  )
  apt-get install -y "${required[@]}"
  systemctl enable --now docker 2>/dev/null || true
  if systemctl is-enabled hostapd >/dev/null 2>&1; then
    systemctl stop hostapd 2>/dev/null || true
    systemctl disable hostapd 2>/dev/null || true
    systemctl mask hostapd 2>/dev/null || true
    log "hostapd systemd desactivado (NILO-Node gestiona el AP)."
  fi
}

sync_local_bundle() {
  local src="${REPO_ROOT}/deploy/vm-ghcr"
  [[ -d "${src}" ]] || src="${SCRIPT_DIR}"
  mkdir -p "${DEPLOY_DIR}/config"
  local name
  for name in compose.yaml credentials.env.example github-bootstrap.env.example configure.sh deploy.sh update.sh sync.sh run.sh \
    README.md nilo-node-vm.service post-deploy.sh bootstrap.sh setup-host.sh install-minipc.sh; do
    [[ -f "${src}/${name}" ]] || continue
    cp -a "${src}/${name}" "${DEPLOY_DIR}/${name}"
    [[ "${name}" == *.sh ]] && chmod +x "${DEPLOY_DIR}/${name}"
  done
  if [[ -f "${REPO_ROOT}/config/nilo-node.example.yaml" ]]; then
    cp -a "${REPO_ROOT}/config/nilo-node.example.yaml" "${DEPLOY_DIR}/config/"
    [[ -f "${DEPLOY_DIR}/config/nilo-node.yaml" ]] || cp "${DEPLOY_DIR}/config/nilo-node.example.yaml" "${DEPLOY_DIR}/config/nilo-node.yaml"
  fi
  sync_host_scripts_from_repo "${REPO_ROOT}"
}

sync_host_scripts_from_repo() {
  local root="$1"
  [[ -d "${root}/scripts/wifi" ]] || return 0
  mkdir -p "${DEPLOY_DIR}/scripts/wifi" "${DEPLOY_DIR}/deploy/systemd"
  rsync -a "${root}/scripts/wifi/" "${DEPLOY_DIR}/scripts/wifi/"
  chmod +x "${DEPLOY_DIR}/scripts/wifi/"*.sh 2>/dev/null || true
  for s in nilo-container-watch.sh nilo-ssh-watch.sh; do
    [[ -f "${root}/scripts/${s}" ]] && cp -a "${root}/scripts/${s}" "${DEPLOY_DIR}/scripts/${s}" && chmod +x "${DEPLOY_DIR}/scripts/${s}"
  done
  [[ -d "${root}/deploy/systemd" ]] && rsync -a "${root}/deploy/systemd/" "${DEPLOY_DIR}/deploy/systemd/"
}

ensure_deploy_bundle() {
  mkdir -p "${DEPLOY_DIR}/config"
  if [[ -d "${REPO_ROOT}/.git" ]] && [[ -f "${REPO_ROOT}/deploy/vm-ghcr/bootstrap.sh" ]]; then
    log "Bundle local → ${DEPLOY_DIR} (sin curl; útil desde clone de desarrollo)"
    sync_local_bundle
    return 0
  fi
  log "Descargando bundle deploy/vm-ghcr → ${DEPLOY_DIR}"
  mkdir -p "${DEPLOY_DIR}"
  if [[ ! -f "${DEPLOY_DIR}/bootstrap.sh" ]]; then
    local boot="${DEPLOY_DIR}/bootstrap.sh"
    local raw="https://raw.githubusercontent.com/${NILO_BOOTSTRAP_REPO}/${NILO_BOOTSTRAP_BRANCH}/deploy/vm-ghcr/bootstrap.sh"
    local api="https://api.github.com/repos/${NILO_BOOTSTRAP_REPO}/contents/deploy/vm-ghcr/bootstrap.sh?ref=${NILO_BOOTSTRAP_BRANCH}"
    local tok="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
    if ! curl -fsSL "${raw}" -o "${boot}" 2>/dev/null; then
      [[ -n "${tok}" ]] || die "bootstrap 404 (repo privado). export GITHUB_TOKEN=... o copia deploy/vm-ghcr — ver README"
      curl -fsSL -H "Authorization: Bearer ${tok}" -H "Accept: application/vnd.github.raw" "${api}" -o "${boot}"
    fi
    chmod +x "${boot}"
  fi
  NILO_DEPLOY_DIR="${DEPLOY_DIR}" NILO_GHCR_REPO="${NILO_BOOTSTRAP_REPO}" NILO_GHCR_BRANCH="${NILO_BOOTSTRAP_BRANCH}" \
    bash "${DEPLOY_DIR}/bootstrap.sh"
}

ensure_credentials() {
  if [[ -f "${DEPLOY_DIR}/credentials.env" ]]; then
    log "credentials.env existe — secretos preservados"
    return 0
  fi
  if [[ "${NONINTERACTIVE}" == "1" ]]; then
    [[ -f "${DEPLOY_DIR}/credentials.env.example" ]] || die "Falta credentials.env — define secretos o ejecuta sin NONINTERACTIVE=1"
    cp "${DEPLOY_DIR}/credentials.env.example" "${DEPLOY_DIR}/credentials.env"
    chmod 600 "${DEPLOY_DIR}/credentials.env"
    warn "credentials.env creado desde example — RELLENA SECRETOS antes de producción"
    return 0
  fi
  log "Asistente credentials.env (secretos + imagen GHCR). Parámetros de negocio: config/nilo-node.yaml"
  bash "${DEPLOY_DIR}/configure.sh"
}

ensure_app_yaml() {
  local cfg="${DEPLOY_DIR}/config/nilo-node.yaml"
  local ex="${DEPLOY_DIR}/config/nilo-node.example.yaml"
  if [[ -f "${cfg}" ]]; then
    return 0
  fi
  if [[ -f "${ex}" ]]; then
    cp "${ex}" "${cfg}"
    log "Creado ${cfg} — edita backend, ingestion, replication, camera, etc."
  fi
}

optional_poe_network() {
  [[ "${SKIP_POE}" == "1" ]] && return 0
  if [[ "${FORCE_POE}" != "1" && -f "${POE_STATE_FILE}" ]]; then
    log "PoE ya configurado — omitiendo (FORCE_POE=1 para reconfigurar)"
    return 0
  fi
  local root="${REPO_ROOT}"
  local picker="${DEPLOY_DIR}/scripts/oak/network-interfaces.sh"
  [[ -x "${picker}" ]] || picker="${root}/scripts/oak/network-interfaces.sh"
  [[ -x "${picker}" ]] || {
    warn "PoE: scripts/oak no en bundle — clona repo una vez o copia scripts/oak al deploy dir"
    return 0
  }
  if [[ -z "${POE_IFACE}" ]]; then
    log "Red PoE (opcional)..."
    if POE_IFACE="$(POE_STATE_FILE="${POE_STATE_FILE}" "${picker}" pick)"; then
      log "Interfaz PoE: ${POE_IFACE}"
    else
      return 0
    fi
  fi
  local setup="${DEPLOY_DIR}/scripts/oak/setup-poe-network.sh"
  [[ -x "${setup}" ]] || setup="${root}/scripts/oak/setup-poe-network.sh"
  POE_IFACE="${POE_IFACE}" POE_STATE_FILE="${POE_STATE_FILE}" bash "${setup}"
}

deploy_container() {
  local extra=()
  [[ "${INSTALL_SYSTEMD}" == "1" ]] && extra+=(--install-systemd)
  bash "${DEPLOY_DIR}/deploy.sh" "${extra[@]}"
}

ensure_wifi_ap() {
  local run="${DEPLOY_DIR}/scripts/wifi/wifi-ap-run.sh"
  [[ -x "${run}" ]] || { warn "wifi-ap-run.sh no encontrado — ejecuta ./update.sh scripts"; return 0; }
  log "WiFi AP (host)..."
  NILO_INSTALL_DIR="${DEPLOY_DIR}" bash "${run}" up || warn "wifi-ap-run.sh up falló"
}

print_summary() {
  log "════════════════════════════════════════════"
  log "Directorio operación: ${DEPLOY_DIR}"
  log "Config app:           ${DEPLOY_DIR}/config/nilo-node.yaml"
  log "Secretos:             ${DEPLOY_DIR}/credentials.env"
  log "Actualizar:           cd ${DEPLOY_DIR} && ./update.sh"
  if curl -sf "http://127.0.0.1:8080/api/v1/health" >/dev/null 2>&1; then
    log "Health:               OK — http://127.0.0.1:8080/api/v1/health"
    log "Portal:               http://192.168.50.1:8080/setup/"
  fi
  log "════════════════════════════════════════════"
}

main() {
  case "${1:-}" in
    -h|--help)
      sed -n '2,5p' "$0" | sed 's/^# \?//'
      echo "Variables: NILO_DEPLOY_DIR (default ~/nilo-node), SKIP_POE, NONINTERACTIVE, INSTALL_SYSTEMD"
      exit 0
      ;;
  esac
  install_apt_packages
  ensure_deploy_bundle
  ensure_credentials
  ensure_app_yaml
  optional_poe_network
  deploy_container
  ensure_wifi_ap
  print_summary
}

main "$@"