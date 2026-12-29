import XCTest
import simd
@testable import Ride
@testable import RideWorld
@testable import RideKelpWorld

@MainActor
final class KelpResumeAndLifecycleTests: XCTestCase {
    private var tempSuites: [String] = []
    private var tempDirs: [URL] = []

    private var createdEngines: [RideEngine] = []

    override func tearDown() {
        for engine in createdEngines {
            engine.freeze()
        }
        createdEngines.removeAll()
        for suite in tempSuites {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        tempSuites.removeAll()
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeIsolatedEngine(workout: Workout = .arcadeShowcase) -> (engine: RideEngine, defaults: UserDefaults, suite: String) {
        let suite = "com.ride.tests.kelp.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        tempSuites.append(suite)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ride-kelp-test-\(UUID().uuidString)", isDirectory: true)
        tempDirs.append(dir)
        let recorder = ActivityRecorder(activitiesDirectory: dir, iCloudMirrorDirectory: nil)
        let engine = RideEngine(
            workout: workout,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            userDefaults: defaults,
            appSupportDirectory: dir,
            audioCueHandler: { _ in }
        )
        createdEngines.append(engine)
        return (engine, defaults, suite)
    }

    func testDirectSkyToKelpToSkyPreservesBothWorldsIndependently() {
        let surgeWorkout = Workout(
            id: UUID(uuidString: "A1554BC0-8970-4DF3-BF9B-243BC3DB5899")!,
            name: "Surge test",
            intervals: [
                WorkoutInterval(name: "Surge", duration: 120, startPowerFraction: 1.15),
                WorkoutInterval(name: "Recovery", duration: 60, startPowerFraction: 0.45)
            ]
        )
        let (engine, _, _) = makeIsolatedEngine(workout: surgeWorkout)
        engine.ergControlMode = .strictERG
        var now = Date(timeIntervalSinceReferenceDate: 1_000_000)

        // 1. Fly in Sky Islands and build non-zero distance, turn, and wispPhaseOffset
        engine.visualStyle = .skyIslands
        engine.setLookRightHeld(true, at: now)
        engine.setLookRightHeld(false, at: now)
        XCTAssertEqual(engine.skyBankTrimNotch, 1)
        for _ in 0..<25 {
            now = now.addingTimeInterval(0.05)
            engine.advanceClock(dt: 0.05, now: now)
        }
        let skySavedPos = engine.skyFlightState.worldPosition
        let skySavedDist = engine.skyFlightState.flightDistanceMeters
        let skySavedWisp = engine.skyWorkoutCueState.wispPhaseOffset
        XCTAssertGreaterThan(skySavedDist, 5.0)
        XCTAssertGreaterThan(skySavedWisp, 0.0)

        // 2. Switch directly .skyIslands -> .kelpWorld (the Next World buttonY transition!)
        engine.visualStyle = .kelpWorld
        XCTAssertEqual(engine.skyWorkoutCueState, .default, "Sky cue state must clear while in Kelp World")
        XCTAssertTrue(engine.kelpSwimState.isInitialized)
        XCTAssertEqual(engine.kelpBankTrimNotch, 0)
        XCTAssertEqual(engine.kelpSwimState.swimDistanceMeters, 0.0, accuracy: 1e-4)

        // Bank left in Kelp World and swim
        engine.setLookLeftHeld(true, at: now)
        engine.setLookLeftHeld(false, at: now)
        XCTAssertEqual(engine.kelpBankTrimNotch, -1)
        for _ in 0..<30 {
            now = now.addingTimeInterval(0.05)
            engine.advanceClock(dt: 0.05, now: now)
        }
        let kelpSavedPos = engine.kelpSwimState.worldPosition
        let kelpSavedDist = engine.kelpSwimState.swimDistanceMeters
        let kelpSavedWisp = engine.kelpWorkoutCueState.wispPhaseOffset
        XCTAssertGreaterThan(kelpSavedDist, 5.0)
        XCTAssertGreaterThan(kelpSavedWisp, 0.0)

        // 3. Switch back .kelpWorld -> .skyIslands: Sky position, distance, and wispPhaseOffset must be intact, wings leveled!
        engine.visualStyle = .skyIslands
        XCTAssertEqual(engine.kelpWorkoutCueState, .default)
        XCTAssertEqual(engine.skyBankTrimNotch, 0)
        XCTAssertEqual(engine.skyFlightState.bankAngle, 0.0, accuracy: 1e-5)
        XCTAssertEqual(engine.skyFlightState.worldPosition.x, skySavedPos.x, accuracy: 1e-4)
        XCTAssertEqual(engine.skyFlightState.worldPosition.y, skySavedPos.y, accuracy: 1e-4)
        XCTAssertEqual(engine.skyFlightState.worldPosition.z, skySavedPos.z, accuracy: 1e-4)
        XCTAssertEqual(engine.skyFlightState.flightDistanceMeters, skySavedDist, accuracy: 1e-4)
        XCTAssertEqual(engine.skyWorkoutCueState.wispPhaseOffset, skySavedWisp, accuracy: 1e-4)

        // 4. Switch back to .kelpWorld: Kelp swim state & wispPhaseOffset must also be intact, wings leveled!
        engine.visualStyle = .kelpWorld
        XCTAssertEqual(engine.kelpBankTrimNotch, 0)
        XCTAssertEqual(engine.kelpSwimState.bankAngle, 0.0, accuracy: 1e-5)
        XCTAssertEqual(engine.kelpSwimState.worldPosition.x, kelpSavedPos.x, accuracy: 1e-4)
        XCTAssertEqual(engine.kelpSwimState.worldPosition.y, kelpSavedPos.y, accuracy: 1e-4)
        XCTAssertEqual(engine.kelpSwimState.worldPosition.z, kelpSavedPos.z, accuracy: 1e-4)
        XCTAssertEqual(engine.kelpSwimState.swimDistanceMeters, kelpSavedDist, accuracy: 1e-4)
        XCTAssertEqual(engine.kelpWorkoutCueState.wispPhaseOffset, kelpSavedWisp, accuracy: 1e-4)
    }

    func testKelpHeldButtonSwitchLateTap12xAndResetWhileInactive() {
        let (engine, _, _) = makeIsolatedEngine()
        var now = Date(timeIntervalSinceReferenceDate: 2_000_000)

        // Switch into Kelp World while right arrow is already held -> must NOT trigger spurious rising-edge bank!
        engine.visualStyle = .forestValley
        engine.setLookRightHeld(true, at: now)
        engine.visualStyle = .kelpWorld
        XCTAssertEqual(engine.kelpBankTrimNotch, 0)
        engine.setLookRightHeld(false, at: now)

        // Late-tick bank tap at 12x playback must not retroactively bend the earlier elapsed tick
        engine.playbackSpeed = 12.0
        now = now.addingTimeInterval(0.05)
        engine.advanceClock(dt: 0.05, now: now)
        let headingBefore = engine.kelpSwimState.headingRadians
        let tapDate = now.addingTimeInterval(0.049)
        engine.setLookRightHeld(true, at: tapDate)
        engine.setLookRightHeld(false, at: tapDate)
        now = now.addingTimeInterval(0.05)
        engine.advanceClock(dt: 0.05, now: now)
        let headingDelta = abs(KelpSwimController.normalizeAngle(engine.kelpSwimState.headingRadians - headingBefore))
        XCTAssertLessThan(headingDelta, 0.03, "Late-tick bank tap at 12x must not retroactively turn the entire 0.6s scaled tick")

        // Next interval banner uses Zone (no virtual road grade) in Kelp World
        if let summary = engine.nextIntervalSummary {
            XCTAssertFalse(summary.contains("%"), "Kelp World NEXT summary must not display virtual road grade: \(summary)")
        }

        // Selecting a new workout while away from Kelp World must discard old Kelp swim state
        engine.visualStyle = .forestValley
        engine.selectWorkout(Workout.sampleLibrary[0])
        XCTAssertFalse(engine.kelpSwimState.isInitialized)
        engine.visualStyle = .kelpWorld
        XCTAssertTrue(engine.kelpSwimState.isInitialized)
        XCTAssertEqual(engine.kelpSwimState.swimDistanceMeters, 0.0, accuracy: 1e-4)
    }

    func testKelpFaunaDensityPersistenceAndBalancedDefault() throws {
        let (engine, defaults, _) = makeIsolatedEngine()
        XCTAssertEqual(engine.kelpFaunaDensities, .default)
        for sp in KelpFaunaSpecies.allCases {
            XCTAssertEqual(engine.kelpFaunaDensities[sp], 0.60, accuracy: 1e-6)
        }

        var updated = KelpFaunaDensitySettings.default
        updated[.whale] = 1.0
        updated[.squid] = 0.25
        engine.kelpFaunaDensities = updated

        // Verify persisted in isolated UserDefaults and restored cleanly by a fresh engine
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ride-kelp-restore-\(UUID().uuidString)", isDirectory: true)
        tempDirs.append(dir)
        let restored = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: ActivityRecorder(activitiesDirectory: dir, iCloudMirrorDirectory: nil),
            userDefaults: defaults,
            appSupportDirectory: dir,
            audioCueHandler: { _ in }
        )
        createdEngines.append(restored)
        XCTAssertEqual(restored.kelpFaunaDensities[.whale], 1.0, accuracy: 1e-6)
        XCTAssertEqual(restored.kelpFaunaDensities[.squid], 0.25, accuracy: 1e-6)
        XCTAssertEqual(restored.kelpFaunaDensities[.shark], 0.60, accuracy: 1e-6)
    }

    func testKelpOceanFieldCachedByWorkoutIDAcrossFTPEdits() {
        let (engine, _, _) = makeIsolatedEngine()
        let f1 = engine.ensureKelpOceanField()
        engine.ftp = 320
        let f2 = engine.ensureKelpOceanField()
        XCTAssertEqual(f1.seed, f2.seed)
    }
}
