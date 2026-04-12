#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test-lib.sh"

echo "== networksetup -listallhardwareports =="
networksetup -listallhardwareports
echo

echo "== networksetup -listnetworkserviceorder =="
networksetup -listnetworkserviceorder
echo

echo "== candidate service names =="
list_network_services_in_order
echo

echo "== route -n get $REMOTE_PROXY_HOST =="
route -n get "$REMOTE_PROXY_HOST" || true
echo

echo "Suggested ACTIVE_SERVICE values to test first:"
echo "  Wi-Fi"
echo "  iPhone USB"
echo "  USB 10/100/1000 LAN"
