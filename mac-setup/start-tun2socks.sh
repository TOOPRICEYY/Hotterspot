#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/tun2socks-lib.sh"

require_command "$TUN2SOCKS_BIN"
require_command ifconfig
require_command networksetup
require_command route
require_command scutil

cleanup_on_error() {
  local status=$?
  if [[ "$status" -ne 0 ]]; then
    bash "$SCRIPT_DIR/stop-tun2socks.sh" >/dev/null 2>&1 || true
  fi
  exit "$status"
}

trap cleanup_on_error EXIT

prime_sudo
state_dir_init

sudo networksetup -createnetworkservice AdHoc lo0 >/dev/null 2>&1 || true
sudo networksetup -setnetworkserviceenabled AdHoc on
sudo networksetup -setmanual AdHoc 127.0.0.1 255.0.0.0
sudo ifconfig lo0 inet 127.0.0.1 netmask 255.0.0.0 up || sudo ifconfig lo0 127.0.0.1 255.0.0.0

if is_tun2socks_running; then
  echo "tun2socks is already running (pid $(<"$TUN2SOCKS_PID_FILE"))." >&2
  echo "Use $SCRIPT_DIR/stop-tun2socks.sh before starting again." >&2
  exit 1
fi

rm -f "$TUN2SOCKS_PID_FILE" "$TUN2SOCKS_ENV_FILE"

clear_dynamic_proxy_state
clear_launchctl_proxy_env

wait_for_upstream_interface
start_tun2socks_process
wait_for_interface "$TUN_DEVICE"
configure_tun_interface
apply_tun_routes
apply_synthetic_global_state
write_state_file

print_tun2socks_summary
echo
echo "tun2socks started successfully."
echo "Stop with: bash \"$SCRIPT_DIR/stop-tun2socks.sh\""

trap - EXIT
