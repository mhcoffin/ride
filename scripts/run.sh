#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT_DIR/build/Ride.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

DEFAULT_VERSION="0.1.0"
if [[ -f "$ROOT_DIR/VERSION" ]]; then
    DEFAULT_VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
fi
RIDE_VERSION="${RIDE_VERSION:-$DEFAULT_VERSION}"

if [[ -z "${RIDE_BUILD_NUMBER:-}" ]]; then
    if git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        RIDE_BUILD_NUMBER="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)"
    else
        RIDE_BUILD_NUMBER="1"
    fi
fi

if [[ -z "${RIDE_GIT_COMMIT:-}" ]]; then
    if git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        RIDE_GIT_COMMIT="$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || echo dev)"
    else
        RIDE_GIT_COMMIT="dev"
    fi
fi

if ! [[ "$RIDE_VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    echo "Error: Invalid RIDE_VERSION '$RIDE_VERSION' (expected format like 0.2.0)." >&2
    exit 1
fi
if ! [[ "$RIDE_BUILD_NUMBER" =~ ^[0-9]+$ ]] || [[ "$((10#$RIDE_BUILD_NUMBER))" -lt 1 ]]; then
    echo "Error: Invalid RIDE_BUILD_NUMBER '$RIDE_BUILD_NUMBER' (expected positive integer)." >&2
    exit 1
fi
RIDE_BUILD_NUMBER="$((10#$RIDE_BUILD_NUMBER))"
if ! [[ "$RIDE_GIT_COMMIT" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "Error: Invalid RIDE_GIT_COMMIT '$RIDE_GIT_COMMIT'." >&2
    exit 1
fi

echo "Building Ride v${RIDE_VERSION} (build ${RIDE_BUILD_NUMBER}, ${RIDE_GIT_COMMIT})..."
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

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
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
    <string>${RIDE_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${RIDE_BUILD_NUMBER}</string>
    <key>RideGitCommit</key>
    <string>${RIDE_GIT_COMMIT}</string>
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

# Optional code signing: use RIDE_SIGN_IDENTITY if set, or auto-use "Ride Local Signing" if present in Keychain.
SIGN_IDENTITY="${RIDE_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]] && security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"Ride Local Signing"'; then
    SIGN_IDENTITY="Ride Local Signing"
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
    echo "Signing $APP_DIR with identity: $SIGN_IDENTITY"
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
else
    echo "Note: No code-signing identity found (ad-hoc linker signature only)."
fi

echo "Packaged $APP_DIR (v${RIDE_VERSION}, build ${RIDE_BUILD_NUMBER})"
if [[ "${1:-}" != "--build-only" ]]; then
    open "$APP_DIR"
fi
