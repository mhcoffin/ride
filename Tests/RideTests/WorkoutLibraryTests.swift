import XCTest
@testable import Ride
@testable import RideWorld

final class WorkoutLibraryTests: XCTestCase {
    private var tempDirs: [URL] = []
    private var defaultsSuites: [String] = []

    override func tearDown() {
        for suite in defaultsSuites {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        defaultsSuites.removeAll()
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        super.tearDown()
    }

    private func makeIsolatedDefaults() -> UserDefaults {
        let suite = "com.ride.tests.library.\(UUID().uuidString)"
        defaultsSuites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func makeIsolatedTempDirectory(_ label: String = "ride-library-tests") -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
        tempDirs.append(dir)
        return dir
    }

    @MainActor
    private func makeEngine(
        workout: Workout = .arcadeShowcase,
        userDefaults: UserDefaults? = nil,
        appSupportDirectory: URL? = nil,
        activityRecorder: ActivityRecorder? = nil,
        startPlaying: Bool = false
    ) -> RideEngine {
        let defaults = userDefaults ?? makeIsolatedDefaults()
        let root = makeIsolatedTempDirectory("ride-lib-engine")
        let recorder = activityRecorder ?? ActivityRecorder(
            activitiesDirectory: root.appendingPathComponent("Activities", isDirectory: true),
            iCloudMirrorDirectory: nil
        )
        let appSupport = appSupportDirectory ?? root.appendingPathComponent("AppSupport", isDirectory: true)
        return RideEngine(
            workout: workout,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults, persistRememberedDevices: false),
            startPlaying: startPlaying,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: appSupport
        )
    }

    private func makeCustomWorkout(name: String, category: String = "Quick Entry") -> Workout {
        Workout(
            name: name,
            subtitle: "Custom test workout",
            category: category,
            intervals: [
                WorkoutInterval(name: "Warmup", duration: 60, startPowerFraction: 0.55),
                WorkoutInterval(name: "Work", duration: 120, startPowerFraction: 0.90),
                WorkoutInterval(name: "Cooldown", duration: 60, startPowerFraction: 0.45)
            ]
        )
    }

    @MainActor
    func testSampleLibraryHasStableBuiltInIDsAndInitialSelectionMatchesLibrary() {
        XCTAssertEqual(Workout.arcadeShowcase.id, Workout.sampleLibrary[0].id)
        XCTAssertEqual(Workout.sweetSpotClimb.id, Workout.sampleLibrary[1].id)
        XCTAssertEqual(Workout.thresholdOverUnders.id, Workout.sampleLibrary[2].id)
        XCTAssertEqual(Workout.vo2MaxSummitRepeats.id, Workout.sampleLibrary[3].id)
        XCTAssertEqual(Workout.enduranceAlpineTour.id, Workout.sampleLibrary[4].id)
        XCTAssertTrue(Workout.sampleLibrary.allSatisfy(\.isBuiltInSample))
        XCTAssertFalse(makeCustomWorkout(name: "Custom").isBuiltInSample)

        let engine = makeEngine(workout: .arcadeShowcase)
        XCTAssertEqual(engine.currentWorkout.id, Workout.sampleLibrary[0].id)
        XCTAssertTrue(engine.workouts.contains(where: { $0.id == engine.currentWorkout.id }))
        XCTAssertFalse(engine.hasDeletedSampleWorkouts)
    }

    @MainActor
    func testDeleteCustomWorkoutPersistsAcrossRestartAndLeavesActiveWorkoutUntouched() {
        let defaults = makeIsolatedDefaults()
        let appSupport = makeIsolatedTempDirectory("ride-custom-delete")
        let engine = makeEngine(userDefaults: defaults, appSupportDirectory: appSupport, startPlaying: true)

        let customA = makeCustomWorkout(name: "Morning Tempo")
        let customB = makeCustomWorkout(name: "Evening Threshold")
        engine.addAndSelectWorkout(customA, persist: true)
        engine.addAndSelectWorkout(customB, persist: true)
        engine.togglePlayPause() // Start playing customB
        engine.advanceClock(dt: 1.5)
        let elapsedBeforeDelete = engine.elapsed
        let courseVersionBeforeDelete = engine.courseVersion

        // Deleting an inactive custom workout should not disturb the active workout or playback.
        XCTAssertTrue(engine.canDeleteWorkout(customA))
        XCTAssertTrue(engine.deleteWorkout(customA))
        XCTAssertFalse(engine.workouts.contains(where: { $0.id == customA.id }))
        XCTAssertEqual(engine.currentWorkout.id, customB.id)
        XCTAssertTrue(engine.isPlaying)
        XCTAssertEqual(engine.elapsed, elapsedBeforeDelete, accuracy: 1e-6)
        XCTAssertEqual(engine.courseVersion, courseVersionBeforeDelete)

        // Reload engine from disk and verify customA stays deleted while customB remains.
        let reloaded = makeEngine(userDefaults: defaults, appSupportDirectory: appSupport)
        XCTAssertFalse(reloaded.workouts.contains(where: { $0.id == customA.id }))
        XCTAssertTrue(reloaded.workouts.contains(where: { $0.id == customB.id }))
        XCTAssertEqual(reloaded.workouts.count, Workout.sampleLibrary.count + 1)

        // Deleting the last remaining custom workout persists an empty custom list.
        XCTAssertTrue(reloaded.deleteWorkout(customB))
        let reloadedAgain = makeEngine(userDefaults: defaults, appSupportDirectory: appSupport)
        XCTAssertEqual(reloadedAgain.workouts.map(\.id), Workout.sampleLibrary.map(\.id))
    }

