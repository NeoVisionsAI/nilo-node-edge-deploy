#!/usr/bin/env bash
# Comando único tras cada push: scripts + imagen (o solo una parte).
set -euo pipefail

DEPLOY_DIR="${NILO_DEPLOY_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
MODE="${1:-all}"

export NILO_USE_PRIVATE_REPO="${NILO_USE_PRIVATE_REPO:-0}"
if [[ -f "${DEPLOY_DIR}/.nilo-bootstrap.env" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${DEPLOY_DIR}/.nilo-bootstrap.env"
  set +a
fi
export NILO_USE_PRIVATE_REPO="${NILO_USE_PRIVATE_REPO:-0}"

die() { printf '[nilo-update] ERROR: %s\n' "$*" >&2; exit 1; }

run_bootstrap() {
  [[ -f "${DEPLOY_DIR}/bootstrap.sh" ]] || die "bootstrap.sh missing — curl bootstrap.sh from GitHub first"
  NILO_DEPLOY_DIR="${DEPLOY_DIR}" bash "${DEPLOY_DIR}/bootstrap.sh" || {
    echo "[nilo-update] bootstrap failed — not deploying image" >&2
    exit 1
  }
}

run_deploy() {
  NILO_DEPLOY_DIR="${DEPLOY_DIR}" bash "${DEPLOY_DIR}/deploy.sh"
}

case "${MODE}" in
  all)
    run_bootstrap
    run_deploy
    ;;
  image)
    run_deploy
    ;;
  scripts)
    run_bootstrap
    ;;
  *)
    echo "Usage: $0 [all|image|scripts]" >&2
    exit 1
    ;;
esac
