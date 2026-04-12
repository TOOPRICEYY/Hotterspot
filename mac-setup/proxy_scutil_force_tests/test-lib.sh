#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_ROOT="${LOG_ROOT:-$SCRIPT_DIR/test-logs}"

ADHOC_SERVICE="${ADHOC_SERVICE:-AdHoc}"
ACTIVE_SERVICE="${ACTIVE_SERVICE:-}"
REMOTE_PROXY_HOST="${REMOTE_PROXY_HOST:-192.168.2.5}"

HTTP_PROXY_HOST="${HTTP_PROXY_HOST:-127.0.0.1}"
HTTP_PROXY_PORT="${HTTP_PROXY_PORT:-9877}"
HTTPS_PROXY_HOST="${HTTPS_PROXY_HOST:-$HTTP_PROXY_HOST}"
HTTPS_PROXY_PORT="${HTTPS_PROXY_PORT:-$HTTP_PROXY_PORT}"
SOCKS_PROXY_HOST="${SOCKS_PROXY_HOST:-192.168.2.5}"
SOCKS_PROXY_PORT="${SOCKS_PROXY_PORT:-9876}"
PAC_URL="${PAC_URL:-http://192.168.2.5:8088/wpad.dat}"
DNS_SERVERS="${DNS_SERVERS:-}"
CLEAR_DYNAMIC_PROXY_STATE="${CLEAR_DYNAMIC_PROXY_STATE:-0}"
CLEAR_LAUNCHCTL_PROXY_ENV="${CLEAR_LAUNCHCTL_PROXY_ENV:-0}"
DISABLE_ADHOC_BEFORE_TEST="${DISABLE_ADHOC_BEFORE_TEST:-0}"
PRIORITIZE_ACTIVE_SERVICE="${PRIORITIZE_ACTIVE_SERVICE:-0}"

PROXY_ENV_HTTP_URL="${PROXY_ENV_HTTP_URL:-http://127.0.0.1:9877}"
PROXY_ENV_HTTPS_URL="${PROXY_ENV_HTTPS_URL:-http://127.0.0.1:9877}"
PROXY_ENV_ALL_URL="${PROXY_ENV_ALL_URL:-http://127.0.0.1:9877}"
PROXY_ENV_NO_PROXY="${PROXY_ENV_NO_PROXY:-127.0.0.1,localhost,::1}"

timestamp() {
  date +"%Y%m%d-%H%M%S"
}

service_exists() {
  local service="$1"

  networksetup -listallnetworkservices 2>/dev/null \
    | tail -n +2 \
    | sed 's/^\*//' \
    | sed 's/^ //' \
    | grep -Fqx "$service"
}

list_network_services() {
  networksetup -listallnetworkservices 2>/dev/null \
    | tail -n +2 \
    | sed 's/^\*//' \
    | sed 's/^ //'
}

list_network_services_in_order() {
  networksetup -listnetworkserviceorder 2>/dev/null \
    | sed -En 's/^\(([0-9*]+)\) (.*)$/\2/p'
}

require_service_exists() {
  local service="$1"

  if ! service_exists "$service"; then
    echo "Required network service not found: $service" >&2
    exit 2
  fi
}

require_active_service() {
  if [[ -z "$ACTIVE_SERVICE" ]]; then
    echo "Set ACTIVE_SERVICE to the network service you want to test." >&2
    echo "Example: ACTIVE_SERVICE=\"Wi-Fi\" bash $0" >&2
    exit 2
  fi

  require_service_exists "$ACTIVE_SERVICE"
}