    @MainActor
    func testDeleteActiveWorkoutSwitchesToAdjacentFallbackAndAutoSavesRealRide() throws {
        let defaults = makeIsolatedDefaults()
        let root = makeIsolatedTempDirectory("ride-active-delete")
        let recorder = ActivityRecorder(
            activitiesDirectory: root.appendingPathComponent("Activities", isDirectory: true),
            iCloudMirrorDirectory: nil
        )
        let engine = makeEngine(
            userDefaults: defaults,
            appSupportDirectory: root.appendingPathComponent("AppSupport", isDirectory: true),
            activityRecorder: recorder
        )

        // Check fallback prediction for first, middle, and last workouts.
        let first = engine.workouts[0]
        let middle = engine.workouts[2]
        let last = engine.workouts[engine.workouts.count - 1]
        XCTAssertEqual(engine.fallbackWorkoutIfDeleted(first)?.id, engine.workouts[1].id)
        XCTAssertEqual(engine.fallbackWorkoutIfDeleted(middle)?.id, engine.workouts[3].id)
        XCTAssertEqual(engine.fallbackWorkoutIfDeleted(last)?.id, engine.workouts[engine.workouts.count - 2].id)

        // Start a real Bluetooth ride on the last workout.
        engine.trainerMode = .bluetooth
        engine.selectWorkout(last, startPlaying: false)
        for _ in 0..<8 {
            engine.injectTelemetryForTesting(TrainerTelemetry(watts: 215, cadenceRPM: 90, heartRateBPM: 142))
            engine.advanceClock(dt: 1.0)
        }
        XCTAssertTrue(recorder.canFinishRide)
        XCTAssertFalse(recorder.isCurrentSessionSimulated)

        let expectedFallback = try XCTUnwrap(engine.fallbackWorkoutIfDeleted(last))
        let versionBefore = engine.courseVersion

        XCTAssertTrue(engine.deleteWorkout(last))
        XCTAssertEqual(recorder.savedActivities.count, 1, "Deleting the active workout during a real BLE ride must auto-save the ride")
        XCTAssertEqual(engine.currentWorkout.id, expectedFallback.id)
        XCTAssertEqual(engine.courseVersion, versionBefore + 1)
        XCTAssertTrue(engine.isWaitingToStart)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertFalse(engine.workouts.contains(where: { $0.id == last.id }))
    }

