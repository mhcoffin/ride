#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="${RIDE_APP_DIR:-$ROOT_DIR/build/Ride.app}"

usage() {
    cat <<'EOF'
Usage: ./scripts/run.sh [options]

Builds, packages, signs and opens build/Ride.app (or $RIDE_APP_DIR). By default it packages the incremental build
that ./scripts/test.sh uses, which runs as fast as a release build. Its Info.plist has RideBuildKind = incremental.

Options:
  --build-only   Do not open the app.
  --release      Package the full release build, the only kind that may be published. The publish scripts use this.
  --from <dir>   Package the build of another worktree instead, after checking that it has the same commit checked
                 out and that neither has uncommitted changes. Saves compiling after a fast-forward.
EOF
}

BUILD_ONLY=false
RELEASE=false
FROM_DIR=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --build-only) BUILD_ONLY=true; shift ;;
        --release) RELEASE=true; shift ;;
        --from)
            [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --from requires a worktree directory." >&2; exit 1; }
            FROM_DIR="$2"
            shift 2
            ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Error: Unknown argument: $1" >&2; usage >&2; exit 1 ;;
    esac
done

if [[ -n "$FROM_DIR" ]]; then
    if [[ "$RELEASE" == true ]]; then
        echo "Error: --from cannot be combined with --release." >&2
        exit 1
    fi
    if [[ -n "${RIDE_APP_DIR:-}" ]]; then # it replaces the whole folder, so only the usual one is safe
        echo "Error: --from cannot be combined with RIDE_APP_DIR." >&2
        exit 1
    fi
    FROM_DIR="$(git -C "$FROM_DIR" rev-parse --show-toplevel)"
    check_same_code() {
        local dir
        for dir in "$ROOT_DIR" "$FROM_DIR"; do
            if [[ -n "$(git -C "$dir" status --porcelain --untracked-files=normal || echo failed)" ]]; then
                echo "Error: $dir has uncommitted changes, so --from cannot be used." >&2
                exit 1
            fi
        done
        if [[ "$(git -C "$ROOT_DIR" rev-parse HEAD)" != "$(git -C "$FROM_DIR" rev-parse HEAD)" ]]; then
            echo "Error: $FROM_DIR is not at the same commit as $ROOT_DIR, so --from cannot be used." >&2
            exit 1
        fi
    }
    check_same_code
    mkdir -p "$(dirname "$APP_DIR")"
    STAGING_DIR="$(mktemp -d "$(dirname "$APP_DIR")/.from.XXXXXX")"
    trap 'rm -rf "$STAGING_DIR"' EXIT
    # That worktree's own script builds first, so a build that is out of date there is never packaged.
    RIDE_APP_DIR="$STAGING_DIR/Ride.app" "$FROM_DIR/scripts/run.sh" --build-only
    check_same_code # in case someone edited it meanwhile
    rm -rf "$APP_DIR"
    mv "$STAGING_DIR/Ride.app" "$APP_DIR"
    echo "Moved it to $APP_DIR"
    if [[ "$BUILD_ONLY" != true ]]; then
        open "$APP_DIR"
    fi
    exit 0
fi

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

# Optional 1-click Strava OAuth broker configuration (public Client ID + Worker base URL).
# Set defaults below after deploying workers/strava-auth, or override via environment variables.
DEFAULT_STRAVA_CLIENT_ID="305968"
DEFAULT_STRAVA_BROKER_URL="https://ride-strava-auth.trride.workers.dev"
RIDE_STRAVA_CLIENT_ID="${RIDE_STRAVA_CLIENT_ID:-$DEFAULT_STRAVA_CLIENT_ID}"
RIDE_STRAVA_BROKER_URL="${RIDE_STRAVA_BROKER_URL:-$DEFAULT_STRAVA_BROKER_URL}"

STRAVA_PLIST_ENTRIES=""
if [[ -n "$RIDE_STRAVA_CLIENT_ID" || -n "$RIDE_STRAVA_BROKER_URL" ]]; then
    if [[ -z "$RIDE_STRAVA_CLIENT_ID" || -z "$RIDE_STRAVA_BROKER_URL" ]]; then
        echo "Error: RIDE_STRAVA_CLIENT_ID and RIDE_STRAVA_BROKER_URL must both be set together." >&2
        exit 1
    fi
    STRAVA_CLIENT_ID_REGEX='^[A-Za-z0-9._-]+$'
    if ! [[ "$RIDE_STRAVA_CLIENT_ID" =~ $STRAVA_CLIENT_ID_REGEX ]]; then
        echo "Error: Invalid RIDE_STRAVA_CLIENT_ID '$RIDE_STRAVA_CLIENT_ID'." >&2
        exit 1
    fi
    STRAVA_BROKER_URL_REGEX='^(https://[A-Za-z0-9.-]+(:[0-9]+)?(/[^[:space:][:cntrl:]<>&"'"'"'?#@]*)?|http://(localhost|127\.0\.0\.1)(:[0-9]+)?(/[^[:space:][:cntrl:]<>&"'"'"'?#@]*)?)$'
    if ! [[ "$RIDE_STRAVA_BROKER_URL" =~ $STRAVA_BROKER_URL_REGEX ]]; then
        echo "Error: Invalid RIDE_STRAVA_BROKER_URL '$RIDE_STRAVA_BROKER_URL' (expected https://... or http://localhost...)." >&2
        exit 1
    fi
    while [[ "$RIDE_STRAVA_BROKER_URL" == */ ]]; do
        RIDE_STRAVA_BROKER_URL="${RIDE_STRAVA_BROKER_URL%/}"
    done
    STRAVA_PLIST_ENTRIES=$'    <key>RideStravaClientID</key>\n    <string>'"${RIDE_STRAVA_CLIENT_ID}"$'</string>\n    <key>RideStravaBrokerURL</key>\n    <string>'"${RIDE_STRAVA_BROKER_URL}"$'</string>'
fi

SWIFT_BUILD=("$ROOT_DIR/scripts/swift-incremental.sh" build)
BUILD_KIND_PLIST_ENTRY=$'\n    <key>RideBuildKind</key>\n    <string>incremental</string>'
if [[ "$RELEASE" == true ]]; then
    SWIFT_BUILD=(swift build --package-path "$ROOT_DIR" -c release)
    BUILD_KIND_PLIST_ENTRY=""
fi
if [[ -n "${RIDE_ARCH:-}" ]]; then
    if [[ "$RELEASE" != true ]]; then
        echo "Error: RIDE_ARCH requires --release." >&2
        exit 1
    fi
    if [[ "$RIDE_ARCH" != "arm64" && "$RIDE_ARCH" != "x86_64" ]]; then
        echo "Error: Invalid RIDE_ARCH '$RIDE_ARCH' (expected 'arm64' or 'x86_64')." >&2
        exit 1
    fi
    SWIFT_BUILD+=(--arch "$RIDE_ARCH")
fi

echo "Building Ride v${RIDE_VERSION} (build ${RIDE_BUILD_NUMBER}, ${RIDE_GIT_COMMIT})..."
"${SWIFT_BUILD[@]}"

BIN_DIR="$("${SWIFT_BUILD[@]}" --show-bin-path)"
BIN_PATH="$BIN_DIR/Ride"
mkdir -p "$MACOS_DIR"
cp "$BIN_PATH" "$MACOS_DIR/Ride"
chmod +x "$MACOS_DIR/Ride"

rm -rf "$CONTENTS_DIR/Resources/Assets" "$CONTENTS_DIR/Resources/Shaders" "$CONTENTS_DIR/Resources/Textures" "$CONTENTS_DIR/Resources/Strava" "$CONTENTS_DIR/Resources/AppIcon.icns" "$CONTENTS_DIR/Resources/Ride_Ride.bundle" "$APP_DIR/Ride_Ride.bundle"
if [[ -d "$ROOT_DIR/Assets" ]]; then
    mkdir -p "$CONTENTS_DIR/Resources/Assets"
    cp -R "$ROOT_DIR/Assets/." "$CONTENTS_DIR/Resources/Assets/"
    # Avoid duplicating source icon assets inside Resources/Assets on case-insensitive APFS volumes.
    rm -f "$CONTENTS_DIR/Resources/Assets/AppIcon.icns" "$CONTENTS_DIR/Resources/Assets/ride.jpeg"
fi
# The app compiles these at launch and cannot run without every one of them.
mkdir -p "$CONTENTS_DIR/Resources/Shaders"
cp "$ROOT_DIR/Sources/Ride/Resources/Shaders/"*.metal "$CONTENTS_DIR/Resources/Shaders/"
"$ROOT_DIR/scripts/check-shaders.sh" "$CONTENTS_DIR/Resources/Shaders"
if [[ -d "$ROOT_DIR/Sources/Ride/Resources/Textures" ]]; then
    mkdir -p "$CONTENTS_DIR/Resources/Textures"
    cp -R "$ROOT_DIR/Sources/Ride/Resources/Textures/." "$CONTENTS_DIR/Resources/Textures/"
fi
if [[ -d "$ROOT_DIR/Sources/Ride/Resources/Strava" ]]; then
    mkdir -p "$CONTENTS_DIR/Resources/Strava"
    cp -R "$ROOT_DIR/Sources/Ride/Resources/Strava/." "$CONTENTS_DIR/Resources/Strava/"
fi

ICON_PLIST_ENTRY=""
if [[ -f "$ROOT_DIR/assets/AppIcon.icns" ]]; then
    mkdir -p "$CONTENTS_DIR/Resources"
    cp "$ROOT_DIR/assets/AppIcon.icns" "$CONTENTS_DIR/Resources/AppIcon.icns"
    ICON_PLIST_ENTRY=$'    <key>CFBundleIconFile</key>\n    <string>AppIcon</string>'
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
${ICON_PLIST_ENTRY}
    <key>CFBundleShortVersionString</key>
    <string>${RIDE_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${RIDE_BUILD_NUMBER}</string>
    <key>RideGitCommit</key>
    <string>${RIDE_GIT_COMMIT}</string>${BUILD_KIND_PLIST_ENTRY}
${STRAVA_PLIST_ENTRIES}
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>When you activate Zwift Clicks, Ride checks Zwift’s current log in Documents for new controller connections.</string>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>Ride uses Bluetooth to connect to your smart trainer, heart rate monitor and Zwift Click camera controls.</string>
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

# Code signing:
# - If RIDE_SIGN_IDENTITY is explicitly set (including "-" for ad-hoc), use it.
# - Otherwise auto-use "Ride Local Signing" if present in Keychain (preserves local Bluetooth TCC).
# - Otherwise ad-hoc sign the full app bundle so Apple Silicon macOS launches cleanly.
# - Developer ID Application identities (or RIDE_HARDENED_RUNTIME=1) enable Hardened Runtime + timestamp.
SIGN_IDENTITY="${RIDE_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]] && security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"Ride Local Signing"'; then
    SIGN_IDENTITY="Ride Local Signing"
fi

CODESIGN_ARGS=(--force --deep)
if [[ -n "${RIDE_SIGN_KEYCHAIN:-}" ]]; then
    CODESIGN_ARGS+=(--keychain "$RIDE_SIGN_KEYCHAIN")
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
    if [[ "$SIGN_IDENTITY" == "-" ]]; then
        echo "Signing $APP_DIR with ad-hoc signature..."
    elif [[ "$SIGN_IDENTITY" == "Developer ID Application:"* || "${RIDE_HARDENED_RUNTIME:-0}" == "1" ]]; then
        CODESIGN_ARGS+=(--options runtime --timestamp)
        echo "Signing $APP_DIR with identity: $SIGN_IDENTITY (Hardened Runtime + timestamp)"
    else
        echo "Signing $APP_DIR with identity: $SIGN_IDENTITY"
    fi
    codesign "${CODESIGN_ARGS[@]}" --sign "$SIGN_IDENTITY" "$APP_DIR"
else
    echo "No code-signing identity found; signing $APP_DIR with ad-hoc signature..."
    codesign "${CODESIGN_ARGS[@]}" --sign - "$APP_DIR"
fi

touch "$APP_DIR"
echo "Packaged $APP_DIR (v${RIDE_VERSION}, build ${RIDE_BUILD_NUMBER})"
if [[ "$BUILD_ONLY" != true ]]; then
    open "$APP_DIR"
fi
