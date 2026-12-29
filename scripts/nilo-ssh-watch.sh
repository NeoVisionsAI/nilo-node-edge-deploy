#!/usr/bin/env bash
# Host watchdog: ensure OpenSSH listens on port 22 (remote access Granada → Cádiz).
# Ejecutar como root vía systemd timer (no depende del contenedor NILO-Node).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_TAG="nilo-ssh-watch"
log() { logger -t "${LOG_TAG}" "$*" 2>/dev/null || printf '[%s] %s\n' "${LOG_TAG}" "$*"; }

SSH_UNIT=""
for candidate in ssh.service sshd.service; do
  if systemctl cat "${candidate}" &>/dev/null; then
    SSH_UNIT="${candidate}"
    break
  fi
done

if [[ -z "${SSH_UNIT}" ]]; then
  log "ERROR: no ssh.service ni sshd.service en este host"
  exit 1
fi

_port_ok() {
  local port="${1:-22}"
  if timeout 1 bash -c "echo >/dev/tcp/127.0.0.1/${port}" 2>/dev/null; then
    return 0
  fi
  if command -v ss >/dev/null 2>&1 && ss -ltn "sport = :${port}" 2>/dev/null | grep -q ":${port}"; then
    return 0
  fi
  return 1
}

if systemctl is-active --quiet "${SSH_UNIT}" && _port_ok 22; then
  exit 0
fi

log "SSH caído o puerto 22 inaccesible — recuperando (${SSH_UNIT})..."
systemctl enable "${SSH_UNIT}" 2>/dev/null || true
if ! systemctl restart "${SSH_UNIT}"; then
  log "WARN: restart falló — probando start"
  systemctl start "${SSH_UNIT}" || true
fi

sleep 2
if _port_ok 22; then
  log "SSH recuperado"
  exit 0
fi

# Fallback: módulo Python del repo (misma lógica que el portal)
PYTHON=""
INSTALL_ROOT="${NILO_INSTALL_DIR:-${SCRIPT_DIR}/..}"
for py in "${INSTALL_ROOT}/.venv/bin/python" python3; do
  if [[ "${py}" == python3 ]]; then
    command -v python3 &>/dev/null || continue
  elif [[ ! -x "${py}" ]]; then
    continue
  fi
  PYTHON="${py}"
  break
done
if [[ -n "${PYTHON}" ]] && "${PYTHON}" -c "import nilo_node" 2>/dev/null; then
  if "${PYTHON}" -m nilo_node.tools.ssh_watch; then
    log "SSH recuperado vía nilo_node.tools.ssh_watch"
    exit 0
  fi
fi

log "ERROR: SSH sigue sin responder en :22"
exit 1