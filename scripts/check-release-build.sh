#!/usr/bin/env bash
# Usage: check-release-build.sh <Ride.app> [arch]. Fails unless the app holds this checkout's full release build, the only kind we ship.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$1"

if BUILD_KIND="$(plutil -extract RideBuildKind raw "$APP_DIR/Contents/Info.plist" 2>/dev/null)"; then
    echo "Error: $APP_DIR is an everyday '$BUILD_KIND' build, not a release build. Package it with run.sh --release." >&2
    exit 1
fi
# Signing changes the executable's bytes, but not the UUID the linker gave it.
RELEASE_BIN="$(swift build --package-path "$ROOT_DIR" -c release ${2:+--arch "$2"} --show-bin-path)/Ride"
EXPECTED="$(xcrun dwarfdump --uuid "$RELEASE_BIN" | awk '{print $2, $3}')"
FOUND="$(xcrun dwarfdump --uuid "$APP_DIR/Contents/MacOS/Ride" | awk '{print $2, $3}')"
if [[ -z "$FOUND" || "$FOUND" != "$EXPECTED" ]]; then
    echo "Error: the executable in $APP_DIR (${FOUND:-no UUID}) is not the release build $RELEASE_BIN (${EXPECTED:-no UUID})." >&2
    exit 1
fi
