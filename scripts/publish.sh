#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ICLOUD_ROOT="$HOME/Library/Mobile Documents/com~apple~CloudDocs"
DEFAULT_RELEASES_DIR="$ICLOUD_ROOT/RideReleases"

usage() {
    cat <<'EOF'
Usage: ./scripts/publish.sh [version] [options]

Builds a release Ride.app bundle and publishes a zipped update + latest.json
manifest to iCloud Drive (or a custom directory) so another Mac running Ride
can check for updates and install in-app.

Arguments:
  [version]           Optional semantic version (e.g. 0.2.0). Updates VERSION.
                      If omitted, reads the current value from VERSION.

Options:
  --notes <text>      Release notes to display in the in-app updater.
                      Defaults to recent git commits since the previous release.
  --dir <path>        Override target releases directory.
                      (Default: $RIDE_RELEASES_DIR or iCloud Drive/RideReleases)
  --keep <count>      Number of recent release archives to retain (default: 5).
  --skip-tests        Skip running `./scripts/test.sh --release` before publishing.
  -h, --help          Show this help message.

Environment:
  RIDE_RELEASES_DIR   Default override for target releases directory.
  RIDE_SIGN_IDENTITY  Code signing identity name (auto-uses "Ride Local Signing"
                      if present in Keychain).
EOF
}

POSITIONAL_VERSION=""
RELEASE_NOTES=""
RELEASES_DIR="${RIDE_RELEASES_DIR:-$DEFAULT_RELEASES_DIR}"
USING_DEFAULT_ICLOUD=true
if [[ -n "${RIDE_RELEASES_DIR:-}" ]]; then
    USING_DEFAULT_ICLOUD=false
