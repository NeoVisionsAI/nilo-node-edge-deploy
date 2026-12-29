#!/usr/bin/env bash
# Entrada única para equipos nuevos (pensado para: curl ... | bash).
# Repo público del bundle: NeoVisionsAI/nilo-node-edge-deploy
set -euo pipefail

export NILO_DEPLOY_DIR="${NILO_DEPLOY_DIR:-${HOME}/nilo-node}"
export NILO_USE_PRIVATE_REPO=0
export NILO_BOOTSTRAP_REPO="NeoVisionsAI/nilo-node-edge-deploy"
export NILO_BOOTSTRAP_BRANCH="${NILO_BOOTSTRAP_BRANCH:-main}"

mkdir -p "${NILO_DEPLOY_DIR}"
cd "${NILO_DEPLOY_DIR}"

BASE="https://raw.githubusercontent.com/${NILO_BOOTSTRAP_REPO}/${NILO_BOOTSTRAP_BRANCH}/deploy/vm-ghcr"
# Tras el mirror CI, los ficheros viven en la raíz del repo público (sin deploy/vm-ghcr/).
ALT="https://raw.githubusercontent.com/${NILO_BOOTSTRAP_REPO}/${NILO_BOOTSTRAP_BRANCH}"

fetch() {
  local name="$1"
  local dest="${NILO_DEPLOY_DIR}/${name}"
  if curl -fsSL "${ALT}/${name}" -o "${dest}" 2>/dev/null; then
    return 0
  fi
  curl -fsSL "${BASE}/${name}" -o "${dest}"
}

echo "[nilo-install] Bundle → ${NILO_DEPLOY_DIR} (${NILO_BOOTSTRAP_REPO})"
fetch bootstrap.sh
chmod +x bootstrap.sh
NILO_USE_PRIVATE_REPO=0 NILO_DEPLOY_DIR="${NILO_DEPLOY_DIR}" ./bootstrap.sh

echo ""
echo "[nilo-install] Siguiente:"
echo "  cd ${NILO_DEPLOY_DIR}"
echo "  ./configure.sh basic    # usuario/contraseña web (defecto nilonode/nilonode)"
echo "  # opcional: nano config/nilo-node.yaml"
echo "  docker pull ghcr.io/neovisionsai/nilo-node:latest   # si el paquete GHCR es público"
echo "  sudo NILO_DEPLOY_DIR=${NILO_DEPLOY_DIR} ./setup-host.sh"