#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT_DIR/build/Ride.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

echo "Building Ride (macOS native Swift + Metal)..."
swift build --package-path "$ROOT_DIR" -c release

BIN_PATH="$ROOT_DIR/.build/release/Ride"
mkdir -p "$MACOS_DIR"
cp "$BIN_PATH" "$MACOS_DIR/Ride"
chmod +x "$MACOS_DIR/Ride"

rm -rf "$CONTENTS_DIR/Resources/Assets" "$CONTENTS_DIR/Resources/Textures" "$CONTENTS_DIR/Resources/Ride_Ride.bundle" "$APP_DIR/Ride_Ride.bundle"
if [[ -d "$ROOT_DIR/Assets" ]]; then
    mkdir -p "$CONTENTS_DIR/Resources/Assets"
    cp -R "$ROOT_DIR/Assets/." "$CONTENTS_DIR/Resources/Assets/"
fi
if [[ -d "$ROOT_DIR/Sources/Ride/Resources/Textures" ]]; then
    mkdir -p "$CONTENTS_DIR/Resources/Textures"
    cp -R "$ROOT_DIR/Sources/Ride/Resources/Textures/." "$CONTENTS_DIR/Resources/Textures/"
fi

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>Ride</string>
    <key>CFBundleIdentifier</key>
    <string>com.ride.indoorcycling</string>
    <key>CFBundleName</key>
    <string>Ride</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>Ride uses Bluetooth to connect to your Wahoo KICKR smart trainer and heart rate monitor for ERG mode workouts.</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.ride.import</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>ride</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

echo "Packaged $APP_DIR"
if [[ "${1:-}" != "--build-only" ]]; then
    open "$APP_DIR"
fi
