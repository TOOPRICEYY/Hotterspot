#!/usr/bin/env bash
set -euo pipefail

sudo networksetup -createnetworkservice AdHoc lo0 >/dev/null 2>&1 || true
sudo networksetup -setnetworkserviceenabled AdHoc on
sudo networksetup -setmanual AdHoc 127.0.0.1 255.0.0.0
sudo ifconfig lo0 inet 127.0.0.1 netmask 255.0.0.0 up || sudo ifconfig lo0 127.0.0.1 255.0.0.0

sudo scutil <<'EOF'
d.init
d.add HTTPEnable # 1
d.add HTTPProxy 127.0.0.1
d.add HTTPPort # 9877
d.add HTTPSEnable # 1
d.add HTTPSProxy 127.0.0.1
d.add HTTPSPort # 9877
set State:/Network/Global/Proxies
show State:/Network/Global/Proxies
quit
EOF

exec sudo socat TCP-LISTEN:9877,bind=127.0.0.1,reuseaddr,fork TCP:192.168.2.5:9877
