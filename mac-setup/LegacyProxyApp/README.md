# Hotterspot macOS App

This is a menu-bar replacement for `mac-setup/start-legacy-proxy.sh` and `mac-setup/stop-legacy-proxy.sh`.

It keeps the same defaults:

- local HTTP/HTTPS proxy: `127.0.0.1:9877`
- remote iPhone HTTP proxy: `192.168.2.5:9877`
- network service: `AdHoc`
- default forwarder: `tun2socks` via `bridge100`, `utun233`, and `socks5://192.168.2.5:9876`
- alternate mode: `socat`

## Build

```sh
cd iOS-SOCKS-Server/mac-setup/LegacyProxyApp
bash build-app.sh
open "Hotterspot.app"
```

## Installer

```sh
cd iOS-SOCKS-Server/mac-setup/LegacyProxyApp
bash build-installer.sh
open "dist/Hotterspot Installer.pkg"
```

The installer places `Hotterspot.app` in `/Applications` and installs a root LaunchDaemon helper at `local.hotterspot.helper`. That installer authorization is the privileged step; normal app start/stop uses the helper instead of repeatedly asking for an administrator password.

## Behavior

In `socat` mode, Start applies the proxy network state, keeps the `AdHoc` loopback service restored to `127.0.0.1/8`, then starts:

```sh
socat TCP-LISTEN:9877,bind=127.0.0.1,reuseaddr,fork TCP:192.168.2.5:9877
```

The app monitors:

- whether the app-owned `socat` process is running
- whether `scutil --proxy` still points HTTP and HTTPS to `127.0.0.1:9877`

Normal health checks do not create synthetic proxy traffic and do not directly probe `192.168.2.5:9877`. Individual forked `socat` children may still report transient phone-side errors while the listener remains useful.

In `tun2socks` mode, Start uses the installed helper to follow the `start-tun2socks.sh` approach: clear proxy state, start `tun2socks`, configure the TUN interface, add routes, and apply synthetic IPv4/DNS state. Health checks verify the `tun2socks` PID and run an HTTP probe to the configured Health URL through normal system routing.

After repeated failures it restarts the active forwarder: the app-owned `socat` process in `socat` mode, or the helper-managed route tunnel in `tun2socks` mode. Automatic recovery does not ask for admin credentials. If the global proxy state needs privileged repair and the helper is installed, **Recover Now** uses it without another password prompt.

## Logs

Runtime logs are written to:

```text
~/Library/Logs/LegacyProxyApp/legacy-proxy.log
```

The log includes health failures, recovery decisions, `socat` listener exit status, and captured `socat` stderr/stdout. Use **Copy Log Path** from the menu to copy the exact path.

If another process already owns `127.0.0.1:9877`, the app treats that listener as an external forwarder and monitors it instead of trying to replace it.
