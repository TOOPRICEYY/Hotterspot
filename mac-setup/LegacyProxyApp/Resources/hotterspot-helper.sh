#!/usr/bin/env bash
set -u

BASE_DIR="/Library/Application Support/Hotterspot"
COMMAND_DIR="$BASE_DIR/commands"
LOG_DIR="/Library/Logs/Hotterspot"
LOG_FILE="$LOG_DIR/helper.log"
TUN2SOCKS_STATE_DIR="/tmp/ios-socks-server-tun2socks"
TUN2SOCKS_PID_FILE="$TUN2SOCKS_STATE_DIR/tun2socks.pid"
TUN2SOCKS_ENV_FILE="$TUN2SOCKS_STATE_DIR/tun2socks.env"
TUN2SOCKS_LOG_FILE="$TUN2SOCKS_STATE_DIR/tun2socks.log"
SYNTHETIC_SERVICE_ID="00000000-0000-0000-0000-000000700001"

PATH="/usr/bin:/bin:/usr/sbin:/sbin"

TUN_ROUTE_NETWORKS=(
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

prepare_dirs() {
  mkdir -p "$COMMAND_DIR" "$LOG_DIR"
  chmod 1777 "$COMMAND_DIR"
  chmod 755 "$BASE_DIR" "$LOG_DIR"
}

log() {
  prepare_dirs
  printf '[%s] %s\n' "$(/bin/date '+%Y-%m-%d %H:%M:%S')" "$*" >>"$LOG_FILE"
}

valid_service() {
  [[ "$1" =~ ^[A-Za-z0-9._\ -]{1,64}$ ]]
}

valid_host() {
  [[ "$1" =~ ^localhost$ || "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]
}

valid_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( "$1" >= 1 && "$1" <= 65535 ))
}

valid_token() {
  [[ "$1" =~ ^[A-Za-z0-9._:-]{1,64}$ ]]
}

valid_path() {
  [[ "$1" == /* && "$1" != *$'\t'* && "$1" != *$'\n'* && -x "$1" ]]
}

valid_dns_servers() {
  [[ "$1" =~ ^[0-9.\ ]{7,128}$ ]]
}

quote_sh() {
  printf '%q' "$1"
}

restore_loopback() {
  local service="$1"
  valid_service "$service" || { echo "Invalid service name."; return 2; }
  /usr/sbin/networksetup -createnetworkservice "$service" lo0 >/dev/null 2>&1 || true
  /usr/sbin/networksetup -setmanual "$service" 127.0.0.1 255.0.0.0
  /sbin/ifconfig lo0 inet 127.0.0.1 netmask 255.0.0.0 up \
    || /sbin/ifconfig lo0 127.0.0.1 255.0.0.0
}

apply_network_state() {
  local service="$1"
  local host="$2"
  local port="$3"

  valid_service "$service" || { echo "Invalid service name."; return 2; }
  valid_host "$host" || { echo "Invalid proxy host."; return 2; }
  valid_port "$port" || { echo "Invalid proxy port."; return 2; }

  /usr/sbin/networksetup -createnetworkservice "$service" lo0 >/dev/null 2>&1 || true
  /usr/sbin/networksetup -setnetworkserviceenabled "$service" on
  restore_loopback "$service"

  /usr/sbin/scutil <<SCUTIL_EOF
d.init
d.add HTTPEnable # 1
d.add HTTPProxy $host
d.add HTTPPort # $port
d.add HTTPSEnable # 1
d.add HTTPSProxy $host
d.add HTTPSPort # $port
set State:/Network/Global/Proxies
quit
SCUTIL_EOF
}

clear_network_state() {
  local service="$1"

  valid_service "$service" || { echo "Invalid service name."; return 2; }

  /usr/sbin/scutil <<'SCUTIL_EOF' >/dev/null 2>&1 || true
remove State:/Network/Global/Proxies
quit
SCUTIL_EOF
  restore_loopback "$service" || true
  /usr/sbin/networksetup -setnetworkserviceenabled "$service" off || true
}

state_dir_init() {
  mkdir -p "$TUN2SOCKS_STATE_DIR"
  chmod 755 "$TUN2SOCKS_STATE_DIR"
}

write_tun2socks_state_file() {
  local bin="$1"
  local socks_host="$2"
  local socks_port="$3"
  local upstream_interface="$4"
  local upstream_address="$5"
  local upstream_netmask="$6"
  local tun_device="$7"
  local tun_address="$8"
  local tun_netmask="$9"
  local dns_servers="${10}"

  state_dir_init
  cat >"$TUN2SOCKS_ENV_FILE" <<EOF
TUN2SOCKS_BIN=$(quote_sh "$bin")
TUN2SOCKS_STATE_DIR=$(quote_sh "$TUN2SOCKS_STATE_DIR")
TUN2SOCKS_PID_FILE=$(quote_sh "$TUN2SOCKS_PID_FILE")
TUN2SOCKS_ENV_FILE=$(quote_sh "$TUN2SOCKS_ENV_FILE")
TUN2SOCKS_LOG_FILE=$(quote_sh "$TUN2SOCKS_LOG_FILE")
UPSTREAM_INTERFACE=$(quote_sh "$upstream_interface")
UPSTREAM_ADDRESS=$(quote_sh "$upstream_address")
UPSTREAM_NETMASK=$(quote_sh "$upstream_netmask")
SOCKS_PROXY_HOST=$(quote_sh "$socks_host")
SOCKS_PROXY_PORT=$(quote_sh "$socks_port")
SOCKS_PROXY_URL=$(quote_sh "socks5://$socks_host:$socks_port")
TUN_DEVICE=$(quote_sh "$tun_device")
TUN_ADDRESS=$(quote_sh "$tun_address")
TUN_NETMASK=$(quote_sh "$tun_netmask")
SYNTHETIC_SERVICE_ID=$(quote_sh "$SYNTHETIC_SERVICE_ID")
DNS_SERVERS=$(quote_sh "$dns_servers")
EOF
  chmod 644 "$TUN2SOCKS_ENV_FILE"
}

tun2socks_pid() {
  [[ -f "$TUN2SOCKS_PID_FILE" ]] || return 1
  local pid
  pid="$(<"$TUN2SOCKS_PID_FILE")"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  printf '%s\n' "$pid"
}

is_tun2socks_running() {
  local pid
  pid="$(tun2socks_pid)" || return 1
  /bin/ps -p "$pid" -o command= 2>/dev/null | /usr/bin/grep -q tun2socks
}

wait_for_interface() {
  local iface="$1"
  local attempts="${2:-40}"
  local sleep_s="${3:-0.25}"
  local i

  for ((i = 0; i < attempts; i += 1)); do
    if /sbin/ifconfig "$iface" >/dev/null 2>&1; then
      return 0
    fi
    sleep "$sleep_s"
  done

  echo "Timed out waiting for interface $iface"
  return 1
}

interface_has_ipv4_address() {
  local iface="$1"
  local address="$2"

  /sbin/ifconfig "$iface" 2>/dev/null | /usr/bin/awk -v address="$address" '
    $1 == "inet" && $2 == address { found = 1 }
    END { exit found ? 0 : 1 }
  '
}

wait_for_upstream_interface() {
  local iface="$1"
  local address="$2"
  local i

  for ((i = 0; i < 80; i += 1)); do
    if /sbin/ifconfig "$iface" >/dev/null 2>&1 && interface_has_ipv4_address "$iface" "$address"; then
      return 0
    fi
    sleep 0.25
  done

  echo "Timed out waiting for $iface with address $address."
  return 1
}

clear_dynamic_proxy_state() {
  /usr/sbin/scutil <<'SCUTIL_EOF' >/dev/null 2>&1 || true
remove State:/Network/Global/Proxies
quit
SCUTIL_EOF
}

clear_launchctl_proxy_env() {
  local key

  for key in HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy; do
    /bin/launchctl unsetenv "$key" >/dev/null 2>&1 || true
  done
}

remove_tun_routes() {
  local tun_address="$1"
  local network

  for network in "${TUN_ROUTE_NETWORKS[@]}"; do
    /sbin/route -n delete -net "$network" "$tun_address" >/dev/null 2>&1 || true
  done
}

apply_tun_routes() {
  local tun_address="$1"
  local network

  for network in "${TUN_ROUTE_NETWORKS[@]}"; do
    /sbin/route -n add -net "$network" "$tun_address" >/dev/null 2>&1 \
      || /sbin/route -n change -net "$network" "$tun_address" >/dev/null 2>&1
  done
}

clear_synthetic_global_state() {
  /usr/sbin/scutil <<SCUTIL_EOF >/dev/null 2>&1 || true
remove State:/Network/Service/$SYNTHETIC_SERVICE_ID/IPv4
remove State:/Network/Service/$SYNTHETIC_SERVICE_ID/DNS
remove State:/Network/Global/IPv4
remove State:/Network/Global/DNS
quit
SCUTIL_EOF
}

scutil_dns_add_command() {
  local dns_servers="$1"
  local line="d.add ServerAddresses *"
  local dns

  for dns in $dns_servers; do
    line+=" $dns"
  done

  printf '%s\n' "$line"
}

apply_synthetic_global_state() {
  local upstream_interface="$1"
  local upstream_address="$2"
  local upstream_netmask="$3"
  local socks_host="$4"
  local dns_servers="$5"

  {
    echo "d.init"
    echo "d.add Addresses * $upstream_address"
    echo "d.add InterfaceName $upstream_interface"
    echo "d.add Router $socks_host"
    echo "d.add SubnetMasks * $upstream_netmask"
    echo "set State:/Network/Service/$SYNTHETIC_SERVICE_ID/IPv4"
    echo

    echo "d.init"
    scutil_dns_add_command "$dns_servers"
    echo "set State:/Network/Service/$SYNTHETIC_SERVICE_ID/DNS"
    echo

    echo "d.init"
    echo "d.add PrimaryInterface $upstream_interface"
    echo "d.add PrimaryService $SYNTHETIC_SERVICE_ID"
    echo "d.add Router $socks_host"
    echo "set State:/Network/Global/IPv4"
    echo

    echo "d.init"
    scutil_dns_add_command "$dns_servers"
    echo "set State:/Network/Global/DNS"
    echo "quit"
  } | /usr/sbin/scutil >/dev/null
}

stop_tun2socks_process() {
  local pid
  pid="$(tun2socks_pid)" || {
    rm -f "$TUN2SOCKS_PID_FILE"
    return 0
  }

  if /bin/kill -0 "$pid" >/dev/null 2>&1; then
    /bin/kill "$pid" >/dev/null 2>&1 || true
    sleep 1
    if /bin/kill -0 "$pid" >/dev/null 2>&1; then
      /bin/kill -9 "$pid" >/dev/null 2>&1 || true
    fi
  fi

  rm -f "$TUN2SOCKS_PID_FILE"
}

start_tun2socks_mode() {
  local service="$1"
  local bin="$2"
  local socks_host="$3"
  local socks_port="$4"
  local upstream_interface="$5"
  local upstream_address="$6"
  local upstream_netmask="$7"
  local tun_device="$8"
  local tun_address="$9"
  local tun_netmask="${10}"
  local dns_servers="${11}"
  local socks_url="socks5://$socks_host:$socks_port"
  local pid

  valid_service "$service" || { echo "Invalid service name."; return 2; }
  valid_path "$bin" || { echo "Invalid tun2socks path."; return 2; }
  valid_host "$socks_host" || { echo "Invalid SOCKS host."; return 2; }
  valid_port "$socks_port" || { echo "Invalid SOCKS port."; return 2; }
  valid_token "$upstream_interface" || { echo "Invalid upstream interface."; return 2; }
  valid_host "$upstream_address" || { echo "Invalid upstream address."; return 2; }
  valid_host "$upstream_netmask" || { echo "Invalid upstream netmask."; return 2; }
  valid_token "$tun_device" || { echo "Invalid TUN device."; return 2; }
  valid_host "$tun_address" || { echo "Invalid TUN address."; return 2; }
  valid_host "$tun_netmask" || { echo "Invalid TUN netmask."; return 2; }
  valid_dns_servers "$dns_servers" || { echo "Invalid DNS servers."; return 2; }

  state_dir_init
  stop_tun2socks_mode "$service" "$tun_address" >/dev/null 2>&1 || true

  /usr/sbin/networksetup -createnetworkservice "$service" lo0 >/dev/null 2>&1 || true
  /usr/sbin/networksetup -setnetworkserviceenabled "$service" on
  restore_loopback "$service"
  clear_dynamic_proxy_state
  clear_launchctl_proxy_env
  wait_for_upstream_interface "$upstream_interface" "$upstream_address" || return 1

  : >"$TUN2SOCKS_LOG_FILE"
  chmod 644 "$TUN2SOCKS_LOG_FILE"
  "$bin" -device "$tun_device" -proxy "$socks_url" -interface "$upstream_interface" >>"$TUN2SOCKS_LOG_FILE" 2>&1 &
  pid=$!
  printf '%s\n' "$pid" >"$TUN2SOCKS_PID_FILE"
  chmod 644 "$TUN2SOCKS_PID_FILE"

  sleep 1
  if ! /bin/kill -0 "$pid" >/dev/null 2>&1; then
    tail -n 50 "$TUN2SOCKS_LOG_FILE" 2>/dev/null || true
    rm -f "$TUN2SOCKS_PID_FILE"
    return 1
  fi

  wait_for_interface "$tun_device" || return 1
  /sbin/ifconfig "$tun_device" "$tun_address" "$tun_address" up
  apply_tun_routes "$tun_address"
  apply_synthetic_global_state "$upstream_interface" "$upstream_address" "$upstream_netmask" "$socks_host" "$dns_servers"
  write_tun2socks_state_file "$bin" "$socks_host" "$socks_port" "$upstream_interface" "$upstream_address" "$upstream_netmask" "$tun_device" "$tun_address" "$tun_netmask" "$dns_servers"
}

stop_tun2socks_mode() {
  local service="$1"
  local tun_address="${2:-198.18.0.1}"

  valid_service "$service" || { echo "Invalid service name."; return 2; }
  valid_host "$tun_address" || tun_address="198.18.0.1"

  if [[ -f "$TUN2SOCKS_ENV_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$TUN2SOCKS_ENV_FILE"
    tun_address="${TUN_ADDRESS:-$tun_address}"
  fi

  remove_tun_routes "$tun_address"
  clear_synthetic_global_state
  clear_dynamic_proxy_state
  stop_tun2socks_process
  restore_loopback "$service" || true
  /usr/sbin/networksetup -setnetworkserviceenabled "$service" off || true
  rm -f "$TUN2SOCKS_ENV_FILE"
}

write_response() {
  local command_file="$1"
  local response_file="$2"
  local response="$3"
  local temp_response_file requester_uid requester_gid

  temp_response_file="$response_file.$$"
  printf '%s\n' "$response" >"$temp_response_file"
  chmod 644 "$temp_response_file"

  requester_uid="$(stat -f '%u' "$command_file" 2>/dev/null || true)"
  requester_gid="$(stat -f '%g' "$command_file" 2>/dev/null || true)"
  if [[ "$requester_uid" =~ ^[0-9]+$ && "$requester_gid" =~ ^[0-9]+$ ]]; then
    chown "$requester_uid:$requester_gid" "$temp_response_file" 2>/dev/null || true
  fi

  mv -f "$temp_response_file" "$response_file"
}

process_command() {
  local file="$1"
  local request_id action service host port extra1 extra2 extra3 extra4 extra5 extra6 extra7 extra8
  local response_file output status

  if [[ -L "$file" ]]; then
    rm -f "$file"
    return 0
  fi

  IFS=$'\t' read -r request_id action service host port extra1 extra2 extra3 extra4 extra5 extra6 extra7 extra8 <"$file" || return 0
  [[ "$request_id" =~ ^[A-Fa-f0-9-]{36}$ ]] || {
    rm -f "$file"
    return 0
  }

  response_file="$COMMAND_DIR/$request_id.done"
  case "$action" in
    apply)
      output="$(apply_network_state "${service:-}" "${host:-}" "${port:-}" 2>&1)"
      status=$?
      ;;
    clear)
      output="$(clear_network_state "${service:-}" 2>&1)"
      status=$?
      ;;
    restore-lo0)
      output="$(restore_loopback "${service:-}" 2>&1)"
      status=$?
      ;;
    start-tun2socks)
      output="$(start_tun2socks_mode "${service:-}" "${host:-}" "${port:-}" "${extra1:-}" "${extra2:-}" "${extra3:-}" "${extra4:-}" "${extra5:-}" "${extra6:-}" "${extra7:-}" "${extra8:-}" 2>&1)"
      status=$?
      ;;
    stop-tun2socks)
      output="$(stop_tun2socks_mode "${service:-}" 2>&1)"
      status=$?
      ;;
    *)
      output="Unknown helper action."
      status=2
      ;;
  esac

  if (( status == 0 )); then
    write_response "$file" "$response_file" "OK"
    log "$action completed for request $request_id"
  else
    write_response "$file" "$response_file" "${output:-Helper command failed with status $status.}"
    log "$action failed for request $request_id: ${output:-status $status}"
  fi
  rm -f "$file"
}

daemon_loop() {
  prepare_dirs
  log "Hotterspot helper started."
  while true; do
    for file in "$COMMAND_DIR"/*.cmd; do
      [[ -e "$file" ]] || break
      process_command "$file"
    done
    sleep 1
  done
}

case "${1:-}" in
  --daemon)
    daemon_loop
    ;;
  *)
    echo "Usage: $0 --daemon" >&2
    exit 64
    ;;
esac
