#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

usage() {
    cat <<'EOF'
Usage: ./scripts/publish-github.sh [version] [options]

Builds a release Apple Silicon (arm64) Ride.app bundle, verifies its structure
and code signature, packages Ride-<version>-macos-arm64.zip + .sha256, and
publishes a GitHub Release via `gh`.

Arguments:
  [version]               Optional semantic version (e.g. 0.1.0 or v0.1.0).
                          Defaults to the value in VERSION.

Options:
  --notes <text>          Custom changelog text for the release notes.
  --notes-file <path>     Read custom changelog text from a file.
  --package-only <dir>    Build and write the zip, .sha256, and release notes
                          into <dir> without publishing to GitHub.
  --draft                 Create the GitHub Release as a draft.
  --prerelease            Mark the GitHub Release as a pre-release.
  --skip-tests            Skip running `swift test -c release`.
  --allow-dirty           Allow publishing from a dirty git working tree.
  -h, --help              Show this help message.

Environment:
  RIDE_SIGN_IDENTITY      Code signing identity for the GitHub release bundle.
                          Defaults to "-" (ad-hoc signature) so downloaded
                          bundles do not depend on a machine-local certificate.
EOF
}

POSITIONAL_VERSION=""
CUSTOM_NOTES=""
CUSTOM_NOTES_FILE=""
PACKAGE_ONLY=false
PACKAGE_ONLY_DIR=""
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
EFFECTIVE_SIGN_IDENTITY="${RIDE_SIGN_IDENTITY:--}"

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
    swift test --package-path "$ROOT_DIR" -c release
fi

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ride-github-release.XXXXXX")"
cleanup() {
    rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

STAGED_APP="$STAGING_DIR/Ride.app"

# Package into an isolated staging directory so any running build/Ride.app is untouched.
RIDE_APP_DIR="$STAGED_APP" \
RIDE_ARCH="arm64" \
RIDE_VERSION="$RIDE_VERSION" \
RIDE_BUILD_NUMBER="$RIDE_BUILD_NUMBER" \
RIDE_GIT_COMMIT="$GIT_COMMIT" \
RIDE_SIGN_IDENTITY="$EFFECTIVE_SIGN_IDENTITY" \
    "$ROOT_DIR/scripts/run.sh" --build-only

echo "Verifying staged Ride.app bundle..."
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
codesign --verify --deep --strict "$STAGED_APP"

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

# Build release notes (changelog + install/Gatekeeper instructions + checksum).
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

{
    echo "## Ride ${TAG}"
    echo ""
    echo "**Platform:** macOS 14+ (Apple Silicon / \`arm64\`)"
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
    echo "2. Move \`Ride.app\` into \`/Applications\`."
    if [[ "$EFFECTIVE_SIGN_IDENTITY" == "-" ]]; then
        echo "3. **First launch (unsigned / ad-hoc build):** Because this build is not notarized with an Apple Developer ID, macOS Gatekeeper may block the first launch. Either:"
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
echo "  Release: $RELEASE_URL"
echo "  Asset:   $ARCHIVE_NAME (${SIZE_MB} MB)"
echo "  SHA-256: $SHA256"
