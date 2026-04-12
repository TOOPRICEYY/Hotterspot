#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test-lib.sh"

init_test "test_10_launchctl_env_http_https" 0

capture_phase before

if [[ "$CLEAR_DYNAMIC_PROXY_STATE" == "1" ]]; then
  prime_sudo
  clear_dynamic_proxy_state
fi

set_launchctl_proxy_env_http_https

capture_phase after

cat <<EOF

Manual step required:
  1. Quit the GUI app you want to test.
  2. Reopen it from Finder, Spotlight, Dock, or 'open -a'.
  3. Verify whether it now reaches the proxy.

This script only proves launchd environment propagation. The local CFNetwork smoke probe does not consume launchctl env.
Logs written to $RUN_DIR
EOF
