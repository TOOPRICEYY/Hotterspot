#!/usr/bin/env bash
set -euo pipefail

sudo scutil <<'EOF' >/dev/null
remove State:/Network/Global/Proxies
quit
EOF

sudo networksetup -setmanual AdHoc 127.0.0.1 255.0.0.0
sudo networksetup -setnetworkserviceenabled AdHoc off
