#!/usr/bin/env bash
# Descarga/actualiza scripts de deploy/vm-ghcr y utilidades de host (sin clonar el repo).
set -euo pipefail

# Por defecto: repo público del bundle (docs/12.public_edge_one_liner.md). Privado: NILO_BOOTSTRAP_REPO=NeoVisionsAI/NILO-Node + GITHUB_TOKEN
REPO="${NILO_BOOTSTRAP_REPO:-${NILO_GHCR_REPO:-NeoVisionsAI/nilo-node-edge-deploy}}"
BRANCH="${NILO_BOOTSTRAP_BRANCH:-${NILO_GHCR_BRANCH:-main}}"
DEPLOY_DIR="${NILO_DEPLOY_DIR:-${PWD}}"

load_nilo_bootstrap_env() {
  local f="${DEPLOY_DIR}/.nilo-bootstrap.env"
  if [[ -f "${f}" ]]; then
    set -a
    # shellcheck disable=SC1090
    source "${f}"
    set +a
  fi
}

load_nilo_bootstrap_env
GITHUB_TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
# Repo público por defecto (.nilo-bootstrap.env no debe apuntar al privado salvo modo explícito).
if [[ "${NILO_USE_PRIVATE_REPO:-0}" == "1" ]]; then
  REPO="${NILO_BOOTSTRAP_REPO:-${NILO_GHCR_REPO:-NeoVisionsAI/NILO-Node}}"
else
  REPO="NeoVisionsAI/nilo-node-edge-deploy"
fi
BRANCH="${NILO_BOOTSTRAP_BRANCH:-${NILO_GHCR_BRANCH:-${BRANCH}}}"

RAW="https://raw.githubusercontent.com/${REPO}/${BRANCH}"
API="https://api.github.com/repos/${REPO}/contents"

log() { printf '[nilo-bootstrap] %s\n' "$*"; }
die() { printf '[nilo-bootstrap] ERROR: %s\n' "$*" >&2; exit 1; }

command -v curl >/dev/null 2>&1 || die "curl required"

fix_path_if_directory() {
  local dest="$1"
  if [[ -d "${dest}" && ! -L "${dest}" ]]; then
    log "Removing erroneous directory ${dest} (bind-mount artifact)"
    rm -rf "${dest}"
  fi
}

# Descarga un fichero del repo (público: raw.githubusercontent.com; privado: API + token).
fetch_repo_file() {
  local rel="$1"
  local dest="$2"
  mkdir -p "$(dirname "${dest}")"
  fix_path_if_directory "${dest}"

  local raw_url="${RAW}/${rel}"
  if curl -fsSL "${raw_url}" -o "${dest}" 2>/dev/null; then
    return 0
  fi

  if [[ -z "${GITHUB_TOKEN}" ]]; then
    return 1
  fi

  curl -fsSL \
    -H "Authorization: Bearer ${GITHUB_TOKEN}" \
    -H "Accept: application/vnd.github.raw" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "${API}/${rel}?ref=${BRANCH}" \
    -o "${dest}" 2>/dev/null
}

fetch_repo_file_must() {
  local rel="$1"
  local dest="$2"
  if fetch_repo_file "${rel}" "${dest}"; then
    return 0
  fi
  die "$(cat <<EOF
No se pudo descargar ${rel} desde ${REPO} (rama ${BRANCH}).

Repo público edge: NILO_USE_PRIVATE_REPO=0 y repo nilo-node-edge-deploy.
Repo privado: export GITHUB_TOKEN=... y NILO_USE_PRIVATE_REPO=1

O copia bundle: rsync deploy/vm-ghcr/ desde tu clone.
EOF
)"
}

fetch_file() {
  local rel="$1"
  local dest="${DEPLOY_DIR}/${rel}"
  log "Fetching ${rel}..."
  fetch_repo_file_must "${rel}" "${dest}"
  if [[ "${rel}" == *.sh ]]; then
    chmod +x "${dest}"
  fi
}

