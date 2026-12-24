import AppKit
import XCTest
@testable import Ride
@testable import RideWorld

final class AppUpdaterTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ride-updater-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            // Ensure any chmod'd read-only dirs can be cleaned up cleanly.
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempRoot.path)
            if let enumerator = FileManager.default.enumerator(at: tempRoot, includingPropertiesForKeys: nil) {
                for case let url as URL in enumerator {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                }
            }
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - Version Comparison & Equality

    func testAppVersionSemanticAndBuildOrderingAndEquality() {
        XCTAssertLessThan(AppVersion(shortVersion: "0.1.0", build: 1), AppVersion(shortVersion: "0.2.0", build: 1))
        XCTAssertLessThan(AppVersion(shortVersion: "0.2.0", build: 10), AppVersion(shortVersion: "0.10.0", build: 1))
        XCTAssertLessThan(AppVersion(shortVersion: "0.1.0", build: 1), AppVersion(shortVersion: "0.1.0", build: 2))
        XCTAssertLessThan(AppVersion(shortVersion: "0.1.9", build: 99), AppVersion(shortVersion: "0.2.0", build: 1))

        // == and < must agree for normalized trailing-zero versions
        let v10 = AppVersion(shortVersion: "1.0", build: 5)
        let v100 = AppVersion(shortVersion: "1.0.0", build: 5)
        XCTAssertEqual(v10, v100)
        XCTAssertFalse(v10 < v100)
        XCTAssertFalse(v100 < v10)
    }

    // MARK: - Manifest Parsing & Validation

    func testDecodeValidManifestAndOSCompatibility() throws {
        let hash = String(repeating: "a", count: 64)
        let json = """
        {
          "schemaVersion": 1,
          "version": "0.2.0",
          "build": 42,
          "gitCommit": "bd659e9",
          "publishedAt": "2026-12-10T18:30:00Z",
          "archiveFile": "Ride-0.2.0-b42.zip",
          "sha256": "\(hash)",
          "sizeBytes": 14820192,
          "minimumOSVersion": "14.2",
          "notes": "- Faster clouds\\n- Better shadows"
        }
        """
        let manifest = try AppUpdaterCore.decodeManifest(from: Data(json.utf8))
        XCTAssertEqual(manifest.version, "0.2.0")
        XCTAssertEqual(manifest.build, 42)
        XCTAssertEqual(manifest.gitCommit, "bd659e9")
        XCTAssertEqual(manifest.archiveFile, "Ride-0.2.0-b42.zip")
        XCTAssertNotNil(manifest.publishedAt)
        XCTAssertEqual(manifest.notes, "- Faster clouds\n- Better shadows")

        XCTAssertTrue(manifest.isCompatible(with: OperatingSystemVersion(majorVersion: 14, minorVersion: 2, patchVersion: 0)))
        XCTAssertTrue(manifest.isCompatible(with: OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)))
        XCTAssertFalse(manifest.isCompatible(with: OperatingSystemVersion(majorVersion: 14, minorVersion: 1, patchVersion: 9)))
        XCTAssertFalse(manifest.isCompatible(with: OperatingSystemVersion(majorVersion: 13, minorVersion: 6, patchVersion: 0)))
    }

    func testRejectUnsafeArchiveFileAndInvalidFields() {
        let validHash = String(repeating: "f", count: 64)

        let badArchives = ["../Ride.zip", "sub/Ride.zip", ".hidden.zip", "Ride.app", ""]
        for archive in badArchives {
            let json = """
            {"schemaVersion":1,"version":"0.2.0","build":2,"archiveFile":"\(archive)","sha256":"\(validHash)"}
            """
            XCTAssertThrowsError(try AppUpdaterCore.decodeManifest(from: Data(json.utf8)), "Should reject \(archive)")
        }

        let badVersions = ["", "0..2", "0.2.", "v0.2.0"]
        for ver in badVersions {
            let json = """
            {"schemaVersion":1,"version":"\(ver)","build":2,"archiveFile":"Ride.zip","sha256":"\(validHash)"}
            """
            XCTAssertThrowsError(try AppUpdaterCore.decodeManifest(from: Data(json.utf8)), "Should reject version \(ver)")
        }

        let badHashJSON = """
        {"schemaVersion":1,"version":"0.2.0","build":2,"archiveFile":"Ride.zip","sha256":"not-a-hash"}
        """
        XCTAssertThrowsError(try AppUpdaterCore.decodeManifest(from: Data(badHashJSON.utf8)))

        let badSchemaJSON = """
        {"schemaVersion":2,"version":"0.2.0","build":2,"archiveFile":"Ride.zip","sha256":"\(validHash)"}
        """
        XCTAssertThrowsError(try AppUpdaterCore.decodeManifest(from: Data(badSchemaJSON.utf8)))
    }

    // MARK: - SHA-256

    func testSHA256MatchesKnownDigest() throws {
        let fileURL = tempRoot.appendingPathComponent("sample.txt")
        try Data("hello ride".utf8).write(to: fileURL)
        let digest = try AppUpdaterCore.sha256Hex(of: fileURL)
        // SHA-256("hello ride") verified with `printf 'hello ride' | shasum -a 256`
        XCTAssertEqual(digest, "ab21bb31167dc913b57e271d805207ba66f0696b28e35597448acc7f1dfbabb6")

        let emptyURL = tempRoot.appendingPathComponent("empty.bin")
        try Data().write(to: emptyURL)
        XCTAssertEqual(
            try AppUpdaterCore.sha256Hex(of: emptyURL),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
    }

    // MARK: - Manifest Inspection

    func testInspectManifestDetectsMissingUpdateUpToDateAndIncompatibleOS() async throws {
        let missingDir = tempRoot.appendingPathComponent("does-not-exist", isDirectory: true)
        do {
            _ = try await AppUpdaterCore.inspectManifest(
                in: missingDir,
                currentVersion: AppVersion(shortVersion: "0.1.0", build: 1)
            )
            XCTFail("Expected releasesFolderMissing error")
        } catch let err as AppUpdaterError {
            guard case .releasesFolderMissing = err else {
                return XCTFail("Unexpected error: \(err)")
            }
        }

        let releasesDir = tempRoot.appendingPathComponent("RideReleases", isDirectory: true)
        try FileManager.default.createDirectory(at: releasesDir, withIntermediateDirectories: true)

        do {
            _ = try await AppUpdaterCore.inspectManifest(
                in: releasesDir,
                currentVersion: AppVersion(shortVersion: "0.1.0", build: 1)
            )
            XCTFail("Expected manifestMissing error")
        } catch let err as AppUpdaterError {
            guard case .manifestMissing = err else {
                return XCTFail("Unexpected error: \(err)")
            }
        }

        let manifestJSON = """
        {
          "schemaVersion": 1,
          "version": "0.2.0",
          "build": 5,
          "archiveFile": "Ride-0.2.0-b5.zip",
          "sha256": "\(String(repeating: "1", count: 64))",
          "minimumOSVersion": "15.0"
        }
        """
        try Data(manifestJSON.utf8).write(to: releasesDir.appendingPathComponent("latest.json"))

        let newer = try await AppUpdaterCore.inspectManifest(
            in: releasesDir,
            currentVersion: AppVersion(shortVersion: "0.1.0", build: 4),
            currentOSVersion: OperatingSystemVersion(majorVersion: 15, minorVersion: 1, patchVersion: 0)
        )
        guard case .updateAvailable(let manifest) = newer else {
            return XCTFail("Expected updateAvailable")
        }
        XCTAssertEqual(manifest.version, "0.2.0")
        XCTAssertEqual(manifest.build, 5)

        do {
            _ = try await AppUpdaterCore.inspectManifest(
                in: releasesDir,
                currentVersion: AppVersion(shortVersion: "0.1.0", build: 4),
                currentOSVersion: OperatingSystemVersion(majorVersion: 14, minorVersion: 6, patchVersion: 0)
            )
            XCTFail("Expected incompatibleOS error")
        } catch let err as AppUpdaterError {
            XCTAssertEqual(err, .incompatibleOS(required: "15.0"))
        }

        let same = try await AppUpdaterCore.inspectManifest(
            in: releasesDir,
            currentVersion: AppVersion(shortVersion: "0.2.0", build: 5),
            currentOSVersion: OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)
        )
        guard case .upToDate = same else {
            return XCTFail("Expected upToDate")
        }
    }

    // MARK: - End-to-End Staging, Checksum Verification & Swap (Including Paths With Spaces/Quotes)

    func testStageVerifiedUpdateAndSwapWithSpacesAndQuotesInPaths() async throws {
        let appsDir = tempRoot.appendingPathComponent("My Applications' Folder", isDirectory: true)
        let releasesDir = tempRoot.appendingPathComponent("Mobile Documents/Ride Releases", isDirectory: true)
        let sourceBuildDir = tempRoot.appendingPathComponent("Source Build", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: releasesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sourceBuildDir, withIntermediateDirectories: true)

        let installedApp = appsDir.appendingPathComponent("Ride.app", isDirectory: true)
        try createFakeRideApp(at: installedApp, version: "0.1.0", build: 1, marker: "old-binary")

        let newApp = sourceBuildDir.appendingPathComponent("Ride.app", isDirectory: true)
        try createFakeRideApp(at: newApp, version: "0.2.0", build: 2, marker: "new-binary")

        let archiveName = "Ride-0.2.0-b2.zip"
        let archiveURL = releasesDir.appendingPathComponent(archiveName)
        try runDittoZip(sourceApp: newApp, destinationZip: archiveURL)

        let realHash = try AppUpdaterCore.sha256Hex(of: archiveURL)

        // 1. Wrong checksum must fail cleanly and leave no staging directories behind
        let badManifest = makeManifest(version: "0.2.0", build: 2, archiveFile: archiveName, sha256: String(repeating: "0", count: 64))
        do {
            _ = try await AppUpdaterCore.stageVerifiedUpdate(
                manifest: badManifest,
                releasesDirectory: releasesDir,
                targetAppURL: installedApp
            )
            XCTFail("Expected checksumMismatch")
        } catch let err as AppUpdaterError {
            guard case .checksumMismatch = err else {
                return XCTFail("Unexpected error: \(err)")
            }
        }
        let leftoverAfterBadHash = try FileManager.default.contentsOfDirectory(atPath: appsDir.path)
            .filter { $0.hasPrefix(AppUpdaterCore.stagingDirectoryPrefix) }
        XCTAssertTrue(leftoverAfterBadHash.isEmpty, "Failed staging should leave no sibling staging dirs")

        // 2. Valid manifest stages and swaps cleanly
        let goodManifest = makeManifest(version: "0.2.0", build: 2, archiveFile: archiveName, sha256: realHash)
        let staged = try await AppUpdaterCore.stageVerifiedUpdate(
            manifest: goodManifest,
            releasesDirectory: releasesDir,
            targetAppURL: installedApp
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.stagedAppURL.path))

        let helper = try AppUpdaterCore.launchSwapHelper(for: staged, waitForPID: 0, relaunch: false)
        helper.waitUntilExit()
        XCTAssertEqual(helper.terminationStatus, 0)

        let markerStr = try String(contentsOf: installedApp.appendingPathComponent("Contents/MacOS/Ride"), encoding: .utf8)
        XCTAssertTrue(markerStr.contains("new-binary"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.stagingRootURL.path))
    }

    // MARK: - Swap Failure & Safety Paths

    func testSwapScriptAbortsWithoutSwappingIfPIDStaysAlive() async throws {
        let appsDir = tempRoot.appendingPathComponent("AppsAlivePID", isDirectory: true)
        let releasesDir = tempRoot.appendingPathComponent("ReleasesAlivePID", isDirectory: true)
        let sourceBuildDir = tempRoot.appendingPathComponent("SourceAlivePID", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: releasesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sourceBuildDir, withIntermediateDirectories: true)

        let installedApp = appsDir.appendingPathComponent("Ride.app", isDirectory: true)
        try createFakeRideApp(at: installedApp, version: "0.1.0", build: 1, marker: "still-running-old")

        let newApp = sourceBuildDir.appendingPathComponent("Ride.app", isDirectory: true)
        try createFakeRideApp(at: newApp, version: "0.2.0", build: 2, marker: "new-version")

        let archiveURL = releasesDir.appendingPathComponent("Ride-0.2.0-b2.zip")
        try runDittoZip(sourceApp: newApp, destinationZip: archiveURL)
        let hash = try AppUpdaterCore.sha256Hex(of: archiveURL)

        let staged = try await AppUpdaterCore.stageVerifiedUpdate(
            manifest: makeManifest(version: "0.2.0", build: 2, archiveFile: "Ride-0.2.0-b2.zip", sha256: hash),
            releasesDirectory: releasesDir,
            targetAppURL: installedApp
        )

        // Pass our own live PID with a tiny 0.2s wait timeout; swap must abort without replacing Ride.app.
        let helper = try AppUpdaterCore.launchSwapHelper(
            for: staged,
            waitForPID: ProcessInfo.processInfo.processIdentifier,
            relaunch: false,
            waitTimeoutTenths: 2
        )
        helper.waitUntilExit()
        XCTAssertNotEqual(helper.terminationStatus, 0)

        let markerStr = try String(contentsOf: installedApp.appendingPathComponent("Contents/MacOS/Ride"), encoding: .utf8)
        XCTAssertTrue(markerStr.contains("still-running-old"), "Running app must not be overwritten when PID did not exit")
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.stagingRootURL.path), "Staging dir must be cleaned up on abort")
    }

    func testSwapScriptPreservesOriginalAppAndCleansUpWhenStagedAppMissing() throws {
        let appsDir = tempRoot.appendingPathComponent("AppsMissingStaged", isDirectory: true)
        let stagingRoot = appsDir.appendingPathComponent("\(AppUpdaterCore.stagingDirectoryPrefix)test", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        let installedApp = appsDir.appendingPathComponent("Ride.app", isDirectory: true)
        try createFakeRideApp(at: installedApp, version: "0.1.0", build: 1, marker: "keep-intact")

        let missingStagedApp = stagingRoot.appendingPathComponent("Ride.app", isDirectory: true)
        let staged = StagedAppUpdate(
            targetAppURL: installedApp,
            stagedAppURL: missingStagedApp,
            stagingRootURL: stagingRoot
        )

        let helper = try AppUpdaterCore.launchSwapHelper(for: staged, waitForPID: 0, relaunch: false)
        helper.waitUntilExit()
        XCTAssertNotEqual(helper.terminationStatus, 0)

        let markerStr = try String(contentsOf: installedApp.appendingPathComponent("Contents/MacOS/Ride"), encoding: .utf8)
        XCTAssertTrue(markerStr.contains("keep-intact"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagingRoot.path))
    }

    // MARK: - Bundle & Error Validation Edge Cases

    func testBundleValidationRejectsBadBundleIDVersionBuildStructureAndExecutable() async throws {
        let appsDir = tempRoot.appendingPathComponent("AppsValidation", isDirectory: true)
        let releasesDir = tempRoot.appendingPathComponent("ReleasesValidation", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: releasesDir, withIntermediateDirectories: true)

        let installedApp = appsDir.appendingPathComponent("Ride.app", isDirectory: true)
        try createFakeRideApp(at: installedApp, version: "0.1.0", build: 1, marker: "old")

        // Missing archive
        do {
            _ = try await AppUpdaterCore.stageVerifiedUpdate(
                manifest: makeManifest(version: "0.2.0", build: 2, archiveFile: "missing.zip", sha256: String(repeating: "a", count: 64)),
                releasesDirectory: releasesDir,
                targetAppURL: installedApp
            )
            XCTFail("Expected archiveMissing")
        } catch let err as AppUpdaterError {
            XCTAssertEqual(err, .archiveMissing(fileName: "missing.zip"))
        }

        // Case 1: wrong bundle ID
        try await assertInvalidBundle(
            caseName: "bad-bundle-id",
            installedApp: installedApp,
            releasesDir: releasesDir,
            expectedVersion: "0.2.0",
            expectedBuild: 2,
            makeApp: { dir in
                try createFakeRideApp(at: dir.appendingPathComponent("Ride.app"), bundleID: "com.other.spoof", version: "0.2.0", build: 2, marker: "x")
            }
        )

        // Case 2: version mismatch
        try await assertInvalidBundle(
            caseName: "bad-version",
            installedApp: installedApp,
            releasesDir: releasesDir,
            expectedVersion: "0.2.0",
            expectedBuild: 2,
            makeApp: { dir in
                try createFakeRideApp(at: dir.appendingPathComponent("Ride.app"), version: "0.9.9", build: 2, marker: "x")
            }
        )

        // Case 3: build mismatch
        try await assertInvalidBundle(
            caseName: "bad-build",
            installedApp: installedApp,
            releasesDir: releasesDir,
            expectedVersion: "0.2.0",
            expectedBuild: 2,
            makeApp: { dir in
                try createFakeRideApp(at: dir.appendingPathComponent("Ride.app"), version: "0.2.0", build: 99, marker: "x")
            }
        )

        // Case 4: non-executable binary
        try await assertInvalidBundle(
            caseName: "non-exec",
            installedApp: installedApp,
            releasesDir: releasesDir,
            expectedVersion: "0.2.0",
            expectedBuild: 2,
            makeApp: { dir in
                let app = dir.appendingPathComponent("Ride.app")
                try createFakeRideApp(at: app, version: "0.2.0", build: 2, marker: "x", executablePermissions: 0o644)
            }
        )

        // Case 5: archive missing Ride.app at root
        try await assertInvalidBundle(
            caseName: "wrong-root",
            installedApp: installedApp,
            releasesDir: releasesDir,
            expectedVersion: "0.2.0",
            expectedBuild: 2,
            makeApp: { dir in
                try createFakeRideApp(at: dir.appendingPathComponent("NotRide.app"), version: "0.2.0", build: 2, marker: "x")
            },
            zipEntryName: "NotRide.app"
        )
    }

    func testUnwritableDestinationIsRejected() async throws {
        let lockedDir = tempRoot.appendingPathComponent("ReadOnlyApps", isDirectory: true)
        let releasesDir = tempRoot.appendingPathComponent("ReleasesRO", isDirectory: true)
        try FileManager.default.createDirectory(at: lockedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: releasesDir, withIntermediateDirectories: true)

        let installedApp = lockedDir.appendingPathComponent("Ride.app", isDirectory: true)
        try createFakeRideApp(at: installedApp, version: "0.1.0", build: 1, marker: "old")

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: lockedDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedDir.path)
        }

        do {
            _ = try await AppUpdaterCore.stageVerifiedUpdate(
                manifest: makeManifest(version: "0.2.0", build: 2, archiveFile: "Ride.zip", sha256: String(repeating: "a", count: 64)),
                releasesDirectory: releasesDir,
                targetAppURL: installedApp
            )
            XCTFail("Expected installDestinationNotWritable")
        } catch let err as AppUpdaterError {
            guard case .installDestinationNotWritable = err else {
                return XCTFail("Unexpected error: \(err)")
            }
        }
    }

    func testCleanupStaleStagingDirectoriesRemovesOnlyUpdateDirs() throws {
        let appsDir = tempRoot.appendingPathComponent("CleanupApps", isDirectory: true)
        let installedApp = appsDir.appendingPathComponent("Ride.app", isDirectory: true)
        try createFakeRideApp(at: installedApp, version: "0.1.0", build: 1, marker: "keep")

        let stale1 = appsDir.appendingPathComponent("\(AppUpdaterCore.stagingDirectoryPrefix)111", isDirectory: true)
        let stale2 = appsDir.appendingPathComponent("\(AppUpdaterCore.stagingDirectoryPrefix)222", isDirectory: true)
        let otherDir = appsDir.appendingPathComponent("OtherApp.app", isDirectory: true)
        try FileManager.default.createDirectory(at: stale1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stale2, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherDir, withIntermediateDirectories: true)

        AppUpdaterCore.cleanupStaleStagingDirectories(nextTo: installedApp)

        XCTAssertFalse(FileManager.default.fileExists(atPath: stale1.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale2.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: installedApp.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: otherDir.path))
    }

    // MARK: - AppUpdater Controller State Machine & Persistence

    @MainActor
    func testAppUpdaterStateTransitionsAndPersistence() async throws {
        let suiteName = "com.ride.tests.updater.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let emptyReleasesDir = tempRoot.appendingPathComponent("EmptyReleases", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyReleasesDir, withIntermediateDirectories: true)

        let updater = AppUpdater(userDefaults: defaults)
        XCTAssertTrue(updater.autoCheckOnLaunch)
        updater.autoCheckOnLaunch = false
        XCTAssertFalse(defaults.bool(forKey: "ride.updater.autoCheckOnLaunch"))

        updater.setCustomReleasesFolder(emptyReleasesDir)
        XCTAssertEqual(updater.customReleasesFolderPath, emptyReleasesDir.standardizedFileURL.path)

        // Reload in a second instance to confirm persistence
        let reloaded = AppUpdater(userDefaults: defaults)
        XCTAssertFalse(reloaded.autoCheckOnLaunch)
        XCTAssertEqual(reloaded.customReleasesFolderPath, emptyReleasesDir.standardizedFileURL.path)

        // Background check with missing manifest stays quiet (.idle)
        await reloaded.runCheckNow(userInitiated: false)
        XCTAssertEqual(reloaded.state, .idle)

        // User-initiated check with missing manifest reports .failed
        await reloaded.runCheckNow(userInitiated: true)
        guard case .failed = reloaded.state else {
            return XCTFail("Expected .failed on user-initiated check with missing manifest, got \(reloaded.state)")
        }

        // Write a newer manifest and verify transition to .updateAvailable
        let manifestJSON = """
        {
          "schemaVersion": 1,
          "version": "99.0.0",
          "build": 1,
          "archiveFile": "Ride-99.0.0-b1.zip",
          "sha256": "\(String(repeating: "b", count: 64))"
        }
        """
        try Data(manifestJSON.utf8).write(to: emptyReleasesDir.appendingPathComponent("latest.json"))

        await reloaded.runCheckNow(userInitiated: true)
        guard case .updateAvailable(let manifest) = reloaded.state else {
            return XCTFail("Expected .updateAvailable, got \(reloaded.state)")
        }
        XCTAssertEqual(manifest.version, "99.0.0")
    }

    @MainActor
    func testSwapScriptIgnoresHUPAndDismissAttachedSheetsClearsModalSheet() throws {
        let scriptURL = tempRoot.appendingPathComponent("apply-update.sh")
        try AppUpdaterCore.writeSwapAndRelaunchScript(at: scriptURL)
        let contents = try String(contentsOf: scriptURL, encoding: .utf8)
        XCTAssertTrue(contents.contains("trap '' HUP"), "Swap helper must ignore SIGHUP when parent app exits")

        // Verify dismissAttachedSheets ends an attached sheet cleanly so NSApp.terminate isn't blocked.
        _ = NSApplication.shared
        let parent = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        var completionCalled = false
        parent.beginSheet(sheet) { _ in
            completionCalled = true
        }
        XCTAssertFalse(parent.sheets.isEmpty, "Sheet should be attached to parent window")

        AppUpdater.dismissAttachedSheets(in: [parent])
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(parent.sheets.isEmpty || completionCalled, "Attached sheet must be ended before terminating for update")
    }

    // MARK: - Helpers

    private func makeManifest(version: String, build: Int, archiveFile: String, sha256: String) -> AppReleaseManifest {
        AppReleaseManifest(
            schemaVersion: 1,
            version: version,
            build: build,
            gitCommit: "abc1234",
            publishedAt: Date(),
            archiveFile: archiveFile,
            sha256: sha256,
            sizeBytes: nil,
            minimumOSVersion: "14.0",
            notes: "test"
        )
    }

    private func assertInvalidBundle(
        caseName: String,
        installedApp: URL,
        releasesDir: URL,
        expectedVersion: String,
        expectedBuild: Int,
        makeApp: (URL) throws -> Void,
        zipEntryName: String = "Ride.app"
    ) async throws {
        let srcDir = tempRoot.appendingPathComponent("src-\(caseName)", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try makeApp(srcDir)

        let archiveName = "Ride-\(caseName).zip"
        let archiveURL = releasesDir.appendingPathComponent(archiveName)
        try runDittoZip(sourceApp: srcDir.appendingPathComponent(zipEntryName), destinationZip: archiveURL)
        let hash = try AppUpdaterCore.sha256Hex(of: archiveURL)

        let manifest = makeManifest(version: expectedVersion, build: expectedBuild, archiveFile: archiveName, sha256: hash)
        do {
            _ = try await AppUpdaterCore.stageVerifiedUpdate(
                manifest: manifest,
                releasesDirectory: releasesDir,
                targetAppURL: installedApp
            )
            XCTFail("Expected invalidAppBundle for \(caseName)")
        } catch let err as AppUpdaterError {
            guard case .invalidAppBundle = err else {
                return XCTFail("Unexpected error for \(caseName): \(err)")
            }
        }
    }

    private func createFakeRideApp(
        at appURL: URL,
        bundleID: String = AppUpdaterCore.expectedBundleIdentifier,
        version: String,
        build: Int,
        marker: String,
        executablePermissions: Int = 0o755,
        minimumSystemVersion: String? = nil
    ) throws {
        let fm = FileManager.default
        let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)

        let execURL = macOSDir.appendingPathComponent("Ride")
        try "#!/bin/sh\necho \(marker)\n".write(to: execURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: executablePermissions], ofItemAtPath: execURL.path)

        let minOSEntry: String
        if let minimumSystemVersion {
            minOSEntry = "\n    <key>LSMinimumSystemVersion</key>\n    <string>\(minimumSystemVersion)</string>"
        } else {
            minOSEntry = ""
        }

        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CFBundleExecutable</key>
            <string>Ride</string>
            <key>CFBundleIdentifier</key>
            <string>\(bundleID)</string>
            <key>CFBundleName</key>
            <string>Ride</string>
            <key>CFBundleShortVersionString</key>
            <string>\(version)</string>
            <key>CFBundleVersion</key>
            <string>\(build)</string>\(minOSEntry)
        </dict>
        </plist>
        """
        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
        try plist.write(to: infoURL, atomically: true, encoding: .utf8)
    }

    private func runDittoZip(sourceApp: URL, destinationZip: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", sourceApp.path, destinationZip.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    // MARK: - GitHub Releases Updater Tests

    func testGitHubReleaseManifestParsingAndURLValidation() throws {
        let validHash = String(repeating: "a1", count: 32)
        let releaseJSON = """
        {
          "tag_name": "v0.2.0",
          "name": "Ride v0.2.0",
          "html_url": "https://github.com/mhcoffin/ride/releases/tag/v0.2.0",
          "published_at": "2026-12-15T18:30:00Z",
          "draft": false,
          "prerelease": false,
          "body": "### Ride v0.2.0\\n\\n**Build:** 42 (`deadbeef`)\\nRequires macOS 14.0+\\n\\n```\\n\(validHash)  Ride-0.2.0-macos-arm64.zip\\n```",
          "assets": [
            {
              "name": "Ride-0.2.0-macos-arm64.zip",
              "size": 12345678,
              "browser_download_url": "https://github.com/mhcoffin/ride/releases/download/v0.2.0/Ride-0.2.0-macos-arm64.zip"
            },
            {
              "name": "Ride-0.2.0-macos-arm64.zip.sha256",
              "size": 96,
              "browser_download_url": "https://github.com/mhcoffin/ride/releases/download/v0.2.0/Ride-0.2.0-macos-arm64.zip.sha256"
            }
          ]
        }
        """.data(using: .utf8)!

        let manifest = try AppUpdaterCore.parseGitHubReleaseManifest(from: releaseJSON)
        XCTAssertEqual(manifest.version, "0.2.0")
        XCTAssertEqual(manifest.build, 42)
        XCTAssertTrue(manifest.hasExplicitBuild)
        XCTAssertEqual(manifest.gitCommit, "deadbeef")
        XCTAssertEqual(manifest.minimumOSVersion, "14.0")
        XCTAssertEqual(manifest.archiveFile, "Ride-0.2.0-macos-arm64.zip")
        XCTAssertEqual(manifest.sha256, validHash)
        XCTAssertEqual(manifest.downloadURL?.absoluteString, "https://github.com/mhcoffin/ride/releases/download/v0.2.0/Ride-0.2.0-macos-arm64.zip")
        XCTAssertEqual(manifest.releasePageURL?.absoluteString, "https://github.com/mhcoffin/ride/releases/tag/v0.2.0")

        // Intel host must reject an arm64-only release instead of installing an unusable binary
        XCTAssertThrowsError(try AppUpdaterCore.parseGitHubReleaseManifest(from: releaseJSON, hostArchitecture: "x86_64")) { err in
            guard case AppUpdaterError.invalidManifest = err else {
                return XCTFail("Expected invalidManifest for Intel host on arm64-only release, got \(err)")
            }
        }
        XCTAssertNil(AppUpdaterCore.extractGitHubSHA256AssetURL(from: releaseJSON, hostArchitecture: "x86_64"))

        // Intel host accepts a universal macOS release asset
        let universalJSON = """
        {
          "tag_name": "v0.2.1",
          "body": "\(validHash)  Ride-0.2.1-macos-universal.zip",
          "assets": [
            {
              "name": "Ride-0.2.1-macos-universal.zip",
              "browser_download_url": "https://github.com/mhcoffin/ride/releases/download/v0.2.1/Ride-0.2.1-macos-universal.zip"
            }
          ]
        }
        """.data(using: .utf8)!
        let universalManifest = try AppUpdaterCore.parseGitHubReleaseManifest(from: universalJSON, hostArchitecture: "x86_64")
        XCTAssertEqual(universalManifest.archiveFile, "Ride-0.2.1-macos-universal.zip")

        // Companion .sha256 asset fallback + omitted Build line + body hashes for OTHER files must not match!
        let otherHash = String(repeating: "b2", count: 32)
        let noInlineHashJSON = """
        {
          "tag_name": "v0.3.0",
          "body": "\(otherHash)  Other.zip\\n\(otherHash)  Ride-0.3.0-macos-arm64.zip.sha256\\nBug fixes and improvements",
          "assets": [
            {
              "name": "Ride-0.3.0-macos-arm64.zip",
              "size": 99999,
              "browser_download_url": "https://github.com/mhcoffin/ride/releases/download/v0.3.0/Ride-0.3.0-macos-arm64.zip"
            },
            {
              "name": "Ride-0.3.0-macos-arm64.zip.sha256",
              "size": 96,
              "browser_download_url": "https://github.com/mhcoffin/ride/releases/download/v0.3.0/Ride-0.3.0-macos-arm64.zip.sha256"
            }
          ]
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try AppUpdaterCore.parseGitHubReleaseManifest(from: noInlineHashJSON)) { err in
            guard case AppUpdaterError.invalidManifest = err else {
                return XCTFail("Other-asset hashes in body must be ignored, got \(err)")
            }
        }
        XCTAssertEqual(
            AppUpdaterCore.extractGitHubSHA256AssetURL(from: noInlineHashJSON)?.absoluteString,
            "https://github.com/mhcoffin/ride/releases/download/v0.3.0/Ride-0.3.0-macos-arm64.zip.sha256"
        )
        let fromCompanion = try AppUpdaterCore.parseGitHubReleaseManifest(
            from: noInlineHashJSON,
            sha256AssetText: "\(validHash)  Ride-0.3.0-macos-arm64.zip\n"
        )
        XCTAssertEqual(fromCompanion.version, "0.3.0")
        XCTAssertFalse(fromCompanion.hasExplicitBuild)
        XCTAssertEqual(fromCompanion.displayVersionLabel, "v0.3.0")
        XCTAssertEqual(fromCompanion.sha256, validHash)

        // Bare 64-hex digest is accepted in companion .sha256 asset, but rejected if followed by another filename
        let bareCompanion = try AppUpdaterCore.parseGitHubReleaseManifest(
            from: noInlineHashJSON,
            sha256AssetText: "\(validHash)\n"
        )
        XCTAssertEqual(bareCompanion.sha256, validHash)
        XCTAssertThrowsError(try AppUpdaterCore.parseGitHubReleaseManifest(
            from: noInlineHashJSON,
            sha256AssetText: "\(otherHash)  Other.zip\n"
        ))

        // Local latest.json must ignore injected remote-only fields (downloadURL, releasePageURL, buildSpecified)
        let injectedLocalJSON = """
        {
          "schemaVersion": 1,
          "version": "0.5.0",
          "build": 50,
          "archiveFile": "Ride-0.5.0.zip",
          "sha256": "\(validHash)",
          "downloadURL": "https://github.com/attacker/repo/releases/download/v0.5.0/Ride.zip",
          "releasePageURL": "file:///System/Applications/Calculator.app",
          "buildSpecified": false
        }
        """.data(using: .utf8)!
        let decodedLocal = try AppUpdaterCore.decodeManifest(from: injectedLocalJSON)
        XCTAssertNil(decodedLocal.downloadURL)
        XCTAssertNil(decodedLocal.releasePageURL)
        XCTAssertTrue(decodedLocal.hasExplicitBuild)

        // Untrusted remote URL rejection
        XCTAssertTrue(AppUpdaterCore.isAllowedRemoteDownloadURL(URL(string: "https://github.com/mhcoffin/ride/releases/download/v0.2.0/Ride.zip")!))
        XCTAssertTrue(AppUpdaterCore.isAllowedRemoteDownloadURL(URL(string: "https://objects.githubusercontent.com/github-production-release-asset/foo.zip")!))
        XCTAssertFalse(AppUpdaterCore.isAllowedRemoteDownloadURL(URL(string: "http://github.com/mhcoffin/ride/releases/download/v0.2.0/Ride.zip")!))
        XCTAssertFalse(AppUpdaterCore.isAllowedRemoteDownloadURL(URL(string: "https://evil.example.com/Ride.zip")!))

        let badURLJSON = """
        {
          "tag_name": "v0.4.0",
          "body": "\(validHash)  Ride-0.4.0-macos-arm64.zip",
          "assets": [
            {
              "name": "Ride-0.4.0-macos-arm64.zip",
              "browser_download_url": "https://evil.example.com/Ride-0.4.0-macos-arm64.zip"
            }
          ]
        }
        """.data(using: .utf8)!
        XCTAssertThrowsError(try AppUpdaterCore.parseGitHubReleaseManifest(from: badURLJSON)) { err in
            guard case AppUpdaterError.invalidDownloadURL = err else {
                return XCTFail("Expected invalidDownloadURL, got \(err)")
            }
        }

        // User-facing errors must never reference personal Mac Studio publish workflow
        XCTAssertFalse((AppUpdaterError.manifestMissing(path: "/tmp/latest.json").errorDescription ?? "").contains("Mac Studio"))
        XCTAssertFalse((AppUpdaterError.noPublishedRelease.errorDescription ?? "").contains("Mac Studio"))
    }

    @MainActor
    func testGitHubReleaseMockedCheckAndRemoteStaging() async throws {
        let tmp = tempRoot.appendingPathComponent("github-remote-stage", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let installedApp = tmp.appendingPathComponent("Ride.app", isDirectory: true)
        try createFakeRideApp(at: installedApp, version: "0.1.0", build: 10, marker: "v10")

        let sourceDir = tmp.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        let newApp = sourceDir.appendingPathComponent("Ride.app", isDirectory: true)
        try createFakeRideApp(at: newApp, version: "0.2.0", build: 15, marker: "v15")

        let zipURL = tmp.appendingPathComponent("Ride-0.2.0-macos-arm64.zip")
        try runDittoZip(sourceApp: newApp, destinationZip: zipURL)
        let zipData = try Data(contentsOf: zipURL)
        let zipHash = try AppUpdaterCore.sha256Hex(of: zipURL)

        let apiURL = URL(string: "https://api.github.com/repos/mhcoffin/ride/releases/latest")!
        let assetURL = URL(string: "https://github.com/mhcoffin/ride/releases/download/v0.2.0/Ride-0.2.0-macos-arm64.zip")!
        let shaURL = URL(string: "https://github.com/mhcoffin/ride/releases/download/v0.2.0/Ride-0.2.0-macos-arm64.zip.sha256")!

        let releaseJSON = """
        {
          "tag_name": "v0.2.0",
          "html_url": "https://github.com/mhcoffin/ride/releases/tag/v0.2.0",
          "published_at": "2026-12-15T19:00:00Z",
          "body": "**Build:** 15 (`cafebabe`)\\n\\nPublic release",
          "assets": [
            {
              "name": "Ride-0.2.0-macos-arm64.zip",
              "size": \(zipData.count),
              "browser_download_url": "\(assetURL.absoluteString)"
            },
            {
              "name": "Ride-0.2.0-macos-arm64.zip.sha256",
              "size": 96,
              "browser_download_url": "\(shaURL.absoluteString)"
            }
          ]
        }
        """.data(using: .utf8)!
        let shaTextData = "\(zipHash)  Ride-0.2.0-macos-arm64.zip\n".data(using: .utf8)!

        let session = MockUpdaterURLProtocol.makeSession { request in
            guard let url = request.url else {
                return .response(statusCode: 400, data: Data())
            }
            if url == apiURL {
                return .response(statusCode: 200, data: releaseJSON)
            } else if url == shaURL {
                return .response(statusCode: 200, data: shaTextData)
            } else if url == assetURL {
                let redirectURL = URL(string: "https://release-assets.githubusercontent.com/Ride-0.2.0-macos-arm64.zip")!
                return .redirect(to: redirectURL)
            } else if url.host == "release-assets.githubusercontent.com" {
                return .response(statusCode: 200, data: zipData)
            }
            return .response(statusCode: 404, data: Data())
        }
        defer { MockUpdaterURLProtocol.clearHandler() }

        let suiteName = "com.ride.tests.github-updater.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let installedBundle = try XCTUnwrap(Bundle(url: installedApp))
        let updater = AppUpdater(
            bundle: installedBundle,
            userDefaults: defaults,
            urlSession: session,
            gitHubLatestReleaseURL: apiURL,
            terminateHandler: {}
        )
        XCTAssertTrue(updater.isUsingGitHubReleases)
        XCTAssertTrue(updater.displayReleasesPath.contains("GitHub Releases"))

        await updater.runCheckNow(userInitiated: true)
        guard case .updateAvailable(let manifest) = updater.state else {
            return XCTFail("Expected .updateAvailable from GitHub Releases, got \(updater.state)")
        }
        XCTAssertEqual(manifest.version, "0.2.0")
        XCTAssertEqual(manifest.build, 15)
        XCTAssertEqual(manifest.sha256, zipHash)

        let staged = try await AppUpdaterCore.stageVerifiedRemoteUpdate(
            manifest: manifest,
            targetAppURL: installedApp,
            session: session
        )
        defer { try? FileManager.default.removeItem(at: staged.stagingRootURL) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.stagedAppURL.path))
        let stagedExec = try String(
            contentsOf: staged.stagedAppURL.appendingPathComponent("Contents/MacOS/Ride"),
            encoding: .utf8
        )
        XCTAssertTrue(stagedExec.contains("v15"))

        // 1. Remote checksum mismatch must be rejected
        let tamperedSession = MockUpdaterURLProtocol.makeSession { request in
            if request.url == assetURL {
                return .response(statusCode: 200, data: Data("corrupted-zip".utf8))
            }
            return .response(statusCode: 404, data: Data())
        }
        do {
            _ = try await AppUpdaterCore.stageVerifiedRemoteUpdate(
                manifest: manifest,
                targetAppURL: installedApp,
                session: tamperedSession
            )
            XCTFail("Expected checksumMismatch on tampered remote archive")
        } catch let err as AppUpdaterError {
            guard case .checksumMismatch = err else {
                return XCTFail("Expected checksumMismatch, got \(err)")
            }
        }

        // 2. HTTP 302 redirects to untrusted hosts must be blocked BEFORE following on API, .sha256, and .zip requests
        let evilURL = URL(string: "https://untrusted.invalid/payload")!
        let evilAPISession = MockUpdaterURLProtocol.makeSession { _ in .redirect(to: evilURL) }
        do {
            _ = try await AppUpdaterCore.inspectGitHubLatestRelease(
                apiURL: apiURL,
                currentVersion: AppVersion(shortVersion: "0.1.0", build: 10),
                session: evilAPISession
            )
            XCTFail("Expected invalidDownloadURL for untrusted API redirect")
        } catch let err as AppUpdaterError {
            guard case .invalidDownloadURL = err else {
                return XCTFail("Expected invalidDownloadURL, got \(err)")
            }
        }
        XCTAssertFalse(MockUpdaterURLProtocol.requestedURLs().contains(evilURL), "Untrusted API redirect must never be followed")

        let evilSHASession = MockUpdaterURLProtocol.makeSession { request in
            if request.url == apiURL {
                return .response(statusCode: 200, data: releaseJSON)
            }
            return .redirect(to: evilURL)
        }
        do {
            _ = try await AppUpdaterCore.inspectGitHubLatestRelease(
                apiURL: apiURL,
                currentVersion: AppVersion(shortVersion: "0.1.0", build: 10),
                session: evilSHASession
            )
            XCTFail("Expected invalidDownloadURL for untrusted .sha256 redirect")
        } catch let err as AppUpdaterError {
            guard case .invalidDownloadURL = err else {
                return XCTFail("Expected invalidDownloadURL, got \(err)")
            }
        }
        XCTAssertFalse(MockUpdaterURLProtocol.requestedURLs().contains(evilURL), "Untrusted .sha256 redirect must never be followed")

        let evilZipSession = MockUpdaterURLProtocol.makeSession { _ in .redirect(to: evilURL) }
        do {
            _ = try await AppUpdaterCore.stageVerifiedRemoteUpdate(
                manifest: manifest,
                targetAppURL: installedApp,
                session: evilZipSession
            )
            XCTFail("Expected invalidDownloadURL for untrusted archive redirect")
        } catch let err as AppUpdaterError {
            guard case .invalidDownloadURL = err else {
                return XCTFail("Expected invalidDownloadURL, got \(err)")
            }
        }
        XCTAssertFalse(MockUpdaterURLProtocol.requestedURLs().contains(evilURL), "Untrusted archive redirect must never be followed")

        // 3. Extracted bundle LSMinimumSystemVersion must be enforced even when release prose omits OS requirement
        let futureSourceDir = tmp.appendingPathComponent("future-source", isDirectory: true)
        try FileManager.default.createDirectory(at: futureSourceDir, withIntermediateDirectories: true)
        let futureApp = futureSourceDir.appendingPathComponent("Ride.app", isDirectory: true)
        try createFakeRideApp(at: futureApp, version: "0.9.0", build: 90, marker: "v90", minimumSystemVersion: "99.0")
        let futureZipURL = tmp.appendingPathComponent("Ride-0.9.0-macos-arm64.zip")
        try runDittoZip(sourceApp: futureApp, destinationZip: futureZipURL)
        let futureZipData = try Data(contentsOf: futureZipURL)
        let futureZipHash = try AppUpdaterCore.sha256Hex(of: futureZipURL)
        let futureManifest = AppReleaseManifest(
            schemaVersion: 1,
            version: "0.9.0",
            build: 90,
            gitCommit: nil,
            publishedAt: nil,
            archiveFile: "Ride-0.9.0-macos-arm64.zip",
            sha256: futureZipHash,
            sizeBytes: Int64(futureZipData.count),
            minimumOSVersion: nil,
            notes: nil,
            downloadURL: assetURL,
            releasePageURL: nil,
            buildSpecified: true
        )
        let futureSession = MockUpdaterURLProtocol.makeSession { _ in .response(statusCode: 200, data: futureZipData) }
        do {
            _ = try await AppUpdaterCore.stageVerifiedRemoteUpdate(
                manifest: futureManifest,
                targetAppURL: installedApp,
                session: futureSession,
                currentOSVersion: OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)
            )
            XCTFail("Expected incompatibleOS for bundle requiring macOS 99.0")
        } catch let err as AppUpdaterError {
            XCTAssertEqual(err, .incompatibleOS(required: "99.0"))
        }

        // 4. Verify 404 maps cleanly to noPublishedRelease
        let missingSession = MockUpdaterURLProtocol.makeSession { _ in
            .response(statusCode: 404, data: Data())
        }
        do {
            _ = try await AppUpdaterCore.inspectGitHubLatestRelease(
                apiURL: apiURL,
                currentVersion: AppVersion(shortVersion: "0.1.0", build: 10),
                session: missingSession
            )
            XCTFail("Expected noPublishedRelease for HTTP 404")
        } catch let err as AppUpdaterError {
            XCTAssertEqual(err, .noPublishedRelease)
        }
    }
}

