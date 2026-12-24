#!/usr/bin/env bash
# Usage: check-shaders.sh <directory>. Fails unless it holds exactly this checkout's shader files, and RideShaders.swift loads each one.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_DIR="$ROOT_DIR/Sources/Ride/Resources/Shaders"

if ! diff -r -x .DS_Store "$SOURCE_DIR" "$1" >&2; then
    echo "Error: shader files in $1 do not match $SOURCE_DIR." >&2
    exit 1
fi
LISTED="$(sed -n '/static let fileNames = \[/,/^ *\]/s/^ *"\([A-Za-z0-9_]*\)".*/\1.metal/p' "$ROOT_DIR/Sources/Ride/Rendering/RideShaders.swift" | sort)"
PRESENT="$(cd "$1" && ls ./*.metal | sed 's|^\./||' | sort)"
if [[ -z "$LISTED" || "$LISTED" != "$PRESENT" ]]; then
    echo "Error: shader files in $1 do not match the list in RideShaders.swift:" >&2
    diff <(echo "$LISTED") <(echo "$PRESENT") >&2 || true
    exit 1
fi
