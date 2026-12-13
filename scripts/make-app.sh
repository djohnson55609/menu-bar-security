#!/bin/zsh
# Builds MenuBarSecurityMonitor.app from the SwiftPM package.
#
#   scripts/make-app.sh            # build into ./build/
#   scripts/make-app.sh --install  # build, then copy to ~/Applications and launch
set -euo pipefail

APP_NAME="MenuBarSecurityMonitor"
DISPLAY_NAME="Security Monitor"
BUNDLE_ID="local.menubarsecuritymonitor"
VERSION="1.0"

ROOT="${0:A:h:h}"
APP="$ROOT/build/$APP_NAME.app"
INSTALL_DIR="$HOME/Applications"

cd "$ROOT"

echo "==> Running tests"
swift test

echo "==> Building release binary"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/$APP_NAME"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"

# The scanner ships inside the app, so the app runs exactly this copy.
mkdir -p "$APP/Contents/Resources/pershunt"
cp "$ROOT"/../pershunt/*.py "$APP/Contents/Resources/pershunt/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>         <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>         <string>$BUNDLE_ID</string>
    <key>CFBundleName</key>               <string>$DISPLAY_NAME</string>
    <key>CFBundleDisplayName</key>        <string>$DISPLAY_NAME</string>
    <key>CFBundlePackageType</key>        <string>APPL</string>
    <key>CFBundleShortVersionString</key> <string>$VERSION</string>
    <key>CFBundleVersion</key>            <string>$VERSION</string>
    <key>LSMinimumSystemVersion</key>     <string>12.0</string>
    <!-- Menu bar only: no Dock icon until the dashboard opens. -->
    <key>LSUIElement</key>                <true/>
    <key>NSHighResolutionCapable</key>    <true/>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"

echo "Built: $APP"

if [[ "${1:-}" == "--install" ]]; then
    echo "==> Installing to $INSTALL_DIR"
    pkill -x "$APP_NAME" 2>/dev/null || true
    mkdir -p "$INSTALL_DIR"
    rm -rf "$INSTALL_DIR/$APP_NAME.app"
    cp -R "$APP" "$INSTALL_DIR/"
    open "$INSTALL_DIR/$APP_NAME.app"
    echo "Installed and launched: $INSTALL_DIR/$APP_NAME.app"
    echo "Enable 'Launch at Login' from the menu bar icon."
fi
