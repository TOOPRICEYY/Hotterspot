#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test-lib.sh"

init_test "test_09_dynamic_socks" 0
prime_sudo

capture_phase before

if [[ "$CLEAR_DYNAMIC_PROXY_STATE" == "1" ]]; then
  clear_dynamic_proxy_state
fi

if [[ "$CLEAR_LAUNCHCTL_PROXY_ENV" == "1" ]]; then
  clear_launchctl_proxy_env
fi

sudo scutil <<EOF
d.init
d.add SOCKSEnable # 1
d.add SOCKSProxy $SOCKS_PROXY_HOST
d.add SOCKSPort # $SOCKS_PROXY_PORT
set State:/Network/Global/Proxies
show State:/Network/Global/Proxies
quit
EOF

capture_phase after

echo
echo "Manual note: quit and reopen target GUI apps after this test if you want to verify app-level behavior."
echo "Logs written to $RUN_DIR"
