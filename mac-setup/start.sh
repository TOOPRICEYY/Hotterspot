#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ "${1:-}" == "legacy" || "${MODE:-}" == "legacy" || "${MODE:-}" == "legacy-proxy" ]]; then
  shift || true
  exec bash "$SCRIPT_DIR/start-legacy-proxy.sh" "$@"
fi

exec bash "$SCRIPT_DIR/start-tun2socks.sh" "$@"
