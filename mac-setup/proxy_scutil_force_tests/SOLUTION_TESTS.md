# Proxy Solution Tests

## What these scripts cover

These scripts exercise the remaining plausible ways to propagate proxy settings on this Mac:

- Dynamic global proxy state via `scutil State:/Network/Global/Proxies`
- Dynamic HTTPS-only state
- Dynamic PAC state
- Dynamic SOCKS state
- Persistent per-service HTTP/HTTPS proxy settings
- Persistent per-service PAC settings
- Persistent per-service SOCKS settings
- Per-service variants with bootstrap changes:
  - clear dynamic proxy state
  - clear launchctl proxy env
  - disable `AdHoc`
  - move the target service to the front of service order
  - optionally add DNS servers
- `launchctl setenv` proxy propagation for GUI apps

## Scripts

- `list_candidate_services.sh`
- `restore_hotspot_baseline.sh`
- `reset_proxy_experiment_state.sh`
- `test_01_baseline.sh`
- `test_06_dynamic_http_https.sh`
- `test_07_dynamic_https_only.sh`
- `test_08_dynamic_pac.sh`
- `test_09_dynamic_socks.sh`
- `test_10_launchctl_env_http_https.sh`
- `test_11_service_http_https_bootstrap.sh`
- `test_12_service_pac_bootstrap.sh`
- `test_13_service_socks_bootstrap.sh`
- `run_solution_matrix.sh`

## Manual prerequisites

1. Make sure the phone-side proxy is already reachable.
   Example checks:
   - `curl -I -x http://127.0.0.1:9877 http://example.com`
   - `route -n get 192.168.2.5`

2. For per-service tests, choose a real service name.
   Good starting values:
   - `ACTIVE_SERVICE="Wi-Fi"`
   - `ACTIVE_SERVICE="iPhone USB"`
   - `ACTIVE_SERVICE="USB 10/100/1000 LAN"`

3. For DNS-variant service tests, pass DNS servers explicitly if the service has none.
   Example:
   - `DNS_SERVERS="1.1.1.1 8.8.8.8"`

4. For the `launchctl` environment test, you must quit and reopen GUI apps manually after the script runs.
   Existing processes do not inherit the new launchd environment.

## Quick starts

### Baseline

```sh
bash iOS-SOCKS-Server/mac-setup/test_01_baseline.sh
```

### Restore likely-good hotspot baseline

```sh
bash iOS-SOCKS-Server/mac-setup/restore_hotspot_baseline.sh
```

If Internet Sharing still looks broken after that, manually toggle it off and back on in System Settings.

### Dynamic global experiments

```sh
bash iOS-SOCKS-Server/mac-setup/reset_proxy_experiment_state.sh
CLEAR_DYNAMIC_PROXY_STATE=1 CLEAR_LAUNCHCTL_PROXY_ENV=1 bash iOS-SOCKS-Server/mac-setup/test_06_dynamic_http_https.sh
```

```sh
bash iOS-SOCKS-Server/mac-setup/reset_proxy_experiment_state.sh
CLEAR_DYNAMIC_PROXY_STATE=1 CLEAR_LAUNCHCTL_PROXY_ENV=1 bash iOS-SOCKS-Server/mac-setup/test_07_dynamic_https_only.sh
```

```sh
bash iOS-SOCKS-Server/mac-setup/reset_proxy_experiment_state.sh
CLEAR_DYNAMIC_PROXY_STATE=1 CLEAR_LAUNCHCTL_PROXY_ENV=1 bash iOS-SOCKS-Server/mac-setup/test_08_dynamic_pac.sh
```

```sh
bash iOS-SOCKS-Server/mac-setup/reset_proxy_experiment_state.sh
CLEAR_DYNAMIC_PROXY_STATE=1 CLEAR_LAUNCHCTL_PROXY_ENV=1 bash iOS-SOCKS-Server/mac-setup/test_09_dynamic_socks.sh
```

### Service bootstrap experiments

```sh
bash iOS-SOCKS-Server/mac-setup/reset_proxy_experiment_state.sh
ACTIVE_SERVICE="Wi-Fi" bash iOS-SOCKS-Server/mac-setup/test_11_service_http_https_bootstrap.sh
```

```sh
bash iOS-SOCKS-Server/mac-setup/reset_proxy_experiment_state.sh
ACTIVE_SERVICE="Wi-Fi" bash iOS-SOCKS-Server/mac-setup/test_12_service_pac_bootstrap.sh
```

```sh
bash iOS-SOCKS-Server/mac-setup/reset_proxy_experiment_state.sh
ACTIVE_SERVICE="Wi-Fi" bash iOS-SOCKS-Server/mac-setup/test_13_service_socks_bootstrap.sh
```

### Service bootstrap plus DNS

```sh
bash iOS-SOCKS-Server/mac-setup/reset_proxy_experiment_state.sh
ACTIVE_SERVICE="Wi-Fi" DNS_SERVERS="1.1.1.1 8.8.8.8" bash iOS-SOCKS-Server/mac-setup/test_11_service_http_https_bootstrap.sh
```

### Launchctl environment

```sh
bash iOS-SOCKS-Server/mac-setup/reset_proxy_experiment_state.sh
bash iOS-SOCKS-Server/mac-setup/test_10_launchctl_env_http_https.sh
```

After that, manually quit and relaunch the GUI app you want to test.

### Full matrix

```sh
CANDIDATE_SERVICES="Wi-Fi|iPhone USB|USB 10/100/1000 LAN" \
MATRIX_DNS_SERVERS="1.1.1.1 8.8.8.8" \
bash iOS-SOCKS-Server/mac-setup/run_solution_matrix.sh
```

## What the logs mean

- `scutil --proxy`
  - Shows whether the dynamic global proxy state is live.
- `CFNetwork system proxy settings`
  - Shows what native CFNetwork APIs currently see.
- `Proxy plan for ...`
  - Shows whether CFNetwork chose `HTTP`, `HTTPS`, `SOCKS`, PAC, or `None`.
- `URLSession fetch ...`
  - Confirms whether a native client can actually use that path.
- `networksetup state`
  - Confirms whether persistent service settings were written and whether the service appears usable.

## Known manual-only gap

Transparent interception is not included here.
If all of these scripts fail, the remaining path is a transparent proxy approach such as:

- `pf` plus a redirector that understands transparent TCP proxying
- `tun2socks`
- a Network Extension transparent proxy
- a commercial app like Proxifier

Those require extra software or OS entitlements and cannot be fully tested from this repo alone.
