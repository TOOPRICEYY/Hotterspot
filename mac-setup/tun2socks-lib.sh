#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

TUN2SOCKS_BIN="${TUN2SOCKS_BIN:-tun2socks}"
TUN2SOCKS_STATE_DIR="${TUN2SOCKS_STATE_DIR:-/tmp/ios-socks-server-tun2socks}"
TUN2SOCKS_PID_FILE="$TUN2SOCKS_STATE_DIR/tun2socks.pid"
TUN2SOCKS_ENV_FILE="$TUN2SOCKS_STATE_DIR/tun2socks.env"
TUN2SOCKS_LOG_FILE="$TUN2SOCKS_STATE_DIR/tun2socks.log"

UPSTREAM_INTERFACE="${UPSTREAM_INTERFACE:-bridge100}"
UPSTREAM_ADDRESS="${UPSTREAM_ADDRESS:-192.168.2.1}"
UPSTREAM_NETMASK="${UPSTREAM_NETMASK:-255.255.255.0}"
UPSTREAM_WAIT_ATTEMPTS="${UPSTREAM_WAIT_ATTEMPTS:-80}"
UPSTREAM_WAIT_SLEEP_S="${UPSTREAM_WAIT_SLEEP_S:-0.25}"
SOCKS_PROXY_HOST="${SOCKS_PROXY_HOST:-192.168.2.5}"
SOCKS_PROXY_PORT="${SOCKS_PROXY_PORT:-9876}"
SOCKS_PROXY_URL="${SOCKS_PROXY_URL:-socks5://$SOCKS_PROXY_HOST:$SOCKS_PROXY_PORT}"

TUN_DEVICE="${TUN_DEVICE:-utun233}"
TUN_ADDRESS="${TUN_ADDRESS:-198.18.0.1}"
TUN_NETMASK="${TUN_NETMASK:-255.255.0.0}"
SYNTHETIC_SERVICE_ID="${SYNTHETIC_SERVICE_ID:-00000000-0000-0000-0000-000000700001}"
DNS_SERVERS="${DNS_SERVERS:-1.1.1.1 1.0.0.1 8.8.8.8}"

readonly TUN_ROUTE_NETWORKS=(
  "1.0.0.0/8"
  "2.0.0.0/7"
  "4.0.0.0/6"
  "8.0.0.0/5"
  "16.0.0.0/4"
  "32.0.0.0/3"
  "64.0.0.0/2"
  "128.0.0.0/1"
  "198.18.0.0/15"
)

state_dir_init() {
  mkdir -p "$TUN2SOCKS_STATE_DIR"
}

prime_sudo() {
  sudo -v
}

require_command() {
  local cmd="$1"

  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Required command not found: $cmd" >&2
    exit 1
  fi
}

quote_sh() {
  printf '%q' "$1"
}