# Actualizar este script antes de VM_FILES (si el repo añadió ficheros nuevos, hace falta la lista nueva).
maybe_reexec_updated_bootstrap() {
  [[ "${NILO_BOOTSTRAP_NO_REEXEC:-0}" == "1" ]] && return 0
  local tmp="${DEPLOY_DIR}/.bootstrap.selfupdate.tmp"
  local current="${DEPLOY_DIR}/bootstrap.sh"
  log "Comprobando actualización de bootstrap.sh…"
  if ! fetch_repo_file "deploy/vm-ghcr/bootstrap.sh" "${tmp}"; then
    fetch_repo_file "bootstrap.sh" "${tmp}" || return 0
  fi
  bash -n "${tmp}" 2>/dev/null || {
    rm -f "${tmp}"
    return 0
  }
  if [[ ! -f "${current}" ]] || ! cmp -s "${current}" "${tmp}"; then
    chmod +x "${tmp}"
    mv "${tmp}" "${current}"
    log "bootstrap.sh actualizado — reejecutando (para bajar ficheros nuevos)…"
    export NILO_BOOTSTRAP_NO_REEXEC=1
    exec bash "${current}" "$@"
  fi
  rm -f "${tmp}"
}

mkdir -p "${DEPLOY_DIR}/config"
maybe_reexec_updated_bootstrap "$@"

VM_FILES=(
  compose.yaml
  credentials.env.example
  github-bootstrap.env.example
  configure.sh
  deploy.sh
  update.sh
  sync.sh
  run.sh
  README.md
  nilo-node-vm.service
  post-deploy.sh
  install-minipc.sh
  setup-host.sh
  reset-local.sh
  install.sh
)

fetch_vm_bundle_file() {
  local name="$1"
  local dest="${DEPLOY_DIR}/${name}"
  log "Fetching ${name}..."
  if fetch_repo_file "deploy/vm-ghcr/${name}" "${dest}"; then
    :
  elif fetch_repo_file "${name}" "${dest}"; then
    :
  else
    fetch_repo_file_must "${name}" "${dest}"
  fi
  if [[ "${name}" == *.sh ]]; then
    chmod +x "${dest}"
  fi
}

for name in "${VM_FILES[@]}"; do
  fetch_vm_bundle_file "${name}"
done

HOST_REL_PATHS=(
  scripts/wifi/wifi-ap-run.sh
  scripts/wifi/diagnose-ap.sh
  scripts/wifi/ensure-wifi-ap.sh
  scripts/wifi/prepare-ap-interface.sh
  scripts/nilo-container-watch.sh
  scripts/nilo-ssh-watch.sh
  deploy/systemd/nilo-node-container-watch.service
  deploy/systemd/nilo-node-container-watch.timer
  deploy/systemd/nilo-node-ssh-watch.service
  deploy/systemd/nilo-node-ssh-watch.timer
)

for rel in "${HOST_REL_PATHS[@]}"; do
  fetch_file "${rel}" || true
done

if [[ -f "${DEPLOY_DIR}/credentials.env" ]]; then
  log "Keeping existing credentials.env"
else
  log "credentials.env absent — ./configure.sh o setup-host creará secretos"
fi

fix_path_if_directory "${DEPLOY_DIR}/config/nilo-node.yaml"
if [[ ! -f "${DEPLOY_DIR}/config/nilo-node.yaml" ]]; then
  log "Fetching config/nilo-node.example.yaml..."
  fetch_file "config/nilo-node.example.yaml"
  cp "${DEPLOY_DIR}/config/nilo-node.example.yaml" "${DEPLOY_DIR}/config/nilo-node.yaml"
  log "Created config/nilo-node.yaml from example"
fi

log "Bootstrap complete in ${DEPLOY_DIR}"
log "Siguiente: ./configure.sh basic  |  ./reset-local.sh  |  ./update.sh"