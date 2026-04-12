#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test-lib.sh"

ADHOC_IP="${ADHOC_IP:-127.0.0.1}"
ADHOC_MASK="${ADHOC_MASK:-255.0.0.0}"

init_test "restore_hotspot_baseline" 0
prime_sudo

capture_phase before

clear_dynamic_proxy_state
clear_launchctl_proxy_env
clear_proxies_on_all_services

if service_exists "$ADHOC_SERVICE"; then
  sudo networksetup -setnetworkserviceenabled "$ADHOC_SERVICE" on
  sudo networksetup -setmanual "$ADHOC_SERVICE" "$ADHOC_IP" "$ADHOC_MASK"
fi

capture_phase after

cat <<EOF

Baseline restore complete.

Manual step may still be required:
  1. Open System Settings > General > Sharing.
  2. Turn Internet Sharing off, wait 3 seconds, then turn it back on.

If your intended baseline was a different AdHoc IP/mask, rerun with:
  ADHOC_IP=<ip> ADHOC_MASK=<mask> bash "$SCRIPT_DIR/restore_hotspot_baseline.sh"

Logs written to $RUN_DIR
EOF