load_state_if_present() {
  if [[ -f "$TUN2SOCKS_ENV_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$TUN2SOCKS_ENV_FILE"
  fi
}

write_state_file() {
  state_dir_init

  cat >"$TUN2SOCKS_ENV_FILE" <<EOF
TUN2SOCKS_BIN=$(quote_sh "$TUN2SOCKS_BIN")
TUN2SOCKS_STATE_DIR=$(quote_sh "$TUN2SOCKS_STATE_DIR")
TUN2SOCKS_PID_FILE=$(quote_sh "$TUN2SOCKS_PID_FILE")
TUN2SOCKS_ENV_FILE=$(quote_sh "$TUN2SOCKS_ENV_FILE")
TUN2SOCKS_LOG_FILE=$(quote_sh "$TUN2SOCKS_LOG_FILE")
UPSTREAM_INTERFACE=$(quote_sh "$UPSTREAM_INTERFACE")
UPSTREAM_ADDRESS=$(quote_sh "$UPSTREAM_ADDRESS")
UPSTREAM_NETMASK=$(quote_sh "$UPSTREAM_NETMASK")
UPSTREAM_WAIT_ATTEMPTS=$(quote_sh "$UPSTREAM_WAIT_ATTEMPTS")
UPSTREAM_WAIT_SLEEP_S=$(quote_sh "$UPSTREAM_WAIT_SLEEP_S")
SOCKS_PROXY_HOST=$(quote_sh "$SOCKS_PROXY_HOST")
SOCKS_PROXY_PORT=$(quote_sh "$SOCKS_PROXY_PORT")
SOCKS_PROXY_URL=$(quote_sh "$SOCKS_PROXY_URL")
TUN_DEVICE=$(quote_sh "$TUN_DEVICE")
TUN_ADDRESS=$(quote_sh "$TUN_ADDRESS")
TUN_NETMASK=$(quote_sh "$TUN_NETMASK")
SYNTHETIC_SERVICE_ID=$(quote_sh "$SYNTHETIC_SERVICE_ID")
DNS_SERVERS=$(quote_sh "$DNS_SERVERS")
EOF
}

is_tun2socks_running() {
  [[ -f "$TUN2SOCKS_PID_FILE" ]] || return 1

  local pid
  pid="$(<"$TUN2SOCKS_PID_FILE")"
  [[ -n "$pid" ]] || return 1
  sudo kill -0 "$pid" >/dev/null 2>&1
}

wait_for_interface() {
  local iface="$1"
  local attempts="${2:-40}"
  local sleep_s="${3:-0.25}"
  local i

  for ((i = 0; i < attempts; i += 1)); do
    if ifconfig "$iface" >/dev/null 2>&1; then
      return 0
    fi
    sleep "$sleep_s"
  done

  echo "Timed out waiting for interface $iface" >&2
  return 1
}

interface_has_ipv4_address() {
  local iface="$1"
  local address="$2"

  ifconfig "$iface" 2>/dev/null | awk -v address="$address" '
    $1 == "inet" && $2 == address { found = 1 }
    END { exit found ? 0 : 1 }
  '
}

wait_for_upstream_interface() {
  local attempts="${1:-$UPSTREAM_WAIT_ATTEMPTS}"
  local sleep_s="${2:-$UPSTREAM_WAIT_SLEEP_S}"
  local i

  for ((i = 0; i < attempts; i += 1)); do
    if ifconfig "$UPSTREAM_INTERFACE" >/dev/null 2>&1 \
      && interface_has_ipv4_address "$UPSTREAM_INTERFACE" "$UPSTREAM_ADDRESS"; then
      return 0
    fi
    sleep "$sleep_s"
  done

  cat >&2 <<EOF
Timed out waiting for $UPSTREAM_INTERFACE with address $UPSTREAM_ADDRESS.
Enable Internet Sharing for the AdHoc service and wait for macOS to create the $UPSTREAM_INTERFACE bridge before starting tun2socks.
EOF
  return 1
}

start_tun2socks_process() {
  state_dir_init
  : >"$TUN2SOCKS_LOG_FILE"

  sudo -- "$TUN2SOCKS_BIN" \
    -device "$TUN_DEVICE" \
    -proxy "$SOCKS_PROXY_URL" \
    -interface "$UPSTREAM_INTERFACE" \
    >>"$TUN2SOCKS_LOG_FILE" 2>&1 &

  local pid=$!
  printf '%s\n' "$pid" >"$TUN2SOCKS_PID_FILE"

  sleep 1
  if ! sudo kill -0 "$pid" >/dev/null 2>&1; then
    echo "tun2socks exited immediately; see $TUN2SOCKS_LOG_FILE" >&2
    tail -n 50 "$TUN2SOCKS_LOG_FILE" >&2 || true
    return 1
  fi
}

stop_tun2socks_process() {
  [[ -f "$TUN2SOCKS_PID_FILE" ]] || return 0

  local pid
  pid="$(<"$TUN2SOCKS_PID_FILE")"
  if [[ -n "$pid" ]] && sudo kill -0 "$pid" >/dev/null 2>&1; then
    sudo kill "$pid" >/dev/null 2>&1 || true
    sleep 1
    if sudo kill -0 "$pid" >/dev/null 2>&1; then
      sudo kill -9 "$pid" >/dev/null 2>&1 || true
    fi
  fi

  rm -f "$TUN2SOCKS_PID_FILE"
}

configure_tun_interface() {
  sudo ifconfig "$TUN_DEVICE" "$TUN_ADDRESS" "$TUN_ADDRESS" up
}

apply_tun_routes() {
  local network

  for network in "${TUN_ROUTE_NETWORKS[@]}"; do
    sudo route -n add -net "$network" "$TUN_ADDRESS" >/dev/null 2>&1 \
      || sudo route -n change -net "$network" "$TUN_ADDRESS" >/dev/null 2>&1
  done
}

remove_tun_routes() {
  local network

  for network in "${TUN_ROUTE_NETWORKS[@]}"; do
    sudo route -n delete -net "$network" "$TUN_ADDRESS" >/dev/null 2>&1 || true
  done
}

clear_dynamic_proxy_state() {
  sudo scutil <<'EOF' >/dev/null
remove State:/Network/Global/Proxies
quit
EOF
}

clear_launchctl_proxy_env() {
  local key

  for key in HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy; do
    launchctl unsetenv "$key" >/dev/null 2>&1 || true
  done
}

scutil_dns_add_command() {
  local line="d.add ServerAddresses *"
  local dns

  for dns in $DNS_SERVERS; do
    line+=" $dns"
  done

  printf '%s\n' "$line"
}

apply_synthetic_global_state() {
  {
    echo "d.init"
    echo "d.add Addresses * $UPSTREAM_ADDRESS"
    echo "d.add InterfaceName $UPSTREAM_INTERFACE"
    echo "d.add Router $SOCKS_PROXY_HOST"
    echo "d.add SubnetMasks * $UPSTREAM_NETMASK"
    echo "set State:/Network/Service/$SYNTHETIC_SERVICE_ID/IPv4"
    echo

    echo "d.init"
    scutil_dns_add_command
    echo "set State:/Network/Service/$SYNTHETIC_SERVICE_ID/DNS"
    echo

    echo "d.init"
    echo "d.add PrimaryInterface $UPSTREAM_INTERFACE"
    echo "d.add PrimaryService $SYNTHETIC_SERVICE_ID"
    echo "d.add Router $SOCKS_PROXY_HOST"
    echo "set State:/Network/Global/IPv4"
    echo

    echo "d.init"
    scutil_dns_add_command
    echo "set State:/Network/Global/DNS"
    echo "quit"
  } | sudo scutil >/dev/null
}

clear_synthetic_global_state() {
  sudo scutil <<EOF >/dev/null
remove State:/Network/Service/$SYNTHETIC_SERVICE_ID/IPv4
remove State:/Network/Service/$SYNTHETIC_SERVICE_ID/DNS
remove State:/Network/Global/IPv4
remove State:/Network/Global/DNS
quit
EOF
}

print_tun2socks_summary() {
  cat <<EOF
tun2socks binary: $TUN2SOCKS_BIN
SOCKS proxy: $SOCKS_PROXY_URL
upstream interface: $UPSTREAM_INTERFACE
tun device: $TUN_DEVICE
tun address: $TUN_ADDRESS/$TUN_NETMASK
synthetic reachability interface: $UPSTREAM_INTERFACE ($UPSTREAM_ADDRESS/$UPSTREAM_NETMASK)
dns servers: $DNS_SERVERS
log file: $TUN2SOCKS_LOG_FILE
EOF
}
