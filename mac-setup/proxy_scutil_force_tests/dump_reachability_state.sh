#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_ROOT="${LOG_ROOT:-$SCRIPT_DIR/test-logs}"
REMOTE_PROXY_HOST="${REMOTE_PROXY_HOST:-192.168.2.5}"
RUN_DIR="$LOG_ROOT/dump_reachability_state-$(date +"%Y%m%d-%H%M%S")"

mkdir -p "$RUN_DIR"

capture() {
  local name="$1"
  shift
  {
    printf '== %s ==\n' "$name"
    "$@"
  } >"$RUN_DIR/$name.txt" 2>&1 || true
}

capture "proxy" scutil --proxy
capture "dns" scutil --dns
capture "nwi" scutil --nwi
capture "route_default" route -n get default
capture "route_remote_proxy" route -n get "$REMOTE_PROXY_HOST"
capture "networkserviceorder" networksetup -listnetworkserviceorder
capture "ifconfig_bridge100" ifconfig bridge100
capture "ifconfig_ap1" ifconfig ap1

cat >"$RUN_DIR/scutil_dynamic_store.txt" <<'EOF'
== scutil dynamic store ==
EOF

scutil <<'EOF' >>"$RUN_DIR/scutil_dynamic_store.txt" 2>&1 || true
list State:/Network/Global/.*
show State:/Network/Global/IPv4
show State:/Network/Global/IPv6
show State:/Network/Global/DNS
show State:/Network/Global/Proxies
list State:/Network/Service/.*/IPv4
list State:/Network/Service/.*/IPv6
list State:/Network/Service/.*/DNS
list State:/Network/Interface/.*/Link
list State:/Network/Interface/.*/IPv4
list State:/Network/Interface/.*/IPv6
show State:/Network/Interface/bridge100/Link
show State:/Network/Interface/bridge100/IPv4
show State:/Network/Interface/bridge100/IPv6
show State:/Network/Interface/ap1/Link
show State:/Network/Interface/ap1/IPv4
show State:/Network/Interface/ap1/IPv6
quit
EOF

printf 'wrote logs to %s\n' "$RUN_DIR"
