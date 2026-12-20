import XCTest
@testable import Ride

final class ZwiftClickTests: XCTestCase {
    private func makeIsolatedDefaults() -> UserDefaults {
        let suite = "com.ride.tests.zwiftclick.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
        }
        return defaults
    }

    @MainActor
    private func makeIsolatedEngine(
        startPlaying: Bool = true,
        persistTrainerMode: Bool = false,
        userDefaults: UserDefaults
    ) -> RideEngine {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ride-zwiftclick-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        let recorder = ActivityRecorder(
            activitiesDirectory: dir.appendingPathComponent("Activities", isDirectory: true),
            iCloudMirrorDirectory: nil
        )
        return RideEngine(
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            startPlaying: startPlaying,
            persistTrainerMode: persistTrainerMode,
            userDefaults: userDefaults,
            appSupportDirectory: dir.appendingPathComponent("AppSupport", isDirectory: true)
        )
    }

    private func encodeActiveLowReport(_ pressed: UInt32) -> Data {
        var value = ~pressed
        var data = Data([0x23, 0x08])
        while true {
            var byte = UInt8(value & 0x7f)
            value >>= 7
            if value != 0 {
                byte |= 0x80
                data.append(byte)
            } else {
                data.append(byte)
                break
            }
        }
        return data
    }

    func testDiscoveryIsLimitedToClickV2() {
        XCTAssertEqual(ClickPod(manufacturerData: Data([0x4a, 0x09, 0x0b, 1])), .left)
        XCTAssertEqual(ClickPod(manufacturerData: Data([0x4a, 0x09, 0x0a])), .right)
        XCTAssertNil(ClickPod(manufacturerData: Data([0x4a, 0x09, 0x09])))
        XCTAssertNil(ClickPod(manufacturerData: Data([0x4a, 0x09])))
        XCTAssertNil(ClickPod(manufacturerData: Data([0, 0, 0x0b])))
    }

    func testActiveLowKeypadReportsDecodeAllButtonsAndUnknownBits() {
        // Studio capture from the two Click V2 pods: +, −, then neutral on release.
        XCTAssertEqual(ClickButtons.decode(Data([0x23, 8, 0xff, 0xdf, 0xff, 0xff, 15])), .plus)
        XCTAssertEqual(ClickButtons.decode(Data([0x23, 8, 0xff, 0xfd, 0xff, 0xff, 15])), .minus)
        XCTAssertEqual(ClickButtons.decode(Data([0x23, 8, 0xff, 0xdd, 0xff, 0xff, 15])), [.plus, .minus])
        XCTAssertEqual(ClickButtons.decode(Data([0x23, 8, 0xff, 0xff, 0xff, 0xff, 15])), [])
        // Direction pad left (0x0001) + face button A (0x0010) = 0x0011 (~0xee in low byte).
        XCTAssertEqual(
            ClickButtons.decode(Data([0x23, 8, 0xee, 0xff, 0xff, 0xff, 15, 0x12, 0])),
            [.dpadLeft, .buttonA]
        )

        // Every defined ClickButton flag decodes cleanly from active-low varints.
        for button in ClickButton.allCases {
            let packet = encodeActiveLowReport(button.flag.rawValue)
            let decoded = ClickButtons.decode(packet)
            XCTAssertEqual(decoded, button.flag, "Failed decoding \(button.rawValue)")
            XCTAssertEqual(decoded?.unknownBits, 0)
        }

        // Unmapped hardware bits remain inspectable via unknownBits.
        let unmapped = ClickButtons.decode(encodeActiveLowReport(0x0400))
        XCTAssertEqual(unmapped?.rawValue, 0x0400)
        XCTAssertEqual(unmapped?.unknownBits, 0x0400)

        // Malformed or non-keypad packets return nil.
        XCTAssertNil(ClickButtons.decode(Data([0xff, 3, 0])))
        XCTAssertNil(ClickButtons.decode(Data([0x23, 8, 0xff, 0xdf])))
        XCTAssertNil(ClickButtons.decode(Data([0x23, 8, 0xff, 0xff, 0xff, 0xff, 16])))
    }

    @MainActor
    func testLostReleaseExpiresAndSuppressesRepeatedDiscreteActionUntilHardwareRelease() async throws {
        let defaults = makeIsolatedDefaults()
        let engine = makeIsolatedEngine(startPlaying: true, persistTrainerMode: false, userDefaults: defaults)
        let click = ZwiftClickController()

        // Press Pause (buttonB) and verify it pauses once.
        click.updateButtons(.buttonB, for: .right)
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)
        XCTAssertEqual(click.buttons, .buttonB)
        XCTAssertFalse(engine.isPlaying)

        // After 1s without repeat reports (radio dropout), held state expires so camera/highlights drop.
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(click.buttons, [])
        XCTAssertTrue(click.suppressedDiscreteButtons.contains(.buttonB))
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)
        XCTAssertFalse(engine.isPlaying)

        // When the pod recovers while still holding the same button, Pause must NOT re-trigger.
        click.updateButtons(.buttonB, for: .right)
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)
        XCTAssertEqual(click.buttons, .buttonB)
        XCTAssertFalse(engine.isPlaying)

        // Explicit hardware release clears suppression, so a subsequent fresh press resumes cleanly.
        click.updateButtons([], for: .right)
        XCTAssertEqual(click.suppressedDiscreteButtons, [])
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)
        click.updateButtons(.buttonB, for: .right)
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)
        XCTAssertTrue(engine.isPlaying)
        click.updateButtons([], for: .right)
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)

        // Mirrored press across both pods: left times out while right stays held, then right
        // explicitly releases and presses again — stale left timeout must not block the fresh press.
        click.updateButtons(.buttonB, for: .left)
        click.updateButtons(.buttonB, for: .right)
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)
        XCTAssertFalse(engine.isPlaying)
        // Refresh right hold mid-way so only left times out after 1s.
        try await Task.sleep(for: .milliseconds(600))
        click.updateButtons(.buttonB, for: .right)
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertEqual(click.buttons, .buttonB)
        XCTAssertTrue(click.suppressedDiscreteButtons.contains(.buttonB))
        // Right confirms hardware release; stale left timeout clears because no pod still holds B.
        click.updateButtons([], for: .right)
        XCTAssertEqual(click.buttons, [])
        XCTAssertEqual(click.suppressedDiscreteButtons, [])
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)
        // Fresh press on right must resume cleanly.
        click.updateButtons(.buttonB, for: .right)
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)
        XCTAssertTrue(engine.isPlaying)
        click.updateButtons([], for: .right)
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)

        // Mirrored press where BOTH pods time out: explicit release from one pod still clears
        // the stale mirrored timeout on the other pod so the next fresh press fires cleanly.
        click.updateButtons(.buttonB, for: .left)
        click.updateButtons(.buttonB, for: .right)
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)
        XCTAssertFalse(engine.isPlaying)
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(click.buttons, [])
        XCTAssertTrue(click.suppressedDiscreteButtons.contains(.buttonB))
        click.updateButtons([], for: .right)
        XCTAssertEqual(click.suppressedDiscreteButtons, [])
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)
        click.updateButtons(.buttonB, for: .right)
        engine.setClickHeld(click.buttons, suppressedDiscrete: click.suppressedDiscreteButtons)
        XCTAssertTrue(engine.isPlaying)
    }

    @MainActor
    func testMirroredReportsAndPerPodDisconnectAttribution() {
        let click = ZwiftClickController()
        click.updateButtons(.plus, for: .right)
        click.updateButtons(.plus, for: .left)
        XCTAssertEqual(click.podButtons[.right], .plus)
        XCTAssertEqual(click.podButtons[.left], .plus)
        click.updateButtons([], for: .right)
        XCTAssertEqual(click.buttons, .plus)
        XCTAssertNil(click.podButtons[.right])
        XCTAssertEqual(click.podButtons[.left], .plus)

        // Holding right buttonB, pressing left minus, then disconnecting left must leave only right attributed.
        click.updateButtons(.buttonB, for: .right)
        click.updateButtons(.minus, for: .left)
        XCTAssertEqual(click.buttons, [.buttonB, .minus])
        click.updateButtons(nil, for: .left)
        XCTAssertEqual(click.buttons, .buttonB)
        XCTAssertNil(click.podButtons[.left])
        XCTAssertEqual(click.podButtons[.right], .buttonB)

        click.updateButtons(nil, for: .right)
        XCTAssertEqual(click.buttons, [])
        XCTAssertTrue(click.podButtons.isEmpty)
    }

    @MainActor
    func testCameraCombinesKeyboardAndClickWithoutChangingTrainer() {
        let defaults = makeIsolatedDefaults()
        let engine = makeIsolatedEngine(persistTrainerMode: false, userDefaults: defaults)
        let target = engine.targetWatts
        engine.setClickHeld(.plus)
        XCTAssertEqual(engine.makeRenderSnapshot(frameDelta: 1 / 60).lookYaw, RideEngine.maxLookYawRadians)
        engine.setLookRightHeld(true)
        engine.setClickHeld([])
        XCTAssertEqual(engine.lookYawTarget, RideEngine.maxLookYawRadians)
        engine.setClickHeld(.minus)
        XCTAssertEqual(engine.lookYawTarget, 0)
        engine.setLookRightHeld(false)
        XCTAssertEqual(engine.lookYawTarget, -RideEngine.maxLookYawRadians)
        engine.setClickHeld([.plus, .minus])
        XCTAssertEqual(engine.lookYawTarget, 0)
        engine.setClickHeld(.minus)
        engine.setClickHeld([])
        XCTAssertEqual(engine.lookYawTarget, 0)
        engine.setClickHeld(.plus)
        engine.resetLook()
        XCTAssertEqual(engine.lookYawTarget, 0)
        engine.freeze()
        engine.setClickHeld(.minus)
        XCTAssertEqual(engine.lookYawTarget, 0)
        XCTAssertEqual(engine.trainerMode, .simulator)
        XCTAssertEqual(engine.targetWatts, target)
    }

    @MainActor
    func testCustomButtonMappingPersistsAndRemapsHoldAndDiscreteActions() {
        let defaults = makeIsolatedDefaults()
        let engine = makeIsolatedEngine(persistTrainerMode: false, userDefaults: defaults)

        // Remap look left/right to D-Pad Left/Right and intensity to minus/plus.
        engine.clickButtonMapping.setAction(.lookLeft, for: .dpadLeft)
        engine.clickButtonMapping.setAction(.lookRight, for: .dpadRight)
        engine.clickButtonMapping.setAction(.intensityDown5, for: .minus)
        engine.clickButtonMapping.setAction(.intensityUp5, for: .plus)

        // Old minus/plus no longer pan camera; they step intensity by 5% once per press.
        engine.setClickHeld(.plus)
        XCTAssertEqual(engine.lookYawTarget, 0)
        XCTAssertEqual(engine.intensityBias, 1.05, accuracy: 0.0001)
        // Repeating the same held state does not re-trigger.
        engine.setClickHeld(.plus)
        XCTAssertEqual(engine.intensityBias, 1.05, accuracy: 0.0001)
        engine.setClickHeld([])
        engine.setClickHeld(.minus)
        XCTAssertEqual(engine.intensityBias, 1.00, accuracy: 0.0001)
        engine.setClickHeld([])

        // New look bindings work as hold actions.
        engine.setClickHeld(.dpadLeft)
        XCTAssertEqual(engine.lookYawTarget, -RideEngine.maxLookYawRadians)
        engine.setClickHeld([])
        XCTAssertEqual(engine.lookYawTarget, 0)

        // Mapping persists across RideEngine instances using the same UserDefaults.
        let reloaded = makeIsolatedEngine(persistTrainerMode: false, userDefaults: defaults)
        XCTAssertEqual(reloaded.clickButtonMapping.action(for: .dpadLeft), .lookLeft)
        XCTAssertEqual(reloaded.clickButtonMapping.action(for: .plus), .intensityUp5)

        reloaded.resetClickButtonMapping()
        XCTAssertEqual(reloaded.clickButtonMapping, .default)
    }

    @MainActor
    func testDiscreteActionsFireOncePerPressAndCoverWorldPauseGraphicsAndIntensity() {
        let defaults = makeIsolatedDefaults()
        let engine = makeIsolatedEngine(startPlaying: true, persistTrainerMode: false, userDefaults: defaults)
        engine.visualStyle = .forestValley
        engine.renderPerformance = .high

        // Unknown-only bitmask changes neither look yaw nor any discrete state.
        engine.setClickHeld(ClickButtons(rawValue: 0x0400))
        XCTAssertEqual(engine.lookYawTarget, 0)
        XCTAssertTrue(engine.isPlaying)
        XCTAssertEqual(engine.visualStyle, .forestValley)
        XCTAssertEqual(engine.renderPerformance, .high)
        XCTAssertNil(engine.clickActionFeedback)
        engine.setClickHeld([])

        // Pause / Resume on default buttonB
        XCTAssertTrue(engine.isPlaying)
        engine.setClickHeld(.buttonB)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertEqual(engine.clickActionFeedback?.title, "Paused")
        // Holding buttonB while also holding another button must not re-fire Pause.
        engine.setClickHeld([.buttonB, .minus])
        XCTAssertFalse(engine.isPlaying)
        engine.setClickHeld([])
        engine.setClickHeld(.buttonB)
        XCTAssertTrue(engine.isPlaying)
        engine.setClickHeld([])

        // Intensity +1% / -1% on default dpadUp / dpadDown
        engine.setClickHeld(.dpadUp)
        XCTAssertEqual(engine.intensityBias, 1.01, accuracy: 0.0001)
        engine.setClickHeld([])
        engine.setClickHeld(.dpadDown)
        XCTAssertEqual(engine.intensityBias, 1.00, accuracy: 0.0001)
        engine.setClickHeld([])

        // Cycle Worlds forward & backward on default buttonY / dpadLeft
        engine.setClickHeld(.buttonY)
        XCTAssertEqual(engine.visualStyle, .alpineHigh)
        engine.setClickHeld([])
        engine.setClickHeld(.buttonY)
        XCTAssertEqual(engine.visualStyle, .riverValley)
        engine.setClickHeld([])
        engine.setClickHeld(.buttonY)
        XCTAssertEqual(engine.visualStyle, .skyIslands)
        engine.setClickHeld([])
        engine.setClickHeld(.buttonY)
        XCTAssertEqual(engine.visualStyle, .forestValley)
        engine.setClickHeld([])
        engine.setClickHeld(.dpadLeft)
        XCTAssertEqual(engine.visualStyle, .skyIslands)
        engine.setClickHeld([])

        // Cycle Graphics Quality (High -> Balanced -> Quiet -> High) on default buttonZ
        engine.setClickHeld(.buttonZ)
        XCTAssertEqual(engine.renderPerformance, .balanced)
        engine.setClickHeld([])
        engine.setClickHeld(.buttonZ)
        XCTAssertEqual(engine.renderPerformance, .quiet)
        engine.setClickHeld([])
        engine.setClickHeld(.buttonZ)
        XCTAssertEqual(engine.renderPerformance, .high)
        engine.setClickHeld([])

        // Syncing baseline while a button is already held avoids a spurious rising-edge trigger.
        engine.syncClickHeldBaseline(.buttonB)
        XCTAssertTrue(engine.isPlaying)
        engine.setClickHeld(.buttonB)
        XCTAssertTrue(engine.isPlaying)
        engine.setClickHeld([])

        // Freeze blocks discrete actions and clears feedback.
        engine.freeze()
        XCTAssertNil(engine.clickActionFeedback)
        engine.setClickHeld(.buttonY)
        XCTAssertEqual(engine.visualStyle, .skyIslands)
    }
}
