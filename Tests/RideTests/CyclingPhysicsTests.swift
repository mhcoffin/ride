import XCTest
import SwiftUI
@testable import Ride
@testable import RideWorld

final class CyclingPhysicsTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "com.ride.tests.physics.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    @MainActor
    private func makeIsolatedEngine(
        workout: Workout,
        defaults: UserDefaults,
        tempDir: URL,
        startPlaying: Bool = true
    ) -> RideEngine {
        let recorder = ActivityRecorder(activitiesDirectory: tempDir, iCloudMirrorDirectory: nil)
        return RideEngine(
            workout: workout,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults, persistRememberedDevices: false),
            startPlaying: startPlaying,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir
        )
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ride-physics-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testSteadyStatePowerBalanceRoundTripAndRealWorldBenchmarks() {
        // 1. Round-trip: requiredPowerWatts(steadyStateSpeedMS(P)) == P across climbs, flats, and descents
        for riderKg in [55.0, 75.0, 105.0] {
            for grade in [-0.04, 0.0, 0.04, 0.08, 0.12] {
                for watts in [100.0, 200.0, 320.0] {
                    let v = CyclingPhysics.steadyStateSpeedMS(watts: watts, grade: grade, riderWeightKg: riderKg)
                    let pBack = CyclingPhysics.requiredPowerWatts(speedMS: v, grade: grade, riderWeightKg: riderKg)
                    XCTAssertEqual(pBack, watts, accuracy: 0.05, "Power balance round-trip failed for \(riderKg)kg, grade=\(grade), P=\(watts)W")
                }
            }
        }

        // 2. Real-world benchmark speeds for 75 kg rider + 8.5 kg bike (CdA = 0.34, Crr = 0.004, eta = 0.975)
        // Flat (0%) at 250 W -> ~10.3–10.6 m/s (~37–38 km/h / ~23 mph)
        let flat250 = CyclingPhysics.steadyStateSpeedMS(watts: 250, grade: 0.0, riderWeightKg: 75.0)
        XCTAssertGreaterThan(flat250 * 3.6, 36.0)
        XCTAssertLessThan(flat250 * 3.6, 39.5)

        // Steep climb (+8%) at 260 W -> ~3.4–3.7 m/s (~12.2–13.3 km/h / ~7.6–8.3 mph)
        let climb8 = CyclingPhysics.steadyStateSpeedMS(watts: 260, grade: 0.08, riderWeightKg: 75.0)
        XCTAssertGreaterThan(climb8 * 3.6, 12.0)
        XCTAssertLessThan(climb8 * 3.6, 13.8)

        // Recovery descent (-4%) at 100 W -> ~13.0–14.5 m/s (~47–52 km/h / ~29–32 mph)
        let desc4 = CyclingPhysics.steadyStateSpeedMS(watts: 100, grade: -0.04, riderWeightKg: 75.0)
        XCTAssertGreaterThan(desc4 * 3.6, 46.0)
        XCTAssertLessThan(desc4 * 3.6, 54.0)

        // Coasting (0 W): stops on flat/uphill, reaches finite terminal velocity on -5% descent
        XCTAssertEqual(CyclingPhysics.steadyStateSpeedMS(watts: 0, grade: 0.0, riderWeightKg: 75.0), 0.0, accuracy: 1e-9)
        XCTAssertEqual(CyclingPhysics.steadyStateSpeedMS(watts: 0, grade: 0.06, riderWeightKg: 75.0), 0.0, accuracy: 1e-9)
        let coastDesc = CyclingPhysics.steadyStateSpeedMS(watts: 0, grade: -0.05, riderWeightKg: 75.0)
        XCTAssertGreaterThan(coastDesc * 3.6, 45.0)
        XCTAssertLessThan(coastDesc * 3.6, 62.0)
    }

    func testWeightEffectsAcrossClimbsFlatsAndDescents() {
        // Lighter rider climbs substantially faster at identical power
        let vLightClimb = CyclingPhysics.steadyStateSpeedMS(watts: 250, grade: 0.08, riderWeightKg: 60.0)
        let vHeavyClimb = CyclingPhysics.steadyStateSpeedMS(watts: 250, grade: 0.08, riderWeightKg: 95.0)
        XCTAssertGreaterThan(vLightClimb, vHeavyClimb * 1.35)

        // Heavier rider rolls faster on steep coasting descents (mass scales faster than CdA ~ m^0.4)
        let vLightCoast = CyclingPhysics.steadyStateSpeedMS(watts: 0, grade: -0.06, riderWeightKg: 60.0)
        let vHeavyCoast = CyclingPhysics.steadyStateSpeedMS(watts: 0, grade: -0.06, riderWeightKg: 95.0)
        XCTAssertGreaterThan(vHeavyCoast, vLightCoast)
    }

    func testInertiaIntegratorConvergesAndCarriesMomentum() {
        // Starting from 0 m/s at 250 W on flat accelerates smoothly and converges to steady-state
        let steady = CyclingPhysics.steadyStateSpeedMS(watts: 250, grade: 0.0, riderWeightKg: 75.0)
        var v = 0.0
        for _ in 0..<10 { // 1 second
            v = CyclingPhysics.stepSpeedMS(currentSpeedMS: v, watts: 250, grade: 0.0, riderWeightKg: 75.0, dt: 0.1)
        }
        XCTAssertGreaterThan(v, 2.0, "Should accelerate smoothly from standstill")
        XCTAssertLessThan(v, steady * 0.7, "Inertia should prevent teleporting to steady-state speed in 1s")

        for _ in 0..<1200 { // 120 seconds -> steady state (aero damping tau ~15s)
            v = CyclingPhysics.stepSpeedMS(currentSpeedMS: v, watts: 250, grade: 0.0, riderWeightKg: 75.0, dt: 0.1)
        }
        XCTAssertEqual(v, steady, accuracy: 0.02)

        // Entering an 8% climb at 13 m/s carries momentum rather than snapping instantaneously
        let climbSteady = CyclingPhysics.steadyStateSpeedMS(watts: 260, grade: 0.08, riderWeightKg: 75.0)
        let after1s = CyclingPhysics.stepSpeedMS(currentSpeedMS: 13.0, watts: 260, grade: 0.08, riderWeightKg: 75.0, dt: 1.0)
        XCTAssertLessThan(after1s, 13.0)
        XCTAssertGreaterThan(after1s, climbSteady + 4.0)

        // Stopping pedaling uphill decelerates smoothly to 0 m/s without going negative
        var vCoast = 4.0
        for _ in 0..<100 {
            vCoast = CyclingPhysics.stepSpeedMS(currentSpeedMS: vCoast, watts: 0.0, grade: 0.08, riderWeightKg: 75.0, dt: 0.1)
        }
        XCTAssertEqual(vCoast, 0.0, accuracy: 1e-6)

        // Active pedaling from a standing start (0 m/s) on steep climbs at low watts (25W, 60W, 80W, and 86W @ 7.2% / 0.05s)
        // must accelerate monotonically to exact >= 3.0 mph without stalling or RK2 midpoint wobble.
        for (lowWatts, grade, stepDt, steps) in [
            (25.0, 0.0812, 0.1, 40),
            (60.0, 0.0812, 0.1, 40),
            (80.0, 0.0812, 0.1, 40),
            (86.0, 0.0720, 0.05, 1200)
        ] {
            var vStart = 0.0
            for _ in 0..<steps {
                vStart = CyclingPhysics.stepSpeedMS(
                    currentSpeedMS: vStart,
                    watts: lowWatts,
                    grade: grade,
                    riderWeightKg: 75.0,
                    dt: stepDt,
                    maintainActiveSpeedFloor: true
                )
            }
            XCTAssertGreaterThanOrEqual(
                vStart,
                CyclingPhysics.minimumSpeedMS - 1e-9,
                "Standing start at \(lowWatts) W on \(grade * 100)% climb must reach >= 3.0 mph (got \(vStart * 2.23694) mph)"
            )
            // When physical steady-state speed is below the 3.0 mph floor, subsequent steps at the floor
            // must stay pinned cleanly without RK2 midpoint wobble.
            if CyclingPhysics.steadyStateSpeedMS(watts: lowWatts, grade: grade, riderWeightKg: 75.0) < CyclingPhysics.minimumSpeedMS {
                let nextV = CyclingPhysics.stepSpeedMS(
                    currentSpeedMS: CyclingPhysics.minimumSpeedMS,
                    watts: lowWatts,
                    grade: grade,
                    riderWeightKg: 75.0,
                    dt: stepDt,
                    maintainActiveSpeedFloor: true
                )
                XCTAssertEqual(nextV, CyclingPhysics.minimumSpeedMS, accuracy: 1e-9, "Speed at 3.0 mph floor must stay steady without midpoint wobble")
            }
        }
    }

    func testDrivetrainPresetsGearsAndKinematics() {
        let road = DrivetrainPreset.road
        let climbing = DrivetrainPreset.climbing

        XCTAssertEqual(road.lowestGear, BicycleGear(frontTeeth: 34, rearTeeth: 34))
        XCTAssertEqual(road.highestGear, BicycleGear(frontTeeth: 50, rearTeeth: 11))
        XCTAssertEqual(climbing.lowestGear, BicycleGear(frontTeeth: 30, rearTeeth: 36))
        XCTAssertEqual(climbing.highestGear, BicycleGear(frontTeeth: 46, rearTeeth: 11))
        XCTAssertLessThan(climbing.minGearRatio, road.minGearRatio)
        XCTAssertLessThan(climbing.maxGearRatio, road.maxGearRatio)

        // Usable gears are sorted strictly non-decreasing in ratio
        for preset in DrivetrainPreset.allCases {
            let gears = preset.usableGears
            XCTAssertEqual(gears.count, 20)
            for i in 1..<gears.count {
                XCTAssertGreaterThanOrEqual(gears[i].ratio, gears[i - 1].ratio)
            }
        }

        // Exact speed <-> cadence kinematic inverse
        let gear = BicycleGear(frontTeeth: 50, rearTeeth: 17)
        let speed = road.speedMS(cadenceRPM: 90.0, gear: gear)
        let rpmBack = road.cadenceRPM(speedMS: speed, gear: gear)
        XCTAssertEqual(rpmBack, 90.0, accuracy: 1e-9)

        // At slow climbing speed (~2.0 m/s), Climbing drivetrain achieves higher cadence than Road in lowest gear
        let roadLowestRPM = road.cadenceRPM(speedMS: 2.0, gear: road.lowestGear)
        let climbingLowestRPM = climbing.cadenceRPM(speedMS: 2.0, gear: climbing.lowestGear)
        XCTAssertGreaterThan(climbingLowestRPM, roadLowestRPM + 8.0)

        // matchingGear recovers the exact gear for a given (speed, cadence)
        let matched = road.matchingGear(forSpeedMS: speed, actualCadenceRPM: 90.0)
        XCTAssertEqual(matched, gear)

        // Hysteresis in matchingGear prevents ±1 RPM jitter from flickering between adjacent overlapping ratios (34x13 vs 50x19)
        let flatSpeed = 8.38
        let initial = road.matchingGear(forSpeedMS: flatSpeed, actualCadenceRPM: 90.0)
        let jitterDown = road.matchingGear(forSpeedMS: flatSpeed, actualCadenceRPM: 89.0, currentGear: initial, hysteresisRatioFraction: 0.03)
        let jitterUp = road.matchingGear(forSpeedMS: flatSpeed, actualCadenceRPM: 91.0, currentGear: initial, hysteresisRatioFraction: 0.03)
        XCTAssertEqual(jitterDown, initial, "±1 RPM jitter should not flicker between overlapping chainring gears")
        XCTAssertEqual(jitterUp, initial, "±1 RPM jitter should not flicker between overlapping chainring gears")

        // selectGear prefers staying on the current chainring instead of chattering front rings as speed rises smoothly
        var g = road.lowestGear
        var frontShifts = 0
        for spd in stride(from: 2.0, through: 13.0, by: 0.25) {
            let next = road.selectGear(forSpeedMS: spd, preferredCadenceRPM: 88.0, currentGear: g, hysteresisRPM: 6.0)
            if next.frontTeeth != g.frontTeeth { frontShifts += 1 }
            g = next
        }
        XCTAssertLessThanOrEqual(frontShifts, 1, "Smoothly accelerating from 2 to 13 m/s should shift front chainring at most once (got \(frontShifts))")
    }

    func testCourseGradesConstrainedOnlyAtExtremesAndNeverBelow3MPH() {
        // Typical 3.5 W/kg rider (75 kg, 260 W) should keep base grades unconstrained
        let rawThreshold = CourseGenerator.grade(forFTPFraction: 1.00)
        let constrainedNormal = CourseGenerator.constrainedGrade(
            forFTPFraction: 1.00,
            ftp: 260,
            riderWeightKg: 75,
            drivetrain: .road
        )
        XCTAssertEqual(constrainedNormal, rawThreshold, accuracy: 1e-9)

        // Low W/kg rider (105 kg, 150 W) should have extreme climbs constrained so speed stays >= 3 mph & >= min climb cadence
        let constrainedHeavyRoad = CourseGenerator.constrainedGrade(
            forFTPFraction: 1.25,
            ftp: 150,
            riderWeightKg: 105,
            drivetrain: .road
        )
        let constrainedHeavyClimb = CourseGenerator.constrainedGrade(
            forFTPFraction: 1.25,
            ftp: 150,
            riderWeightKg: 105,
            drivetrain: .climbing
        )
        XCTAssertLessThan(constrainedHeavyRoad, CourseGenerator.grade(forFTPFraction: 1.25))
        XCTAssertGreaterThan(constrainedHeavyClimb, constrainedHeavyRoad, "Climbing drivetrain's lower gear allows steeper climbs before hitting min cadence")

        // Verify generated course across extreme low W/kg rider never drops below 3.0 mph and has >= 750 m horizon runoff
        let steepFinishWorkout = Workout(
            name: "Steep Finish Test",
            intervals: [
                WorkoutInterval(name: "Easy", duration: 30, startPowerFraction: 0.45),
                WorkoutInterval(name: "Steep Kicker", duration: 60, startPowerFraction: 1.30)
            ]
        )
        let heavyCourse = CourseGenerator.generate(
            from: steepFinishWorkout,
            ftp: 120,
            riderWeightKg: 115,
            drivetrain: .climbing
        )
        for sample in heavyCourse.samples {
            XCTAssertGreaterThanOrEqual(sample.speed, CyclingPhysics.minimumSpeedMS - 1e-6, "Course speed must never drop below 3 mph")
        }
        let runoffDistance = heavyCourse.totalDistance - heavyCourse.maxSafeRideDistance
        XCTAssertGreaterThanOrEqual(runoffDistance, CourseGenerator.minimumHorizonRunoffMeters - 25.0, "Slow climbing finish must still have >= ~750 m of scenic horizon runoff")

        // Unconstrained riders of different weights share identical smoothed grades (even across interval transitions)
        let lightCourse = CourseGenerator.generate(from: .arcadeShowcase, ftp: 260, riderWeightKg: 55, drivetrain: .road)
        let heavyUnconstrained = CourseGenerator.generate(from: .arcadeShowcase, ftp: 260, riderWeightKg: 95, drivetrain: .road)
        XCTAssertEqual(
            lightCourse.sample(atTime: 178.0).grade,
            heavyUnconstrained.sample(atTime: 178.0).grade,
            accuracy: 1e-9,
            "Two unconstrained riders must see identical smoothed road grades at interval transitions"
        )

        // Post-smoothing constraint guarantees even transitions stay at or above nominal climbing cadence (55 RPM in 34x34)
        let modestCourse = CourseGenerator.generate(from: .arcadeShowcase, ftp: 180, riderWeightKg: 80, drivetrain: .road)
        for sample in modestCourse.samples {
            let maxLowestGearRPM = DrivetrainPreset.road.cadenceRPM(speedMS: sample.speed, gear: DrivetrainPreset.road.lowestGear)
            XCTAssertGreaterThanOrEqual(
                maxLowestGearRPM,
                CyclingPhysics.minCourseClimbCadenceRPM - 1.0,
                "Generated sample at t=\(sample.time)s dipped to \(maxLowestGearRPM) RPM in lowest gear"
            )
        }
    }

    @MainActor
    func testStrictERGIgnoresIntensityBiasForCourseSpeedAndRebuildsOnRiderProfileChanges() throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let climbWorkout = Workout(
            name: "Climb Test",
            intervals: [
                WorkoutInterval(name: "Threshold Climb", duration: 120, startPowerFraction: 1.00, targetCadence: 88),
                WorkoutInterval(name: "Recovery", duration: 60, startPowerFraction: 0.45, targetCadence: 82)
            ]
        )
        let engine = makeIsolatedEngine(workout: climbWorkout, defaults: defaults, tempDir: tempDir, startPlaying: true)
        engine.ftp = 260
        engine.riderWeightKg = 75.0
        engine.drivetrainPreset = .road
        engine.seek(to: 45.0)
        let baseSpeedKmh = engine.currentSpeedKmh
        let baseCourseVersion = engine.courseVersion
        let baseEndDist = engine.course.workoutEndDistance

        // Changing intensityBias must NOT change Strict ERG course speed or rebuild the course (arch alignment preserved!)
        engine.setIntensityBias(0.70)
        XCTAssertEqual(engine.courseVersion, baseCourseVersion)
        XCTAssertEqual(engine.course.workoutEndDistance, baseEndDist, accuracy: 1e-6)
        XCTAssertEqual(engine.currentSpeedKmh, baseSpeedKmh, accuracy: 1e-6)

        engine.setIntensityBias(1.30)
        XCTAssertEqual(engine.courseVersion, baseCourseVersion)
        XCTAssertEqual(engine.currentSpeedKmh, baseSpeedKmh, accuracy: 1e-6)
        engine.resetIntensity()

        // Changing riderWeightKg schedules a debounced rebuild; flushing updates climbing speed realistically
        engine.riderWeightKg = 95.0
        engine.flushPendingCourseRebuildIfNeeded()
        XCTAssertGreaterThan(engine.courseVersion, baseCourseVersion)
        let heavySpeedKmh = engine.currentSpeedKmh
        XCTAssertLessThan(heavySpeedKmh, baseSpeedKmh - 1.5, "Heavier rider should climb noticeably slower in Strict ERG")

        // Changing FTP schedules a debounced rebuild; flushing updates climbing speed realistically
        engine.riderWeightKg = 75.0
        engine.ftp = 340
        engine.flushPendingCourseRebuildIfNeeded()
        let highFTPSpeedKmh = engine.currentSpeedKmh
        XCTAssertGreaterThan(highFTPSpeedKmh, baseSpeedKmh + 2.0, "Higher FTP should climb noticeably faster in Strict ERG")

        // Slider-style burst of 40 FTP edits coalesces into zero immediate rebuilds and exactly one rebuild on flush
        let preBurstVersion = engine.courseVersion
        for w in stride(from: 260.0, through: 299.0, by: 1.0) {
            engine.ftp = w
        }
        XCTAssertEqual(engine.courseVersion, preBurstVersion, "Rapid slider edits must be debounced rather than rebuilding on every 1W tick")
        engine.flushPendingCourseRebuildIfNeeded()
        XCTAssertEqual(engine.courseVersion, preBurstVersion + 1, "Coalesced slider burst must produce exactly one rebuild")

        // Clamping no-op (imperial lb rounding back to identical 0.1 kg) must NOT trigger a rebuild
        engine.riderWeightKg = 81.6
        engine.flushPendingCourseRebuildIfNeeded()
        let clampedVersion = engine.courseVersion
        engine.riderWeightKg = 81.6466 // rounds back to 81.6
        engine.flushPendingCourseRebuildIfNeeded()
        XCTAssertEqual(engine.courseVersion, clampedVersion, "No-op clamped weight assignment must not rebuild course")

        // Drivetrain preset persists across engine instances
        engine.drivetrainPreset = .climbing
        let engine2 = makeIsolatedEngine(workout: climbWorkout, defaults: defaults, tempDir: tempDir, startPlaying: false)
        XCTAssertEqual(engine2.drivetrainPreset, .climbing)
    }

    @MainActor
    func testSoftERGRampAndExtendedRideRebuildPreservesExactProgressWithoutFictitiousAscent() throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let rampWorkout = Workout(
            name: "Ramp Test",
            intervals: [
                WorkoutInterval(name: "Big Ramp", duration: 120, startPowerFraction: 0.45, endPowerFraction: 1.20)
            ]
        )
        let engine = makeIsolatedEngine(workout: rampWorkout, defaults: defaults, tempDir: tempDir, startPlaying: true)
        engine.ftp = 260
        engine.riderWeightKg = 75.0
        engine.drivetrainPreset = .road
        engine.flushPendingCourseRebuildIfNeeded()
        engine.ergControlMode = .softERG

        // Advance to exact 50% physical distance along the ramp segment
        let targetMidDist = engine.course.workoutEndDistance * 0.5
        var safety = 0
        while engine.rideDistanceMeters < targetMidDist && safety < 2000 {
            engine.injectTelemetryForTesting(TrainerTelemetry(watts: 260, cadenceRPM: 88, heartRateBPM: 145, timestamp: Date()))
            engine.advanceClock(dt: 0.1)
            safety += 1
        }
        let distBefore = engine.rideDistanceMeters
        let targetBefore = engine.targetWatts
        let speedBefore = engine.currentSpeedKmh

        // Switching Road -> Climbing must NOT teleport rider along the nonlinear ramp or reset live momentum
        engine.drivetrainPreset = .climbing
        XCTAssertEqual(engine.rideDistanceMeters, distBefore, accuracy: 0.5, "Drivetrain switch on a ramp must preserve segment distance fraction")
        XCTAssertEqual(engine.targetWatts, targetBefore, accuracy: 1.0, "Target watts along ramp must stay continuous across drivetrain switch")
        XCTAssertEqual(engine.currentSpeedKmh, speedBefore, accuracy: 0.1, "Live inertia speed must be preserved across Soft-ERG rebuild")

        // Extended Soft-ERG ride: advance 200+ m past finish, rebuild on weight change, verify overshoot preserved
        while engine.rideDistanceMeters < engine.course.workoutEndDistance + 220.0 && safety < 5000 {
            engine.injectTelemetryForTesting(TrainerTelemetry(watts: 260, cadenceRPM: 88, heartRateBPM: 155, timestamp: Date()))
            engine.advanceClock(dt: 0.1)
            safety += 1
        }
        let overshootBefore = engine.rideDistanceMeters - engine.course.workoutEndDistance
        XCTAssertGreaterThan(overshootBefore, 200.0)
        engine.riderWeightKg = 85.0
        engine.flushPendingCourseRebuildIfNeeded()
        let overshootAfter = engine.rideDistanceMeters - engine.course.workoutEndDistance
        XCTAssertEqual(overshootAfter, overshootBefore, accuracy: 0.5, "Rebuilding during extended Soft-ERG ride must preserve distance past finish")

        // Mid-ride weight change must NOT add fictitious FIT ascent in ActivityRecorder
        let ascentBefore = engine.activityRecorder.recordedAscentMeters
        engine.riderWeightKg = 70.0
        engine.flushPendingCourseRebuildIfNeeded()
        engine.advanceClock(dt: 1.0)
        let ascentDelta = engine.activityRecorder.recordedAscentMeters - ascentBefore
        XCTAssertLessThan(ascentDelta, 0.5, "Rebuilding course mid-ride must rebase recorder altitude and never log a multi-meter jump (got \(ascentDelta)m)")
    }

    @MainActor
    func testBluetoothSoftERGCoastsToZeroOnAutoPauseAndRestoresCheckpointProfile() throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ride-physics-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let flatClimb = Workout(
            name: "BLE Soft-ERG Test",
            intervals: [
                WorkoutInterval(name: "Endurance", duration: 60, startPowerFraction: 0.65),
                WorkoutInterval(name: "Climb", duration: 60, startPowerFraction: 1.00)
            ]
        )
        let recorder = ActivityRecorder(activitiesDirectory: tempDir, iCloudMirrorDirectory: nil)
        let engine = RideEngine(
            workout: flatClimb,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults, persistRememberedDevices: false),
            startPlaying: false,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir
        )
        engine.trainerMode = .bluetooth
        engine.ftp = 240
        engine.riderWeightKg = 88.0
        engine.drivetrainPreset = .climbing
        engine.flushPendingCourseRebuildIfNeeded()
        engine.ergControlMode = .softERG

        // Pedal actively for 15 seconds on flat endurance road to build speed & recordable checkpoint data
        let baseNow = Date()
        for i in 0..<150 {
            let ts = baseNow.addingTimeInterval(Double(i) * 0.1)
            engine.injectTelemetryForTesting(TrainerTelemetry(watts: 210, cadenceRPM: 88, heartRateBPM: 140, timestamp: ts))
            engine.advanceClock(dt: 0.1, now: ts)
        }
        let rollingKmh = engine.currentSpeedKmh
        XCTAssertGreaterThan(rollingKmh, 22.0)

        // Stop pedaling: speed should smoothly decay toward 0 over autoPauseDelaySeconds (not hold 31 km/h until snap!)
        var speedNearEndOfCoast = rollingKmh
        for i in 0..<24 {
            let ts = baseNow.addingTimeInterval(15.0 + Double(i) * 0.1)
            engine.injectTelemetryForTesting(TrainerTelemetry(watts: 0, cadenceRPM: 0, heartRateBPM: 135, timestamp: ts))
            engine.advanceClock(dt: 0.1, now: ts)
            if i == 20 { speedNearEndOfCoast = engine.currentSpeedKmh }
        }
        XCTAssertTrue(engine.isAutoPaused)
        XCTAssertLessThan(speedNearEndOfCoast, rollingKmh * 0.25, "Soft-ERG Bluetooth coast-down must decelerate smoothly before auto-pause")
        XCTAssertEqual(engine.currentSpeedKmh, 0.0, accuracy: 0.01)

        // First pedal stroke after auto-pause must accelerate smoothly from 0 (not snap back to 30+ km/h!)
        let resumeTS = baseNow.addingTimeInterval(18.0)
        engine.injectTelemetryForTesting(TrainerTelemetry(watts: 200, cadenceRPM: 80, heartRateBPM: 135, timestamp: resumeTS))
        engine.advanceClock(dt: 0.05, now: resumeTS)
        XCTAssertFalse(engine.isAutoPaused)
        XCTAssertLessThan(engine.currentSpeedKmh, 5.0, "Resuming from auto-pause must accelerate smoothly from 0 m/s")

        // Flush recovery checkpoint, mutate weight & drivetrain, then verify resume restores saved weight & drivetrain
        let savedDistance = engine.rideDistanceMeters
        engine.flushRecoveryCheckpoint(now: resumeTS, sync: true, allowSimulated: true)
        engine.riderWeightKg = 62.0
        engine.drivetrainPreset = .road
        engine.flushPendingCourseRebuildIfNeeded()

        let recorder2 = ActivityRecorder(activitiesDirectory: tempDir, iCloudMirrorDirectory: nil)
        let engine2 = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder2,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults, persistRememberedDevices: false),
            startPlaying: false,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir
        )
        XCTAssertTrue(engine2.resumeRecoveredRide())
        XCTAssertEqual(engine2.riderWeightKg, 88.0, accuracy: 0.1)
        XCTAssertEqual(engine2.drivetrainPreset, .climbing)
        XCTAssertEqual(engine2.rideDistanceMeters, savedDistance, accuracy: 0.1)

        // Checkpointing during a pending debounce window flushes geometry first so resume never skips intervals
        let climbThenRest = Workout(
            name: "Debounce Checkpoint Test",
            intervals: [
                WorkoutInterval(name: "Threshold Climb", duration: 120, startPowerFraction: 1.00),
                WorkoutInterval(name: "Easy Spin", duration: 60, startPowerFraction: 0.45)
            ]
        )
        let debDir = tempDir.appendingPathComponent("debounce-cp", isDirectory: true)
        try FileManager.default.createDirectory(at: debDir, withIntermediateDirectories: true)
        let debRec = ActivityRecorder(activitiesDirectory: debDir, iCloudMirrorDirectory: nil)
        let debEng = RideEngine(
            workout: climbThenRest,
            loadPersistedCustomJersey: false,
            activityRecorder: debRec,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults, persistRememberedDevices: false),
            startPlaying: true,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: debDir
        )
        debEng.ftp = 260
        debEng.riderWeightKg = 75.0
        debEng.drivetrainPreset = .road
        debEng.flushPendingCourseRebuildIfNeeded()
        debEng.ergControlMode = .softERG
        debEng.seek(to: 105.0)
        // Record enough active seconds so makeRecoveryCheckpoint is eligible
        for i in 0..<60 {
            let ts = baseNow.addingTimeInterval(Double(i) * 0.1)
            debEng.injectTelemetryForTesting(TrainerTelemetry(watts: 260, cadenceRPM: 88, heartRateBPM: 155, timestamp: ts))
            debEng.advanceClock(dt: 0.1, now: ts)
        }
        XCTAssertEqual(debEng.currentIntervalIndex, 0, "Should still be inside interval 0 before weight edit")
        // Mutate weight (leaves debounced rebuild pending) and immediately flush checkpoint!
        debEng.riderWeightKg = 105.0
        debEng.flushRecoveryCheckpoint(now: baseNow.addingTimeInterval(7.0), sync: true, allowSimulated: true)
        let debRec2 = ActivityRecorder(activitiesDirectory: debDir, iCloudMirrorDirectory: nil)
        let debEng2 = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: debRec2,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults, persistRememberedDevices: false),
            startPlaying: false,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: debDir
        )
        XCTAssertTrue(debEng2.resumeRecoveredRide())
        XCTAssertEqual(debEng2.currentIntervalIndex, 0, "Resuming checkpoint saved during debounce must remain in interval 0")
        XCTAssertEqual(debEng2.riderWeightKg, 105.0, accuracy: 0.1)

        // Legacy Soft-ERG checkpoint where slower rider's elapsed (130s) exceeds workout duration (120s),
        // while saved powerTrace.last.workoutTime records unfinished progress (72.3s)
        let legacyDir = tempDir.appendingPathComponent("legacy-cp", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        let singleClimb = Workout(
            name: "Single Threshold Climb",
            intervals: [WorkoutInterval(name: "Threshold Climb", duration: 120, startPowerFraction: 1.00)]
        )
        let legacyCP = ActivityRecoveryCheckpoint(
            version: 1,
            savedAt: baseNow,
            recordingID: UUID(),
            workout: singleClimb,
            ftp: 260,
            intensityBias: 1.0,
            ergControlModeRaw: ErgControlMode.softERG.rawValue,
            workoutElapsedSeconds: 130.0,
            rideDistanceMeters: 530.06,
            elevationGainedMeters: 42.0,
            isSimulated: false,
            startTime: baseNow.addingTimeInterval(-130.0),
            lastSampleTimestamp: baseNow,
            lastAltitudeMeters: 62.0,
            liveTimerSeconds: 130.0,
            liveDistanceMeters: 530.06,
            liveAscentMeters: 42.0,
            samples: [RecordedSample(timestamp: baseNow, elapsedSeconds: 130.0, watts: 130, cadenceRPM: 75, heartRateBPM: 145, speedMS: 4.1, distanceMeters: 530.06, altitudeMeters: 62.0, grade: 0.08)],
            completedLaps: [],
            timerEvents: [],
            currentLapIndex: 0,
            currentLapName: "Threshold Climb",
            currentLapStartTime: baseNow.addingTimeInterval(-130.0),
            currentLapStartSampleIndex: 0,
            currentLapStartDistanceMeters: 0,
            currentLapStartAscentMeters: 0,
            currentLapTimerSeconds: 130.0,
            powerTrace: [PowerTracePoint(workoutTime: 72.3, watts: 130)],
            riderWeightKg: nil,
            drivetrainPresetRaw: nil
        )
        let legacyRec = ActivityRecorder(activitiesDirectory: legacyDir, iCloudMirrorDirectory: nil)
        legacyRec.writeRecoveryCheckpoint(legacyCP, sync: true)
        let legacyEng = makeIsolatedEngine(workout: .arcadeShowcase, defaults: defaults, tempDir: legacyDir, startPlaying: false)
        XCTAssertTrue(legacyEng.resumeRecoveredRide())
        XCTAssertFalse(legacyEng.isExtendedRide, "Legacy Soft-ERG checkpoint with elapsed > totalDuration but unfinished powerTrace must not skip finish")
        XCTAssertEqual(legacyEng.timelineProgressTime, 72.3, accuracy: 1.0)

        // Mode-switch during pending debounce in BOTH directions must preserve progress cleanly:
        // 1. Soft-ERG -> Strict ERG when elapsed > workout duration but Soft-ERG progress is ~68s
        let modeDir = tempDir.appendingPathComponent("mode-switch", isDirectory: true)
        try FileManager.default.createDirectory(at: modeDir, withIntermediateDirectories: true)
        let modeEng = makeIsolatedEngine(workout: singleClimb, defaults: defaults, tempDir: modeDir, startPlaying: true)
        modeEng.ftp = 260
        modeEng.riderWeightKg = 75.0
        modeEng.flushPendingCourseRebuildIfNeeded()
        modeEng.ergControlMode = .softERG
        for i in 0..<1300 { // 130s at half power -> elapsed > 120s, physical progress ~68s
            let ts = baseNow.addingTimeInterval(Double(i) * 0.1)
            modeEng.injectTelemetryForTesting(TrainerTelemetry(watts: 130, cadenceRPM: 75, heartRateBPM: 140, timestamp: ts))
            modeEng.advanceClock(dt: 0.1, now: ts)
        }
        let softTimelineBefore = modeEng.timelineProgressTime
        XCTAssertLessThan(softTimelineBefore, 95.0)
        XCTAssertGreaterThan(modeEng.elapsed, 120.0)
        modeEng.riderWeightKg = 85.0 // leaves debounced rebuild pending
        modeEng.ergControlMode = .strictERG
        XCTAssertFalse(modeEng.isExtendedRide, "Switching Soft-ERG -> Strict ERG during debounce must preserve unfinished Soft-ERG timeline")
        XCTAssertEqual(modeEng.elapsed, softTimelineBefore, accuracy: 1.0)

        // 2. Strict ERG -> Soft-ERG during debounce must seed rideDistanceMeters on the newly built course
        modeEng.riderWeightKg = 65.0 // leaves debounced rebuild pending
        let expectedDistOn65kg = CourseGenerator.generate(
            from: singleClimb, ftp: modeEng.ftp, riderWeightKg: 65.0, drivetrain: modeEng.drivetrainPreset
        ).sampleForRide(atElapsed: modeEng.elapsed).distance
        modeEng.ergControlMode = .softERG
        XCTAssertEqual(modeEng.rideDistanceMeters, expectedDistOn65kg, accuracy: 0.5)
    }

    @MainActor
    func testHUDMetricsBarStaysSingleLineAtMinimum960Width() throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let longWorkout = Workout(
            name: "Two Hour Climb",
            intervals: [
                WorkoutInterval(name: "Endurance", duration: 7200, startPowerFraction: 0.75, targetCadence: 100)
            ]
        )
        let engine = makeIsolatedEngine(workout: longWorkout, defaults: defaults, tempDir: tempDir, startPlaying: true)
        engine.seek(to: 3661.0)
        engine.snapSimulatedTelemetryToTarget()

        // Measure unconstrained intrinsic fittingSize so child overflow cannot be masked by a fixed wrapper width
        let intrinsicHost = NSHostingView(rootView: PowerAndMetricsHUD(engine: engine))
        intrinsicHost.layoutSubtreeIfNeeded()
        let intrinsicSize = intrinsicHost.fittingSize
        XCTAssertLessThanOrEqual(intrinsicSize.width, 924.0, "PowerAndMetricsHUD intrinsic width must fit inside 960 pt window (width=\(intrinsicSize.width))")
        XCTAssertLessThanOrEqual(intrinsicSize.height, 165.0, "PowerAndMetricsHUD must stay single-line (height=\(intrinsicSize.height))")
    }
}
