import XCTest
@testable import Ride
@testable import RideWorld

final class SkyFlightResumeTests: XCTestCase {
    @MainActor
    private func withEngine(_ body: (RideEngine) -> Void) {
        let suite = "RideTests.SkyFlightResume.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let workout = Workout(
            id: UUID(uuidString: "91554BC0-8970-4DF3-BF9B-243BC3DB5855")!,
            name: "Sky flight",
            intervals: [
                WorkoutInterval(name: "Easy", duration: 60, startPowerFraction: 0.48),
                WorkoutInterval(name: "Surge", duration: 60, startPowerFraction: 1.18),
                WorkoutInterval(name: "Recovery", duration: 60, startPowerFraction: 0.45)
            ]
        )
        let engine = RideEngine(
            workout: workout,
            loadPersistedCustomJersey: false,
            activityRecorder: ActivityRecorder(activitiesDirectory: directory, iCloudMirrorDirectory: nil),
            userDefaults: defaults,
            appSupportDirectory: directory,
            audioCueHandler: { _ in }
        )
        defer {
            engine.freeze()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        engine.ergControlMode = .strictERG
        body(engine)
    }

    @MainActor
    func testReturnPreservesFlightAndLevelsWingsWithoutResumingTurn() {
        withEngine { engine in
            engine.visualStyle = .skyIslands
            let opening = engine.skyFlightState
            engine.seek(to: 75)
            engine.setSimulatedCadenceOverride(110)
            let start = Date().addingTimeInterval(-16.1)
            engine.advanceClock(dt: 0.05, now: start)
            engine.setLookRightHeld(true, at: start)
            engine.advanceClock(dt: 1, now: start.addingTimeInterval(1))
            let saved = engine.skyFlightState
            let wispPhase = engine.skyWorkoutCueState.wispPhaseOffset
            XCTAssertGreaterThan(wispPhase, 0)
            XCTAssertNotEqual(saved.worldY, opening.worldY)
            XCTAssertGreaterThan(saved.headingRadians, 0)
            XCTAssertGreaterThan(saved.bankAngle, 0)
            XCTAssertGreaterThan(saved.flightDistanceMeters, 0)

            var now = start.addingTimeInterval(1)
            for world in [VisualStyle.forestValley, .alpineHigh, .riverValley] {
                engine.visualStyle = world
                now.addTimeInterval(5)
                engine.advanceClock(dt: 5, now: now)
                let road = engine.makeRenderSnapshot(frameDelta: 5, now: now)
                XCTAssertFalse(road.skyFlight.isInitialized)
                XCTAssertFalse(road.skyWorkoutCue.isInitialized)
                engine.visualStyle = .skyIslands
                let resumed = engine.skyFlightState
                XCTAssertEqual(engine.skyWorkoutCueState.wispPhaseOffset, wispPhase)
                XCTAssertEqual(resumed.worldPosition, saved.worldPosition)
                XCTAssertEqual(resumed.flightDistanceMeters, saved.flightDistanceMeters)
                XCTAssertEqual(resumed.headingRadians, saved.headingRadians)
                XCTAssertEqual(engine.skyBankTrimNotch, 0)
                XCTAssertEqual(resumed.bankTrimNotch, 0)
                XCTAssertEqual(resumed.bankAngle, 0)
            }
            engine.setLookRightHeld(false)
            // A frame and tick ending just before re-entry belong entirely to the road ride.
            let beforeReturn = now.addingTimeInterval(0.1)
            let preview = engine.makeRenderSnapshot(frameDelta: 0, now: beforeReturn)
            XCTAssertEqual(preview.skyFlight.worldPosition, saved.worldPosition)
            let elapsed = engine.elapsed
            engine.advanceClock(dt: 0.1, now: beforeReturn)
            XCTAssertEqual(engine.elapsed, elapsed + 0.1, accuracy: 1e-6)
            XCTAssertEqual(engine.skyFlightState.worldPosition, saved.worldPosition)
            engine.advanceClock(dt: 0.1, now: Date().addingTimeInterval(0.1))
            XCTAssertGreaterThan(engine.skyFlightState.flightDistanceMeters, saved.flightDistanceMeters)
            XCTAssertEqual(engine.skyFlightState.headingRadians, saved.headingRadians, accuracy: 1e-6)
            XCTAssertEqual(engine.skyFlightState.bankAngle, 0)
        }
    }

