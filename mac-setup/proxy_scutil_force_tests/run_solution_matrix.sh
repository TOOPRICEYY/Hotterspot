#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test-lib.sh"

RUN_DYNAMIC_TESTS="${RUN_DYNAMIC_TESTS:-1}"
RUN_LAUNCHCTL_TEST="${RUN_LAUNCHCTL_TEST:-1}"
RUN_SERVICE_TESTS="${RUN_SERVICE_TESTS:-1}"
RUN_DNS_VARIANTS="${RUN_DNS_VARIANTS:-1}"
MATRIX_DNS_SERVERS="${MATRIX_DNS_SERVERS:-1.1.1.1 8.8.8.8}"
CANDIDATE_SERVICES="${CANDIDATE_SERVICES:-Wi-Fi|iPhone USB|USB 10/100/1000 LAN}"

run_step() {
  echo
  echo "== RUN =="
  echo "$*"
  "$@"
}

split_candidates() {
  echo "$CANDIDATE_SERVICES" | tr '|' '\n'
}


if [[ "$RUN_DYNAMIC_TESTS" == "1" ]]; then
  run_step bash "$SCRIPT_DIR/reset_proxy_experiment_state.sh"
  run_step env CLEAR_DYNAMIC_PROXY_STATE=1 CLEAR_LAUNCHCTL_PROXY_ENV=1 bash "$SCRIPT_DIR/test_08_dynamic_pac.sh"
  run_step bash "$SCRIPT_DIR/reset_proxy_experiment_state.sh"
  run_step env CLEAR_DYNAMIC_PROXY_STATE=1 CLEAR_LAUNCHCTL_PROXY_ENV=1 bash "$SCRIPT_DIR/test_09_dynamic_socks.sh"
fi

if [[ "$RUN_LAUNCHCTL_TEST" == "1" ]]; then
  run_step bash "$SCRIPT_DIR/reset_proxy_experiment_state.sh"
  run_step env CLEAR_DYNAMIC_PROXY_STATE=1 bash "$SCRIPT_DIR/test_10_launchctl_env_http_https.sh"
fi


echo
echo "Matrix complete. Review the latest directories under $SCRIPT_DIR/test-logs."
