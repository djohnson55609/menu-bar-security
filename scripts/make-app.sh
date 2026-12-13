#!/bin/zsh
# Builds MenuBarSecurityMonitor.app from the SwiftPM package.
#
#   scripts/make-app.sh            # build into ./build/
#   scripts/make-app.sh --install  # build, then install to /Applications/Utilities (sudo)
set -euo pipefail

APP_NAME="MenuBarSecurityMonitor"
DISPLAY_NAME="Security Monitor"
BUNDLE_ID="local.menubarsecuritymonitor"
VERSION="1.0"

ROOT="${0:A:h:h}"
APP="$ROOT/build/$APP_NAME.app"
# Only root can write here, so the bundled scripts cannot be swapped later.
INSTALL_DIR="/Applications/Utilities"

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

# The scanners ship inside the app, so the app runs exactly these copies.
for tool in pershunt tccaudit; do
    mkdir -p "$APP/Contents/Resources/$tool"
    cp "$ROOT"/../$tool/*.py "$APP/Contents/Resources/$tool/"
done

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
# The hardened runtime stops other programs injecting libraries into the app.
codesign --force --sign - --options runtime --timestamp=none "$APP"
codesign --verify --strict "$APP"
# Remember exactly what was built: build/ is writable while sudo waits for you.
cdhash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
BUILT="$(cdhash "$APP")"
[[ -n "$BUILT" ]] || { echo "Could not read the signature" >&2; exit 1; }

echo "Built: $APP"

if [[ "${1:-}" == "--install" ]]; then
    DEST="$INSTALL_DIR/$APP_NAME.app"
    echo "==> Installing to $INSTALL_DIR (asks for your password)"
    pkill -x "$APP_NAME" 2>/dev/null || true
    sudo rm -rf "$DEST"
    sudo cp -R "$APP" "$DEST"
    sudo chown -R root:wheel "$DEST"
    sudo chmod -R go-w "$DEST"
    if ! codesign --verify --strict "$DEST" || [[ "$(cdhash "$DEST")" != "$BUILT" ]]; then
        sudo rm -rf "$DEST"
        echo "The installed app is not what was built, so it was removed." >&2
        echo "Something may have changed build/ during the install." >&2
        exit 1
    fi
    # The copy from earlier versions, which anything running as you could edit.
    rm -rf "$HOME/Applications/$APP_NAME.app"
    open "$DEST"
    echo "Installed and launched: $DEST"
    echo "Enable 'Launch at Login' from the menu bar icon."
fi
