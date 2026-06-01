#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/tun2socks-lib.sh"

state_dir_init
load_state_if_present
prime_sudo

remove_tun_routes
clear_synthetic_global_state
clear_dynamic_proxy_state
stop_tun2socks_process

sudo networksetup -setmanual AdHoc 127.0.0.1 255.0.0.0
sudo ifconfig lo0 inet 127.0.0.1 netmask 255.0.0.0 up || sudo ifconfig lo0 127.0.0.1 255.0.0.0
sudo networksetup -setnetworkserviceenabled AdHoc off

rm -f "$TUN2SOCKS_ENV_FILE"

echo "tun2socks stopped."
echo "log file: $TUN2SOCKS_LOG_FILE"
