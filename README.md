<img src="assets/icon.svg" width="64" height="64" alt="">

# Ride

3D indoor cycling workout app for macOS (SwiftUI + Metal + Bluetooth FTMS).

## Download

Prebuilt Apple Silicon (`arm64`, macOS 14+) app bundles are published on [GitHub Releases](https://github.com/mhcoffin/ride/releases/latest).

1. Download `Ride-<version>-macos-arm64.zip` from the latest release and unzip it.
2. Move `Ride.app` to `/Applications` and open it.
3. *(Only for unnotarized / ad-hoc builds)* If macOS Gatekeeper blocks the first launch, either open **System Settings → Privacy & Security → Open Anyway**, or run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Ride.app
   ```

## Build from Source

Requires macOS 14+ and Swift 6 / Xcode command-line tools.

```bash
# Build, package build/Ride.app, and launch
./scripts/run.sh

# Run the release test suite (parallel tests, then timing tests alone; see --help)
./scripts/test.sh
```

## Publishing a GitHub Release

Update `VERSION`, commit, and push `main`, then use either method:

- **Local script** (builds, tests, verifies, signs, notarizes when a Developer ID identity is found, and publishes via `gh`):
  ```bash
  ./scripts/publish-github.sh
  ```
  - Automatically detects a unique `Developer ID Application` certificate in Keychain, signs with Hardened Runtime + timestamp, submits to Apple notarization via the `ride-notary` Keychain profile (override with `--notary-profile` or `RIDE_NOTARY_PROFILE`), staples `Ride.app`, verifies with `spctl`, and re-zips before uploading.
  - Set `RIDE_SIGN_IDENTITY="-"` to force an ad-hoc build, or run `./scripts/publish-github.sh --package-only dist --no-notarize` for quick local packaging smoke tests without publishing.
- **GitHub Actions** (builds on `macos-15` automatically when a `vX.Y.Z` tag matching `VERSION` is pushed):
  ```bash
  git tag v0.2.0
  git push origin v0.2.0
  ```
  - Optionally configure all six repository secrets (`MACOS_CERT_P12_BASE64`, `MACOS_CERT_PASSWORD`, `MACOS_SIGN_IDENTITY`, `APPLE_NOTARY_KEY_BASE64`, `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER_ID`) for automated Developer ID signing and notarization in CI; if none are set CI falls back to ad-hoc signing, and a partial set fails the build.

---

Created in [T3 Code](https://t3.codes).
