#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="Hotterspot.app"
BUILD_DIR="$SCRIPT_DIR/.build/release"
APP_DIR="$SCRIPT_DIR/$APP_NAME"
STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/legacy-proxy-app.XXXXXX")"
STAGED_APP_DIR="$STAGING_DIR/$APP_NAME"

cleanup() {
  rm -rf "$STAGING_DIR"
}

trap cleanup EXIT

cd "$SCRIPT_DIR"
CLANG_MODULE_CACHE_PATH="$SCRIPT_DIR/.build/module-cache" \
SWIFT_MODULECACHE_PATH="$SCRIPT_DIR/.build/module-cache" \
swift build -c release --cache-path "$SCRIPT_DIR/.build/cache"

mkdir -p "$STAGED_APP_DIR/Contents/MacOS"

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

if [[ -e "$APP_DIR" ]]; then
  chmod -R u+w "$APP_DIR" 2>/dev/null || true
  rm -rf "$APP_DIR" 2>/dev/null || true
fi

if [[ -e "$APP_DIR" ]]; then
  echo "Cannot replace existing app bundle at: $APP_DIR" >&2
  echo "Remove it manually or run: sudo rm -rf \"$APP_DIR\"" >&2
  exit 1
fi

ditto --norsrc --noextattr --noqtn --noacl "$STAGED_APP_DIR" "$APP_DIR"
echo "Built: $APP_DIR"