    @MainActor
    func testDeleteBuiltInWorkoutPersistsAcrossRestartAndCanRestoreBuiltIns() {
        let defaults = makeIsolatedDefaults()
        let appSupport = makeIsolatedTempDirectory("ride-builtin-delete")
        let engine = makeEngine(workout: .arcadeShowcase, userDefaults: defaults, appSupportDirectory: appSupport)

        let custom = makeCustomWorkout(name: "My Custom Climb")
        engine.addAndSelectWorkout(custom, persist: true)
        engine.selectWorkout(.arcadeShowcase, startPlaying: false)

        // Delete the default Showcase workout and Endurance workout.
        XCTAssertTrue(engine.deleteWorkout(.arcadeShowcase))
        XCTAssertTrue(engine.deleteWorkout(.enduranceAlpineTour))
        XCTAssertTrue(engine.hasDeletedSampleWorkouts)
        XCTAssertEqual(engine.currentWorkout.id, Workout.sweetSpotClimbID)
        XCTAssertFalse(engine.workouts.contains(where: { $0.id == Workout.arcadeShowcaseID }))
        XCTAssertFalse(engine.workouts.contains(where: { $0.id == Workout.enduranceAlpineTourID }))

        // Restarting with default .arcadeShowcase must not resurrect the deleted sample workout.
        let reloaded = makeEngine(workout: .arcadeShowcase, userDefaults: defaults, appSupportDirectory: appSupport)
        XCTAssertTrue(reloaded.hasDeletedSampleWorkouts)
        XCTAssertFalse(reloaded.workouts.contains(where: { $0.id == Workout.arcadeShowcaseID }))
        XCTAssertFalse(reloaded.workouts.contains(where: { $0.id == Workout.enduranceAlpineTourID }))
        XCTAssertEqual(reloaded.currentWorkout.id, custom.id, "Initial workout should fall back to first remaining Library item when default sample was deleted")

        // Restoring built-in workouts brings all 5 back in canonical order below custom workouts.
        reloaded.restoreBuiltInWorkouts()
        XCTAssertFalse(reloaded.hasDeletedSampleWorkouts)
        XCTAssertEqual(reloaded.workouts.first?.id, custom.id)
        XCTAssertEqual(
            Array(reloaded.workouts.dropFirst().map(\.id)),
            Workout.sampleLibrary.map(\.id)
        )

        // Restored state persists across restart.
        let afterRestore = makeEngine(workout: .arcadeShowcase, userDefaults: defaults, appSupportDirectory: appSupport)
        XCTAssertFalse(afterRestore.hasDeletedSampleWorkouts)
        XCTAssertEqual(afterRestore.workouts.count, Workout.sampleLibrary.count + 1)
        XCTAssertEqual(afterRestore.currentWorkout.id, Workout.arcadeShowcaseID)

        // Re-adding a deleted built-in sample via addAndSelectWorkout clears its deleted flag across restart.
        XCTAssertTrue(afterRestore.deleteWorkout(.sweetSpotClimb))
        XCTAssertTrue(afterRestore.hasDeletedSampleWorkouts)
        afterRestore.addAndSelectWorkout(.sweetSpotClimb, persist: true)
        XCTAssertFalse(afterRestore.hasDeletedSampleWorkouts)
        let afterReadd = makeEngine(workout: .arcadeShowcase, userDefaults: defaults, appSupportDirectory: appSupport)
        XCTAssertFalse(afterReadd.hasDeletedSampleWorkouts)
        XCTAssertTrue(afterReadd.workouts.contains(where: { $0.id == Workout.sweetSpotClimbID }))
    }

    @MainActor
    func testCannotDeleteLastRemainingWorkoutAndExternalStorageResetRecovery() throws {
        let defaults = makeIsolatedDefaults()
        let appSupport = makeIsolatedTempDirectory("ride-last-workout")
        let engine = makeEngine(userDefaults: defaults, appSupportDirectory: appSupport)

        // Deleting an unknown ID returns false cleanly while multiple workouts exist.
        XCTAssertGreaterThan(engine.workouts.count, 1)
        XCTAssertFalse(engine.canDeleteWorkout(id: UUID()))
        XCTAssertFalse(engine.deleteWorkout(id: UUID()))

        let soloCustom = makeCustomWorkout(name: "Only Remaining Workout")
        engine.addAndSelectWorkout(soloCustom, persist: true)

        // Delete all 5 built-in sample workouts, leaving only soloCustom.
        for sample in Workout.sampleLibrary {
            XCTAssertTrue(engine.deleteWorkout(sample))
        }
        XCTAssertEqual(engine.workouts.map(\.id), [soloCustom.id])
        XCTAssertFalse(engine.canDeleteWorkout(soloCustom))
        XCTAssertNil(engine.fallbackWorkoutIfDeleted(soloCustom))
        XCTAssertFalse(engine.deleteWorkout(soloCustom), "Must never allow deleting the last remaining workout")
        XCTAssertEqual(engine.workouts.count, 1)

        // If saved_workouts.json is externally removed while all built-ins were hidden, launch recovers safely.
        let savedURL = appSupport.appendingPathComponent("saved_workouts.json")
        try FileManager.default.removeItem(at: savedURL)
        let recovered = makeEngine(userDefaults: defaults, appSupportDirectory: appSupport)
        XCTAssertEqual(recovered.workouts.map(\.id), Workout.sampleLibrary.map(\.id))
        XCTAssertFalse(recovered.hasDeletedSampleWorkouts)
        XCTAssertEqual(recovered.currentWorkout.id, Workout.arcadeShowcaseID)
    }