fi
KEEP_COUNT=5
SKIP_TESTS=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --notes)
            [[ $# -ge 2 ]] || { echo "Error: --notes requires a value." >&2; exit 1; }
            RELEASE_NOTES="$2"
            shift 2
            ;;
        --dir)
            [[ $# -ge 2 ]] || { echo "Error: --dir requires a path." >&2; exit 1; }
            RELEASES_DIR="$2"
            USING_DEFAULT_ICLOUD=false
            shift 2
            ;;
        --keep)
            [[ $# -ge 2 ]] || { echo "Error: --keep requires an integer." >&2; exit 1; }
            KEEP_COUNT="$2"
            shift 2
            ;;
        --skip-tests)
            SKIP_TESTS=true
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

if ! [[ "$KEEP_COUNT" =~ ^[0-9]+$ ]] || [[ "$((10#$KEEP_COUNT))" -lt 1 ]]; then
    echo "Error: --keep must be a positive integer (got '$KEEP_COUNT')." >&2
    exit 1
fi
KEEP_COUNT="$((10#$KEEP_COUNT))"

if [[ "$USING_DEFAULT_ICLOUD" == true && ! -d "$ICLOUD_ROOT" ]]; then
    cat >&2 <<EOF
Error: iCloud Drive is not enabled on this Mac ($ICLOUD_ROOT does not exist).

Turn on iCloud Drive in:
  System Settings -> Apple Account -> iCloud -> Drive -> Sync this Mac
(You can leave "Desktop & Documents Folders" off.)

Or pass --dir <path> (or set RIDE_RELEASES_DIR) to publish to a custom folder.
EOF
    exit 1
fi

SHOULD_WRITE_VERSION_FILE=false
if [[ -n "$POSITIONAL_VERSION" ]]; then
    if ! [[ "$POSITIONAL_VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
        echo "Error: Invalid version '$POSITIONAL_VERSION' (expected format like 0.2.0)." >&2
        exit 1
    fi
    RIDE_VERSION="$POSITIONAL_VERSION"
    SHOULD_WRITE_VERSION_FILE=true
else
    if [[ -f "$ROOT_DIR/VERSION" ]]; then
        RIDE_VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
    else
        RIDE_VERSION="0.1.0"
    fi
fi

if ! [[ "$RIDE_VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    echo "Error: Invalid VERSION '$RIDE_VERSION' (expected format like 0.2.0)." >&2
    exit 1
fi

mkdir -p "$RELEASES_DIR"

# Compute strictly increasing integer build number.
GIT_COMMIT="dev"
COMPUTED_BUILD=1
if git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    GIT_COMMIT="$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || echo dev)"
    if [[ -n "$(git -C "$ROOT_DIR" status --porcelain 2>/dev/null)" ]]; then
        GIT_COMMIT="${GIT_COMMIT}-dirty"
    fi
    COMPUTED_BUILD="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)"
fi

PREV_BUILD=0
PREV_COMMIT=""
MANIFEST_PATH="$RELEASES_DIR/latest.json"
if [[ ! -f "$MANIFEST_PATH" && -f "$RELEASES_DIR/.latest.json.icloud" ]]; then
    echo "Downloading existing latest.json from iCloud Drive..."
    brctl download "$MANIFEST_PATH" >/dev/null 2>&1 || true
    for _ in $(seq 1 30); do
        [[ -f "$MANIFEST_PATH" ]] && break
        sleep 0.25
    done
fi
if [[ -f "$MANIFEST_PATH" ]]; then
    read -r PREV_BUILD PREV_COMMIT < <(python3 - "$MANIFEST_PATH" <<'PY'
import json, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as f:
        data = json.load(f)
    build = int(data.get("build", 0) or 0)
    commit = str(data.get("gitCommit", "") or "").strip()
    commit = commit.split()[0] if commit else ""
    if commit.endswith("-dirty"):
        commit = commit[:-6]
    print(f"{build} {commit}")
except Exception:
    print("0 ")
PY
)
fi

RIDE_BUILD_NUMBER="$COMPUTED_BUILD"
if [[ "$PREV_BUILD" -ge "$RIDE_BUILD_NUMBER" ]]; then
    RIDE_BUILD_NUMBER=$((PREV_BUILD + 1))
fi

# Generate default release notes from git log when --notes was not specified.
if [[ -z "$RELEASE_NOTES" ]] && git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    if [[ -n "$PREV_COMMIT" ]] && git -C "$ROOT_DIR" cat-file -e "${PREV_COMMIT}^{commit}" 2>/dev/null; then
        RELEASE_NOTES="$(git -C "$ROOT_DIR" log "${PREV_COMMIT}..HEAD" --pretty=format:"- %s" -n 12 2>/dev/null || true)"
    fi
    if [[ -z "$RELEASE_NOTES" ]]; then
        RELEASE_NOTES="$(git -C "$ROOT_DIR" log -n 5 --pretty=format:"- %s" 2>/dev/null || true)"
    fi
fi

if [[ "$SKIP_TESTS" != true ]]; then
    echo "Running release tests..."
    "$ROOT_DIR/scripts/test.sh" --release --force
fi

APP_DIR="$ROOT_DIR/build/Ride.app"

# Build & package build/Ride.app via run.sh so bundling stays single-sourced.
RIDE_APP_DIR="$APP_DIR" \
RIDE_VERSION="$RIDE_VERSION" \
RIDE_BUILD_NUMBER="$RIDE_BUILD_NUMBER" \
RIDE_GIT_COMMIT="$GIT_COMMIT" \
    "$ROOT_DIR/scripts/run.sh" --release --build-only
"$ROOT_DIR/scripts/check-release-build.sh" "$APP_DIR" "${RIDE_ARCH:-}"

if [[ "$SHOULD_WRITE_VERSION_FILE" == true ]]; then
    printf '%s\n' "$RIDE_VERSION" > "$ROOT_DIR/VERSION"
fi

# Warn if no stable signing identity was used (Bluetooth TCC permissions may re-prompt after updates).
if [[ -z "${RIDE_SIGN_IDENTITY:-}" ]] && ! security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"Ride Local Signing"'; then
    echo "Warning: Ride.app was built without a stable signing certificate." >&2
    echo "         macOS may re-prompt for Bluetooth access after updates on your Mac mini." >&2
    echo "         Create a self-signed \"Ride Local Signing\" cert in Keychain Access (or set RIDE_SIGN_IDENTITY) to avoid this." >&2
fi

ARCHIVE_NAME="Ride-${RIDE_VERSION}-b${RIDE_BUILD_NUMBER}.zip"
ARCHIVE_DEST="$RELEASES_DIR/$ARCHIVE_NAME"

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ride-publish.XXXXXX")"
DEST_ZIP_TMP=""
MANIFEST_TMP=""
cleanup() {
    rm -rf "$STAGING_DIR"
    if [[ -n "$DEST_ZIP_TMP" ]]; then
        rm -f "$DEST_ZIP_TMP"
    fi
    if [[ -n "$MANIFEST_TMP" ]]; then
        rm -f "$MANIFEST_TMP"
    fi
}
trap cleanup EXIT

ARCHIVE_TMP="$STAGING_DIR/$ARCHIVE_NAME"
echo "Archiving $APP_DIR -> $ARCHIVE_NAME..."
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ARCHIVE_TMP"

SHA256="$(shasum -a 256 "$ARCHIVE_TMP" | awk '{print $1}')"
SIZE_BYTES="$(stat -f %z "$ARCHIVE_TMP")"
PUBLISHED_AT="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

# Write zip first (via temp name + atomic rename) so latest.json never points to a missing archive.
DEST_ZIP_TMP="$RELEASES_DIR/.${ARCHIVE_NAME}.tmp.$$"
cp "$ARCHIVE_TMP" "$DEST_ZIP_TMP"
mv -f "$DEST_ZIP_TMP" "$ARCHIVE_DEST"
DEST_ZIP_TMP=""

MANIFEST_TMP="$RELEASES_DIR/.latest.json.tmp.$$"
python3 - "$MANIFEST_TMP" "$RIDE_VERSION" "$RIDE_BUILD_NUMBER" "$GIT_COMMIT" "$PUBLISHED_AT" "$ARCHIVE_NAME" "$SHA256" "$SIZE_BYTES" "$RELEASE_NOTES" <<'PY'
import json, sys

out_path, version, build, commit, published_at, archive_name, sha256, size_bytes, notes = sys.argv[1:10]
manifest = {
    "schemaVersion": 1,
    "version": version,
    "build": int(build),
    "gitCommit": commit,
    "publishedAt": published_at,
    "archiveFile": archive_name,
    "sha256": sha256,
    "sizeBytes": int(size_bytes),
    "minimumOSVersion": "14.0",
    "notes": notes,
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(manifest, f, indent=2)
    f.write("\n")
PY
mv -f "$MANIFEST_TMP" "$MANIFEST_PATH"
MANIFEST_TMP=""

# Prune older archives beyond KEEP_COUNT (always keeping the freshly published archive).
python3 - "$RELEASES_DIR" "$KEEP_COUNT" "$ARCHIVE_NAME" <<'PY'
import os, sys

releases_dir = sys.argv[1]
keep = int(sys.argv[2])
current_name = sys.argv[3]

others = []
for name in os.listdir(releases_dir):
    if name == current_name:
        continue
    if name.startswith("Ride-") and name.endswith(".zip"):
        full = os.path.join(releases_dir, name)
        if os.path.isfile(full):
            others.append((os.path.getmtime(full), name, full))

others.sort(key=lambda item: item[0], reverse=True)
for _, name, full in others[max(0, keep - 1):]:
    try:
        os.remove(full)
        print(f"Pruned old archive: {name}")
    except OSError as exc:
        print(f"Warning: could not remove {name}: {exc}", file=sys.stderr)
PY

SIZE_MB="$(python3 - "$SIZE_BYTES" <<'PY'
import sys
print(f"{int(sys.argv[1]) / (1024 * 1024):.1f}")
PY
)"
echo ""
echo "Published Ride v${RIDE_VERSION} (build ${RIDE_BUILD_NUMBER}, ${GIT_COMMIT})"
echo "  Archive:  $ARCHIVE_DEST (${SIZE_MB} MB)"
echo "  SHA-256:  $SHA256"
echo "  Manifest: $MANIFEST_PATH"
