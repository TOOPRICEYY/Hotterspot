#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFS="/Library/Preferences/SystemConfiguration/preferences.plist"

echo "== scutil --proxy =="
scutil --proxy || true
echo

echo "== scutil --dns =="
scutil --dns || true
echo

echo "== Preferences summary =="
plutil -p "$PREFS" | grep -En 'CurrentSet|ServiceOrder|UserDefinedName|HTTPEnable|HTTPSEnable|SOCKSEnable|ProxyAutoConfigEnable|HTTPProxy|HTTPSProxy|SOCKSProxy|ProxyAutoConfigURLString'
echo

echo "== CFNetwork probe =="
echo "Proxy env stripped for probe: HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy"
env \
  -u HTTP_PROXY \
  -u HTTPS_PROXY \
  -u ALL_PROXY \
  -u NO_PROXY \
  -u http_proxy \
  -u https_proxy \
  -u all_proxy \
  -u no_proxy \
  SWIFT_MODULECACHE_PATH=/tmp/swift-module-cache \
  CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache \
  swift "$SCRIPT_DIR/cfnetwork_proxy_probe.swift" "$@"
