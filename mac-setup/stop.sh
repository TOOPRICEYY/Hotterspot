#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ "${1:-}" == "legacy" || "${MODE:-}" == "legacy" || "${MODE:-}" == "legacy-proxy" ]]; then
  shift || true
  exec bash "$SCRIPT_DIR/stop-legacy-proxy.sh" "$@"
fi

exec bash "$SCRIPT_DIR/stop-tun2socks.sh" "$@"
