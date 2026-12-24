#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

usage() {
    cat <<'EOF'
Usage: ./scripts/publish-github.sh [version] [options]

Builds a release Apple Silicon (arm64) Ride.app bundle, signs it (auto-detecting
a "Developer ID Application" identity if installed, otherwise ad-hoc "-"),
optionally notarizes & staples it with Apple, packages
Ride-<version>-macos-arm64.zip + .sha256, and publishes a GitHub Release via `gh`.

Arguments:
  [version]                 Optional semantic version (e.g. 0.1.0 or v0.1.0).
                            Defaults to the value in VERSION.

Options:
  --notes <text>            Custom changelog text for the release notes.
  --notes-file <path>       Read custom changelog text from a file.
  --package-only <dir>      Build and write the zip, .sha256, and release notes
                            into <dir> without publishing to GitHub.
  --notary-profile <name>   Keychain profile name for `xcrun notarytool`
                            (default: RIDE_NOTARY_PROFILE or "ride-notary"
                            when signing with Developer ID).
  --no-notarize             Skip Apple notarization even when signing with
                            Developer ID (useful for local smoke tests).
  --draft                   Create the GitHub Release as a draft.
  --prerelease              Mark the GitHub Release as a pre-release.
  --skip-tests              Skip running `./scripts/test.sh --release`.
  --allow-dirty             Allow publishing from a dirty git working tree.
  -h, --help                Show this help message.

Environment:
  RIDE_SIGN_IDENTITY        Code signing identity for the GitHub release bundle.
                            Set to "-" to force ad-hoc signing. If unset, uses
                            a unique "Developer ID Application" identity from
                            Keychain if present, otherwise "-".
  RIDE_SIGN_KEYCHAIN        Optional keychain path passed to `codesign`.
  RIDE_NOTARY_PROFILE       Keychain profile name for `xcrun notarytool`.
  APPLE_NOTARY_KEY_PATH     Path to App Store Connect API .p8 key (for CI/local).
  APPLE_NOTARY_KEY_ID       App Store Connect API Key ID.
  APPLE_NOTARY_ISSUER_ID    App Store Connect API Issuer ID.
EOF
}

POSITIONAL_VERSION=""
CUSTOM_NOTES=""
CUSTOM_NOTES_FILE=""
PACKAGE_ONLY=false
PACKAGE_ONLY_DIR=""
CLI_NOTARY_PROFILE=""
NO_NOTARIZE=false
IS_DRAFT=false
IS_PRERELEASE=false
SKIP_TESTS=false
ALLOW_DIRTY=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --notes)
            [[ $# -ge 2 ]] || { echo "Error: --notes requires a value." >&2; exit 1; }
            CUSTOM_NOTES="$2"
            shift 2
            ;;
        --notes-file)
            [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --notes-file requires a non-empty path." >&2; exit 1; }
            CUSTOM_NOTES_FILE="$2"
            shift 2
            ;;
        --package-only)
            [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --package-only requires a non-empty output directory." >&2; exit 1; }
            PACKAGE_ONLY=true
            PACKAGE_ONLY_DIR="$2"
            shift 2
            ;;
        --notary-profile)
            [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --notary-profile requires a non-empty profile name." >&2; exit 1; }
            CLI_NOTARY_PROFILE="$2"
            shift 2
            ;;
        --no-notarize)
            NO_NOTARIZE=true
            shift
            ;;
        --draft)
            IS_DRAFT=true
            shift
            ;;
        --prerelease)
            IS_PRERELEASE=true
            shift
            ;;
        --skip-tests)
            SKIP_TESTS=true
            shift
            ;;
        --allow-dirty)
            ALLOW_DIRTY=true
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "Error: Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
        *)
            if [[ -z "$POSITIONAL_VERSION" ]]; then
                POSITIONAL_VERSION="$1"
                shift
            else
                echo "Error: Unexpected argument: $1" >&2
                usage >&2
                exit 1
            fi
            ;;
    esac
done

if [[ -n "$CUSTOM_NOTES" && -n "$CUSTOM_NOTES_FILE" ]]; then
    echo "Error: Pass either --notes or --notes-file, not both." >&2
    exit 1
fi

if [[ -n "$CUSTOM_NOTES_FILE" && ! -f "$CUSTOM_NOTES_FILE" ]]; then
    echo "Error: --notes-file '$CUSTOM_NOTES_FILE' does not exist." >&2
    exit 1
fi