    @MainActor
    func testReturnRefreshesDriftingCloudsAndWorkoutForecastBeforeNextTick() {
        withEngine { engine in
            _ = engine.makeRenderSnapshot(frameDelta: 900)
            engine.visualStyle = .skyIslands
            engine.advanceClock(dt: 1)
            let saved = engine.skyFlightState
            XCTAssertEqual(engine.skyWorkoutCueState.workoutEffort, 0)
            _ = engine.makeRenderSnapshot(frameDelta: 2)
            engine.visualStyle = .forestValley
            let roadTick = Date()
            engine.advanceClock(dt: 109, now: roadTick)
            _ = engine.makeRenderSnapshot(frameDelta: 2048)
            engine.visualStyle = .skyIslands

            let expected = SkyIslandsField.sampleCloudVolume(at: saved.worldPosition, time: 2050)
            XCTAssertNotEqual(expected.density, saved.cloudDensity)
            XCTAssertEqual(engine.skyFlightState.cloudDensity, expected.density)
            XCTAssertEqual(engine.skyFlightState.cloudUpdraftMS, expected.towerUpdraftMS)
            XCTAssertEqual(engine.skyFlightState.isInsideCloud, expected.isInsideCloud)
            let cue = engine.skyWorkoutCueState
            XCTAssertEqual(cue.workoutEffort, 1)
            XCTAssertEqual(cue.nextTransitionSeconds, 10)
            XCTAssertEqual(cue.nextZone, .recovery)
            XCTAssertEqual(cue.weatherFrontDirection, -1)
            XCTAssertGreaterThan(cue.weatherFrontIntensity, 0)
            let snapshot = engine.makeRenderSnapshot(frameDelta: 0, now: roadTick)
            XCTAssertEqual(snapshot.visualTime, 2050)
            XCTAssertEqual(snapshot.skyFlight.worldPosition, saved.worldPosition)
            XCTAssertEqual(snapshot.skyWorkoutCue.workoutEffort, 1)
            XCTAssertEqual(snapshot.skyWorkoutCue.nextTransitionSeconds, 10)
        }
    }

    @MainActor
    func testPausedCloudsDriftAndFreezeStillStopsTimeWhileAway() {
        withEngine { engine in
            engine.visualStyle = .skyIslands
            engine.ergControlMode = .softERG
            engine.advanceClock(dt: 1)
            engine.pause()
            let saved = engine.skyFlightState
            engine.visualStyle = .riverValley
            _ = engine.makeRenderSnapshot(frameDelta: 12)
            engine.freeze()
            _ = engine.makeRenderSnapshot(frameDelta: 30)
            engine.visualStyle = .skyIslands
            let frozen = engine.makeRenderSnapshot(frameDelta: 5)
            XCTAssertEqual(frozen.visualTime, 12)
            XCTAssertEqual(frozen.skyFlight.worldPosition, saved.worldPosition)
            engine.unfreeze()
            let paused = engine.makeRenderSnapshot(frameDelta: 3)
            XCTAssertEqual(paused.visualTime, 15)
            XCTAssertEqual(paused.skyFlight.worldPosition, saved.worldPosition)
            XCTAssertFalse(engine.isPlaying)
        }
    }

    @MainActor
    func testRestartAndNewWorkoutDiscardFlightEvenWhileAway() {
        withEngine { engine in
            engine.visualStyle = .skyIslands
            for workout in [engine.currentWorkout, .arcadeShowcase] {
                engine.seek(to: 75)
                engine.advanceClock(dt: 1)
                XCTAssertGreaterThan(engine.skyWorkoutCueState.wispPhaseOffset, 0)
                XCTAssertGreaterThan(engine.skyFlightState.flightDistanceMeters, 0)
                engine.visualStyle = .alpineHigh
                engine.selectWorkout(workout)
                _ = engine.makeRenderSnapshot(frameDelta: 100)
                engine.visualStyle = .skyIslands
                let opening = engine.makeRenderSnapshot(frameDelta: 0)
                var fresh = SkyFlightController()
                fresh.reset(field: engine.ensureSkyIslandsField())
                XCTAssertEqual(opening.visualTime, 0)
                XCTAssertEqual(opening.skyFlight.worldPosition, fresh.worldPosition)
                XCTAssertEqual(opening.skyFlight.flightDistanceMeters, 0)
                XCTAssertEqual(opening.skyWorkoutCue.wispPhaseOffset, 0)
                engine.togglePlayPause()
            }
        }
    }
}