private final class MockUpdaterURLProtocol: URLProtocol {
    enum Action {
        case response(statusCode: Int, data: Data, url: URL? = nil)
        case redirect(to: URL)
    }

    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> Action)?
    private static var recordedURLs: [URL] = []

    static func makeSession(handler: @escaping (URLRequest) -> Action) -> URLSession {
        lock.lock()
        self.handler = handler
        self.recordedURLs = []
        lock.unlock()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockUpdaterURLProtocol.self]
        return URLSession(configuration: config)
    }

    static func requestedURLs() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return recordedURLs
    }

    static func clearHandler() {
        lock.lock()
        handler = nil
        recordedURLs = []
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let activeHandler = Self.handler
        if let url = request.url {
            Self.recordedURLs.append(url)
        }
        Self.lock.unlock()

        guard let activeHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
            return
        }
        switch activeHandler(request) {
        case .redirect(let target):
            let sourceURL = request.url ?? URL(string: "https://github.com")!
            let redirectResp = HTTPURLResponse(
                url: sourceURL,
                statusCode: 302,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": target.absoluteString]
            )!
            var nextReq = request
            nextReq.url = target
            client?.urlProtocol(self, wasRedirectedTo: nextReq, redirectResponse: redirectResp)
        case .response(let statusCode, let data, let responseURL):
            let finalURL = responseURL ?? request.url ?? URL(string: "https://github.com")!
            let response = HTTPURLResponse(
                url: finalURL,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Length": "\(data.count)"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
