#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test-lib.sh"

SYNTHETIC_SERVICE_ID="${SYNTHETIC_SERVICE_ID:-00000000-0000-0000-0000-000000B10000}"
SYNTHETIC_INTERFACE="${SYNTHETIC_INTERFACE:-bridge100}"
SYNTHETIC_ADDRESS="${SYNTHETIC_ADDRESS:-192.168.2.1}"
SYNTHETIC_SUBNET_MASK="${SYNTHETIC_SUBNET_MASK:-255.255.255.0}"
SYNTHETIC_ROUTER="${SYNTHETIC_ROUTER:-192.168.2.5}"
SYNTHETIC_DNS_SERVER="${SYNTHETIC_DNS_SERVER:-192.168.2.5}"
ADD_DEFAULT_ROUTE="${ADD_DEFAULT_ROUTE:-1}"
CURL_CONNECT_TIMEOUT="${CURL_CONNECT_TIMEOUT:-3}"
CURL_MAX_TIME="${CURL_MAX_TIME:-4}"
NC_TIMEOUT="${NC_TIMEOUT:-2}"

default_route_was_present=0

strip_proxy_env() {
  env \
    -u HTTP_PROXY \
    -u HTTPS_PROXY \
    -u ALL_PROXY \
    -u NO_PROXY \
    -u http_proxy \
    -u https_proxy \
    -u all_proxy \
    -u no_proxy \
    "$@"
}

run_check() {
  local label="$1"
  shift
  local status=0

  echo "== $label =="
  if strip_proxy_env "$@"; then
    :
  else
    status=$?
    echo "command_exit=$status"
  fi
  echo
}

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

trap cleanup EXIT

init_test "test_15_synthetic_global_state_transport_sanity" 0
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
quit
EOF

capture_phase after

timestamp="$(date +%s)"

{
  run_check "nc 127.0.0.1:$HTTP_PROXY_PORT" nc -vz -G "$NC_TIMEOUT" 127.0.0.1 "$HTTP_PROXY_PORT"
  run_check "nc $REMOTE_PROXY_HOST:8088" nc -vz -G "$NC_TIMEOUT" "$REMOTE_PROXY_HOST" 8088
  run_check "nc $SOCKS_PROXY_HOST:$SOCKS_PROXY_PORT" nc -vz -G "$NC_TIMEOUT" "$SOCKS_PROXY_HOST" "$SOCKS_PROXY_PORT"
  run_check "curl PAC" curl --noproxy '*' --silent --show-error --connect-timeout "$CURL_CONNECT_TIMEOUT" --max-time "$CURL_MAX_TIME" "$PAC_URL"
  run_check "curl HTTP via localhost proxy" curl --silent --show-error --connect-timeout "$CURL_CONNECT_TIMEOUT" --max-time "$CURL_MAX_TIME" -I -x "http://$HTTP_PROXY_HOST:$HTTP_PROXY_PORT" "http://example.com/?transport_sanity_ts=$timestamp"
  run_check "curl HTTPS via localhost proxy" curl --silent --show-error --connect-timeout "$CURL_CONNECT_TIMEOUT" --max-time "$CURL_MAX_TIME" -I -x "http://$HTTPS_PROXY_HOST:$HTTPS_PROXY_PORT" "https://example.com/?transport_sanity_ts=$timestamp"
  run_check "curl HTTP via SOCKS" curl --silent --show-error --connect-timeout "$CURL_CONNECT_TIMEOUT" --max-time "$CURL_MAX_TIME" --socks5-hostname "$SOCKS_PROXY_HOST:$SOCKS_PROXY_PORT" -I "http://example.com/?transport_sanity_ts=$timestamp"
  run_check "curl HTTPS via SOCKS" curl --silent --show-error --connect-timeout "$CURL_CONNECT_TIMEOUT" --max-time "$CURL_MAX_TIME" --socks5-hostname "$SOCKS_PROXY_HOST:$SOCKS_PROXY_PORT" -I "https://example.com/?transport_sanity_ts=$timestamp"
} >"$RUN_DIR/transport-sanity.txt" 2>&1 || true

echo
echo "Synthetic reachability state was applied for transport sanity and removed automatically after capture."
echo "Logs written to $RUN_DIR"
