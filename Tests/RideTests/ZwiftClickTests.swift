import XCTest
@testable import Ride
@testable import RideWorld

private extension XCTestCase {
    func makeIsolatedDefaults() -> UserDefaults {
        let suite = "com.ride.tests.zwiftclick.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
        }
        return defaults
    }

    @MainActor
    func makeIsolatedEngine(
        workout: Workout = .arcadeShowcase,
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
            workout: workout,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            startPlaying: startPlaying,
            persistTrainerMode: persistTrainerMode,
            userDefaults: userDefaults,
            appSupportDirectory: dir.appendingPathComponent("AppSupport", isDirectory: true)
        )
    }
}

final class ZwiftClickTests: XCTestCase {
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
    func testSetupRemembersQuickRelayedTapsByPhysicalSideWithoutExtendingHolds() {
        let click = ZwiftClickController()
        click.updateButtons(.minus, for: .right)
        click.updateButtons([], for: .right)
        XCTAssertEqual(click.buttons, [])
        XCTAssertTrue(click.podButtons.isEmpty)
        XCTAssertEqual(click.lastPress[.left]?.label, "−")
        XCTAssertNil(click.lastPress[.right])

        click.updateButtons([.dpadLeft, .plus], for: .right)
        click.updateButtons([.dpadLeft, .plus], for: .left)
        click.updateButtons([], for: .left)
        click.updateButtons([], for: .right)
        XCTAssertEqual(click.lastPress[.left]?.label, "←")
        XCTAssertEqual(click.lastPress[.left]?.count, 2)
        XCTAssertEqual(click.lastPress[.right]?.label, "+")
        XCTAssertEqual(click.lastPress[.right]?.count, 1)
        click.updateButtons(ClickButtons(rawValue: 0x400), for: .right)
        XCTAssertEqual(click.lastPress[.right]?.count, 1)
        click.updateButtons(nil, for: .left)
        XCTAssertNil(click.lastPress[.left])
        XCTAssertEqual(click.lastPress[.right]?.count, 1)
        click.updateButtons(.minus, for: .right)
        XCTAssertEqual(click.lastPress[.left]?.count, 1)
        click.updateButtons(nil, for: .right)
        XCTAssertTrue(click.lastPress.isEmpty)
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
        XCTAssertEqual(engine.visualStyle, .kelpWorld)
        engine.setClickHeld([])
        engine.setClickHeld(.buttonY)
        XCTAssertEqual(engine.visualStyle, .forestValley)
        engine.setClickHeld([])
        engine.setClickHeld(.dpadLeft)
        XCTAssertEqual(engine.visualStyle, .kelpWorld)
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
        XCTAssertEqual(engine.visualStyle, .kelpWorld)
    }

    func testToggleSoftERGMetadataAndMappingPersistence() throws {
        let action = ClickAction.toggleSoftERG
        XCTAssertEqual(action.category, .workout)
        XCTAssertEqual(action.title, "Toggle Soft-ERG")
        XCTAssertEqual(action.shortLabel, "Soft-ERG")
        XCTAssertEqual(action.iconName, ErgControlMode.softERG.iconName)
        XCTAssertFalse(action.isHoldAction)
        XCTAssertTrue(ClickAction.actions(in: .workout).contains(.toggleSoftERG))

        // Default button mapping stays unchanged.
        XCTAssertTrue(ClickButtonMapping.default.buttons(for: .toggleSoftERG).isEmpty)

        // Codable round-trip both directly and inside ClickButtonMapping JSON.
        let encodedAction = try JSONEncoder().encode(action)
        let decodedAction = try JSONDecoder().decode(ClickAction.self, from: encodedAction)
        XCTAssertEqual(decodedAction, .toggleSoftERG)

        var mapping = ClickButtonMapping.default
        mapping.setAction(.toggleSoftERG, for: .buttonZ)
        let jsonData = try XCTUnwrap(mapping.encodesToJSON())
        let decodedMapping = try XCTUnwrap(ClickButtonMapping.decodeFromJSON(jsonData))
        XCTAssertEqual(decodedMapping.action(for: .buttonZ), .toggleSoftERG)
        XCTAssertEqual(decodedMapping.action(for: .buttonB), .togglePlayPause)
    }

