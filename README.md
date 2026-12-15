<img src="assets/icon.svg" width="64" height="64" alt="">

# Ride

3D indoor cycling workout app for macOS (SwiftUI + Metal + Bluetooth FTMS).

## Download

Prebuilt Apple Silicon (`arm64`, macOS 14+) app bundles are published on [GitHub Releases](https://github.com/mhcoffin/ride/releases/latest).

1. Download `Ride-<version>-macos-arm64.zip` from the latest release and unzip it.
2. Move `Ride.app` to `/Applications`.
3. **First launch:** Release builds are currently ad-hoc signed (not notarized with an Apple Developer ID), so macOS Gatekeeper may block the first launch. Either:
   - Open `Ride.app`, then go to **System Settings → Privacy & Security → Open Anyway**, or
   - Clear the quarantine attribute in Terminal:
     ```bash
     xattr -dr com.apple.quarantine /Applications/Ride.app
     ```

## Build from Source

Requires macOS 14+ and Swift 6 / Xcode command-line tools.

```bash
# Build, package build/Ride.app, and launch
./scripts/run.sh

# Run the release test suite
swift test -c release
```

## Publishing a GitHub Release

Update `VERSION`, commit, and push `main`, then use either method:

- **Local script** (builds, tests, verifies, and publishes via `gh`):
  ```bash
  ./scripts/publish-github.sh
  ```
- **GitHub Actions** (builds on `macos-15` automatically when a `vX.Y.Z` tag matching `VERSION` is pushed):
  ```bash
  git tag v0.2.0
  git push origin v0.2.0
  ```

---

Created in [T3 Code](https://t3.codes).
