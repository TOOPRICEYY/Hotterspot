#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="Hotterspot.app"
APP_DIR="$SCRIPT_DIR/$APP_NAME"
BUILD_DIR="$SCRIPT_DIR/.build/release"
DIST_DIR="$SCRIPT_DIR/dist"
STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/legacy-proxy-installer.XXXXXX")"
SCRIPTS_DIR="$(mktemp -d "${TMPDIR:-/tmp}/hotterspot-installer-scripts.XXXXXX")"
STAGED_APP_DIR="$STAGING_DIR/Applications/$APP_NAME"
HELPER_DIR="$STAGING_DIR/Library/Application Support/Hotterspot"
LAUNCH_DAEMON_DIR="$STAGING_DIR/Library/LaunchDaemons"
COMPONENT_PKG="$DIST_DIR/LegacyProxyApp-component.pkg"
INSTALLER_PKG="$DIST_DIR/Hotterspot Installer.pkg"
IDENTIFIER="local.hotterspot.app"
VERSION="1.0"
SIGN_IDENTITY="${SIGN_IDENTITY--}"

cleanup() {
  rm -rf "$STAGING_DIR"
  rm -rf "$SCRIPTS_DIR"
}

trap cleanup EXIT

cd "$SCRIPT_DIR"
CLANG_MODULE_CACHE_PATH="$SCRIPT_DIR/.build/module-cache" \
SWIFT_MODULECACHE_PATH="$SCRIPT_DIR/.build/module-cache" \
swift build -c release --cache-path "$SCRIPT_DIR/.build/cache"

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR" "$STAGED_APP_DIR/Contents/MacOS" "$HELPER_DIR/commands" "$LAUNCH_DAEMON_DIR"

cp "$BUILD_DIR/LegacyProxyApp" "$STAGED_APP_DIR/Contents/MacOS/LegacyProxyApp"
cat > "$STAGED_APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>LegacyProxyApp</string>
  <key>CFBundleIdentifier</key>
  <string>local.hotterspot.app</string>
  <key>CFBundleName</key>
  <string>Hotterspot</string>
  <key>CFBundleDisplayName</key>
  <string>Hotterspot</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
</dict>
</plist>
PLIST

cp "$SCRIPT_DIR/Resources/hotterspot-helper.sh" "$HELPER_DIR/hotterspot-helper.sh"
chmod 755 "$HELPER_DIR/hotterspot-helper.sh"
chmod 755 "$HELPER_DIR"
chmod 1777 "$HELPER_DIR/commands"

cat > "$LAUNCH_DAEMON_DIR/local.hotterspot.helper.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>local.hotterspot.helper</string>
  <key>ProgramArguments</key>
  <array>
    <string>/Library/Application Support/Hotterspot/hotterspot-helper.sh</string>
    <string>--daemon</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>/Library/Logs/Hotterspot/helper.log</string>
  <key>StandardErrorPath</key>
  <string>/Library/Logs/Hotterspot/helper.log</string>
</dict>
</plist>
PLIST

cat > "$SCRIPTS_DIR/postinstall" <<'SCRIPT'
#!/usr/bin/env bash
set -u

BASE_DIR="/Library/Application Support/Hotterspot"
COMMAND_DIR="$BASE_DIR/commands"
LOG_DIR="/Library/Logs/Hotterspot"
PLIST="/Library/LaunchDaemons/local.hotterspot.helper.plist"

mkdir -p "$COMMAND_DIR" "$LOG_DIR"
chmod 755 "$BASE_DIR" "$LOG_DIR"
chmod 1777 "$COMMAND_DIR"
chown -R root:wheel "$BASE_DIR" "$LOG_DIR" "$PLIST" 2>/dev/null || true
chmod 644 "$PLIST" 2>/dev/null || true
chmod 755 "$BASE_DIR/hotterspot-helper.sh" 2>/dev/null || true

/usr/sbin/networksetup -createnetworkservice AdHoc lo0 >/dev/null 2>&1 || true
/usr/sbin/networksetup -setmanual AdHoc 127.0.0.1 255.0.0.0 >/dev/null 2>&1 || true
/sbin/ifconfig lo0 inet 127.0.0.1 netmask 255.0.0.0 up >/dev/null 2>&1 \
  || /sbin/ifconfig lo0 127.0.0.1 255.0.0.0 >/dev/null 2>&1 || true

/bin/launchctl bootout system "$PLIST" >/dev/null 2>&1 || true
/bin/launchctl bootstrap system "$PLIST" >/dev/null 2>&1 || true
/bin/launchctl enable system/local.hotterspot.helper >/dev/null 2>&1 || true
/bin/launchctl kickstart -k system/local.hotterspot.helper >/dev/null 2>&1 || true

exit 0
SCRIPT
chmod 755 "$SCRIPTS_DIR/postinstall"

if [[ -n "$SIGN_IDENTITY" ]]; then
  codesign --force --deep --sign "$SIGN_IDENTITY" "$STAGED_APP_DIR"
else
  codesign --force --deep --sign - "$STAGED_APP_DIR"
fi

xattr -cr "$STAGING_DIR"
/usr/bin/dot_clean -m "$STAGING_DIR" >/dev/null 2>&1 || true
find "$STAGING_DIR" -name '._*' -delete

COPYFILE_DISABLE=1 pkgbuild \
  --root "$STAGING_DIR" \
  --scripts "$SCRIPTS_DIR" \
  --identifier "$IDENTIFIER" \
  --version "$VERSION" \
  --install-location "/" \
  "$COMPONENT_PKG"

COPYFILE_DISABLE=1 productbuild \
  --package "$COMPONENT_PKG" \
  "$INSTALLER_PKG"

pkgutil --payload-files "$INSTALLER_PKG" >/dev/null

echo "Built installer: $INSTALLER_PKG"
echo
echo "Install with:"
echo "  open \"$INSTALLER_PKG\""
echo
echo "Or from Terminal:"
echo "  sudo installer -pkg \"$INSTALLER_PKG\" -target /"