    @MainActor
    func testToggleSoftERGClickActionSwitchesModePersistsPushesTrainerAndUpdatesHUD() throws {
        let defaults = makeIsolatedDefaults()
        let engine = makeIsolatedEngine(startPlaying: true, persistTrainerMode: false, userDefaults: defaults)
        engine.ergControlMode = .strictERG
        engine.clickButtonMapping.setAction(.toggleSoftERG, for: .buttonZ)
        engine.seek(to: 90.0)
        let expectedSoftDistance = engine.course.sampleForRide(atElapsed: 90.0).distance
        let expectedSoftTimeline = try XCTUnwrap(engine.course.segment(atDistance: expectedSoftDistance))
            .equivalentTimelineTime(atDistance: expectedSoftDistance)
        let initialInterval = engine.currentIntervalIndex

        var pushes: [(mode: ErgControlMode, watts: Double, grade: Double)] = []
        engine.onTrainerControlPushForTesting = { mode, watts, grade in
            pushes.append((mode, watts, grade))
        }

        // Press buttonZ -> toggles Strict ERG -> Soft-ERG once.
        engine.setClickHeld(.buttonZ)
        XCTAssertEqual(engine.ergControlMode, .softERG)
        XCTAssertTrue(engine.simulatedTrainer.isSoftERGMode)
        XCTAssertEqual(engine.rideDistanceMeters, expectedSoftDistance, accuracy: 1e-6)
        XCTAssertEqual(engine.timelineProgressTime, expectedSoftTimeline, accuracy: 1e-6)
        XCTAssertEqual(engine.currentIntervalIndex, initialInterval)
        XCTAssertEqual(engine.clickActionFeedback?.title, ErgControlMode.softERG.title)
        XCTAssertEqual(engine.clickActionFeedback?.iconName, ErgControlMode.softERG.iconName)
        XCTAssertNil(engine.clickActionFeedback?.detail)
        XCTAssertEqual(pushes.count, 1)
        XCTAssertEqual(pushes.last?.mode, .softERG)
        XCTAssertEqual(pushes.last?.watts ?? -1, engine.targetWatts, accuracy: 0.5)
        XCTAssertEqual(pushes.last?.grade ?? -999, engine.softErgCommandedGradePercent, accuracy: 0.01)

        // Holding buttonZ or adding another button must not re-fire the toggle.
        engine.setClickHeld([.buttonZ, .minus])
        XCTAssertEqual(engine.ergControlMode, .softERG)
        XCTAssertEqual(pushes.count, 1)

        // Persisted mode reloads cleanly in a new RideEngine with the same isolated defaults.
        let reloadedSoft = makeIsolatedEngine(startPlaying: false, persistTrainerMode: false, userDefaults: defaults)
        XCTAssertEqual(reloadedSoft.ergControlMode, .softERG)
        XCTAssertEqual(reloadedSoft.clickButtonMapping.action(for: .buttonZ), .toggleSoftERG)

        // Release and press again -> toggles Soft-ERG -> Strict ERG with exact round-trip fidelity.
        engine.setClickHeld([])
        engine.setClickHeld(.buttonZ)
        XCTAssertEqual(engine.ergControlMode, .strictERG)
        XCTAssertFalse(engine.simulatedTrainer.isSoftERGMode)
        XCTAssertEqual(engine.elapsed, 90.0, accuracy: 1e-6)
        XCTAssertEqual(engine.timelineProgressTime, 90.0, accuracy: 1e-6)
        XCTAssertEqual(engine.currentDistanceMeters, expectedSoftDistance, accuracy: 1e-6)
        XCTAssertEqual(engine.currentIntervalIndex, initialInterval)
        XCTAssertEqual(engine.clickActionFeedback?.title, ErgControlMode.strictERG.title)
        XCTAssertEqual(engine.clickActionFeedback?.iconName, ErgControlMode.strictERG.iconName)
        XCTAssertNil(engine.clickActionFeedback?.detail)
        XCTAssertEqual(pushes.count, 2)
        XCTAssertEqual(pushes.last?.mode, .strictERG)
        XCTAssertEqual(pushes.last?.watts ?? -1, engine.targetWatts, accuracy: 0.5)
        engine.setClickHeld([])

        let reloadedStrict = makeIsolatedEngine(startPlaying: false, persistTrainerMode: false, userDefaults: defaults)
        XCTAssertEqual(reloadedStrict.ergControlMode, .strictERG)

        // Extended-ride progress stays consistent when toggling in either direction.
        engine.continueAfterWorkout = true
        let extendedElapsed = engine.currentWorkout.totalDuration + 45.0
        engine.seek(to: extendedElapsed)
        XCTAssertTrue(engine.isExtendedRide)
        XCTAssertEqual(engine.extendedRideDuration, 45.0, accuracy: 0.5)

        engine.setClickHeld(.buttonZ)
        XCTAssertEqual(engine.ergControlMode, .softERG)
        XCTAssertTrue(engine.isExtendedRide)
        XCTAssertEqual(engine.extendedRideDuration, 45.0, accuracy: 0.5)
        engine.setClickHeld([])

        engine.setClickHeld(.buttonZ)
        XCTAssertEqual(engine.ergControlMode, .strictERG)
        XCTAssertTrue(engine.isExtendedRide)
        XCTAssertEqual(engine.extendedRideDuration, 45.0, accuracy: 0.5)
        engine.setClickHeld([])

        // Wrapped extended ride past maxSafeRideTime stays in extended ride when toggling to Soft-ERG.
        let wrappedElapsed = engine.course.maxSafeRideTime + 30.0
        let expectedWrappedExtended = wrappedElapsed - engine.currentWorkout.totalDuration
        engine.seek(to: wrappedElapsed)
        let strictWrappedDistance = engine.currentDistanceMeters
        XCTAssertTrue(engine.isExtendedRide)
        engine.setClickHeld(.buttonZ)
        XCTAssertEqual(engine.ergControlMode, .softERG)
        XCTAssertTrue(engine.isExtendedRide)
        XCTAssertEqual(engine.rideDistanceMeters, strictWrappedDistance, accuracy: 1e-6)
        XCTAssertEqual(engine.extendedRideDuration, expectedWrappedExtended, accuracy: 0.5)
        engine.setClickHeld([])
        engine.setClickHeld(.buttonZ)
        XCTAssertEqual(engine.ergControlMode, .strictERG)
        XCTAssertTrue(engine.isExtendedRide)
        XCTAssertEqual(engine.extendedRideDuration, expectedWrappedExtended, accuracy: 0.5)
        engine.setClickHeld([])

        // Frozen engine ignores toggleSoftERG.
        engine.freeze()
        let countBeforeFreeze = pushes.count
        engine.setClickHeld(.buttonZ)
        XCTAssertEqual(engine.ergControlMode, .strictERG)
        XCTAssertEqual(pushes.count, countBeforeFreeze)
    }

