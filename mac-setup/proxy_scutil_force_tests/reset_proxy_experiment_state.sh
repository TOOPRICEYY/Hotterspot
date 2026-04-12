#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test-lib.sh"

init_test "reset_proxy_experiment_state" 0
prime_sudo

capture_phase before
clear_dynamic_proxy_state
clear_launchctl_proxy_env
clear_proxies_on_all_services
capture_phase after

echo
echo "Logs written to $RUN_DIR"