    @MainActor
    func testCustomWorkoutWithSameNameAndCategoryAsBuiltInIsPersistedAndIndependentlyDeletable() {
        let defaults = makeIsolatedDefaults()
        let appSupport = makeIsolatedTempDirectory("ride-name-collision")
        let engine = makeEngine(userDefaults: defaults, appSupportDirectory: appSupport)

        let customMatchingBuiltIn = makeCustomWorkout(
            name: Workout.arcadeShowcase.name,
            category: Workout.arcadeShowcase.category
        )
        engine.addAndSelectWorkout(customMatchingBuiltIn, persist: true)

        // Both the custom workout and the built-in sample should coexist despite matching name and category.
        XCTAssertTrue(engine.workouts.contains(where: { $0.id == customMatchingBuiltIn.id }))
        XCTAssertTrue(engine.workouts.contains(where: { $0.id == Workout.arcadeShowcaseID }))

        // Both persist across restart.
        let reloaded = makeEngine(userDefaults: defaults, appSupportDirectory: appSupport)
        XCTAssertTrue(reloaded.workouts.contains(where: { $0.id == customMatchingBuiltIn.id }))
        XCTAssertTrue(reloaded.workouts.contains(where: { $0.id == Workout.arcadeShowcaseID }))

        // Deleting the custom workout leaves the built-in sample intact.
        XCTAssertTrue(reloaded.deleteWorkout(customMatchingBuiltIn))
        XCTAssertFalse(reloaded.workouts.contains(where: { $0.id == customMatchingBuiltIn.id }))
        XCTAssertTrue(reloaded.workouts.contains(where: { $0.id == Workout.arcadeShowcaseID }))
    }

    @MainActor
    func testResumeRecoveredRideDoesNotResurrectDeletedCustomOrBuiltInWorkouts() {
        let defaults = makeIsolatedDefaults()
        let root = makeIsolatedTempDirectory("ride-recovery-no-resurrect")
        let activitiesDir = root.appendingPathComponent("Activities", isDirectory: true)
        let appSupport = root.appendingPathComponent("AppSupport", isDirectory: true)

        // 1. Custom workout: record real ride -> crash checkpoint -> relaunch -> delete custom -> resume -> import another -> relaunch.
        let customDeleted = makeCustomWorkout(name: "Deleted Crash Workout")
        let recorder1 = ActivityRecorder(activitiesDirectory: activitiesDir, iCloudMirrorDirectory: nil)
        let engine1 = makeEngine(
            userDefaults: defaults,
            appSupportDirectory: appSupport,
            activityRecorder: recorder1
        )
        engine1.addAndSelectWorkout(customDeleted, persist: true)
        engine1.trainerMode = .bluetooth
        for _ in 0..<8 {
            engine1.injectTelemetryForTesting(TrainerTelemetry(watts: 220, cadenceRPM: 90, heartRateBPM: 145))
            engine1.advanceClock(dt: 1.0)
        }
        engine1.flushRecoveryCheckpoint(sync: true)

        let recorder2 = ActivityRecorder(activitiesDirectory: activitiesDir, iCloudMirrorDirectory: nil)
        let engine2 = makeEngine(
            userDefaults: defaults,
            appSupportDirectory: appSupport,
            activityRecorder: recorder2
        )
        XCTAssertNotNil(recorder2.pendingRecoveryCheckpoint)
        XCTAssertTrue(engine2.deleteWorkout(customDeleted))
        XCTAssertFalse(engine2.workouts.contains(where: { $0.id == customDeleted.id }))

        XCTAssertTrue(engine2.resumeRecoveredRide())
        XCTAssertEqual(engine2.currentWorkout.id, customDeleted.id)
        XCTAssertFalse(engine2.workouts.contains(where: { $0.id == customDeleted.id }), "Resuming recovery must not reinsert a deleted custom workout into the Library")

        // Trigger another custom persistence write and verify the deleted workout does not come back on restart.
        let customKept = makeCustomWorkout(name: "Kept Workout")
        engine2.addAndSelectWorkout(customKept, persist: true)

        let engine3 = makeEngine(userDefaults: defaults, appSupportDirectory: appSupport)
        XCTAssertFalse(engine3.workouts.contains(where: { $0.id == customDeleted.id }))
        XCTAssertTrue(engine3.workouts.contains(where: { $0.id == customKept.id }))

        // 2. Built-in workout: delete built-in while its recovery checkpoint is pending -> resume -> stays deleted & Restore stays available.
        let builtInActivitiesDir = root.appendingPathComponent("BuiltInActivities", isDirectory: true)
        let recorder4 = ActivityRecorder(activitiesDirectory: builtInActivitiesDir, iCloudMirrorDirectory: nil)
        let engine4 = makeEngine(
            workout: .sweetSpotClimb,
            userDefaults: defaults,
            appSupportDirectory: appSupport,
            activityRecorder: recorder4
        )
        engine4.trainerMode = .bluetooth
        for _ in 0..<8 {
            engine4.injectTelemetryForTesting(TrainerTelemetry(watts: 210, cadenceRPM: 88, heartRateBPM: 140))
            engine4.advanceClock(dt: 1.0)
        }
        engine4.flushRecoveryCheckpoint(sync: true)

        let recorder5 = ActivityRecorder(activitiesDirectory: builtInActivitiesDir, iCloudMirrorDirectory: nil)
        let engine5 = makeEngine(
            userDefaults: defaults,
            appSupportDirectory: appSupport,
            activityRecorder: recorder5
        )
        XCTAssertTrue(engine5.deleteWorkout(.sweetSpotClimb))
        XCTAssertTrue(engine5.hasDeletedSampleWorkouts)
        XCTAssertTrue(engine5.resumeRecoveredRide())
        XCTAssertEqual(engine5.currentWorkout.id, Workout.sweetSpotClimbID)
        XCTAssertFalse(engine5.workouts.contains(where: { $0.id == Workout.sweetSpotClimbID }))
        XCTAssertTrue(engine5.hasDeletedSampleWorkouts, "Restore Built-in must stay available after resuming a deleted built-in ride")
    }

