#!/usr/bin/env bash
# Atajo: primera instalación completa en mini PC (alias de setup-host.sh).
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "${DIR}/setup-host.sh" "$@"