init_test() {
  local name="$1"
  local needs_service="${2:-0}"

  TEST_NAME="$name"
  RUN_DIR="$LOG_ROOT/${TEST_NAME}-$(timestamp)"
  mkdir -p "$RUN_DIR"

  if [[ "$needs_service" == "1" ]]; then
    require_active_service
  fi

  cat <<EOF | tee "$RUN_DIR/context.txt"
test_name=$TEST_NAME
run_dir=$RUN_DIR
active_service=${ACTIVE_SERVICE:-<unset>}
adhoc_service=$ADHOC_SERVICE
remote_proxy_host=$REMOTE_PROXY_HOST
http_proxy=$HTTP_PROXY_HOST:$HTTP_PROXY_PORT
https_proxy=$HTTPS_PROXY_HOST:$HTTPS_PROXY_PORT
socks_proxy=$SOCKS_PROXY_HOST:$SOCKS_PROXY_PORT
pac_url=$PAC_URL
dns_servers=${DNS_SERVERS:-<unset>}
clear_dynamic_proxy_state=$CLEAR_DYNAMIC_PROXY_STATE
clear_launchctl_proxy_env=$CLEAR_LAUNCHCTL_PROXY_ENV
disable_adhoc_before_test=$DISABLE_ADHOC_BEFORE_TEST
prioritize_active_service=$PRIORITIZE_ACTIVE_SERVICE
proxy_env_http_url=$PROXY_ENV_HTTP_URL
proxy_env_https_url=$PROXY_ENV_HTTPS_URL
proxy_env_all_url=$PROXY_ENV_ALL_URL
proxy_env_no_proxy=$PROXY_ENV_NO_PROXY
EOF
}

capture_phase() {
  local phase="$1"

  echo
  echo "== $phase: proxy smoke test =="
  bash "$SCRIPT_DIR/proxy_smoke_test.sh" --fetch 2>&1 | tee "$RUN_DIR/${phase}-smoke.txt"

  echo
  echo "== $phase: networksetup state =="
  {
    echo "== networksetup -listnetworkserviceorder =="
    networksetup -listnetworkserviceorder || true
    echo

    if [[ -n "$ACTIVE_SERVICE" ]]; then
      echo "== service: $ACTIVE_SERVICE =="
      networksetup -getnetworkserviceenabled "$ACTIVE_SERVICE" || true
      networksetup -getinfo "$ACTIVE_SERVICE" || true
      networksetup -getdnsservers "$ACTIVE_SERVICE" || true
      networksetup -getwebproxy "$ACTIVE_SERVICE" || true
      networksetup -getsecurewebproxy "$ACTIVE_SERVICE" || true
      networksetup -getsocksfirewallproxy "$ACTIVE_SERVICE" || true
      networksetup -getautoproxyurl "$ACTIVE_SERVICE" || true
      networksetup -getproxyautodiscovery "$ACTIVE_SERVICE" || true
      echo
    fi

    echo "== launchctl proxy env =="
    for key in HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy; do
      printf '%s=%s\n' "$key" "$(launchctl getenv "$key" || true)"
    done
    echo

    echo "== scutil --nwi =="
    scutil --nwi || true
    echo

    echo "== route -n get default =="
    route -n get default || true
    echo

    echo "== route -n get $REMOTE_PROXY_HOST =="
    route -n get "$REMOTE_PROXY_HOST" || true
    echo

    echo "== service: $ADHOC_SERVICE =="
    if service_exists "$ADHOC_SERVICE"; then
      networksetup -getnetworkserviceenabled "$ADHOC_SERVICE" || true
      networksetup -getinfo "$ADHOC_SERVICE" || true
      networksetup -getwebproxy "$ADHOC_SERVICE" || true
      networksetup -getsecurewebproxy "$ADHOC_SERVICE" || true
      networksetup -getsocksfirewallproxy "$ADHOC_SERVICE" || true
      networksetup -getautoproxyurl "$ADHOC_SERVICE" || true
    else
      echo "not found"
    fi
  } 2>&1 | tee "$RUN_DIR/${phase}-networksetup.txt"
}

prime_sudo() {
  sudo -v
}

clear_dynamic_proxy_state() {
  sudo scutil <<'EOF'
remove State:/Network/Global/Proxies
quit
EOF
}

clear_launchctl_proxy_env() {
  for key in HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy; do
    launchctl unsetenv "$key" || true
  done
}