    @MainActor
    func testDeleteCustomWorkoutFailsCleanlyWhenDiskWriteFails() throws {
        let defaults = makeIsolatedDefaults()
        let appSupport = makeIsolatedTempDirectory("ride-delete-write-fail")
        let engine = makeEngine(userDefaults: defaults, appSupportDirectory: appSupport)

        let custom = makeCustomWorkout(name: "Protected By Disk Error")
        engine.addAndSelectWorkout(custom, persist: true)

        // Replace saved_workouts.json with a directory so writing the updated JSON fails.
        let savedURL = appSupport.appendingPathComponent("saved_workouts.json")
        try FileManager.default.removeItem(at: savedURL)
        try FileManager.default.createDirectory(at: savedURL, withIntermediateDirectories: true)

        XCTAssertFalse(engine.deleteWorkout(custom))
        XCTAssertTrue(engine.workouts.contains(where: { $0.id == custom.id }), "Failed disk persistence must leave the workout in memory")
        XCTAssertEqual(engine.currentWorkout.id, custom.id)
        XCTAssertNotNil(engine.importError)
    }

    @MainActor
    func testDeleteActiveWorkoutAbortsAndPreservesRealRideWhenAutoSaveFails() throws {
        let defaults = makeIsolatedDefaults()
        let root = makeIsolatedTempDirectory("ride-autosave-fail")
        let appSupport = root.appendingPathComponent("AppSupport", isDirectory: true)
        // Point activitiesDirectory at a regular file so creating/writing FIT files throws.
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let blockedActivitiesURL = root.appendingPathComponent("BlockedActivitiesFile")
        try Data("not a directory".utf8).write(to: blockedActivitiesURL)
        let recorder = ActivityRecorder(activitiesDirectory: blockedActivitiesURL, iCloudMirrorDirectory: nil)

        let engine = makeEngine(
            userDefaults: defaults,
            appSupportDirectory: appSupport,
            activityRecorder: recorder
        )
        let customActive = makeCustomWorkout(name: "Active Unsavable Ride")
        engine.addAndSelectWorkout(customActive, persist: true)
        engine.trainerMode = .bluetooth
        for _ in 0..<8 {
            engine.injectTelemetryForTesting(TrainerTelemetry(watts: 230, cadenceRPM: 92, heartRateBPM: 150))
            engine.advanceClock(dt: 1.0)
        }
        XCTAssertTrue(recorder.canFinishRide)
        XCTAssertFalse(recorder.isCurrentSessionSimulated)

        XCTAssertFalse(engine.deleteWorkout(customActive))
        XCTAssertTrue(engine.workouts.contains(where: { $0.id == customActive.id }), "Failed auto-save must abort deletion")
        XCTAssertEqual(engine.currentWorkout.id, customActive.id)
        XCTAssertTrue(recorder.canFinishRide, "Failed auto-save must preserve the active ride recording")
        XCTAssertNotNil(engine.importError)

        // Custom workout must also still be persisted on disk after rollback.
        let reloaded = makeEngine(userDefaults: defaults, appSupportDirectory: appSupport)
        XCTAssertTrue(reloaded.workouts.contains(where: { $0.id == customActive.id }))
    }
}
