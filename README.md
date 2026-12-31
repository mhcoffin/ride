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

## Zwift Click V2 activation (experimental)

If the right Click falls asleep, try connecting the left Click to the official Zwift app before using **both** in Ride. The reported effect lasts about a day. Zwift can pair successfully even if Ride can’t recognize the connection records in the Mac log.

1. Install the official Zwift app in Applications. Open it yourself, sign in, finish updates and pair your Clicks. Under **Paired Devices → Pairing Options**, turn on [Enable Background Pairing](https://support.zwift.com/en_us/connecting-your-devices-for-cycling-HJIFDrw5S). Quit Zwift and its launcher.
2. Before riding, open Ride’s **Settings → Trainer & Sensors**, enable **Zwift Click V2** and choose **Activate Zwift Clicks**. Ride temporarily releases its trainer, heart-rate monitor and Clicks. It skips activation during a ride, while recording is paused or while recovery is pending.
3. In Zwift, choose **Let’s Go** if needed. Handle sign-in, updates and permissions yourself. Wake your Left Click at pairing or home and stay on that screen. No Zwift ride is required. Switch back to Ride for progress or to cancel.
4. Ride looks locally in [Zwift’s Mac log folder](https://support.zwift.com/en_us/locating-your-activity-log-and-workout-files-BykKO63fr) at `~/Documents/Zwift/Logs/Log.txt`. On macOS, Zwift connects the Left Click (`0B-` serial / `Device ID: 11`) as `ZP User Input` while the Right Click may remain `Non-Selected`. Ride watches for a fresh Left Click connection (`Comms established` + Left ID, or two distinct Clicks if a log omits Left/Right IDs) and waits for Zwift’s authentication challenge/response write to that Click (typically ~18–20 seconds after connection), or up to 25 seconds if debug auth lines are absent.
5. After the handshake settles (3 seconds after auth, or 25 seconds without debug auth lines), Ride requests a normal quit of the session it can identify. If Zwift stays open, quit it yourself. Ride waits up to four minutes for pairing and up to 20 seconds for shutdown, then restores its Bluetooth connections. If you quit the game yourself, Ride checks for final log entries and reconnects as soon as it detects the exit and finishes checking. If Ride keeps waiting, choose **Finish Manually**.
6. Press **−** and **+** in turn on the result panel. Each side should show the last button and a count, even for a quick tap. Check again after a minute in **Trainer & Sensors**. **Input seen** means Ride received a button from that side, possibly through the other Click. **Connected** refers to a direct Bluetooth link. A successful input test confirms the controls work in Ride independently of what Zwift logged.

If Zwift discovers a Click but never selects it, follow [Zwift’s manual pairing steps](https://support.zwift.com/en_us/connecting-your-zwift-click-to-zwift-HycbzrXZp) with your trainer as the power source. Discovery alone won’t count as a connection. A Click can also stop responding while Ride still shows **Connected**. Check that the press count actually increases after a minute.

macOS may request **Documents Folder** access for Ride to read the log. Optionally grant Ride **Accessibility** in System Settings → Privacy & Security so it can try the exact English **Let’s Go** button in the new launcher’s focused window. You can leave Accessibility off and press it yourself. If Ride cannot read or recognize the log, wait ~25 seconds after pairing in Zwift, quit Zwift, then watch for the input test in Ride. To pair entirely outside Ride, quit Ride first.

**Automatically at startup when due** is off by default. With Clicks enabled it tries once per Ride launch, starting 20 hours after the last activation Ride observed or when none has been observed. Manual completion, cancellation and timeout leave the schedule unchanged. Ride keeps the observation time locally and never stores log text.

## Build from Source

Requires macOS 14+ and Swift 6 / Xcode command-line tools.

```bash
# Build, package build/Ride.app, and launch
./scripts/run.sh

# Run the test suite (parallel tests, then timing tests alone; see --help)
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