if [[ -n "$CLI_NOTARY_PROFILE" && "$NO_NOTARIZE" == true ]]; then
    echo "Error: Pass either --notary-profile or --no-notarize, not both." >&2
    exit 1
fi

VERSION_FILE_VALUE="0.1.0"
if [[ -f "$ROOT_DIR/VERSION" ]]; then
    VERSION_FILE_VALUE="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
fi

if [[ -n "$POSITIONAL_VERSION" ]]; then
    RIDE_VERSION="${POSITIONAL_VERSION#v}"
else
    RIDE_VERSION="$VERSION_FILE_VALUE"
fi

if ! [[ "$RIDE_VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    echo "Error: Invalid version '$RIDE_VERSION' (expected format like 0.1.0 or v0.1.0)." >&2
    exit 1
fi

TAG="v${RIDE_VERSION}"
ARCHIVE_NAME="Ride-${RIDE_VERSION}-macos-arm64.zip"
CHECKSUM_NAME="${ARCHIVE_NAME}.sha256"
NOTES_FILENAME="Ride-${RIDE_VERSION}-release-notes.md"

# Resolve signing identity:
# - Explicit RIDE_SIGN_IDENTITY wins (including "-" to force ad-hoc).
# - Otherwise auto-detect a unique "Developer ID Application:" certificate in Keychain.
# - Otherwise fall back to "-" (ad-hoc).
KEYCHAIN_FIND_ARGS=()
if [[ -n "${RIDE_SIGN_KEYCHAIN:-}" ]]; then
    if [[ ! -f "$RIDE_SIGN_KEYCHAIN" ]]; then
        echo "Error: RIDE_SIGN_KEYCHAIN '$RIDE_SIGN_KEYCHAIN' does not exist." >&2
        exit 1
    fi
    KEYCHAIN_FIND_ARGS=("$RIDE_SIGN_KEYCHAIN")
fi

EFFECTIVE_SIGN_IDENTITY="${RIDE_SIGN_IDENTITY:-}"
if [[ -z "$EFFECTIVE_SIGN_IDENTITY" ]]; then
    if ! FIND_IDENTITY_OUT="$(security find-identity -v -p codesigning ${KEYCHAIN_FIND_ARGS[@]+"${KEYCHAIN_FIND_ARGS[@]}"} 2>&1)"; then
        echo "Error: Failed to query code-signing identities from Keychain." >&2
        printf '%s\n' "$FIND_IDENTITY_OUT" >&2
        echo "       Pass RIDE_SIGN_IDENTITY=\"-\" explicitly to force an ad-hoc build." >&2
        exit 1
    fi
    DEV_ID_LINES="$(printf '%s\n' "$FIND_IDENTITY_OUT" | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p')"
    DEV_ID_COUNT="$(printf '%s\n' "$DEV_ID_LINES" | sed '/^$/d' | wc -l | tr -d '[:space:]')"
    if [[ "$DEV_ID_COUNT" -eq 1 ]]; then
        EFFECTIVE_SIGN_IDENTITY="$(printf '%s\n' "$DEV_ID_LINES" | sed '/^$/d' | head -n 1)"
    elif [[ "$DEV_ID_COUNT" -gt 1 ]]; then
        echo "Error: Multiple 'Developer ID Application' signing identities found in Keychain:" >&2
        printf '%s\n' "$DEV_ID_LINES" | sed 's/^/  /' >&2
        echo "       Set RIDE_SIGN_IDENTITY explicitly to choose one (or '-' for ad-hoc)." >&2
        exit 1
    else
        EFFECTIVE_SIGN_IDENTITY="-"
    fi
fi

IS_DEVELOPER_ID=false
if [[ "$EFFECTIVE_SIGN_IDENTITY" == "Developer ID Application:"* ]]; then
    IS_DEVELOPER_ID=true
elif [[ "$EFFECTIVE_SIGN_IDENTITY" != "-" ]]; then
    # Also detect Developer ID when RIDE_SIGN_IDENTITY is given as a 40-char SHA-1 fingerprint.
    if ! FIND_IDENTITY_OUT="$(security find-identity -v -p codesigning ${KEYCHAIN_FIND_ARGS[@]+"${KEYCHAIN_FIND_ARGS[@]}"} 2>&1)"; then
        echo "Error: Failed to query code-signing identities from Keychain." >&2
        printf '%s\n' "$FIND_IDENTITY_OUT" >&2
        exit 1
    fi
    if printf '%s\n' "$FIND_IDENTITY_OUT" | grep -Fi "$EFFECTIVE_SIGN_IDENTITY" | grep -Fq '"Developer ID Application:'; then
        IS_DEVELOPER_ID=true
    fi
fi

# Resolve notarization settings.
NOTARY_API_COUNT=0
[[ -n "${APPLE_NOTARY_KEY_PATH:-}" ]] && NOTARY_API_COUNT=$((NOTARY_API_COUNT + 1))
[[ -n "${APPLE_NOTARY_KEY_ID:-}" ]] && NOTARY_API_COUNT=$((NOTARY_API_COUNT + 1))
[[ -n "${APPLE_NOTARY_ISSUER_ID:-}" ]] && NOTARY_API_COUNT=$((NOTARY_API_COUNT + 1))
if [[ "$NOTARY_API_COUNT" -gt 0 && "$NOTARY_API_COUNT" -lt 3 ]]; then
    echo "Error: Partial App Store Connect API notarization configuration." >&2
    echo "       Set all three of APPLE_NOTARY_KEY_PATH, APPLE_NOTARY_KEY_ID, and APPLE_NOTARY_ISSUER_ID." >&2
    exit 1
fi
if [[ "$NOTARY_API_COUNT" -eq 3 && ! -f "$APPLE_NOTARY_KEY_PATH" ]]; then
    echo "Error: APPLE_NOTARY_KEY_PATH '$APPLE_NOTARY_KEY_PATH' does not exist." >&2
    exit 1
fi

NOTARY_MODE="none"
NOTARY_PROFILE="${CLI_NOTARY_PROFILE:-${RIDE_NOTARY_PROFILE:-}}"
if [[ "$NO_NOTARIZE" == true ]]; then
    NOTARY_MODE="none"
elif [[ "$IS_DEVELOPER_ID" == true ]]; then
    if [[ -n "$CLI_NOTARY_PROFILE" ]]; then
        NOTARY_MODE="profile"
    elif [[ "$NOTARY_API_COUNT" -eq 3 ]]; then
        NOTARY_MODE="api-key"
    elif [[ -n "$NOTARY_PROFILE" ]]; then
        NOTARY_MODE="profile"
    else
        NOTARY_PROFILE="ride-notary"
        NOTARY_MODE="profile"
    fi
else
    if [[ -n "$NOTARY_PROFILE" || "$NOTARY_API_COUNT" -eq 3 ]]; then
        echo "Error: Notarization requires a 'Developer ID Application' signing identity (resolved: '$EFFECTIVE_SIGN_IDENTITY')." >&2
        exit 1
    fi
fi

GIT_COMMIT="dev"
HEAD_SHA=""
RIDE_BUILD_NUMBER="1"
IS_GIT_REPO=false
if git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    IS_GIT_REPO=true
    HEAD_SHA="$(git -C "$ROOT_DIR" rev-parse HEAD)"
    GIT_COMMIT="$(git -C "$ROOT_DIR" rev-parse --short HEAD)"
    RIDE_BUILD_NUMBER="$(git -C "$ROOT_DIR" rev-list --count HEAD)"
    if [[ -n "$(git -C "$ROOT_DIR" status --porcelain)" ]]; then
        GIT_COMMIT="${GIT_COMMIT}-dirty"
    fi
fi

# Pre-flight checks when publishing directly to GitHub.
if [[ "$PACKAGE_ONLY" != true ]]; then
    if [[ "$IS_GIT_REPO" != true ]]; then
        echo "Error: Publishing to GitHub requires a git repository." >&2
        exit 1
    fi
    if [[ "$ALLOW_DIRTY" != true && "$GIT_COMMIT" == *-dirty ]]; then
        echo "Error: Git working tree has uncommitted changes. Commit or stash them first (or pass --allow-dirty)." >&2
        exit 1
    fi
    if [[ -f "$ROOT_DIR/VERSION" && "$VERSION_FILE_VALUE" != "$RIDE_VERSION" ]]; then
        echo "Error: Requested version ($RIDE_VERSION) does not match VERSION file ($VERSION_FILE_VALUE)." >&2
        echo "       Update and commit VERSION before publishing $TAG so the tag and VERSION stay in sync." >&2
        exit 1
    fi
    if ! command -v gh >/dev/null 2>&1; then
        echo "Error: GitHub CLI (gh) is not installed." >&2
        exit 1
    fi
    if ! gh auth status >/dev/null 2>&1; then
        echo "Error: GitHub CLI (gh) is not authenticated. Run 'gh auth login' first." >&2
        exit 1
    fi
    if ! git -C "$ROOT_DIR" branch -r --contains "$HEAD_SHA" 2>/dev/null | grep -q 'origin/'; then
        echo "Error: Current HEAD ($GIT_COMMIT) is not pushed to origin." >&2
        echo "       Run 'git push origin main' before publishing $TAG." >&2
        exit 1
    fi
    if (cd "$ROOT_DIR" && gh release view "$TAG" >/dev/null 2>&1); then
        echo "Error: GitHub Release '$TAG' already exists." >&2
        exit 1
    fi
    REMOTE_TAG_SHA="$(git -C "$ROOT_DIR" ls-remote --tags origin "refs/tags/${TAG}^{}" "refs/tags/${TAG}" | awk '{sha=$1} END {if (sha != "") print sha}')"
    if [[ -n "$REMOTE_TAG_SHA" && "$REMOTE_TAG_SHA" != "$HEAD_SHA" ]]; then
        echo "Error: Remote tag '$TAG' already exists on origin at $REMOTE_TAG_SHA (not HEAD $HEAD_SHA)." >&2
        exit 1
    fi
fi

if [[ "$SKIP_TESTS" != true ]]; then
    echo "Running release tests..."
    "$ROOT_DIR/scripts/test.sh" --release --force
fi

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ride-github-release.XXXXXX")"
cleanup() {
    rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

STAGED_APP="$STAGING_DIR/Ride.app"

# Package into an isolated staging directory so any running build/Ride.app is untouched.
HARDENED_RUNTIME_FLAG="0"
if [[ "$IS_DEVELOPER_ID" == true ]]; then
    HARDENED_RUNTIME_FLAG="1"
fi

RIDE_APP_DIR="$STAGED_APP" \
RIDE_ARCH="arm64" \
RIDE_VERSION="$RIDE_VERSION" \
RIDE_BUILD_NUMBER="$RIDE_BUILD_NUMBER" \
RIDE_GIT_COMMIT="$GIT_COMMIT" \
RIDE_SIGN_IDENTITY="$EFFECTIVE_SIGN_IDENTITY" \
RIDE_HARDENED_RUNTIME="$HARDENED_RUNTIME_FLAG" \
    "$ROOT_DIR/scripts/run.sh" --release --build-only

echo "Verifying staged Ride.app bundle..."
"$ROOT_DIR/scripts/check-release-build.sh" "$STAGED_APP" arm64
BIN_PATH="$STAGED_APP/Contents/MacOS/Ride"
if [[ ! -x "$BIN_PATH" ]]; then
    echo "Error: Missing executable at $BIN_PATH" >&2
    exit 1
fi
ARCHS="$(lipo -archs "$BIN_PATH")"
if [[ "$ARCHS" != "arm64" ]]; then
    echo "Error: Expected arm64 executable, found '$ARCHS'." >&2
    exit 1
fi
plutil -lint "$STAGED_APP/Contents/Info.plist" >/dev/null
if [[ ! -f "$STAGED_APP/Contents/Resources/Textures/asphalt_albedo.jpg" ]]; then
    echo "Error: Bundled Textures resources (asphalt_albedo.jpg) are missing from $STAGED_APP." >&2
    exit 1
fi
"$ROOT_DIR/scripts/check-shaders.sh" "$STAGED_APP/Contents/Resources/Shaders"
codesign --verify --deep --strict "$STAGED_APP"

if [[ "$IS_DEVELOPER_ID" == true ]]; then
    CODESIGN_INFO="$(codesign -dvv "$STAGED_APP" 2>&1)"
    if ! printf '%s\n' "$CODESIGN_INFO" | grep -Eq 'flags=.*runtime'; then
        echo "Error: Expected Hardened Runtime flag on Developer ID signed bundle." >&2
        exit 1
    fi
    if ! printf '%s\n' "$CODESIGN_INFO" | grep -Eq '^Timestamp='; then
        echo "Error: Expected secure timestamp on Developer ID signed bundle." >&2
        exit 1
    fi
fi

IS_NOTARIZED=false
if [[ "$NOTARY_MODE" != "none" ]]; then
    NOTARY_AUTH_ARGS=()
    if [[ "$NOTARY_MODE" == "api-key" ]]; then
        echo "Notarizing Ride.app with App Store Connect API key (${APPLE_NOTARY_KEY_ID})..."
        NOTARY_AUTH_ARGS=(
            --key "$APPLE_NOTARY_KEY_PATH"
            --key-id "$APPLE_NOTARY_KEY_ID"
            --issuer "$APPLE_NOTARY_ISSUER_ID"
        )
    else
        echo "Notarizing Ride.app with Keychain profile '${NOTARY_PROFILE}'..."
        NOTARY_AUTH_ARGS=(--keychain-profile "$NOTARY_PROFILE")
    fi

    NOTARY_ZIP="$STAGING_DIR/Ride-notary.zip"
    NOTARY_RESULT="$STAGING_DIR/notary-result.json"
    ditto -c -k --sequesterRsrc --keepParent "$STAGED_APP" "$NOTARY_ZIP"

    NOTARY_EXIT=0
    xcrun notarytool submit "$NOTARY_ZIP" "${NOTARY_AUTH_ARGS[@]}" --wait --timeout 30m --output-format json > "$NOTARY_RESULT" || NOTARY_EXIT=$?

    IFS=$'\t' read -r NOTARY_STATUS NOTARY_ID < <(python3 - "$NOTARY_RESULT" <<'PY'
import json, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        data = json.load(f)
    status = str(data.get("status") or "Unknown").replace("\t", " ").replace("\n", " ")
    sub_id = str(data.get("id") or "").replace("\t", " ").replace("\n", " ")
    print(f"{status}\t{sub_id}")
except Exception:
    print("Unknown\t")
PY
    )

    if [[ "$NOTARY_EXIT" -ne 0 || "$NOTARY_STATUS" != "Accepted" ]]; then
        echo "Error: Apple notarization failed (exit: ${NOTARY_EXIT}, status: ${NOTARY_STATUS}, id: ${NOTARY_ID:-none})." >&2
        if [[ -s "$NOTARY_RESULT" ]]; then
            cat "$NOTARY_RESULT" >&2 || true
        fi
        if [[ -n "$NOTARY_ID" ]]; then
            xcrun notarytool log "$NOTARY_ID" "${NOTARY_AUTH_ARGS[@]}" >&2 || true
        fi
        if [[ "$NOTARY_MODE" == "profile" ]]; then
            echo "Hint: Ensure Keychain profile '${NOTARY_PROFILE}' is configured via 'xcrun notarytool store-credentials', or pass --no-notarize." >&2
        fi
        exit 1
    fi

    echo "Notarization accepted (submission ${NOTARY_ID}). Stapling ticket..."
    xcrun stapler staple "$STAGED_APP"
    xcrun stapler validate "$STAGED_APP"
    spctl --assess --type exec --verbose=2 "$STAGED_APP"
    rm -f "$NOTARY_ZIP"
    IS_NOTARIZED=true
fi

ARCHIVE_TMP="$STAGING_DIR/$ARCHIVE_NAME"
CHECKSUM_TMP="$STAGING_DIR/$CHECKSUM_NAME"
NOTES_TMP="$STAGING_DIR/$NOTES_FILENAME"

echo "Archiving $STAGED_APP -> $ARCHIVE_NAME..."
ditto -c -k --sequesterRsrc --keepParent "$STAGED_APP" "$ARCHIVE_TMP"
unzip -tqq "$ARCHIVE_TMP"

SHA256="$(shasum -a 256 "$ARCHIVE_TMP" | awk '{print $1}')"
SIZE_BYTES="$(stat -f %z "$ARCHIVE_TMP")"
SIZE_MB="$(awk -v b="$SIZE_BYTES" 'BEGIN { printf "%.1f", b / (1024 * 1024) }')"
printf '%s  %s\n' "$SHA256" "$ARCHIVE_NAME" > "$CHECKSUM_TMP"

# Build release notes (changelog + install instructions + checksum).
CHANGELOG=""
if [[ -n "$CUSTOM_NOTES_FILE" ]]; then
    CHANGELOG="$(cat "$CUSTOM_NOTES_FILE")"
elif [[ -n "$CUSTOM_NOTES" ]]; then
    CHANGELOG="$CUSTOM_NOTES"
elif [[ "$IS_GIT_REPO" == true ]]; then
    PREV_TAG="$(git -C "$ROOT_DIR" tag --merged HEAD --list 'v*' --sort=-version:refname | grep -Fxv "$TAG" | head -n 1 || true)"
    if [[ -n "$PREV_TAG" ]]; then
        CHANGELOG="$(git -C "$ROOT_DIR" log "${PREV_TAG}..HEAD" --pretty=format:"- %s" -n 30 || true)"
    fi
    if [[ -z "$CHANGELOG" ]]; then
        CHANGELOG="$(git -C "$ROOT_DIR" log -n 10 --pretty=format:"- %s" || true)"
    fi
fi

if [[ "$IS_NOTARIZED" == true ]]; then
    SIGNING_SUMMARY="Apple Developer ID (signed & notarized)"
elif [[ "$IS_DEVELOPER_ID" == true ]]; then
    SIGNING_SUMMARY="Apple Developer ID (not notarized)"
elif [[ "$EFFECTIVE_SIGN_IDENTITY" != "-" ]]; then
    SIGNING_SUMMARY="Signed (${EFFECTIVE_SIGN_IDENTITY}, not notarized)"
else
    SIGNING_SUMMARY="Ad-hoc signed"
fi

{
    echo "## Ride ${TAG}"
    echo ""
    echo "**Platform:** macOS 14+ (Apple Silicon / \`arm64\`)"
    echo "**Signing:** ${SIGNING_SUMMARY}"
    echo "**Build:** ${RIDE_BUILD_NUMBER} (\`${GIT_COMMIT}\`) · **Archive size:** ${SIZE_MB} MB"
    echo ""
    if [[ -n "$CHANGELOG" ]]; then
        echo "### Highlights"
        echo ""
        printf '%s\n' "$CHANGELOG"
        echo ""
    fi
    echo "### Download & Install"
    echo ""
    echo "1. Download \`${ARCHIVE_NAME}\` below and unzip it."
    if [[ "$IS_NOTARIZED" == true ]]; then
        echo "2. Move \`Ride.app\` into \`/Applications\` and open it normally."
    else
        echo "2. Move \`Ride.app\` into \`/Applications\`."
        echo "3. **First launch (unnotarized build):** Because this build is not notarized with Apple, macOS Gatekeeper may block the first launch. Either:"
        echo "   - Open \`Ride.app\`, then go to **System Settings → Privacy & Security → Open Anyway**, or"
        echo "   - Clear the download quarantine flag in Terminal:"
        echo "     \`\`\`bash"
        echo "     xattr -dr com.apple.quarantine /Applications/Ride.app"
        echo "     \`\`\`"
    fi
    echo ""
    echo "### Verification"
    echo ""
    echo "\`\`\`text"
    printf '%s  %s\n' "$SHA256" "$ARCHIVE_NAME"
    echo "\`\`\`"
} > "$NOTES_TMP"

if [[ "$PACKAGE_ONLY" == true ]]; then
    mkdir -p "$PACKAGE_ONLY_DIR"
    cp "$ARCHIVE_TMP" "$PACKAGE_ONLY_DIR/$ARCHIVE_NAME"
    cp "$CHECKSUM_TMP" "$PACKAGE_ONLY_DIR/$CHECKSUM_NAME"
    cp "$NOTES_TMP" "$PACKAGE_ONLY_DIR/$NOTES_FILENAME"
    echo ""
    echo "Packaged Ride ${TAG} (build ${RIDE_BUILD_NUMBER}, ${GIT_COMMIT})"
    echo "  Signing:  ${SIGNING_SUMMARY}"
    echo "  Archive:  $PACKAGE_ONLY_DIR/$ARCHIVE_NAME (${SIZE_MB} MB)"
    echo "  Checksum: $PACKAGE_ONLY_DIR/$CHECKSUM_NAME"
    echo "  SHA-256:  $SHA256"
    echo "  Notes:    $PACKAGE_ONLY_DIR/$NOTES_FILENAME"
    exit 0
fi

GH_ARGS=(
    "$TAG"
    "$ARCHIVE_TMP"
    "$CHECKSUM_TMP"
    --target "$HEAD_SHA"
    --title "Ride ${TAG}"
    --notes-file "$NOTES_TMP"
)
if [[ "$IS_DRAFT" == true ]]; then
    GH_ARGS+=(--draft)
fi
if [[ "$IS_PRERELEASE" == true ]]; then
    GH_ARGS+=(--prerelease)
fi

echo "Publishing GitHub Release ${TAG}..."
RELEASE_URL="$(cd "$ROOT_DIR" && gh release create "${GH_ARGS[@]}")"

echo ""
echo "Published GitHub Release Ride ${TAG} (build ${RIDE_BUILD_NUMBER}, ${GIT_COMMIT})"
echo "  Signing: ${SIGNING_SUMMARY}"
echo "  Release: $RELEASE_URL"
echo "  Asset:   $ARCHIVE_NAME (${SIZE_MB} MB)"
echo "  SHA-256: $SHA256"
