#!/bin/bash
#
# Builds Mac Temp, puts it in ~/Applications and starts it. Run it again to update.
# ./uninstall.sh removes it.
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$HOME/Applications/MacTemp.app"

say() { printf '\033[1m==>\033[0m %s\n' "$*"; }

# (swiftc itself always exists: without the tools it's a stub that fails.)
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple's command line tools are missing. Run 'xcode-select --install', then run this script again." >&2
  exit 1
fi

say "Compiling…"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -o "$BUILD/MacTemp" \
  "$HERE/Sensors.swift" "$HERE/History.swift" "$HERE/BusyApps.swift" "$HERE/Alerts.swift" \
  "$HERE/Panel.swift" "$HERE/main.swift"

say "Installing $APP"
pkill -x MacTemp >/dev/null 2>&1 || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BUILD/MacTemp" "$APP/Contents/MacOS/MacTemp"
cat > "$APP/Contents/Info.plist" <<'PLIST_EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Mac Temp</string>
  <key>CFBundleDisplayName</key><string>Mac Temp</string>
  <key>CFBundleIdentifier</key><string>com.mactemp.app</string>
  <key>CFBundleExecutable</key><string>MacTemp</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST_EOF
codesign --force --sign - "$APP"

open "$APP"
say "Done. Look for the thermometer in the menu bar."