set_launchctl_proxy_env_http_https() {
  launchctl setenv HTTP_PROXY "$PROXY_ENV_HTTP_URL"
  launchctl setenv HTTPS_PROXY "$PROXY_ENV_HTTPS_URL"
  launchctl setenv ALL_PROXY "$PROXY_ENV_ALL_URL"
  launchctl setenv NO_PROXY "$PROXY_ENV_NO_PROXY"
  launchctl setenv http_proxy "$PROXY_ENV_HTTP_URL"
  launchctl setenv https_proxy "$PROXY_ENV_HTTPS_URL"
  launchctl setenv all_proxy "$PROXY_ENV_ALL_URL"
  launchctl setenv no_proxy "$PROXY_ENV_NO_PROXY"
}

clear_proxy_modes_on_service() {
  local service="$1"

  sudo networksetup -setwebproxystate "$service" off
  sudo networksetup -setsecurewebproxystate "$service" off
  sudo networksetup -setsocksfirewallproxystate "$service" off
  sudo networksetup -setautoproxystate "$service" off
  sudo networksetup -setproxyautodiscovery "$service" off
}

clear_service_proxy_modes() {
  require_active_service

  clear_proxy_modes_on_service "$ACTIVE_SERVICE"
}

clear_proxies_on_all_services() {
  local service

  while IFS= read -r service; do
    [[ -z "$service" ]] && continue
    clear_proxy_modes_on_service "$service"
  done < <(list_network_services)
}

disable_adhoc_service() {
  if service_exists "$ADHOC_SERVICE"; then
    sudo networksetup -setnetworkserviceenabled "$ADHOC_SERVICE" off
  fi
}

prioritize_active_service() {
  require_active_service

  local ordered=()
  local reordered=()
  local service

  while IFS= read -r service; do
    [[ -z "$service" ]] && continue
    ordered+=("$service")
  done < <(list_network_services_in_order)

  if [[ "${#ordered[@]}" -eq 0 ]]; then
    while IFS= read -r service; do
      [[ -z "$service" ]] && continue
      ordered+=("$service")
    done < <(list_network_services)
  fi

  reordered+=("$ACTIVE_SERVICE")
  for service in "${ordered[@]}"; do
    if [[ "$service" != "$ACTIVE_SERVICE" ]]; then
      reordered+=("$service")
    fi
  done

  sudo networksetup -ordernetworkservices "${reordered[@]}"
}

set_service_dns_servers() {
  require_active_service

  if [[ -n "$DNS_SERVERS" ]]; then
    local dns_args=()
    local dns
    for dns in $DNS_SERVERS; do
      dns_args+=("$dns")
    done
    sudo networksetup -setdnsservers "$ACTIVE_SERVICE" "${dns_args[@]}"
  fi
}

apply_bootstrap_network_changes() {
  if [[ "$CLEAR_DYNAMIC_PROXY_STATE" == "1" ]]; then
    clear_dynamic_proxy_state
  fi

  if [[ "$CLEAR_LAUNCHCTL_PROXY_ENV" == "1" ]]; then
    clear_launchctl_proxy_env
  fi

  if [[ "$DISABLE_ADHOC_BEFORE_TEST" == "1" ]]; then
    disable_adhoc_service
  fi

  if [[ "$PRIORITIZE_ACTIVE_SERVICE" == "1" ]]; then
    prioritize_active_service
  fi

  if [[ -n "$DNS_SERVERS" ]]; then
    set_service_dns_servers
  fi
}

show_restore_hint() {
  local kind="$1"

  cat <<EOF

Restore hint for $kind:
  bash "$SCRIPT_DIR/reset_proxy_experiment_state.sh"
  sudo networksetup -setwebproxystate "$ACTIVE_SERVICE" off
  sudo networksetup -setsecurewebproxystate "$ACTIVE_SERVICE" off
  sudo networksetup -setsocksfirewallproxystate "$ACTIVE_SERVICE" off
  sudo networksetup -setautoproxystate "$ACTIVE_SERVICE" off
EOF
}
