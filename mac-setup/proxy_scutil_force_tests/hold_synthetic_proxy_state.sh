#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test-lib.sh"

PROXY_MODE="${PROXY_MODE:-http_https}" # http_https | socks
SYNTHETIC_SERVICE_ID="${SYNTHETIC_SERVICE_ID:-00000000-0000-0000-0000-000000B10000}"
SYNTHETIC_INTERFACE="${SYNTHETIC_INTERFACE:-bridge100}"
SYNTHETIC_ADDRESS="${SYNTHETIC_ADDRESS:-192.168.2.1}"
SYNTHETIC_SUBNET_MASK="${SYNTHETIC_SUBNET_MASK:-255.255.255.0}"
SYNTHETIC_ROUTER="${SYNTHETIC_ROUTER:-192.168.2.5}"
SYNTHETIC_DNS_SERVER="${SYNTHETIC_DNS_SERVER:-192.168.2.5}"
ADD_DEFAULT_ROUTE="${ADD_DEFAULT_ROUTE:-1}"

default_route_was_present=0

cleanup() {
  sudo scutil <<EOF >/dev/null 2>&1 || true
remove State:/Network/Service/$SYNTHETIC_SERVICE_ID/IPv4
remove State:/Network/Service/$SYNTHETIC_SERVICE_ID/DNS
remove State:/Network/Global/IPv4
remove State:/Network/Global/DNS
remove State:/Network/Global/Proxies
quit
EOF

  if [[ "$ADD_DEFAULT_ROUTE" == "1" && "$default_route_was_present" == "0" ]]; then
    sudo route -n delete default "$SYNTHETIC_ROUTER" >/dev/null 2>&1 || true
  fi
}

trap cleanup EXIT INT TERM

init_test "hold_synthetic_proxy_state" 0
prime_sudo

capture_phase before

if [[ "$CLEAR_DYNAMIC_PROXY_STATE" == "1" ]]; then
  clear_dynamic_proxy_state
fi

if [[ "$CLEAR_LAUNCHCTL_PROXY_ENV" == "1" ]]; then
  clear_launchctl_proxy_env
fi

if route -n get default >/dev/null 2>&1; then
  default_route_was_present=1
fi

if [[ "$ADD_DEFAULT_ROUTE" == "1" && "$default_route_was_present" == "0" ]]; then
  sudo route -n add default "$SYNTHETIC_ROUTER"
fi

sudo scutil <<EOF
d.init
d.add Addresses * $SYNTHETIC_ADDRESS
d.add InterfaceName $SYNTHETIC_INTERFACE
d.add Router $SYNTHETIC_ROUTER
d.add SubnetMasks * $SYNTHETIC_SUBNET_MASK
set State:/Network/Service/$SYNTHETIC_SERVICE_ID/IPv4

d.init
d.add ServerAddresses * $SYNTHETIC_DNS_SERVER
set State:/Network/Service/$SYNTHETIC_SERVICE_ID/DNS

d.init
d.add PrimaryInterface $SYNTHETIC_INTERFACE
d.add PrimaryService $SYNTHETIC_SERVICE_ID
d.add Router $SYNTHETIC_ROUTER
set State:/Network/Global/IPv4

d.init
d.add ServerAddresses * $SYNTHETIC_DNS_SERVER
set State:/Network/Global/DNS
EOF

case "$PROXY_MODE" in
  http_https)
    sudo scutil <<EOF
d.init
d.add HTTPEnable # 1
d.add HTTPProxy $HTTP_PROXY_HOST
d.add HTTPPort # $HTTP_PROXY_PORT
d.add HTTPSEnable # 1
d.add HTTPSProxy $HTTPS_PROXY_HOST
d.add HTTPSPort # $HTTPS_PROXY_PORT
set State:/Network/Global/Proxies
show State:/Network/Global/Proxies
quit
EOF
    ;;
  socks)
    sudo scutil <<EOF
d.init
d.add SOCKSEnable # 1
d.add SOCKSProxy $SOCKS_PROXY_HOST
d.add SOCKSPort # $SOCKS_PROXY_PORT
set State:/Network/Global/Proxies
show State:/Network/Global/Proxies
quit
EOF
    ;;
  *)
    echo "Unsupported PROXY_MODE: $PROXY_MODE" >&2
    exit 2
    ;;
esac

capture_phase after

cat <<EOF

Synthetic global state is active.
proxy_mode=$PROXY_MODE
run_dir=$RUN_DIR

Manual test:
  1. Quit the Apple-native app you want to test.
  2. Reopen it while this script stays running.
  3. Test connectivity.
  4. Press Ctrl-C here to clean up.
EOF

while true; do
  sleep 3600
done