    @MainActor
    func testToggleSoftERGRepeatedRampRoundTripsAndTickDrivenExtendedSwitches() {
        let defaults = makeIsolatedDefaults()

        // 1. Nonlinear 120s ramp (50% -> 100% FTP): 5 consecutive Strict <-> Soft round trips must not drift.
        let rampWorkout = Workout(
            name: "Steep Ramp",
            intervals: [
                WorkoutInterval(name: "Ramp", duration: 120, startPowerFraction: 0.50, endPowerFraction: 1.00)
            ]
        )
        let rampEngine = makeIsolatedEngine(
            workout: rampWorkout,
            startPlaying: true,
            persistTrainerMode: false,
            userDefaults: defaults
        )
        rampEngine.ftp = 260
        rampEngine.riderWeightKg = 75
        rampEngine.flushPendingCourseRebuildIfNeeded()
        rampEngine.ergControlMode = .strictERG
        rampEngine.clickButtonMapping.setAction(.toggleSoftERG, for: .buttonZ)
        rampEngine.seek(to: 60.0)

        let initialElapsed = rampEngine.elapsed
        let initialDistance = rampEngine.currentDistanceMeters
        let initialTargetWatts = rampEngine.targetWatts
        XCTAssertEqual(initialElapsed, 60.0, accuracy: 1e-6)

        for _ in 0..<5 {
            rampEngine.setClickHeld(.buttonZ)
            rampEngine.setClickHeld([])
            XCTAssertEqual(rampEngine.ergControlMode, .softERG)
            XCTAssertEqual(rampEngine.rideDistanceMeters, initialDistance, accuracy: 1e-6)

            rampEngine.setClickHeld(.buttonZ)
            rampEngine.setClickHeld([])
            XCTAssertEqual(rampEngine.ergControlMode, .strictERG)
            XCTAssertEqual(rampEngine.elapsed, initialElapsed, accuracy: 1e-5)
            XCTAssertEqual(rampEngine.currentDistanceMeters, initialDistance, accuracy: 1e-4)
            XCTAssertEqual(rampEngine.targetWatts, initialTargetWatts, accuracy: 0.5)
        }

        // 2. Tick-driven Strict ERG crossing finish -> Soft-ERG preserves extendedRideDuration
        //    (covers the path where softErgFinishElapsed was nil rather than pre-populated by seek).
        let climbWorkout = Workout(
            name: "Steady Climb",
            intervals: [
                WorkoutInterval(name: "Climb", duration: 120, startPowerFraction: 1.00)
            ]
        )
        let climbEngine = makeIsolatedEngine(
            workout: climbWorkout,
            startPlaying: true,
            persistTrainerMode: false,
            userDefaults: defaults
        )
        climbEngine.ftp = 260
        climbEngine.riderWeightKg = 75
        climbEngine.flushPendingCourseRebuildIfNeeded()
        climbEngine.continueAfterWorkout = true
        climbEngine.ergControlMode = .strictERG
        climbEngine.clickButtonMapping.setAction(.toggleSoftERG, for: .buttonZ)
        climbEngine.seek(to: 115.0) // before finish -> softErgFinishElapsed == nil
        var simNow = Date(timeIntervalSince1970: 1_700_000_000)
        for _ in 0..<20 {
            simNow = simNow.addingTimeInterval(1.0)
            climbEngine.advanceClock(dt: 1.0, now: simNow)
        }
        XCTAssertTrue(climbEngine.isExtendedRide)
        let strictExtendedAfterTicks = climbEngine.extendedRideDuration
        XCTAssertGreaterThan(strictExtendedAfterTicks, 10.0)

        climbEngine.setClickHeld(.buttonZ)
        climbEngine.setClickHeld([])
        XCTAssertEqual(climbEngine.ergControlMode, .softERG)
        XCTAssertTrue(climbEngine.isExtendedRide)
        XCTAssertEqual(climbEngine.extendedRideDuration, strictExtendedAfterTicks, accuracy: 0.5)

        // 3. Tick-driven off-target Soft-ERG crossing finish (at 130W on a 260W climb) + 30s extended ride
        //    -> toggling back to Strict ERG preserves extendedRideDuration and rebases recorder altitude
        //    so no fictitious ascent spike is logged on the next active tick.
        let offTargetEngine = makeIsolatedEngine(
            workout: climbWorkout,
            startPlaying: true,
            persistTrainerMode: false,
            userDefaults: defaults
        )
        offTargetEngine.ftp = 260
        offTargetEngine.riderWeightKg = 75
        offTargetEngine.flushPendingCourseRebuildIfNeeded()
        offTargetEngine.continueAfterWorkout = true
        offTargetEngine.ergControlMode = .softERG
        offTargetEngine.clickButtonMapping.setAction(.toggleSoftERG, for: .buttonZ)
        offTargetEngine.seek(to: 110.0)

        var offNow = Date(timeIntervalSince1970: 1_700_001_000)
        // Ride across the finish line at half power (130W) so wall-clock finish elapsed != totalDuration.
        for _ in 0..<600 {
            offNow = offNow.addingTimeInterval(0.1)
            offTargetEngine.injectTelemetryForTesting(
                TrainerTelemetry(watts: 130, cadenceRPM: 75, heartRateBPM: 140, timestamp: offNow)
            )
            offTargetEngine.advanceClock(dt: 0.1, now: offNow)
            if offTargetEngine.isExtendedRide { break }
        }
        XCTAssertTrue(offTargetEngine.isExtendedRide)
        XCTAssertGreaterThan(offTargetEngine.elapsed, climbWorkout.totalDuration + 1.0)

        // Ride 30s further into extended ride at 130W so physical distance lags nominal Strict speed.
        for _ in 0..<300 {
            offNow = offNow.addingTimeInterval(0.1)
            offTargetEngine.injectTelemetryForTesting(
                TrainerTelemetry(watts: 130, cadenceRPM: 75, heartRateBPM: 140, timestamp: offNow)
            )
            offTargetEngine.advanceClock(dt: 0.1, now: offNow)
        }
        let softExtendedBeforeToggle = offTargetEngine.extendedRideDuration
        let ascentBeforeToggle = offTargetEngine.activityRecorder.recordedAscentMeters
        let elevBeforeToggle = offTargetEngine.currentElevationMeters
        XCTAssertEqual(softExtendedBeforeToggle, 30.0, accuracy: 0.5)

        // Toggle Soft-ERG -> Strict ERG.
        offTargetEngine.setClickHeld(.buttonZ)
        offTargetEngine.setClickHeld([])
        XCTAssertEqual(offTargetEngine.ergControlMode, .strictERG)
        XCTAssertTrue(offTargetEngine.isExtendedRide)
        XCTAssertEqual(offTargetEngine.extendedRideDuration, softExtendedBeforeToggle, accuracy: 0.5)
        let elevJump = offTargetEngine.currentElevationMeters - elevBeforeToggle
        XCTAssertGreaterThan(elevJump, 1.5, "Off-target Soft-ERG climb should lag nominal Strict elevation before rebase")

        // Advance 1.0s of active recording; altitude rebase must prevent logging the elevation jump as ascent.
        for _ in 0..<10 {
            offNow = offNow.addingTimeInterval(0.1)
            offTargetEngine.injectTelemetryForTesting(
                TrainerTelemetry(watts: 260, cadenceRPM: 88, heartRateBPM: 155, timestamp: offNow)
            )
            offTargetEngine.advanceClock(dt: 0.1, now: offNow)
        }
        let ascentDelta = offTargetEngine.activityRecorder.recordedAscentMeters - ascentBeforeToggle
        XCTAssertLessThan(ascentDelta, 1.0, "Rebased recorder must not count mode-switch elevation jump (\(elevJump) m) as ascent")

        // 4. Wrapped extended ride after off-target Soft-ERG ticks -> toggle back to Strict ERG cleanly.
        offTargetEngine.seek(to: offTargetEngine.course.maxSafeRideTime + 25.0)
        offTargetEngine.setClickHeld(.buttonZ) // Strict -> Soft
        offTargetEngine.setClickHeld([])
        XCTAssertEqual(offTargetEngine.ergControlMode, .softERG)
        for _ in 0..<100 {
            offNow = offNow.addingTimeInterval(0.1)
            offTargetEngine.injectTelemetryForTesting(
                TrainerTelemetry(watts: 130, cadenceRPM: 75, heartRateBPM: 140, timestamp: offNow)
            )
            offTargetEngine.advanceClock(dt: 0.1, now: offNow)
        }
        let wrappedSoftExtended = offTargetEngine.extendedRideDuration
        let ascentBeforeWrappedToggle = offTargetEngine.activityRecorder.recordedAscentMeters
        offTargetEngine.setClickHeld(.buttonZ) // Soft -> Strict
        offTargetEngine.setClickHeld([])
        XCTAssertEqual(offTargetEngine.ergControlMode, .strictERG)
        XCTAssertTrue(offTargetEngine.isExtendedRide)
        XCTAssertEqual(offTargetEngine.extendedRideDuration, wrappedSoftExtended, accuracy: 0.5)
        for _ in 0..<10 {
            offNow = offNow.addingTimeInterval(0.1)
            offTargetEngine.injectTelemetryForTesting(
                TrainerTelemetry(watts: 260, cadenceRPM: 88, heartRateBPM: 155, timestamp: offNow)
            )
            offTargetEngine.advanceClock(dt: 0.1, now: offNow)
        }
        let wrappedAscentDelta = offTargetEngine.activityRecorder.recordedAscentMeters - ascentBeforeWrappedToggle
        XCTAssertLessThan(wrappedAscentDelta, 1.0, "Wrapped Soft -> Strict switch must not log fictitious ascent")

        // 5. Fractional-duration interval boundary (0.5s course gate rounding):
        //    Soft-ERG already in interval 2 must stay in interval 2 (and push interval 2 target watts)
        //    when toggling back to Strict ERG.
        let fractionalWorkout = Workout(
            name: "Fractional Boundary",
            intervals: [
                WorkoutInterval(name: "Easy", duration: 60.2, startPowerFraction: 0.50),
                WorkoutInterval(name: "Hard", duration: 60.0, startPowerFraction: 1.00)
            ]
        )
        let fracEngine = makeIsolatedEngine(
            workout: fractionalWorkout,
            startPlaying: true,
            persistTrainerMode: false,
            userDefaults: defaults
        )
        fracEngine.ftp = 260
        fracEngine.riderWeightKg = 75
        fracEngine.flushPendingCourseRebuildIfNeeded()
        fracEngine.ergControlMode = .strictERG
        fracEngine.clickButtonMapping.setAction(.toggleSoftERG, for: .buttonZ)
        // Seek to 60.1s (strict interval 0, but past the rounded 60.0s gate for segment 1).
        fracEngine.seek(to: 60.1)
        fracEngine.setClickHeld(.buttonZ) // Strict -> Soft (now physically in segment 1 = "Hard")
        fracEngine.setClickHeld([])
        XCTAssertEqual(fracEngine.ergControlMode, .softERG)
        XCTAssertEqual(fracEngine.currentIntervalIndex, 1)
        XCTAssertEqual(fracEngine.targetWatts, 260.0, accuracy: 0.5)

        var fracPushes: [(mode: ErgControlMode, watts: Double, grade: Double)] = []
        fracEngine.onTrainerControlPushForTesting = { mode, watts, grade in
            fracPushes.append((mode, watts, grade))
        }
        fracEngine.setClickHeld(.buttonZ) // Soft -> Strict must stay in interval 1 at 260W
        fracEngine.setClickHeld([])
        XCTAssertEqual(fracEngine.ergControlMode, .strictERG)
        XCTAssertEqual(fracEngine.currentIntervalIndex, 1)
        XCTAssertEqual(fracEngine.elapsed, 60.2, accuracy: 1e-6)
        XCTAssertEqual(fracEngine.targetWatts, 260.0, accuracy: 0.5)
        XCTAssertEqual(fracPushes.count, 1)
        XCTAssertEqual(fracPushes.last?.mode, .strictERG)
        XCTAssertEqual(fracPushes.last?.watts ?? -1, 260.0, accuracy: 0.5)
    }
}

/// Real-time holds and timeouts, so `scripts/test.sh` runs this class alone (as it does every `*TimingTests` class).
final class ZwiftClickTimingTests: XCTestCase {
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
}
