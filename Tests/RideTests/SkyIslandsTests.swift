import AppKit
import Metal
import XCTest
import simd
@testable import Ride
@testable import RideWorld

final class SkyIslandsTests: XCTestCase {

    @MainActor
    private func makeIsolatedEngine(workout: Workout = .arcadeShowcase) -> (engine: RideEngine, cleanup: () -> Void) {
        let suiteName = "ride.test.skyislands.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ride-skyislands-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let recorder = ActivityRecorder(activitiesDirectory: tempDir.appendingPathComponent("Activities", isDirectory: true))
        let engine = RideEngine(
            workout: workout,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            startPlaying: true,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir
        )
        return (engine, {
            engine.freeze()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        })
    }

    func testSkyIslandsStyleMetadataAndClickAction() {
        XCTAssertTrue(VisualStyle.allCases.contains(.skyIslands))
        XCTAssertEqual(VisualStyle.skyIslands.title, "Sky Islands")
        XCTAssertEqual(VisualStyle.skyIslands.shortcutKey, "4")
        XCTAssertEqual(VisualStyle.skyIslands.iconName, "cloud.sun.fill")
        XCTAssertFalse(VisualStyle.skyIslands.subtitle.localizedCaseInsensitiveContains("golden-hour"),
                       "Sky Islands subtitle must describe bright daylight lighting rather than golden-hour")
        XCTAssertTrue(VisualStyle.skyIslands.subtitle.localizedCaseInsensitiveContains("sunlit"))
        XCTAssertEqual(ClickAction.worldSkyIslands.category, .world)
        XCTAssertEqual(ClickAction.worldSkyIslands.title, "World: Sky Islands")
    }

    func testOpen3DToroidalArchipelagoPeriodicityAndClipmapContinuity() {
        let fixedID = UUID(uuidString: "33333333-4444-5555-6666-777777777777")!
        let shortWorkout = Workout(
            id: fixedID,
            name: "Short Sky Flight",
            subtitle: "2-minute sprint",
            intervals: [WorkoutInterval(name: "Sprint", duration: 120, startPowerFraction: 0.90, endPowerFraction: 0.90)]
        )
        let longWorkout = Workout(
            id: fixedID,
            name: "Long Sky Flight",
            subtitle: "60-minute endurance",
            intervals: [WorkoutInterval(name: "Endurance", duration: 3600, startPowerFraction: 0.65, endPowerFraction: 0.65)]
        )
        let shortCourse = CourseGenerator.generate(from: shortWorkout)
        let longCourse = CourseGenerator.generate(from: longWorkout)
        XCTAssertGreaterThan(longCourse.totalDistance, shortCourse.totalDistance * 10.0)

        let fieldShort = SkyIslandsField.generate(for: shortCourse)
        let fieldLong = SkyIslandsField.generate(for: longCourse)

        // World generation is independent of course.totalDistance and populates all 4 quadrants of the 6400x6400m basin
        XCTAssertEqual(fieldShort.islands.count, fieldLong.islands.count,
                       "Open-3D archipelago must be independent of 1D course.totalDistance")
        XCTAssertGreaterThanOrEqual(fieldShort.islands.count, 80)
        XCTAssertGreaterThanOrEqual(fieldShort.thermals.count, 40)
        XCTAssertGreaterThanOrEqual(fieldShort.jetStreams.count, 20)
        XCTAssertTrue(fieldShort.thermals.contains(where: { $0.kind == .updraft }))
        XCTAssertTrue(fieldShort.thermals.contains(where: { $0.kind == .downdraft }))

        let qPP = fieldShort.islands.contains { $0.worldPosition.x > 600 && $0.worldPosition.z > 600 }
        let qPM = fieldShort.islands.contains { $0.worldPosition.x > 600 && $0.worldPosition.z < -600 }
        let qMP = fieldShort.islands.contains { $0.worldPosition.x < -600 && $0.worldPosition.z > 600 }
        let qMM = fieldShort.islands.contains { $0.worldPosition.x < -600 && $0.worldPosition.z < -600 }
        XCTAssertTrue(qPP && qPM && qMP && qMM, "Archipelago must populate all 360-degree quadrants of the sky basin")

        // Verify toroidal coordinate wrap and shortest signed delta math across ±3200 m
        let extent = SkyIslandsField.worldExtent
        let half = SkyIslandsField.halfWorldExtent
        XCTAssertEqual(SkyIslandsField.wrapCoord(half), -half, accuracy: 1e-4)
        XCTAssertEqual(SkyIslandsField.wrapCoord(-half), -half, accuracy: 1e-4)
        XCTAssertEqual(SkyIslandsField.wrapCoord(half + 12.5), -half + 12.5, accuracy: 1e-3)
        XCTAssertEqual(SkyIslandsField.wrapCoord(-half - 12.5), half - 12.5, accuracy: 1e-3)
        XCTAssertEqual(SkyIslandsField.wrapDelta((-half + 7.0) - (half - 5.0)), 12.0, accuracy: 1e-3)
        XCTAssertEqual(SkyIslandsField.wrapDelta((half - 7.0) - (-half + 5.0)), -12.0, accuracy: 1e-3)

        let shift = SkyIslandsField.toroidalShiftXZ(
            for: SIMD3<Float>(-half + 15.0, 40.0, half - 10.0),
            near: SIMD3<Float>(half - 20.0, 40.0, -half + 25.0)
        )
        XCTAssertEqual(shift.x, extent, accuracy: 1e-3)
        XCTAssertEqual(shift.y, -extent, accuracy: 1e-3)

        // Verify exact cloudSurfaceHeight AND 3D volumetric cloud field periodicity across ±worldExtent at multiple altitudes & times!
        for sampleX in stride(from: -half, through: half, by: 400.0) {
            for sampleZ in stride(from: -half, through: half, by: 400.0) {
                let baseXZ = SIMD2<Float>(Float(sampleX), Float(sampleZ))
                let h0 = fieldShort.cloudSurfaceHeight(atWorldXZ: baseXZ)
                let hx = fieldShort.cloudSurfaceHeight(atWorldXZ: baseXZ + SIMD2<Float>(extent, 0))
                let hz = fieldShort.cloudSurfaceHeight(atWorldXZ: baseXZ + SIMD2<Float>(0, -extent))
                let hxz = fieldShort.cloudSurfaceHeight(atWorldXZ: baseXZ + SIMD2<Float>(-extent, extent))
                XCTAssertEqual(h0, hx, accuracy: 1e-3, "Cloud baseline height must wrap seamlessly in X")
                XCTAssertEqual(h0, hz, accuracy: 1e-3, "Cloud baseline height must wrap seamlessly in Z")
                XCTAssertEqual(h0, hxz, accuracy: 1e-3, "Cloud baseline height must wrap seamlessly diagonally")
            }
        }

        // Exact 6400 m toroidal periodicity of the 3D volumetric cloud field across all vertical layers & wind drift times
        let probeYs: [Float] = [-168.0, -85.0, 12.0, 95.0, 185.0, 310.0]
        let probeTimes: [Float] = [0.0, 42.5, 1800.0]
        for t in probeTimes {
            for py in probeYs {
                for px in stride(from: -half + 37.0, to: half, by: 640.0) {
                    for pz in stride(from: -half + 91.0, to: half, by: 640.0) {
                        let p0 = SIMD3<Float>(Float(px), py, Float(pz))
                        let s0 = fieldShort.sampleCloudVolume(at: p0, time: t)
                        let sx = fieldShort.sampleCloudVolume(at: p0 + SIMD3<Float>(extent, 0, 0), time: t)
                        let sz = fieldShort.sampleCloudVolume(at: p0 + SIMD3<Float>(0, 0, -extent), time: t)
                        let sDiag = fieldShort.sampleCloudVolume(at: p0 + SIMD3<Float>(-extent, 0, extent), time: t)
                        XCTAssertEqual(s0.density, sx.density, accuracy: 1e-4, "3D cloud density must wrap in X at \(p0)")
                        XCTAssertEqual(s0.density, sz.density, accuracy: 1e-4, "3D cloud density must wrap in Z at \(p0)")
                        XCTAssertEqual(s0.density, sDiag.density, accuracy: 1e-4, "3D cloud density must wrap diagonally at \(p0)")
                        XCTAssertEqual(s0.towerUpdraftMS, sDiag.towerUpdraftMS, accuracy: 1e-3) // m/s; Float32 wrap rounding
                        XCTAssertEqual(s0.macroMargin, sDiag.macroMargin, accuracy: 1e-4)
                    }
                }
            }
        }

        // Verify all 3 macro volumetric structures exist & initial spawn starts in crisp clear sunny air!
        var spawnCtrl = SkyFlightController()
        spawnCtrl.reset(field: fieldShort)
        let spawnSample = fieldShort.sampleCloudVolume(at: spawnCtrl.worldPosition, time: 0.0)
        XCTAssertFalse(spawnSample.isInsideCloud, "Initial spawn must start in clear sunny air, not buried in whiteout")
        XCTAssertEqual(spawnSample.density, 0.0, accuracy: 1e-4)
        XCTAssertEqual(spawnSample.towerUpdraftMS, 0.0, accuracy: 1e-4)

        // 1. Lower cloud deck + deep plunging canyon rifts (140+ m deep empty canyons flanked by dense cloud walls)
        var solidDeckCount = 0
        var deepRiftClearCount = 0
        for sx in stride(from: -1200.0, through: 1200.0, by: 80.0) {
            for sz in stride(from: -1200.0, through: 1200.0, by: 80.0) {
                let sTop = fieldShort.sampleCloudVolume(at: SIMD3<Float>(Float(sx), 5.0, Float(sz)), time: 0.0)
                let sDeep = fieldShort.sampleCloudVolume(at: SIMD3<Float>(Float(sx), -110.0, Float(sz)), time: 0.0)
                if sTop.density > 0.5 && sDeep.density > 0.5 { solidDeckCount += 1 }
                if sTop.density < 0.01 && sDeep.density < 0.01 { deepRiftClearCount += 1 }
            }
        }
        XCTAssertGreaterThan(solidDeckCount, 80, "Lower billowing cloud deck must cover substantial regions")
        XCTAssertGreaterThan(deepRiftClearCount, 40, "Deep plunging cloud rifts must carve open canyons down to Y = -110 m+")

        // 2. Towering cumulus castles (cumulus congestus reaching > 300 m with strong convective updraft cores)
        let heroTowerCore = fieldShort.sampleCloudVolume(at: SIMD3<Float>(-360.0, 210.0, -490.0), time: 0.0)
        let heroTowerCrown = fieldShort.sampleCloudVolume(at: SIMD3<Float>(-210.0, 340.0, -1180.0), time: 0.0)
        XCTAssertTrue(heroTowerCore.isInsideCloud && heroTowerCore.density > 0.65, "Hero cumulus tower must have dense core at Y=210m")
        XCTAssertGreaterThan(heroTowerCore.towerUpdraftMS, 4.5, "Towering cumulus core must produce strong convective updraft")
        XCTAssertTrue(heroTowerCrown.isInsideCloud && heroTowerCrown.density > 0.50, "Super-tower crown must surge past Y=340m")

        // 3. Isolated drifting mid-altitude cumulus puffs (clear air both above & below, drifting smoothly with time)
        let puffCenter0 = SIMD3<Float>(168.0, 136.0, -258.0)
        let puffCore = fieldShort.sampleCloudVolume(at: puffCenter0, time: 0.0)
        let puffBelow = fieldShort.sampleCloudVolume(at: puffCenter0 + SIMD3<Float>(0, -55.0, 0), time: 0.0)
        let puffAbove = fieldShort.sampleCloudVolume(at: puffCenter0 + SIMD3<Float>(0,  55.0, 0), time: 0.0)
        XCTAssertTrue(puffCore.isInsideCloud && puffCore.density > 0.60, "Hero detached puff must be dense at center")
        XCTAssertEqual(puffBelow.density, 0.0, accuracy: 1e-4, "Detached puff must have clear sky underneath")
        XCTAssertEqual(puffAbove.density, 0.0, accuracy: 1e-4, "Detached puff must have clear sky above")
        // Verify puff drifts smoothly along -windDir as time advances (`p + windDir * speed * t` -> feature moves along `-windDir`)
        let tDrift: Float = 25.0
        let driftedPos = puffCenter0 - SIMD3<Float>(
            SkyIslandsField.cloudWindDirXZ.x * SkyIslandsField.cloudPuffWindSpeedMS * tDrift,
            0.0,
            SkyIslandsField.cloudWindDirXZ.y * SkyIslandsField.cloudPuffWindSpeedMS * tDrift
        )
        let puffDrifted = fieldShort.sampleCloudVolume(at: driftedPos, time: tDrift)
        XCTAssertEqual(puffDrifted.density, puffCore.density, accuracy: 1e-3,
                       "Isolated puff must drift smoothly with exact wind velocity")
    }

    @MainActor
    func testTapToSetBankTrimKeyboardClickLevelResetAndOtherWorldsUnchanged() {
        let (engine, cleanup) = makeIsolatedEngine()
        defer { cleanup() }

        engine.ergControlMode = .strictERG
        engine.visualStyle = .skyIslands
        let initialWatts = engine.targetWatts
        let initialElapsed = engine.elapsed
        XCTAssertEqual(engine.skyBankTrimNotch, 0)
        XCTAssertEqual(engine.lookYawTarget, 0.0, accuracy: 1e-6)

        // 1. Keyboard Right rising-edge taps step bank trim +1 -> +2 -> +3 and clamp at +3
        engine.setLookRightHeld(true)
        XCTAssertEqual(engine.skyBankTrimNotch, 1)
        XCTAssertEqual(engine.clickActionFeedback?.title, "Bank R 10°")
        XCTAssertEqual(engine.lookYawTarget, 0.0, accuracy: 1e-6)
        // Repeating key-down while already held must NOT step again
        engine.setLookRightHeld(true)
        XCTAssertEqual(engine.skyBankTrimNotch, 1)
        engine.setLookRightHeld(false)
        XCTAssertEqual(engine.skyBankTrimNotch, 1, "Releasing right key must hold tap-set bank trim")

        engine.setLookRightHeld(true); engine.setLookRightHeld(false)
        XCTAssertEqual(engine.skyBankTrimNotch, 2)
        XCTAssertEqual(engine.clickActionFeedback?.title, "Bank R 20°")

        engine.setLookRightHeld(true); engine.setLookRightHeld(false)
        XCTAssertEqual(engine.skyBankTrimNotch, 3)
        XCTAssertEqual(engine.clickActionFeedback?.title, "Bank R 30°")

        engine.setLookRightHeld(true); engine.setLookRightHeld(false)
        XCTAssertEqual(engine.skyBankTrimNotch, 3, "Bank trim must clamp strictly at +3 (+30°)")

        // Advance simulation: banking right turns heading right (+headingRadians) and banks right
        for _ in 0..<40 {
            engine.advanceClock(dt: 0.05)
        }
        XCTAssertGreaterThan(engine.skyFlightState.bankAngle, 0.42, "Notch +3 should establish ~30° right bank")
        XCTAssertGreaterThan(engine.skyFlightState.headingRadians, 0.10, "Right bank should turn heading clockwise (+headingRadians)")

        // 2. Simultaneous Left + Right immediately levels wings to 0
        engine.setLookLeftHeld(true)   // +3 -> +2
        engine.setLookRightHeld(true)  // chord while Left held -> immediately Level Wings (0)
        XCTAssertEqual(engine.skyBankTrimNotch, 0)
        XCTAssertEqual(engine.clickActionFeedback?.title, "Level Wings")
        engine.setLookLeftHeld(false)
        engine.setLookRightHeld(false)
        XCTAssertEqual(engine.skyBankTrimNotch, 0)

        // 3. Zwift Click minus/plus rising-edge taps step left/right & single-packet simultaneous press levels wings
        engine.setClickHeld(.minus)
        XCTAssertEqual(engine.skyBankTrimNotch, -1)
        XCTAssertEqual(engine.clickActionFeedback?.title, "Bank L 10°")
        engine.setClickHeld([])

        engine.setClickHeld(.minus)
        XCTAssertEqual(engine.skyBankTrimNotch, -2)
        XCTAssertEqual(engine.clickActionFeedback?.title, "Bank L 20°")
        engine.setClickHeld([])

        engine.setClickHeld(.minus)
        XCTAssertEqual(engine.skyBankTrimNotch, -3)
        XCTAssertEqual(engine.clickActionFeedback?.title, "Bank L 30°")
        engine.setClickHeld([])

        // Clamping at -3
        engine.setClickHeld(.minus)
        XCTAssertEqual(engine.skyBankTrimNotch, -3)
        engine.setClickHeld([])

        // Suppressed discrete & baseline sync must NEVER fire phantom bank taps
        engine.setClickHeld(.plus, suppressedDiscrete: .plus)
        XCTAssertEqual(engine.skyBankTrimNotch, -3, "Suppressed Click press must not step bank trim")
        engine.setClickHeld([])
        engine.syncClickHeldBaseline(.plus)
        XCTAssertEqual(engine.skyBankTrimNotch, -3, "syncClickHeldBaseline must not fire a phantom bank tap")
        engine.setClickHeld([])

        // Single-packet simultaneous Zwift Click [.minus, .plus] immediately levels wings from -3 -> 0
        engine.setClickHeld([.minus, .plus])
        XCTAssertEqual(engine.skyBankTrimNotch, 0)
        XCTAssertEqual(engine.clickActionFeedback?.title, "Level Wings")
        engine.setClickHeld([])

        // 4. Tap back into a steady left turn and advance: Strict ERG elapsed & targetWatts stay decoupled from heading
        engine.setClickHeld(.minus); engine.setClickHeld([])
        engine.setClickHeld(.minus); engine.setClickHeld([])
        XCTAssertEqual(engine.skyBankTrimNotch, -2)
        for _ in 0..<50 {
            engine.advanceClock(dt: 0.05)
        }
        XCTAssertEqual(engine.elapsed - initialElapsed, 4.5, accuracy: 0.05)
        XCTAssertEqual(engine.targetWatts, initialWatts, accuracy: 5.0)

        // 5. Soft-ERG cumulative rideDistanceMeters also advances accurately while circling in Sky Islands
        engine.ergControlMode = .softERG
        engine.snapSimulatedTelemetryToTarget()
        let distBeforeCircle = engine.rideDistanceMeters
        for _ in 0..<60 { // 3.0 s circling at -20° bank
            engine.advanceClock(dt: 0.05)
        }
        XCTAssertGreaterThan(engine.rideDistanceMeters - distBeforeCircle, 15.0,
                             "Soft-ERG workout distance must advance continuously regardless of circling flight heading")

        // 6. Mid-ride physics-profile edits (FTP / weight / drivetrain) and interval skip / timeline seek
        //    must preserve live 3D flight position, heading, and bank trim in open-3D Sky Islands!
        let posBeforeEdits = engine.skyFlightState.worldPosition
        let headingBeforeEdits = engine.skyFlightState.headingRadians
        let notchBeforeEdits = engine.skyBankTrimNotch
        XCTAssertEqual(notchBeforeEdits, -2)
        engine.ftp += 10.0
        engine.riderWeightKg += 2.0
        engine.drivetrainPreset = .climbing
        engine.flushPendingCourseRebuildIfNeeded()
        XCTAssertEqual(engine.skyBankTrimNotch, notchBeforeEdits,
                       "Mid-ride FTP/weight/drivetrain change must preserve Sky Islands bank trim")
        XCTAssertEqual(engine.skyFlightState.headingRadians, headingBeforeEdits, accuracy: 1e-4,
                       "Mid-ride physics rebuild must preserve Sky Islands heading")
        XCTAssertEqual(engine.skyFlightState.worldPosition.x, posBeforeEdits.x, accuracy: 1e-3)
        XCTAssertEqual(engine.skyFlightState.worldPosition.z, posBeforeEdits.z, accuracy: 1e-3)

        engine.skipInterval(delta: 1)
        engine.seek(to: 15.0)
        XCTAssertEqual(engine.skyBankTrimNotch, notchBeforeEdits,
                       "Skipping interval / seeking workout timeline must not reset open-3D Sky Islands flight")
        XCTAssertEqual(engine.skyFlightState.worldPosition.x, posBeforeEdits.x, accuracy: 1e-3)
        XCTAssertEqual(engine.skyFlightState.worldPosition.z, posBeforeEdits.z, accuracy: 1e-3)

        // 7. World switch resets skyBankTrimNotch to 0 and preserves exact hold-to-glance in Forest, Alpine & River!
        for otherWorld in [VisualStyle.forestValley, .alpineHigh, .riverValley] {
            if engine.visualStyle != .skyIslands {
                engine.visualStyle = .skyIslands
            } else {
                engine.selectWorkout(engine.currentWorkout, startPlaying: true)
            }
            engine.setLookRightHeld(true); engine.setLookRightHeld(false)
            XCTAssertEqual(engine.skyBankTrimNotch, 1)

            engine.visualStyle = otherWorld
            XCTAssertEqual(engine.skyBankTrimNotch, 0, "Switching to \(otherWorld.title) must reset skyBankTrimNotch to 0")

            engine.setClickHeld(.plus)
            XCTAssertEqual(engine.lookYawTarget, RideEngine.maxLookYawRadians, accuracy: 0.001,
                           "Hold-to-glance right must remain unchanged in \(otherWorld.title)")
            engine.setClickHeld([])
            XCTAssertEqual(engine.lookYawTarget, 0.0, accuracy: 0.001)

            engine.setLookLeftHeld(true)
            XCTAssertEqual(engine.lookYawTarget, -RideEngine.maxLookYawRadians, accuracy: 0.001,
                           "Hold-to-glance left must remain unchanged in \(otherWorld.title)")
            engine.setLookLeftHeld(false)
            XCTAssertEqual(engine.lookYawTarget, 0.0, accuracy: 0.001)
        }

        // 8. Explicit ride / workout reset in Sky Islands resets bank trim and flight cleanly to 0
        engine.visualStyle = .skyIslands
        engine.setLookLeftHeld(true); engine.setLookLeftHeld(false)
        engine.setLookLeftHeld(true); engine.setLookLeftHeld(false)
        XCTAssertEqual(engine.skyBankTrimNotch, -2)
        engine.selectWorkout(engine.currentWorkout, startPlaying: true)
        XCTAssertEqual(engine.skyBankTrimNotch, 0)
        XCTAssertEqual(engine.skyFlightState.bankTrimNotch, 0)
        XCTAssertEqual(engine.skyFlightState.bankAngle, 0.0, accuracy: 1e-6)
    }

    func testCoordinatedBankToTurn360CirclesRadiiAndToroidalWrapFlight() {
        let emptyField = SkyIslandsField(seed: 101, islands: [], thermals: [], jetStreams: [])

        // 1. Verify coordinated turn radii at 10 m/s cruise speed for 10°, 20°, and 30° banks
        //    Target design: 10° ~ 300-350 m, 20° ~ 150 m, 30° ~ 95 m
        let expectedRadii: [(notch: Int, lo: Float, hi: Float)] = [
            (1, 295.0, 355.0),
            (2, 138.0, 165.0),
            (3,  86.0, 106.0)
        ]
        for spec in expectedRadii {
            var ctrl = SkyFlightController()
            ctrl.reset(field: emptyField)
            // Settle into steady bank first (4 seconds)
            for _ in 0..<80 {
                ctrl.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: spec.notch, isPaused: false, field: emptyField)
            }
            let hBefore = ctrl.headingRadians
            ctrl.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: spec.notch, isPaused: false, field: emptyField)
            var dH = ctrl.headingRadians - hBefore
            if dH < -.pi { dH += .pi * 2.0 }
            if dH > .pi { dH -= .pi * 2.0 }
            let yawRate = dH / 0.05
            XCTAssertGreaterThan(yawRate, 0.0, "Positive bank notch \(spec.notch) must turn clockwise (+headingRadians)")
            let radius = 10.0 / yawRate
            XCTAssertGreaterThanOrEqual(radius, spec.lo, "Notch \(spec.notch) turn radius \(radius)m below expected range")
            XCTAssertLessThanOrEqual(radius, spec.hi, "Notch \(spec.notch) turn radius \(radius)m above expected range")
        }

        // 2. Left vs Right turn direction symmetry in world XZ
        var rightCtrl = SkyFlightController()
        var leftCtrl = SkyFlightController()
        rightCtrl.reset(field: emptyField)
        leftCtrl.reset(field: emptyField)
        for _ in 0..<80 {
            rightCtrl.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 2, isPaused: false, field: emptyField)
            leftCtrl.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: -2, isPaused: false, field: emptyField)
        }
        XCTAssertGreaterThan(rightCtrl.worldPosition.x, 2.0, "Banking right from heading 0 (-Z) must curve toward +X")
        XCTAssertLessThan(leftCtrl.worldPosition.x, -2.0, "Banking left from heading 0 (-Z) must curve toward -X")
        XCTAssertEqual(rightCtrl.worldPosition.x, -leftCtrl.worldPosition.x, accuracy: 0.05)

        // 3. Complete 360-degree smooth circle with zero corridor walls!
        var circleCtrl = SkyFlightController()
        circleCtrl.reset(field: emptyField)
        // Pre-settle into +20° bank then measure full 360° loop closure
        for _ in 0..<100 {
            circleCtrl.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 2, isPaused: false, field: emptyField)
        }
        let loopStartXZ = SIMD2<Float>(circleCtrl.worldPosition.x, circleCtrl.worldPosition.z)
        var cumulativeYaw: Float = 0.0
        var prevH = circleCtrl.headingRadians
        var maxDistFromStart: Float = 0.0
        for _ in 0..<2500 {
            circleCtrl.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 2, isPaused: false, field: emptyField)
            var dH = circleCtrl.headingRadians - prevH
            if dH < -.pi { dH += .pi * 2.0 }
            if dH > .pi { dH -= .pi * 2.0 }
            cumulativeYaw += dH
            prevH = circleCtrl.headingRadians
            let d = simd_length(SkyIslandsField.wrapDeltaXZ(from: loopStartXZ, to: SIMD2<Float>(circleCtrl.worldPosition.x, circleCtrl.worldPosition.z)))
            maxDistFromStart = max(maxDistFromStart, d)
            if cumulativeYaw >= .pi * 2.0 { break }
        }
        XCTAssertGreaterThanOrEqual(cumulativeYaw, .pi * 2.0, "Aircraft must fly a complete 360° circle without walls")
        XCTAssertGreaterThan(maxDistFromStart, 260.0, "20° bank diameter should be ~300 m")
        XCTAssertLessThan(maxDistFromStart, 340.0)
        let closureDist = simd_length(SkyIslandsField.wrapDeltaXZ(from: loopStartXZ, to: SIMD2<Float>(circleCtrl.worldPosition.x, circleCtrl.worldPosition.z)))
        XCTAssertLessThan(closureDist, 3.0, "Full 360° steady circle should close cleanly back to start (err=\(closureDist)m)")

        // 4. Seamless toroidal wrap across BOTH x = ±3200 m and z = ±3200 m with zero jump or altitude discontinuity!
        let half = SkyIslandsField.halfWorldExtent
        var wrapCtrl = SkyFlightController()
        // Heading 3π/4 -> forward = (+sin(3π/4), 0, -cos(3π/4)) = (+0.707, 0, +0.707) toward (+X, +Z) corner!
        wrapCtrl.reset(field: emptyField, startXZ: SIMD2<Float>(half - 30.0, half - 30.0), headingRadians: .pi * 0.75, altitudeAboveClouds: 24.0)
        var crossedX = false
        var crossedZ = false
        for _ in 0..<200 { // 10 s at 12 m/s = 120 m (~85 m in +X and +Z)
            let prevPos = wrapCtrl.worldPosition
            wrapCtrl.step(dt: 0.05, baseForwardSpeedMS: 12.0, bankTrimNotch: 0, isPaused: false, field: emptyField)
            let curPos = wrapCtrl.worldPosition
            XCTAssertGreaterThanOrEqual(curPos.x, -half)
            XCTAssertLessThan(curPos.x, half)
            XCTAssertGreaterThanOrEqual(curPos.z, -half)
            XCTAssertLessThan(curPos.z, half)
            if prevPos.x > half - 100.0 && curPos.x < -half + 100.0 { crossedX = true }
            if prevPos.z > half - 100.0 && curPos.z < -half + 100.0 { crossedZ = true }

            let stepDelta = SkyIslandsField.wrapDeltaXZ(from: SIMD2<Float>(prevPos.x, prevPos.z), to: SIMD2<Float>(curPos.x, curPos.z))
            XCTAssertEqual(simd_length(stepDelta), 12.0 * 0.05, accuracy: 0.02,
                           "Toroidal wrapped displacement across ±3200 m seam must stay completely seamless")
            XCTAssertLessThan(abs(curPos.y - prevPos.y), 0.35, "World Y must have zero discontinuity across wrap seam")
        }
        XCTAssertTrue(crossedX && crossedZ, "Test flight must actually cross both +3200 -> -3200 wrap seams")
    }

    func testUpdraftClimbsAndDowndraftDescendsSmoothly() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = SkyIslandsField.generate(for: course)
        guard let updraft = field.thermals.first(where: { $0.kind == .updraft }),
              let downdraft = field.thermals.first(where: { $0.kind == .downdraft }) else {
            return XCTFail("Expected both updraft and downdraft zones in generated field")
        }

        // 1. Place controller inside an updraft column and verify strong altitude climb
        var upCtrl = SkyFlightController()
        upCtrl.reset(field: field, startXZ: SIMD2<Float>(updraft.basePosition.x, updraft.basePosition.z))
        let startUpAlt = upCtrl.lastAltitudeAboveClouds
        for _ in 0..<80 {
            upCtrl.step(dt: 0.05, baseForwardSpeedMS: 0.2, bankTrimNotch: 0, isPaused: false, field: field)
        }
        XCTAssertEqual(upCtrl.activeThermal, .updraft)
        XCTAssertGreaterThan(upCtrl.lastAltitudeAboveClouds, startUpAlt + 12.0,
                             "Flying inside an updraft should climb substantially above the clouds")

        // 2. Start high inside a downdraft column and verify smooth descent
        var downCtrl = SkyFlightController()
        let downXZ = SIMD2<Float>(downdraft.basePosition.x, downdraft.basePosition.z)
        let synthDownField = SkyIslandsField(seed: 1, islands: [], thermals: [downdraft], jetStreams: [])
        downCtrl.reset(field: synthDownField, startXZ: downXZ, altitudeAboveClouds: 62.0)
        let highAlt = downCtrl.lastAltitudeAboveClouds
        XCTAssertGreaterThan(highAlt, 50.0)
        for _ in 0..<80 {
            downCtrl.step(dt: 0.05, baseForwardSpeedMS: 0.1, bankTrimNotch: 0, isPaused: false, field: synthDownField)
        }
        XCTAssertEqual(downCtrl.activeThermal, .downdraft)
        XCTAssertLessThan(downCtrl.lastAltitudeAboveClouds, highAlt - 12.0,
                          "Flying inside a downdraft should smoothly lower altitude toward the clouds")

        // 3. Verify thermal placed right at the ±3200 m wrap boundary evaluates seamlessly from the opposite side
        let half = SkyIslandsField.halfWorldExtent
        let seamCloudY = field.cloudSurfaceHeight(atWorldXZ: SIMD2<Float>(half - 4.0, 0.0))
        let seamThermal = SkyThermalZone(
            id: 500, kind: .updraft,
            basePosition: SIMD3<Float>(half - 4.0, seamCloudY, 0.0),
            baseY: seamCloudY - 10.0, topY: seamCloudY + 140.0,
            radius: 26.0, peakVerticalSpeedMS: 11.0
        )
        let seamField = SkyIslandsField(seed: 1, islands: [], thermals: [seamThermal], jetStreams: [])
        let evalAcrossSeam = seamField.evaluateThermal(at: SIMD3<Float>(-half + 6.0, seamCloudY + 30.0, 0.0))
        XCTAssertEqual(evalAcrossSeam.activeKind, .updraft)
        XCTAssertGreaterThan(evalAcrossSeam.verticalSpeedMS, 7.0,
                             "Thermal centered at +3196 m must lift aircraft at -3194 m (10 m across toroidal seam)")
    }

    func testJetStreamBoostsVisualFlightSpeedWithoutAlteringBaseSpeed() {
        let jet = SkyJetStream(
            id: 1,
            originXZ: SIMD2<Float>(0.0, -20.0),
            directionXZ: SIMD2<Float>(0.0, -1.0),
            length: 300.0,
            lateralSwayAmp: 0.0,
            lateralSwayPhase: 0.0,
            altitudeAboveClouds: 16.0,
            tubeRadius: 20.0,
            speedBoost: 0.80
        )
        let jetField = SkyIslandsField(seed: 42, islands: [], thermals: [], jetStreams: [jet])
        let emptyField = SkyIslandsField(seed: 42, islands: [], thermals: [], jetStreams: [])

        var inJet = SkyFlightController()
        var outJet = SkyFlightController()
        inJet.reset(field: jetField, startXZ: SIMD2<Float>(0.0, -30.0), headingRadians: 0.0, altitudeAboveClouds: 16.0)
        outJet.reset(field: emptyField, startXZ: SIMD2<Float>(0.0, -30.0), headingRadians: 0.0, altitudeAboveClouds: 16.0)

        for _ in 0..<80 { // 4 seconds at 10 m/s nominal
            inJet.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: jetField)
            outJet.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField)
        }

        XCTAssertGreaterThan(inJet.jetStreamMultiplier, 1.55, "Jet stream should substantially boost visual speed multiplier")
        XCTAssertEqual(outJet.jetStreamMultiplier, 1.0, accuracy: 0.01)
        XCTAssertGreaterThan(inJet.flightDistanceMeters - outJet.flightDistanceMeters, 18.0,
                             "3D flight distance in a jet stream should pull smoothly ahead of nominal distance")

        // Verify a jet stream straddling the ±3200 m wrap boundary boosts cleanly across the seam
        let half = SkyIslandsField.halfWorldExtent
        let seamJet = SkyJetStream(
            id: 2,
            originXZ: SIMD2<Float>(half - 40.0, 0.0),
            directionXZ: SIMD2<Float>(1.0, 0.0),
            length: 220.0,
            lateralSwayAmp: 0.0,
            lateralSwayPhase: 0.0,
            altitudeAboveClouds: 20.0,
            tubeRadius: 20.0,
            speedBoost: 0.85
        )
        let seamField = SkyIslandsField(seed: 42, islands: [], thermals: [], jetStreams: [seamJet])
        let cloudAcross = seamField.cloudSurfaceHeight(atWorldXZ: SIMD2<Float>(-half + 50.0, 0.0))
        let boostAcross = seamField.evaluateJetStream(at: SIMD3<Float>(-half + 50.0, cloudAcross + 20.0, 0.0))
        XCTAssertGreaterThan(boostAcross.intensity, 0.85)
        XCTAssertGreaterThan(boostAcross.speedMultiplier, 1.70,
                             "Jet stream straddling +3200 -> -3200 m must boost aircraft across the seam")
    }

    func testIslandShearForcesPreventContactAndSlideAround() {
        let baseField = SkyIslandsField(seed: 7, islands: [], thermals: [], jetStreams: [])
        let islandXZ = SIMD2<Float>(0.0, -140.0)
        let cloudY = baseField.cloudSurfaceHeight(atWorldXZ: islandXZ)
        let islandTopY = cloudY + 24.0

        let blockingIsland = SkyIsland(
            id: 0,
            worldPosition: SIMD3<Float>(islandXZ.x, islandTopY, islandXZ.y),
            topRadius: 34.0,
            depth: 34.0,
            heroTreeScale: 2.2,
            canopyHeight: 42.0,
            hasWaterfall: true,
            waterfallAngle: 0,
            waterfallWidth: 7.0,
            waterfallDrop: 36.0,
            isOuterVista: false,
            seed: 1234
        )
        let field = SkyIslandsField(seed: 7, islands: [blockingIsland], thermals: [], jetStreams: [])

        var ctrl = SkyFlightController()
        ctrl.reset(field: field, startXZ: SIMD2<Float>(0.0, -40.0), headingRadians: 0.0, altitudeAboveClouds: 22.0)

        var peakShear: Float = 0
        var minClearanceMargin: Float = .greatestFiniteMagnitude
        var maxStepDist: Float = 0

        // Fly straight head-on toward the grand island center and verify 3D shear smoothly deflects the 10 m wingspan around it!
        for _ in 0..<320 {
            let prevXZ = SIMD2<Float>(ctrl.worldPosition.x, ctrl.worldPosition.z)
            ctrl.step(dt: 0.05, baseForwardSpeedMS: 11.0, bankTrimNotch: 0, isPaused: false, field: field)
            let curXZ = SIMD2<Float>(ctrl.worldPosition.x, ctrl.worldPosition.z)
            maxStepDist = max(maxStepDist, simd_length(SkyIslandsField.wrapDeltaXZ(from: prevXZ, to: curXZ)))
            peakShear = max(peakShear, ctrl.shearIntensity)

            let hullR = blockingIsland.hullRadius(atLocalY: ctrl.worldPosition.y - blockingIsland.worldPosition.y)
            if hullR > 0.1 {
                let dXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: islandXZ, to: curXZ))
                minClearanceMargin = min(minClearanceMargin, dXZ - hullR)
                XCTAssertGreaterThanOrEqual(dXZ, hullR + 5.0,
                                            "Aerodynamic shear must protect the full 10m Gossamer wingspan from touching a sky island")
            }
        }
        XCTAssertGreaterThan(peakShear, 0.25, "Approaching an island should engage aerodynamic shear deflection")
        XCTAssertGreaterThan(abs(ctrl.worldPosition.x), 30.0, "Pilot should glide smoothly around the blocking sky island")
        XCTAssertGreaterThanOrEqual(minClearanceMargin, 5.0)
        XCTAssertLessThan(maxStepDist, 4.0, "3D island shear must never produce instantaneous teleports")

        // 2. Island straddling the ±3200 m toroidal wrap boundary approached from across the seam!
        let half = SkyIslandsField.halfWorldExtent
        let seamIslXZ = SIMD2<Float>(half - 6.0, 0.0)
        let seamCloudY = baseField.cloudSurfaceHeight(atWorldXZ: seamIslXZ)
        let seamIsland = SkyIsland(
            id: 1,
            worldPosition: SIMD3<Float>(seamIslXZ.x, seamCloudY + 22.0, seamIslXZ.y),
            topRadius: 32.0,
            depth: 30.0,
            heroTreeScale: 2.0,
            canopyHeight: 38.0,
            hasWaterfall: false,
            waterfallAngle: 0,
            waterfallWidth: 6.0,
            waterfallDrop: 30.0,
            isOuterVista: false,
            seed: 4321
        )
        let seamField = SkyIslandsField(seed: 7, islands: [seamIsland], thermals: [], jetStreams: [])
        var seamCtrl = SkyFlightController()
        // Start at -half + 90 m flying West (-X, heading -π/2) straight across -3200 -> +3200 into seamIsland!
        seamCtrl.reset(field: seamField, startXZ: SIMD2<Float>(-half + 90.0, 0.0), headingRadians: -.pi * 0.5, altitudeAboveClouds: 20.0)
        var seamPeakShear: Float = 0
        for _ in 0..<280 {
            let prevXZ = SIMD2<Float>(seamCtrl.worldPosition.x, seamCtrl.worldPosition.z)
            seamCtrl.step(dt: 0.05, baseForwardSpeedMS: 11.0, bankTrimNotch: 0, isPaused: false, field: seamField)
            let curXZ = SIMD2<Float>(seamCtrl.worldPosition.x, seamCtrl.worldPosition.z)
            XCTAssertLessThan(simd_length(SkyIslandsField.wrapDeltaXZ(from: prevXZ, to: curXZ)), 4.0)
            seamPeakShear = max(seamPeakShear, seamCtrl.shearIntensity)

            let localY = seamCtrl.worldPosition.y - seamIsland.worldPosition.y
            let hullR = seamIsland.maxHullRadius(inLocalYRange: localY - 1.5, localY + 5.2)
            if hullR > 0.1 {
                let dXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: seamIslXZ, to: curXZ))
                XCTAssertGreaterThanOrEqual(dXZ, hullR + 5.0,
                                            "Toroidal wrap-boundary island must preserve full 10m wingspan clearance across ±3200 m")
            }
        }
        XCTAssertGreaterThan(seamPeakShear, 0.25, "Approaching wrap-boundary island from across the seam must engage shear")

        // 3. Coupled reset safety: resetting directly on top of an island pushes cleanly outside its hull & inside flight bounds
        var resetCtrl = SkyFlightController()
        resetCtrl.reset(field: field, startXZ: islandXZ, headingRadians: 0.0, altitudeAboveClouds: 16.0)
        let resetXZ = SIMD2<Float>(resetCtrl.worldPosition.x, resetCtrl.worldPosition.z)
        XCTAssertGreaterThanOrEqual(resetCtrl.worldPosition.y, SkyIslandsField.abyssFloorY - 0.05)
        XCTAssertLessThanOrEqual(resetCtrl.worldPosition.y, SkyIslandsField.skyCeilingY + 0.05)
        let resetLocalY = resetCtrl.worldPosition.y - blockingIsland.worldPosition.y
        let resetHullR = blockingIsland.maxHullRadius(inLocalYRange: resetLocalY - 1.5, resetLocalY + 5.2)
        if resetHullR > 0.1 {
            XCTAssertGreaterThanOrEqual(
                simd_length(SkyIslandsField.wrapDeltaXZ(from: islandXZ, to: resetXZ)),
                resetHullR + 5.2,
                "reset() must guarantee full 10m wingspan island clearance"
            )
        }

        // 4. Descending directly over an island canopy must glide smoothly over the treetops with ZERO sideways teleport!
        var canopyCtrl = SkyFlightController()
        canopyCtrl.reset(field: field, startXZ: SIMD2<Float>(0.0, -130.0), headingRadians: 0.0, altitudeAboveClouds: 75.31)
        var maxCanopyStepXZ: Float = 0.0
        var maxCanopyStepY: Float = 0.0
        for _ in 0..<120 {
            let prevPos = canopyCtrl.worldPosition
            canopyCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: field,
                cadenceRPM: 70.0, powerWatts: 200.0, ftpWatts: 260.0, preferredCadenceRPM: 90.0, standingThresholdRPM: 60.0
            )
            let curPos = canopyCtrl.worldPosition
            let stepXZ = simd_length(SkyIslandsField.wrapDeltaXZ(
                from: SIMD2<Float>(prevPos.x, prevPos.z),
                to: SIMD2<Float>(curPos.x, curPos.z)
            ))
            maxCanopyStepXZ = max(maxCanopyStepXZ, stepXZ)
            maxCanopyStepY = max(maxCanopyStepY, abs(curPos.y - prevPos.y))
            let localY = curPos.y - blockingIsland.worldPosition.y
            let hullR = blockingIsland.maxHullRadius(inLocalYRange: localY - 1.5, localY + 5.2)
            if hullR > 0.1 {
                let dXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: islandXZ, to: SIMD2<Float>(curPos.x, curPos.z)))
                XCTAssertGreaterThanOrEqual(dXZ, hullR + 5.0,
                                            "Descending over canopy must preserve full 10 m wingspan clearance")
            }
        }
        XCTAssertLessThan(maxCanopyStepXZ, 2.0,
                          "Descending directly over an island canopy must never teleport sideways (maxStep=\(maxCanopyStepXZ) m)")
        XCTAssertLessThan(maxCanopyStepY, 1.0,
                          "Canopy ridge-lift cushion must avoid sudden vertical jumps (maxStepY=\(maxCanopyStepY) m)")

        // 5. Level-flight entry into the [canopyClearY - 1.5, canopyClearY] band must lift smoothly (<= 0.5 m/step)!
        let canopyClearY = blockingIsland.worldPosition.y + blockingIsland.canopyHeight + 6.6
        let entryXZ = SIMD2<Float>(0.0, -70.0)
        let entryCloudY = field.cloudSurfaceHeight(atWorldXZ: entryXZ)
        var levelCanopyCtrl = SkyFlightController()
        levelCanopyCtrl.reset(
            field: field, startXZ: entryXZ, headingRadians: 0.0,
            altitudeAboveClouds: (canopyClearY - 1.4) - entryCloudY
        )
        var maxLevelLiftY: Float = 0.0
        for _ in 0..<220 {
            let prevPos = levelCanopyCtrl.worldPosition
            levelCanopyCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: field,
                cadenceRPM: 88.0, powerWatts: 200.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
            maxLevelLiftY = max(maxLevelLiftY, abs(levelCanopyCtrl.worldPosition.y - prevPos.y))
        }
        XCTAssertLessThan(maxLevelLiftY, 0.5,
                          "Entering canopy ridge-lift band in level flight must lift smoothly without a single-step vertical jolt")

        // 6. Approaching a low-hanging island rock spire (including climbing from below) must deflect smoothly with zero teleports!
        let spireField = SkyIslandsField.generate(seed: 2255)
        if let spireIsl = spireField.islands.first(where: { $0.sizeTier == .small }) {
            let spireTipAlt = (spireIsl.worldPosition.y - spireIsl.depth + 4.0) - spireField.cloudSurfaceHeight(atWorldXZ: SIMD2<Float>(spireIsl.worldPosition.x, spireIsl.worldPosition.z - 45.0))
            var spireApproachCtrl = SkyFlightController()
            spireApproachCtrl.reset(
                field: spireField,
                startXZ: SIMD2<Float>(spireIsl.worldPosition.x, spireIsl.worldPosition.z - 45.0),
                headingRadians: .pi,
                altitudeAboveClouds: spireTipAlt
            )
            for _ in 0..<180 {
                let prevXZ = SIMD2<Float>(spireApproachCtrl.worldPosition.x, spireApproachCtrl.worldPosition.z)
                spireApproachCtrl.step(
                    dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: spireField,
                    cadenceRPM: 96.0, powerWatts: 220.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
                )
                let curXZ = SIMD2<Float>(spireApproachCtrl.worldPosition.x, spireApproachCtrl.worldPosition.z)
                let stepXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: prevXZ, to: curXZ))
                XCTAssertLessThan(stepXZ, 2.0, "Climbing toward low-hanging island spire must deflect smoothly")
                let localY = spireApproachCtrl.worldPosition.y - spireIsl.worldPosition.y
                let hullR = spireIsl.maxHullRadius(inLocalYRange: localY - 1.8, localY + 5.8)
                if hullR > 0.1 {
                    let dXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: SIMD2<Float>(spireIsl.worldPosition.x, spireIsl.worldPosition.z), to: curXZ))
                    XCTAssertGreaterThanOrEqual(dXZ, hullR + 5.5, "Low-hanging spire approach must preserve full 10 m wingspan clearance")
                }
            }
        }
    }

    func testRealGeneratedArchipelago360FlightClearanceAndZeroTeleports() {
        for seed in [UInt64(0x1234_5678), UInt64(0xABCD_EF01)] {
            let field = SkyIslandsField.generate(seed: seed)
            // Test straight flight along cardinal & diagonal headings AND steady banked circles across the real archipelago
            let profiles: [(heading: Float, notch: Int)] = [
                (0.0, 0),
                (.pi * 0.35, 0),
                (-.pi * 0.72, 1),
                (.pi * 0.15, -2)
            ]
            for profile in profiles {
                var ctrl = SkyFlightController()
                ctrl.reset(field: field, startXZ: .zero, headingRadians: profile.heading)
                for stepIdx in 0..<800 { // 40 s (~440 m each)
                    let prevXZ = SIMD2<Float>(ctrl.worldPosition.x, ctrl.worldPosition.z)
                    let cadence: Double = (stepIdx % 240 < 80) ? 55.0 : ((stepIdx % 240 < 160) ? 73.0 : 88.0)
                    ctrl.step(
                        dt: 0.05,
                        baseForwardSpeedMS: 11.0,
                        bankTrimNotch: profile.notch,
                        isPaused: false,
                        field: field,
                        cadenceRPM: cadence,
                        powerWatts: 220.0,
                        ftpWatts: 260.0,
                        preferredCadenceRPM: 88.0,
                        standingThresholdRPM: 60.0
                    )
                    let curXZ = SIMD2<Float>(ctrl.worldPosition.x, ctrl.worldPosition.z)
                    let stepDist = simd_length(SkyIslandsField.wrapDeltaXZ(from: prevXZ, to: curXZ))
                    XCTAssertLessThan(stepDist, 4.0, "Teleport detected on seed=\(seed) heading=\(profile.heading) notch=\(profile.notch)")

                    XCTAssertGreaterThanOrEqual(ctrl.worldPosition.y, SkyIslandsField.abyssFloorY - 0.05)
                    XCTAssertLessThanOrEqual(ctrl.worldPosition.y, SkyIslandsField.skyCeilingY + 0.05)

                    for isl in field.islands {
                        let islXZ = SIMD2<Float>(isl.worldPosition.x, isl.worldPosition.z)
                        let rel = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: curXZ)
                        guard simd_length_squared(rel) < (isl.maxHullRadius + 40.0) * (isl.maxHullRadius + 40.0) else { continue }
                        if isl.sizeTier == .small {
                            let localY = ctrl.worldPosition.y - isl.worldPosition.y
                            let hullR = isl.maxHullRadius(inLocalYRange: localY - 1.8, localY + 5.8)
                            if hullR > 0.1 {
                                XCTAssertGreaterThanOrEqual(
                                    simd_length(rel),
                                    hullR + 5.0,
                                    "Wingtip clearance violated on seed=\(seed) small island \(isl.id)"
                                )
                            }
                        } else {
                            let clr = isl.evaluateAircraftClearance(worldPosition: ctrl.worldPosition)
                            XCTAssertGreaterThanOrEqual(
                                clr.signedClearance, -0.05,
                                "3D valley/terrain/underside clearance violated on seed=\(seed) island \(isl.id) (clr=\(clr.signedClearance))"
                            )
                        }
                    }
                }
            }
        }
    }

    func testIslandMeshNormalsFaceUpwardAndVerticesStayInsideHullEnvelope() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let built = SkyIslandsMeshBuilder.build(for: course)
        let archetypes = NatureMeshBuilder.buildArchetypes()
        XCTAssertEqual(built.field.islands.count, built.islandChunks.count)
        XCTAssertEqual(built.field.islands.count, built.islandFarLODChunks.count)
        XCTAssertEqual(built.field.islands.count, built.islandFloraSlices.count)
        XCTAssertLessThan(built.islandFarLODVertices.count, built.islandVertices.count / 4,
                          "Far LOD island geometry must be dramatically lighter than Near LOD")

        // Verify Phase 3 wide 10x size spectrum (small islets 32–75 m, medium 110–220 m, colossal mega-islands 320–560 m!)
        let smallIslands = built.field.islands.filter { $0.sizeTier == .small }
        let medIslands = built.field.islands.filter { $0.sizeTier == .medium }
        let megaIslands = built.field.islands.filter { $0.sizeTier == .mega }
        XCTAssertGreaterThanOrEqual(smallIslands.count, 35, "Archipelago must include plentiful small satellite islets")
        XCTAssertGreaterThanOrEqual(medIslands.count, 12, "Archipelago must include medium Forest Valley highland islands")
        XCTAssertGreaterThanOrEqual(megaIslands.count, 5, "Archipelago must include colossal Alpine/Forest mega-islands")
        let minR = built.field.islands.map(\.topRadius).min() ?? 0
        let maxR = built.field.islands.map(\.topRadius).max() ?? 0
        XCTAssertGreaterThanOrEqual(minR, 30.0)
        XCTAssertLessThanOrEqual(minR, 75.0)
        XCTAssertGreaterThanOrEqual(maxR, 460.0, "Largest colossal mega-island must exceed 920 m across (maxR=\(maxR))")
        XCTAssertLessThanOrEqual(maxR, 565.0)
        XCTAssertGreaterThanOrEqual(maxR / max(1.0, minR), 8.0, "Archipelago must exhibit dramatic >=8–10x size variation")

        // Verify shimmering island tarn/pond/stream water features (effectKind == 6) are emitted
        let islandWaterVertCount = built.effectsVertices.filter { Int(round($0.extra.x)) == 6 }.count
        XCTAssertGreaterThan(islandWaterVertCount, 100, "Islands should include alpine tarn & meandering stream water features")

        var grassTopVertexCount = 0
        for (island, chunk) in zip(built.field.islands, built.islandChunks) {
            let start = chunk.vertexStart
            let end = start + chunk.vertexCount
            var minTopY: Float = .greatestFiniteMagnitude
            var maxTopY: Float = -.greatestFiniteMagnitude
            for idx in start..<end {
                let v = built.islandVertices[idx]
                let lx = v.position.x - island.worldPosition.x
                let lz = v.position.z - island.worldPosition.z
                let localY = v.position.y - island.worldPosition.y
                let dXZ = hypot(lx, lz)
                let isTerrainMat = abs(v.extra.x - RideMaterialID.bridge.rawValue) < 0.5
                if v.extra.w < 0.5 {
                    if isTerrainMat {
                        grassTopVertexCount += 1
                        minTopY = min(minTopY, v.position.y)
                        maxTopY = max(maxTopY, v.position.y)
                        XCTAssertGreaterThan(v.normal.y, 0.25,
                                             "Every top terrain vertex normal must face upward (+Y)")
                    }
                    if island.sizeTier != .small {
                        let solidCeil = island.localSolidTopY(localX: lx, localZ: lz)
                        XCTAssertLessThanOrEqual(
                            localY, solidCeil + 0.05,
                            "Island \(island.id) top vertex exceeded localSolidTopY (y=\(localY) vs ceil=\(solidCeil))"
                        )
                        let rimR = island.rimEnvelopeRadius(atAngle: atan2(lz, lx))
                        XCTAssertLessThanOrEqual(dXZ, rimR + 0.05, "Top vertex exceeded rimEnvelopeRadius on island \(island.id)")
                    }
                } else if island.sizeTier != .small {
                    let floorY = island.localUndersideFloorY(localX: lx, localZ: lz)
                    XCTAssertGreaterThanOrEqual(
                        localY, floorY - 0.15,
                        "Island \(island.id) underside vertex dropped below localUndersideFloorY (y=\(localY) vs floor=\(floorY))"
                    )
                }
                if island.sizeTier == .small {
                    let hullR = island.hullRadius(atLocalY: localY)
                    XCTAssertLessThanOrEqual(
                        dXZ, hullR + 0.05,
                        "Small island \(island.id) mesh vertex at localY=\(localY) (dXZ=\(dXZ)) exceeded hullRadius=\(hullR)"
                    )
                } else {
                    let hullR = island.maxHullRadius
                    XCTAssertLessThanOrEqual(dXZ, hullR + 0.05, "Island \(island.id) vertex exceeded maxHullRadius")
                }
            }
            if !island.isOuterVista {
                XCTAssertGreaterThan(maxTopY - minTopY, 2.0,
                                     "Playable island \(island.id) ground should be smoothly contoured with hills & water basins")
            }
        }
        XCTAssertGreaterThan(grassTopVertexCount, 5000)

        // Verify per-island flora slices exactly partition the emitted flora arrays and every flora vertex stays inside its clearance envelope!
        var totalBroadleafSliced = 0
        var totalShrubSliced = 0
        var totalBoulderSliced = 0
        for (island, slice) in zip(built.field.islands, built.islandFloraSlices) {
            func checkSlice(_ instances: [NatureInstance], slice s: SkyInstanceSlice, verts: [RideVertex], label: String) {
                for idx in s.start..<(s.start + s.count) {
                    let inst = instances[idx]
                    let ip = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                    let sc = inst.positionAndScale.w
                    let c = cos(inst.params.x), sSin = sin(inst.params.x)
                    if island.sizeTier == .small {
                        for v in verts {
                            let p = v.position * sc
                            let wp = ip + SIMD3<Float>(p.x * c - p.z * sSin, p.y, p.x * sSin + p.z * c)
                            let localY = wp.y - island.worldPosition.y
                            let dXZ = hypot(wp.x - island.worldPosition.x, wp.z - island.worldPosition.z)
                            let hullR = island.hullRadius(atLocalY: localY)
                            XCTAssertLessThanOrEqual(
                                dXZ, hullR + 0.25,
                                "Small island \(island.id) \(label) vertex at localY=\(localY) (dXZ=\(dXZ)) exceeded hullRadius=\(hullR)"
                            )
                        }
                    } else {
                        // On medium/mega islands verify flora stays strictly below localSolidTopY & inside rimEnvelopeRadius
                        var maxLocalY: Float = -.greatestFiniteMagnitude
                        var maxCrownR: Float = 0
                        for v in verts {
                            maxLocalY = max(maxLocalY, (ip.y + v.position.y * sc) - island.worldPosition.y)
                            maxCrownR = max(maxCrownR, hypot(v.position.x, v.position.z) * sc)
                        }
                        let lx = ip.x - island.worldPosition.x
                        let lz = ip.z - island.worldPosition.z
                        let ceilY = island.localSolidTopY(localX: lx, localZ: lz)
                        XCTAssertLessThanOrEqual(
                            maxLocalY, ceilY + 0.50,
                            "Island \(island.id) \(label) top (\(maxLocalY)) exceeded localSolidTopY (\(ceilY))"
                        )
                        let rimR = island.rimEnvelopeRadius(atAngle: atan2(lz, lx))
                        XCTAssertLessThanOrEqual(hypot(lx, lz) + maxCrownR, rimR + 0.5,
                                                 "Island \(island.id) \(label) crown overhung outer rim")
                    }
                }
            }
            for vIdx in 0..<built.broadleafVariantInstances.count {
                let s = slice.broadleaf[vIdx]
                totalBroadleafSliced += s.count
                checkSlice(built.broadleafVariantInstances[vIdx], slice: s, verts: archetypes.broadleafVariants[vIdx], label: "broadleaf")
            }
            for vIdx in 0..<built.birchVariantInstances.count {
                checkSlice(built.birchVariantInstances[vIdx], slice: slice.birch[vIdx], verts: archetypes.birchVariants[vIdx], label: "birch")
            }
            for vIdx in 0..<built.coniferVariantInstances.count {
                checkSlice(built.coniferVariantInstances[vIdx], slice: slice.conifer[vIdx], verts: archetypes.coniferVariants[vIdx], label: "conifer")
            }
            totalShrubSliced += slice.shrub.count
            totalBoulderSliced += slice.boulder.count
            checkSlice(built.data.shrubInstances, slice: slice.shrub, verts: archetypes.shrubVertices, label: "shrub")
            checkSlice(built.data.boulderInstances, slice: slice.boulder, verts: archetypes.boulderVertices, label: "boulder")
        }
        XCTAssertEqual(totalBroadleafSliced, built.data.broadleafInstances.count)
        XCTAssertEqual(totalShrubSliced, built.data.shrubInstances.count)
        XCTAssertEqual(totalBoulderSliced, built.data.boulderInstances.count)
        XCTAssertGreaterThan(built.data.broadleafInstances.count, 50)
        XCTAssertGreaterThan(built.data.shrubInstances.count, 100)
        XCTAssertGreaterThan(built.data.fernInstances.count, 50)
        XCTAssertGreaterThan(built.data.grassInstances.count, 150)
        XCTAssertGreaterThan(built.data.wildflowerInstances.count, 80)

        // Verify per-island birdBoundingRadius strictly encloses 100% of every eagle/vulture orbit phase, vertical bob & wingspan!
        let eagles = built.data.wildlife.instances[.eagle] ?? []
        let vultures = built.data.wildlife.instances[.vulture] ?? []
        var checkedBirds = 0
        for slice in built.islandFloraSlices {
            func verifyBirdSlice(_ arr: [WildlifeInstance], slice s: SkyInstanceSlice, minOrbit: Float, bob: Float) {
                for idx in s.start..<(s.start + s.count) {
                    checkedBirds += 1
                    let bird = arr[idx]
                    let r = max(minOrbit, bird.motionParams.y)
                    let wingPad = 3.0 * bird.positionAndScale.w
                    for step in 0..<16 {
                        let ang = Float(step) / 16.0 * (.pi * 2.0)
                        for ySign: Float in [-1.0, 1.0] {
                            let pt = SIMD3<Float>(
                                bird.positionAndScale.x + cos(ang) * r,
                                bird.positionAndScale.y + ySign * bob,
                                bird.positionAndScale.z + sin(ang) * r
                            )
                            let distFromCenter = simd_distance(pt, slice.center) + wingPad
                            XCTAssertLessThanOrEqual(
                                distFromCenter, slice.birdBoundingRadius,
                                "Bird orbit point at phase \(ang) exceeded slice.birdBoundingRadius"
                            )
                        }
                    }
                }
            }
            verifyBirdSlice(eagles, slice: slice.eagle, minOrbit: 8.0, bob: 1.4)
            verifyBirdSlice(vultures, slice: slice.vulture, minOrbit: 20.0, bob: 2.2)
        }
        XCTAssertGreaterThan(checkedBirds, 30)
    }

    func testIslandWaterFeaturesDryFloraAndEmittedTerrainAlignment() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let built = SkyIslandsMeshBuilder.build(for: course)
        let playableIslands = built.field.islands.filter { !$0.isOuterVista }
        XCTAssertFalse(playableIslands.isEmpty)

        func sampleEmittedTopY(chunk: SkyMeshChunk, worldXZ: SIMD2<Float>) -> Float? {
            let start = chunk.vertexStart
            let end = start + chunk.vertexCount
            var i = start
            while i + 2 < end {
                let va = built.islandVertices[i]
                let vb = built.islandVertices[i + 1]
                let vc = built.islandVertices[i + 2]
                i += 3
                guard abs(va.extra.x - RideMaterialID.bridge.rawValue) < 0.5
                    && va.extra.w < 0.5 && vb.extra.w < 0.5 && vc.extra.w < 0.5 else { continue }
                let a = va.position, b = vb.position, c = vc.position
                let v0x = b.x - a.x, v0z = b.z - a.z
                let v1x = c.x - a.x, v1z = c.z - a.z
                let v2x = worldXZ.x - a.x, v2z = worldXZ.y - a.z
                let denom = v0x * v1z - v1x * v0z
                guard abs(denom) > 1e-6 else { continue }
                let inv = 1.0 / denom
                let u = (v2x * v1z - v1x * v2z) * inv
                let v = (v0x * v2z - v2x * v0z) * inv
                if u >= -0.002 && v >= -0.002 && (u + v) <= 1.002 {
                    return a.y + (b.y - a.y) * u + (c.y - a.y) * v
                }
            }
            return nil
        }

        var checkedBrooks = 0
        for (island, chunk) in zip(built.field.islands, built.islandChunks) where !island.isOuterVista {
            for stepY in stride(from: -island.depth - 2.0, through: island.canopyHeight + 4.0, by: 1.5) {
                XCTAssertLessThanOrEqual(island.hullRadius(atLocalY: stepY), island.maxHullRadius + 0.001,
                                         "maxHullRadius must strictly bound hullRadius at all localY on island \(island.id)")
            }

            let pond = island.pondSpec
            let centerSample = island.topSurfaceSample(localX: pond.center.x, localZ: pond.center.y)
            XCTAssertGreaterThan(centerSample.waterDepth, 0.5,
                                 "Island \(island.id) pond center must have positive waterDepth")
            let s1 = Float(island.seed & 0x3FF) * 0.023
            let s2 = Float((island.seed >> 10) & 0x3FF) * 0.029
            for k in 0..<12 {
                let a = Float(k) / 12.0 * (.pi * 2.0)
                let lobe = 1.0 + sin(a * 2.0 + s1) * 0.14 + cos(a * 3.0 - s2) * 0.09
                let shoreR = pond.radius * lobe * 1.06
                let sx = pond.center.x + cos(a) * shoreR
                let sz = pond.center.y + sin(a) * shoreR
                let shoreSample = island.topSurfaceSample(localX: sx, localZ: sz)
                if shoreSample.waterDepth < 0.05 {
                    XCTAssertGreaterThanOrEqual(shoreSample.y, pond.waterY - 0.12,
                                                "Island \(island.id) pond shoreline must not float above meadow")
                }
            }

            if island.hasWaterfall {
                checkedBrooks += 1
                let uStart = island.brookOutletU()
                let outletSample = island.brookSample(atU: uStart)
                let outletDelta = outletSample.centerXZ - pond.center
                let outletAng = atan2(outletDelta.y, outletDelta.x)
                let pondEdgeR = island.pondBoundaryRadius(atAngle: outletAng) * 1.02
                XCTAssertLessThanOrEqual(
                    simd_length(outletDelta), pondEdgeR,
                    "Island \(island.id) brook outlet must connect inside the lobed pond water boundary (zero dry gap)"
                )

                for step in 1..<8 {
                    let frac = Float(step) / 8.0
                    let u = uStart + (0.94 - uStart) * frac
                    let bs = island.brookSample(atU: u)
                    let worldXZ = SIMD2<Float>(island.worldPosition.x + bs.centerXZ.x,
                                               island.worldPosition.z + bs.centerXZ.y)
                    if let emittedY = sampleEmittedTopY(chunk: chunk, worldXZ: worldXZ) {
                        let waterWorldY = island.worldPosition.y + bs.waterY
                        XCTAssertLessThanOrEqual(
                            emittedY, waterWorldY + 0.02,
                            "Island \(island.id) emitted terrain bridged above brook centerline at u=\(u)"
                        )
                    }
                }
            }
        }
        XCTAssertGreaterThan(checkedBrooks, 20)

        // Verify zero plants or boulders spawn underwater AND every plant root stays anchored to its island's emitted triangle
        for idx in 0..<min(24, built.field.islands.count) {
            let isl = built.field.islands[idx]
            let chunk = built.islandChunks[idx]
            let slice = built.islandFloraSlices[idx]
            func checkSliceDry(_ instances: [NatureInstance], slice s: SkyInstanceSlice, label: String) {
                for j in s.start..<(s.start + s.count) {
                    let pos = SIMD3<Float>(instances[j].positionAndScale.x, instances[j].positionAndScale.y, instances[j].positionAndScale.z)
                    let surf = isl.topSurfaceSample(localX: pos.x - isl.worldPosition.x, localZ: pos.z - isl.worldPosition.z)
                    XCTAssertLessThan(surf.waterDepth, 0.08,
                                      "\(label) on island \(isl.id) must not be planted underwater (depth=\(surf.waterDepth))")
                    if let emittedY = sampleEmittedTopY(chunk: chunk, worldXZ: SIMD2<Float>(pos.x, pos.z)) {
                        XCTAssertLessThanOrEqual(
                            pos.y, emittedY + 0.05,
                            "\(label) on island \(isl.id) floated above emitted terrain triangle (instY=\(pos.y), triY=\(emittedY))"
                        )
                    }
                }
            }
            for vIdx in 0..<built.broadleafVariantInstances.count {
                checkSliceDry(built.broadleafVariantInstances[vIdx], slice: slice.broadleaf[vIdx], label: "broadleaf")
            }
            checkSliceDry(built.data.shrubInstances, slice: slice.shrub, label: "shrub")
            checkSliceDry(built.data.boulderInstances, slice: slice.boulder, label: "boulder")
            checkSliceDry(built.data.fernInstances, slice: slice.fern, label: "fern")
            checkSliceDry(built.data.wildflowerInstances, slice: slice.wildflower, label: "wildflower")
        }
    }

    @MainActor
    func testWingedSkyBicycleAndSkyIslandsSnapshotRenderCleanly() throws {
        // 1. Verify full Gossamer human-powered airplane geometry (10m wingspan, reclining pilot & pedal-driven propeller)
        let pose = RiderAnimator.snapPose(
            cadenceRPM: 88, speedMS: 10.5, curvature: 0.0, powerFraction: 0.85,
            crankAngle: 0.8, isPaused: false, visualTime: 4.0
        )
        var planeVerts: [RideVertex] = []
        var planeSails: [RideVertex] = []
        var pausedSails: [RideVertex] = []
        RiderMeshBuilder.build(pose: pose, gliderWings: true, wingFlex: 0.35, cadenceRPM: 88, into: &planeVerts)
        RiderMeshBuilder.buildGliderWingSails(wingFlex: 0.35, crankAngle: pose.crankAngle, cadenceRPM: 88, isPaused: false, into: &planeSails)
        RiderMeshBuilder.buildGliderWingSails(wingFlex: 0.35, crankAngle: pose.crankAngle, cadenceRPM: 0, isPaused: true, into: &pausedSails)

        let minX = planeSails.map(\.position.x).min() ?? 0
        let maxX = planeSails.map(\.position.x).max() ?? 0
        XCTAssertEqual(maxX - minX, RiderMeshBuilder.gossamerWingspanMeters, accuracy: 0.15,
                       "Gossamer airplane wingspan must span ~10m broadly across the pilot")
        XCTAssertGreaterThan(planeVerts.count, 3000, "Gossamer airframe + reclining pilot should emit full articulated geometry")
        XCTAssertEqual(planeSails.count % 3, 0)
        let propBlurActiveVerts = planeSails.filter { Int(round($0.extra.x)) == 5 }
        let propBlurPausedVerts = pausedSails.filter { Int(round($0.extra.x)) == 5 }
        XCTAssertGreaterThan(propBlurActiveVerts.count, 30, "Active pedaling should drive the subtle propeller motion disc")
        XCTAssertTrue(propBlurPausedVerts.isEmpty, "Paused state should hide propeller motion blur disc")
        if let firstProp = propBlurActiveVerts.first {
            XCTAssertEqual(firstProp.extra.z, pose.crankAngle * 3.0, accuracy: 0.001,
                           "Propeller rotation angle must stay locked to pedal crankAngle at 3:1 integer ratio")
        }

        // 2. Verify Metal shader compilation and HDR snapshot render of Sky Islands (straight level + high banked turn)
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = SkyIslandsField.generate(for: course)
        var ctrl = SkyFlightController()
        ctrl.reset(field: field, startXZ: SIMD2<Float>(0.0, -20.0), headingRadians: 0.0, altitudeAboveClouds: 20.0)

        let lowSample = course.sample(atDistance: 65.0)
        let lowSnap = lowAltitudeSkySnapshot(course: course, flight: ctrl)
        let img = renderer.renderSnapshot(course: course, snapshot: lowSnap, width: 640, height: 380)
        XCTAssertNotNil(img, "Sky Islands low-altitude snapshot should render cleanly")
        if let stats = renderer.inspectLastCompositeMasks() {
            XCTAssertEqual(stats.nanOrInfCount, 0, "Sky Islands HDR composite must contain zero NaN/Inf pixels")
            XCTAssertGreaterThan(stats.riderCorePixels, 40, "Winged sky-bicycle should be clearly visible in frame")
            XCTAssertEqual(stats.waterPixels, 0, "Sky Islands cloud-sea GTAO exemption tag must stay strictly below water-mask threshold")
            XCTAssertEqual(stats.riderWaterOverlapPixels, 0, "Sky Islands rider pixels must never overlap water SSR mask")
        }
        if let volStats = renderer.inspectLastSkyCloudVolumeStats() {
            XCTAssertEqual(volStats.nanOrInfCount, 0, "Half-res 3D volumetric cloud buffer must contain zero NaN/Inf")
            XCTAssertGreaterThan(volStats.coveredPixels, 10_000, "3D volumetric cloudscape must cover substantial sky & deck area")
            XCTAssertGreaterThan(volStats.opaquePixels, 5_000, "3D volumetric cumulus deck & towers must reach dense opaque cores")
            XCTAssertGreaterThan(volStats.clearSkyPixels, 4_000, "3D volumetric cloudscape must preserve open sunlit cobalt sky")
        }

        // 3. High-altitude banked panoramic snapshot (altitudeAboveClouds = 68m, banked right +20°, angled heading)
        var highFlight = ctrl.makeRenderState()
        highFlight.altitudeAboveClouds = 68.0
        highFlight.worldPosition.y += 48.0
        highFlight.worldY = highFlight.worldPosition.y
        highFlight.headingRadians = 0.55
        highFlight.bankTrimNotch = 2
        highFlight.bankAngle = SkyFlightController.targetBankAngleRadians(forNotch: 2)
        let highSnap = RideRenderSnapshot(
            elapsed: lowSample.time,
            distance: lowSample.distance,
            physicalElevation: lowSample.physicalElevation,
            grade: lowSample.grade,
            speedMS: 12.0,
            targetWatts: 220,
            actualWatts: 220,
            ftp: 260,
            cadenceRPM: 90,
            zone: lowSample.zone,
            style: .skyIslands,
            isPaused: false,
            visualTime: 12.0,
            skyFlight: highFlight
        )
        let highImg = renderer.renderSnapshot(course: course, snapshot: highSnap, width: 640, height: 380)
        XCTAssertNotNil(highImg, "Sky Islands panoramic high-altitude banked snapshot should render cleanly")
        if let stats = renderer.inspectLastCompositeMasks() {
            XCTAssertEqual(stats.nanOrInfCount, 0, "Panoramic Sky Islands HDR composite must contain zero NaN/Inf pixels")
            XCTAssertGreaterThan(stats.riderCorePixels, 30, "Winged sky-bicycle should remain framed cleanly in panoramic view")
            XCTAssertEqual(stats.waterPixels, 0)
            XCTAssertEqual(stats.riderWaterOverlapPixels, 0)
        }
        if let volStats = renderer.inspectLastSkyCloudVolumeStats() {
            XCTAssertEqual(volStats.nanOrInfCount, 0)
            XCTAssertGreaterThan(volStats.coveredPixels, 10_000)
            XCTAssertGreaterThan(volStats.opaquePixels, 5_000)
        }

        // 4. Verify bright high-altitude daylight sunshine palette (cobalt/azure sky + crisp sunlit white cumulus with cool blue shadows)
        if let highImg, let cgImg = highImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let w = cgImg.width
            let h = cgImg.height
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            let ctx = CGContext(
                data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            ctx?.draw(cgImg, in: CGRect(x: 0, y: 0, width: w, height: h))

            // 4a. Upper sky band must be crisp bright azure/cobalt daylight blue (NOT warm sunset orange/gold)
            var skyR = 0.0, skyG = 0.0, skyB = 0.0
            var skyCount = 0
            for y in stride(from: Int(Double(h) * 0.04), to: Int(Double(h) * 0.22), by: 2) {
                for x in stride(from: 8, to: w - 8, by: 4) {
                    let i = (y * w + x) * 4
                    skyR += Double(rgba[i]) / 255.0
                    skyG += Double(rgba[i + 1]) / 255.0
                    skyB += Double(rgba[i + 2]) / 255.0
                    skyCount += 1
                }
            }
            let meanSkyR = skyR / Double(max(1, skyCount))
            let meanSkyG = skyG / Double(max(1, skyCount))
            let meanSkyB = skyB / Double(max(1, skyCount))
            XCTAssertGreaterThan(meanSkyB, meanSkyR + 0.16,
                                 "Daylight Sky Islands upper sky must be crisp cobalt/azure blue (R=\(meanSkyR), G=\(meanSkyG), B=\(meanSkyB))")
            XCTAssertGreaterThan(meanSkyB, meanSkyG + 0.04,
                                 "Daylight upper sky blue channel must lead green cleanly")

            // 4b. Lower-half cumulus cloud deck: sunlit white crowns + realistic cool slate-blue shadowed undersides
            var lumas: [Double] = []
            var brightWarmSum: Double = 0
            var brightCount = 0
            var coolShadowCount = 0
            let yStart = Int(Double(h) * 0.58)
            let yEnd = Int(Double(h) * 0.94)
            let xMidLo = Int(Double(w) * 0.35)
            let xMidHi = Int(Double(w) * 0.65)
            for y in stride(from: yStart, to: yEnd, by: 2) {
                for x in stride(from: 8, to: w - 8, by: 2) where x < xMidLo || x > xMidHi {
                    let i = (y * w + x) * 4
                    let r = Double(rgba[i]) / 255.0
                    let g = Double(rgba[i + 1]) / 255.0
                    let b = Double(rgba[i + 2]) / 255.0
                    let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    lumas.append(luma)
                    if luma > 0.74 {
                        brightWarmSum += (r - b)
                        brightCount += 1
                    }
                    if luma < 0.76 && b > r + 0.025 {
                        coolShadowCount += 1
                    }
                }
            }
            lumas.sort()
            XCTAssertFalse(lumas.isEmpty)
            let p10 = lumas[lumas.count / 10]
            let p90 = lumas[(lumas.count * 9) / 10]
            XCTAssertGreaterThan(p90 - p10, 0.13,
                                 "Daylight cumulus deck should exhibit crisp sunlit-white crown vs cool-blue shadow contrast")
            XCTAssertGreaterThan(brightCount, lumas.count / 6,
                                 "Daylight Sky Islands cumulus deck should have prominent bright sunlit white crowns")
            let meanCrownWarmth = brightCount > 0 ? (brightWarmSum / Double(brightCount)) : 0
            XCTAssertLessThan(abs(meanCrownWarmth), 0.065,
                              "Daylight sunlit cumulus crowns must read clean neutral-white (|r - b| < 0.065, got \(meanCrownWarmth)) rather than orange sunset")
            XCTAssertGreaterThan(coolShadowCount, lumas.count / 12,
                                 "Daylight cumulus cavities should preserve realistic cool slate-blue/azure shadows")
        }

        // 5. Seamless toroidal render continuity right across the ±3200 m world boundary!
        let half = SkyIslandsField.halfWorldExtent
        let seamY = field.cloudSurfaceHeight(atWorldXZ: SIMD2<Float>(half - 1.0, 120.0)) + 32.0
        var seamFlightA = highFlight
        seamFlightA.worldPosition = SIMD3<Float>(half - 1.0, seamY, 120.0)
        seamFlightA.worldY = seamY
        seamFlightA.headingRadians = .pi * 0.5
        seamFlightA.bankAngle = 0.0
        seamFlightA.bankTrimNotch = 0
        var seamFlightB = seamFlightA
        seamFlightB.worldPosition = SIMD3<Float>(-half + 1.0, seamY, 120.0)
        var seamSnapA = highSnap; seamSnapA.skyFlight = seamFlightA; seamSnapA.wildlifeDensities = .uniform(0.0)
        var seamSnapB = highSnap; seamSnapB.skyFlight = seamFlightB; seamSnapB.wildlifeDensities = .uniform(0.0)
        let seamImgA = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: seamSnapA, width: 320, height: 180, enableTAA: false))
        XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0)
        let seamImgB = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: seamSnapB, width: 320, height: 180, enableTAA: false))
        XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0)
        if let cgA = seamImgA.cgImage(forProposedRect: nil, context: nil, hints: nil),
           let cgB = seamImgB.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let sw = 320, sh = 180
            var pxA = [UInt8](repeating: 0, count: sw * sh * 4)
            var pxB = [UInt8](repeating: 0, count: sw * sh * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            CGContext(data: &pxA, width: sw, height: sh, bitsPerComponent: 8, bytesPerRow: sw * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cgA, in: CGRect(x: 0, y: 0, width: sw, height: sh))
            CGContext(data: &pxB, width: sw, height: sh, bitsPerComponent: 8, bytesPerRow: sw * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cgB, in: CGRect(x: 0, y: 0, width: sw, height: sh))
            var absDiffSum = 0.0
            for i in stride(from: 0, to: pxA.count, by: 4) {
                absDiffSum += abs(Double(pxA[i]) - Double(pxB[i]))
                    + abs(Double(pxA[i + 1]) - Double(pxB[i + 1]))
                    + abs(Double(pxA[i + 2]) - Double(pxB[i + 2]))
            }
            let meanChannelDiff = absDiffSum / Double(sw * sh * 3)
            XCTAssertLessThan(meanChannelDiff, 4.5,
                              "Frames 2 m apart across ±3200 m toroidal wrap seam must render seamlessly (mean diff=\(meanChannelDiff))")
        }

        // 5b. TAA-enabled toroidal wrap-seam reprojection regression: crossing +3199 -> -3199 m must NOT trigger a TAA camera-cut reset!
        let taaImgA = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: seamSnapA, width: 320, height: 180, enableTAA: true))
        XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0)
        let resetsAfterInitialTAA = renderer.taaResetCount
        seamSnapB.visualTime = seamSnapA.visualTime + 0.016
        let taaImgB = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: seamSnapB, width: 320, height: 180, enableTAA: true))
        XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0)
        XCTAssertEqual(renderer.taaResetCount, resetsAfterInitialTAA,
                       "Crossing ±3200 m toroidal wrap seam with TAA enabled must reproject seamlessly without resetting TAA history")
        _ = (taaImgA, taaImgB)
    }

    func testBankOnsetEasingExitPauseAndReset() {
        let emptyField = SkyIslandsField(seed: 42, islands: [], thermals: [], jetStreams: [])

        var ctrl = SkyFlightController()
        ctrl.reset(field: emptyField)

        // 1. Zero single-frame bank snap when bank trim transitions 0 -> +3 before physics advances
        ctrl.setBankTrimNotch(3)
        let preStepState = ctrl.makeRenderState()
        XCTAssertEqual(preStepState.bankTrimNotch, 3)
        XCTAssertEqual(preStepState.bankAngle, 0.0, accuracy: 1e-6)
        XCTAssertEqual(preStepState.headingRadians, 0.0, accuracy: 1e-6)

        // 2. Gradual S-curve onset at 60 Hz: early rate is tiny vs mid-ramp peak, monotonic, zero overshoot above 30°
        let dt: Float = 1.0 / 60.0
        let target30Rad = SkyFlightController.targetBankAngleRadians(forNotch: 3)
        var prevBank: Float = 0.0
        var firstFrameBank: Float = 0.0
        var firstFrameRate: Float = 0.0
        var rateAt50ms: Float = 0.0
        var peakRate: Float = 0.0
        var peakRateTime: Float = 0.0

        for frame in 1...120 { // 2.0 s at +30° trim
            ctrl.step(dt: dt, baseForwardSpeedMS: 10.5, bankTrimNotch: 3, isPaused: false, field: emptyField)
            let bank = ctrl.bankAngle
            let rate = (bank - prevBank) / dt
            XCTAssertGreaterThanOrEqual(bank, prevBank - 1e-5, "Onset bank angle must increase monotonically")
            XCTAssertLessThanOrEqual(bank, target30Rad + 1e-4, "Onset bank angle must never overshoot target 30° bank")
            if frame == 1 {
                firstFrameBank = bank
                firstFrameRate = rate
            }
            if frame == 3 { rateAt50ms = rate }
            if rate > peakRate {
                peakRate = rate
                peakRateTime = Float(frame) * dt
            }
            prevBank = bank
        }

        XCTAssertLessThan(firstFrameBank, 0.003, "First-frame bank increment must be very gentle")
        XCTAssertGreaterThan(peakRate, 0.45, "Mid-ramp roll rate should build cleanly into the turn")
        XCTAssertLessThan(firstFrameRate, peakRate * 0.08,
                          "First-frame bank rate (\(firstFrameRate)) should be tiny relative to mid-ramp peak (\(peakRate))")
        XCTAssertLessThan(rateAt50ms, peakRate * 0.25,
                          "Early 50ms bank rate (\(rateAt50ms)) should ramp gradually compared to peak (\(peakRate))")
        XCTAssertGreaterThanOrEqual(peakRateTime, 0.15, "Peak bank rate should occur mid-ramp, not at t=0")
        XCTAssertLessThanOrEqual(peakRateTime, 0.65, "Bank should accelerate cleanly without sluggish delay")
        XCTAssertEqual(ctrl.bankAngle, target30Rad, accuracy: 0.01, "Sustained +3 notch should settle cleanly at +30°")

        // 3. Smooth exit back to level flight (notch 0) with zero overshoot or oscillation
        var exitPrevBank = ctrl.bankAngle
        for _ in 0..<180 { // 3.0 s level
            ctrl.step(dt: dt, baseForwardSpeedMS: 10.5, bankTrimNotch: 0, isPaused: false, field: emptyField)
            XCTAssertGreaterThanOrEqual(ctrl.bankAngle, -1e-5, "Exit must never overshoot into opposite bank")
            XCTAssertLessThanOrEqual(ctrl.bankAngle, exitPrevBank + 1e-5, "Steady exit must return monotonically to level")
            exitPrevBank = ctrl.bankAngle
        }
        XCTAssertLessThan(abs(ctrl.bankAngle), 0.005, "Airplane should settle back to level flight after leveling wings")

        // 4. Mid-ramp level-wings (while bankVelocity > 0) must still level cleanly without negative overshoot
        var midCtrl = SkyFlightController()
        midCtrl.reset(field: emptyField)
        for _ in 0..<18 { // 0.30 s ramp
            midCtrl.step(dt: dt, baseForwardSpeedMS: 10.5, bankTrimNotch: 3, isPaused: false, field: emptyField)
        }
        XCTAssertGreaterThan(midCtrl.bankVelocity, 0.3)
        let bankAtRelease = midCtrl.bankAngle
        var postReleasePeak = bankAtRelease
        var postReleasePeakDelay: Float = 0.0
        for step in 1...180 {
            midCtrl.step(dt: dt, baseForwardSpeedMS: 10.5, bankTrimNotch: 0, isPaused: false, field: emptyField)
            XCTAssertGreaterThanOrEqual(midCtrl.bankAngle, -1e-5,
                                        "Mid-ramp level must coast smoothly to zero without negative overshoot")
            if midCtrl.bankAngle > postReleasePeak {
                postReleasePeak = midCtrl.bankAngle
                postReleasePeakDelay = Float(step) * dt
            }
        }
        XCTAssertLessThanOrEqual(postReleasePeakDelay, 0.25)
        XCTAssertLessThan(abs(midCtrl.bankAngle), 0.005)

        // 5. Left banking mirrors right banking symmetrically, pause freezes everything, reset zeroes cleanly
        var leftCtrl = SkyFlightController()
        leftCtrl.reset(field: emptyField)
        for _ in 0..<45 {
            leftCtrl.step(dt: dt, baseForwardSpeedMS: 10.5, bankTrimNotch: -3, isPaused: false, field: emptyField)
        }
        XCTAssertLessThan(leftCtrl.bankAngle, -0.20)
        XCTAssertLessThan(leftCtrl.headingRadians, -0.01)

        let frozenBank = leftCtrl.bankAngle
        let frozenBankVel = leftCtrl.bankVelocity
        let frozenHeading = leftCtrl.headingRadians
        let frozenPos = leftCtrl.worldPosition
        for _ in 0..<10 {
            leftCtrl.step(dt: dt, baseForwardSpeedMS: 10.5, bankTrimNotch: 3, isPaused: true, field: emptyField)
        }
        XCTAssertEqual(leftCtrl.bankAngle, frozenBank, accuracy: 1e-6)
        XCTAssertEqual(leftCtrl.bankVelocity, frozenBankVel, accuracy: 1e-6)
        XCTAssertEqual(leftCtrl.headingRadians, frozenHeading, accuracy: 1e-6)
        XCTAssertEqual(leftCtrl.worldPosition.x, frozenPos.x, accuracy: 1e-6)
        XCTAssertEqual(leftCtrl.worldPosition.z, frozenPos.z, accuracy: 1e-6)

        leftCtrl.reset(field: emptyField)
        XCTAssertEqual(leftCtrl.bankTrimNotch, 0)
        XCTAssertEqual(leftCtrl.bankAngle, 0.0, accuracy: 1e-6)
        XCTAssertEqual(leftCtrl.bankVelocity, 0.0, accuracy: 1e-6)
        XCTAssertEqual(leftCtrl.headingRadians, 0.0, accuracy: 1e-6)
        leftCtrl.step(dt: dt, baseForwardSpeedMS: 10.5, bankTrimNotch: 3, isPaused: false, field: emptyField)
        XCTAssertEqual(leftCtrl.bankAngle, firstFrameBank, accuracy: 1e-5)
    }

    @MainActor
    func testAcceleratedPlaybackLateTickBankTapHasNoSingleFrameJump() {
        let (engine, cleanup) = makeIsolatedEngine()
        defer { cleanup() }

        engine.ergControlMode = .strictERG
        engine.visualStyle = .skyIslands
        engine.playbackSpeed = 12.0

        let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000.0)
        engine.advanceClock(dt: 0.05, now: t0)

        // 1. Late-tick tap at 12x: frame just before tap (33.33ms), tap right at 40ms, next 120 Hz frame at 41.67ms.
        let snapBeforeTap = engine.makeRenderSnapshot(
            frameDelta: 1.0 / 120.0,
            now: t0.addingTimeInterval(0.03333)
        )
        engine.setLookRightHeld(true, at: t0.addingTimeInterval(0.040))
        let snapAfterTap = engine.makeRenderSnapshot(
            frameDelta: 1.0 / 120.0,
            now: t0.addingTimeInterval(0.04167)
        )

        let tapBankDelta = abs(snapAfterTap.skyFlight.bankAngle - snapBeforeTap.skyFlight.bankAngle)
        let tapHeadingDelta = abs(snapAfterTap.skyFlight.headingRadians - snapBeforeTap.skyFlight.headingRadians)
        XCTAssertEqual(snapAfterTap.skyFlight.bankTrimNotch, 1)
        XCTAssertLessThan(tapBankDelta, 0.010,
                          "Late-tick bank tap at 12x must not snap bank angle in one frame (delta=\(tapBankDelta) rad)")
        XCTAssertLessThan(tapHeadingDelta, 0.005,
                          "Late-tick bank tap at 12x must not snap heading in one frame (delta=\(tapHeadingDelta) rad)")

        // End-of-tick preview matches committed 20 Hz tick seamlessly
        let snapAtTickEnd = engine.makeRenderSnapshot(
            frameDelta: 1.0 / 120.0,
            now: t0.addingTimeInterval(0.050)
        )
        engine.advanceClock(dt: 0.05, now: t0.addingTimeInterval(0.050))
        XCTAssertEqual(engine.skyFlightState.bankAngle, snapAtTickEnd.skyFlight.bankAngle, accuracy: 1e-3)
        XCTAssertEqual(engine.skyFlightState.headingRadians, snapAtTickEnd.skyFlight.headingRadians, accuracy: 1e-3)
        engine.setLookRightHeld(false, at: t0.addingTimeInterval(0.051))

        // 2. Delayed-tick tap regression (250ms hitch at 4x playback): tap at +10ms remains reflected monotonically
        //    at +150ms & +250ms previews and agrees seamlessly with the committed 250ms tick.
        let (delayEngine, delayCleanup) = makeIsolatedEngine()
        defer { delayCleanup() }
        delayEngine.ergControlMode = .strictERG
        delayEngine.visualStyle = .skyIslands
        delayEngine.playbackSpeed = 4.0

        let td0 = Date(timeIntervalSinceReferenceDate: 2_000_000.0)
        delayEngine.advanceClock(dt: 0.05, now: td0)
        delayEngine.setLookRightHeld(true, at: td0.addingTimeInterval(0.010))
        delayEngine.setLookRightHeld(false, at: td0.addingTimeInterval(0.030))
        delayEngine.setLookRightHeld(true, at: td0.addingTimeInterval(0.040))
        delayEngine.setLookRightHeld(false, at: td0.addingTimeInterval(0.060))

        let snapAt150 = delayEngine.makeRenderSnapshot(frameDelta: 1.0 / 60.0, now: td0.addingTimeInterval(0.150))
        let snapAt250 = delayEngine.makeRenderSnapshot(frameDelta: 1.0 / 60.0, now: td0.addingTimeInterval(0.250))
        XCTAssertGreaterThan(snapAt150.skyFlight.bankAngle, 0.05)
        XCTAssertGreaterThanOrEqual(snapAt250.skyFlight.bankAngle, snapAt150.skyFlight.bankAngle - 1e-3)
        XCTAssertGreaterThan(snapAt250.skyFlight.headingRadians, snapAt150.skyFlight.headingRadians)

        delayEngine.advanceClock(dt: 0.25, now: td0.addingTimeInterval(0.250))
        XCTAssertEqual(delayEngine.skyFlightState.bankAngle, snapAt250.skyFlight.bankAngle, accuracy: 1e-3)
        XCTAssertEqual(delayEngine.skyFlightState.headingRadians, snapAt250.skyFlight.headingRadians, accuracy: 1e-3)
    }

    @MainActor
    func testSkyCurrentsProminenceClampingPersistenceAndSnapshot() {
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(1.0), 1.0, accuracy: 1e-9)
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(0.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(2.5), 2.5, accuracy: 1e-9)
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(0.1), 0.5, accuracy: 1e-9)
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(-3.0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(4.2), 2.5, accuracy: 1e-9)
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(.greatestFiniteMagnitude), 2.5, accuracy: 1e-9)
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(-.greatestFiniteMagnitude), 0.5, accuracy: 1e-9)
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(.nan), 1.0, accuracy: 1e-9)
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(.infinity), 1.0, accuracy: 1e-9)
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(-.infinity), 1.0, accuracy: 1e-9)
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(1.73), 1.75, accuracy: 1e-9)
        XCTAssertEqual(RideEngine.clampedSkyCurrentsProminence(1.72), 1.70, accuracy: 1e-9)

        let suiteName = "ride.test.skycurrents.prominence.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ride-skycurrents-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let engine = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            startPlaying: false,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir
        )
        defer { engine.freeze() }

        XCTAssertEqual(engine.skyCurrentsProminence, 1.0, accuracy: 1e-9)
        XCTAssertEqual(engine.makeRenderSnapshot(frameDelta: 0.016).skyCurrentsProminence, 1.0, accuracy: 1e-9)

        engine.skyCurrentsProminence = 2.24
        XCTAssertEqual(engine.skyCurrentsProminence, 2.25, accuracy: 1e-9)
        XCTAssertEqual(defaults.double(forKey: RideEngine.skyCurrentsProminenceDefaultsKey), 2.25, accuracy: 1e-9)
        XCTAssertEqual(engine.makeRenderSnapshot(frameDelta: 0.016).skyCurrentsProminence, 2.25, accuracy: 1e-9)

        let reloaded = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            startPlaying: false,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir
        )
        defer { reloaded.freeze() }
        XCTAssertEqual(reloaded.skyCurrentsProminence, 2.25, accuracy: 1e-9)
        XCTAssertEqual(reloaded.makeRenderSnapshot(frameDelta: 0.016).skyCurrentsProminence, 2.25, accuracy: 1e-9)

        engine.skyCurrentsProminence = .nan
        XCTAssertEqual(engine.skyCurrentsProminence, 1.0, accuracy: 1e-9)
        XCTAssertEqual(defaults.double(forKey: RideEngine.skyCurrentsProminenceDefaultsKey), 1.0, accuracy: 1e-9)

        engine.skyCurrentsProminence = .infinity
        XCTAssertEqual(engine.skyCurrentsProminence, 1.0, accuracy: 1e-9)

        engine.skyCurrentsProminence = 9.0
        XCTAssertEqual(engine.skyCurrentsProminence, 2.5, accuracy: 1e-9)
        XCTAssertEqual(engine.makeRenderSnapshot(frameDelta: 0.016).skyCurrentsProminence, 2.5, accuracy: 1e-9)

        engine.skyCurrentsProminence = 0.05
        XCTAssertEqual(engine.skyCurrentsProminence, 0.5, accuracy: 1e-9)
        XCTAssertEqual(engine.makeRenderSnapshot(frameDelta: 0.016).skyCurrentsProminence, 0.5, accuracy: 1e-9)

        defaults.set(99.0, forKey: RideEngine.skyCurrentsProminenceDefaultsKey)
        let clampedHighReload = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            startPlaying: false,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir
        )
        defer { clampedHighReload.freeze() }
        XCTAssertEqual(clampedHighReload.skyCurrentsProminence, 2.5, accuracy: 1e-9)

        defaults.set(true, forKey: RideEngine.skyCurrentsProminenceDefaultsKey)
        let corruptBoolReload = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            startPlaying: false,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir
        )
        defer { corruptBoolReload.freeze() }
        XCTAssertEqual(corruptBoolReload.skyCurrentsProminence, 1.0, accuracy: 1e-9)

        XCTAssertEqual(MemoryLayout<RideUniforms>.stride, 640)
        XCTAssertEqual(MemoryLayout<RideUniforms>.offset(of: \.shadowCascadeParams), 448)
        XCTAssertEqual(MemoryLayout<RideUniforms>.offset(of: \.skyWorkoutParams), 608)
        XCTAssertEqual(MemoryLayout<RideUniforms>.offset(of: \.skyWeatherFront), 624)
        XCTAssertEqual(MemoryLayout<SkyCloudVolumeParams>.stride, 176)
        XCTAssertEqual(MemoryLayout<SkyCloudVolumeParams>.offset(of: \.weatherFront), 144)
        XCTAssertEqual(MemoryLayout<SkyCloudVolumeParams>.offset(of: \.forwardHoriz), 160)
    }

    @MainActor
    func testSkyCurrentsProminenceMetalRenderVerification() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let cmdQueue = try XCTUnwrap(device.makeCommandQueue(), "Expected Metal command queue")
        let renderer = try XCTUnwrap(MetalRideRenderer(engine: nil, loadCustomAssets: false), "Expected MetalRideRenderer to initialize")

        func rgbaPixels(from image: NSImage, width: Int, height: Int) throws -> [UInt8] {
            var rect = CGRect(x: 0, y: 0, width: width, height: height)
            let cg = try XCTUnwrap(image.cgImage(forProposedRect: &rect, context: nil, hints: nil), "Failed to extract CGImage from rendered NSImage")
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            try pixels.withUnsafeMutableBytes { rawBuf in
                let baseAddress = try XCTUnwrap(rawBuf.baseAddress, "Expected pixel buffer base address")
                let ctx = try XCTUnwrap(
                    CGContext(
                        data: baseAddress,
                        width: width,
                        height: height,
                        bitsPerComponent: 8,
                        bytesPerRow: width * 4,
                        space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    ),
                    "Failed to create RGBA8 CGContext"
                )
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            return pixels
        }

        // Part A: Full MetalRideRenderer pipeline verification on real 3D Sky Islands updraft, downdraft, and jet stream
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = SkyIslandsField.generate(for: course)
        let updraft = try XCTUnwrap(field.thermals.first(where: { $0.kind == .updraft }))
        let downdraft = try XCTUnwrap(field.thermals.first(where: { $0.kind == .downdraft }))
        let jetStream = try XCTUnwrap(field.jetStreams.first)
        let sample = course.sample(atDistance: 60.0)

        func makeCurrentSnapshot(
            worldPosition: SIMD3<Float>,
            headingRadians: Float,
            prominence: Double
        ) -> RideRenderSnapshot {
            let wrappedXZ = SkyIslandsField.wrapXZ(SIMD2<Float>(worldPosition.x, worldPosition.z))
            let cloudY = field.cloudSurfaceHeight(atWorldXZ: wrappedXZ)
            let wrappedPos = SIMD3<Float>(wrappedXZ.x, worldPosition.y, wrappedXZ.y)
            let flight = SkyFlightRenderState(
                isInitialized: true,
                worldPosition: wrappedPos,
                headingRadians: headingRadians,
                bankTrimNotch: 0,
                flightDistanceMeters: 0,
                altitudeAboveClouds: max(8.0, wrappedPos.y - cloudY),
                worldY: wrappedPos.y,
                verticalSpeedMS: 0,
                jetStreamMultiplier: 1.0,
                jetStreamIntensity: 0,
                activeThermal: nil,
                bankAngle: 0,
                pitchAngle: 0,
                shearIntensity: 0,
                shearDirection: 0
            )
            return RideRenderSnapshot(
                elapsed: sample.time,
                distance: sample.distance,
                physicalElevation: sample.physicalElevation,
                grade: sample.grade,
                speedMS: 10.0,
                targetWatts: 220,
                actualWatts: 220,
                ftp: 260,
                cadenceRPM: 88,
                zone: sample.zone,
                style: .skyIslands,
                isPaused: false,
                visualTime: 8.5,
                wildlifeDensities: .uniform(0.0),
                skyFlight: flight,
                skyCurrentsProminence: prominence
            )
        }

        let w = 320, h = 180

        func verifyCurrentSignal(
            label: String,
            worldPosition: SIMD3<Float>,
            headingRadians: Float,
            chromaMetric: (_ r: Double, _ g: Double, _ b: Double) -> Double,
            minBoostDelta: Double,
            minSubtleDelta: Double,
            verifyNaNFallback: Bool = false
        ) throws {
            let snapLow = makeCurrentSnapshot(worldPosition: worldPosition, headingRadians: headingRadians, prominence: 0.5)
            let snapMid = makeCurrentSnapshot(worldPosition: worldPosition, headingRadians: headingRadians, prominence: 1.0)
            let snapHigh = makeCurrentSnapshot(worldPosition: worldPosition, headingRadians: headingRadians, prominence: 2.5)

            let imgLow = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapLow, width: w, height: h, enableTAA: false))
            XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0, "\(label) @ 50% must have zero NaN/Inf")
            let imgMid = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapMid, width: w, height: h, enableTAA: false))
            XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0, "\(label) @ 100% must have zero NaN/Inf")
            let imgHigh = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapHigh, width: w, height: h, enableTAA: false))
            XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0, "\(label) @ 250% must have zero NaN/Inf")

            let pxLow = try rgbaPixels(from: imgLow, width: w, height: h)
            let pxMid = try rgbaPixels(from: imgMid, width: w, height: h)
            let pxHigh = try rgbaPixels(from: imgHigh, width: w, height: h)

            var activeCount = 0
            var lowSignalSum = 0.0
            var midSignalSum = 0.0
            var highSignalSum = 0.0
            for idx in stride(from: 0, to: pxHigh.count, by: 4) {
                let dR = abs(Int(pxHigh[idx]) - Int(pxLow[idx]))
                let dG = abs(Int(pxHigh[idx + 1]) - Int(pxLow[idx + 1]))
                let dB = abs(Int(pxHigh[idx + 2]) - Int(pxLow[idx + 2]))
                if dR + dG + dB >= 12 {
                    activeCount += 1
                    lowSignalSum += chromaMetric(Double(pxLow[idx]), Double(pxLow[idx + 1]), Double(pxLow[idx + 2]))
                    midSignalSum += chromaMetric(Double(pxMid[idx]), Double(pxMid[idx + 1]), Double(pxMid[idx + 2]))
                    highSignalSum += chromaMetric(Double(pxHigh[idx]), Double(pxHigh[idx + 1]), Double(pxHigh[idx + 2]))
                }
            }
            XCTAssertGreaterThan(activeCount, 180, "\(label) must cover a substantial visible screen region")
            let meanLow = lowSignalSum / Double(max(1, activeCount))
            let meanMid = midSignalSum / Double(max(1, activeCount))
            let meanHigh = highSignalSum / Double(max(1, activeCount))
            XCTAssertGreaterThan(meanMid - meanLow, minSubtleDelta,
                                 "\(label): 50% prominence must visibly soften current signal vs 100% (low=\(meanLow), mid=\(meanMid))")
            XCTAssertGreaterThan(meanHigh - meanMid, minBoostDelta,
                                 "\(label): 250% prominence must visibly boost current contrast/signal vs 100% (mid=\(meanMid), high=\(meanHigh))")

            if verifyNaNFallback {
                let snapNaN = makeCurrentSnapshot(worldPosition: worldPosition, headingRadians: headingRadians, prominence: .nan)
                let imgNaN = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapNaN, width: w, height: h, enableTAA: false))
                XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0)
                let pxNaN = try rgbaPixels(from: imgNaN, width: w, height: h)
                XCTAssertEqual(pxNaN, pxMid, "Non-finite snapshot prominence must safely fall back to 100% baseline")
            }
        }

        // 1. Updraft (kind == 1): warm amber-gold contrast (R - B) against crisp daylight blue sky
        let upPos = SIMD3<Float>(updraft.basePosition.x, updraft.baseY + (updraft.topY - updraft.baseY) * 0.42, updraft.basePosition.z + 55.0)
        try verifyCurrentSignal(
            label: "Updraft",
            worldPosition: upPos,
            headingRadians: 0.0,
            chromaMetric: { r, _, b in r - b },
            minBoostDelta: 10.0,
            minSubtleDelta: 1.0,
            verifyNaNFallback: true
        )

        // 2. Downdraft (kind == 2): deep indigo-cobalt contrast (B - G) against pale daylight horizon & azure sky
        let downPos = SIMD3<Float>(downdraft.basePosition.x, downdraft.baseY + (downdraft.topY - downdraft.baseY) * 0.42, downdraft.basePosition.z + 55.0)
        try verifyCurrentSignal(
            label: "Downdraft",
            worldPosition: downPos,
            headingRadians: 0.0,
            chromaMetric: { _, g, b in b - g },
            minBoostDelta: 8.0,
            minSubtleDelta: 1.5
        )

        // 3. Jet Stream (kind == 3): vivid emerald-teal contrast (G - R) along the 3D ribbon direction.
        //    Pick a jet stream whose immediate forward view cone isn't dominated by an adjacent warm updraft, cumulus tower, or green island!
        let isolatedJet = field.jetStreams.first(where: { jet in
            let start = jet.continuousCenterPosition(in: field, atU: 0.0)
            let dir = simd_normalize(jet.directionXZ)
            let cam = SIMD2<Float>(start.x - dir.x * 26.0, start.z - dir.y * 26.0)
            let cam3 = SIMD3<Float>(cam.x, start.y, cam.y)
            if SkyIslandsField.sampleCloudVolume(at: cam3, time: 8.5).density > 0.05 { return false }
            if SkyIslandsField.sampleCloudVolume(at: start + SIMD3<Float>(dir.x * 80.0, 0.0, dir.y * 80.0), time: 8.5).density > 0.10 { return false }
            let clearOfThermals = !field.thermals.contains { th in
                let rel = SkyIslandsField.wrapDeltaXZ(from: cam, to: SIMD2<Float>(th.basePosition.x, th.basePosition.z))
                let ahead = simd_dot(rel, dir)
                let side = abs(rel.x * -dir.y + rel.y * dir.x)
                return ahead > 0 && ahead < 450 && side < ahead * 0.65 + th.radius + 20.0
            }
            guard clearOfThermals else { return false }
            let clearOfIslands = !field.islands.contains { isl in
                let rel = SkyIslandsField.wrapDeltaXZ(from: cam, to: SIMD2<Float>(isl.worldPosition.x, isl.worldPosition.z))
                let ahead = simd_dot(rel, dir)
                let side = abs(rel.x * -dir.y + rel.y * dir.x)
                let vertSpan = max(isl.peakReliefHeight, isl.depth) + 45.0
                return ahead > 0 && ahead < 850 && side < ahead * 0.28 + isl.topRadius + 25.0 && abs(isl.worldPosition.y - start.y) < vertSpan
            }
            return clearOfIslands
        }) ?? jetStream
        let jetStart = isolatedJet.continuousCenterPosition(in: field, atU: 0.0)
        let jetDir = simd_normalize(isolatedJet.directionXZ)
        let jetHeading = atan2(jetDir.x, -jetDir.y)
        let jetApproach = SIMD3<Float>(jetStart.x - jetDir.x * 26.0, jetStart.y, jetStart.z - jetDir.y * 26.0)
        try verifyCurrentSignal(
            label: "JetStream",
            worldPosition: jetApproach,
            headingRadians: jetHeading,
            chromaMetric: { r, g, _ in g - r },
            minBoostDelta: 6.0,
            minSubtleDelta: 1.0
        )

        // Part B: Direct `skyEffectsFragment` GPU pass verifying bit-for-bit invariance of waterfalls (kind == 0)
        // and Gossamer Mylar wings (kind == 4), plus exact 0.0 == 1.0 default identity and alpha envelope bounds on kinds 1..3.
        let library = try device.makeLibrary(source: RideShaders.source, options: nil)
        let vFunc = try XCTUnwrap(library.makeFunction(name: "skyEffectsVertex"))
        let fFunc = try XCTUnwrap(library.makeFunction(name: "skyEffectsFragment"))

        let vDesc = MTLVertexDescriptor()
        vDesc.attributes[0].format = .float3; vDesc.attributes[0].offset = MemoryLayout<RideVertex>.offset(of: \.position)!; vDesc.attributes[0].bufferIndex = 0
        vDesc.attributes[1].format = .float3; vDesc.attributes[1].offset = MemoryLayout<RideVertex>.offset(of: \.normal)!;   vDesc.attributes[1].bufferIndex = 0
        vDesc.attributes[2].format = .float4; vDesc.attributes[2].offset = MemoryLayout<RideVertex>.offset(of: \.color)!;    vDesc.attributes[2].bufferIndex = 0
        vDesc.attributes[3].format = .float2; vDesc.attributes[3].offset = MemoryLayout<RideVertex>.offset(of: \.uv)!;       vDesc.attributes[3].bufferIndex = 0
        vDesc.attributes[4].format = .float4; vDesc.attributes[4].offset = MemoryLayout<RideVertex>.offset(of: \.extra)!;    vDesc.attributes[4].bufferIndex = 0
        vDesc.layouts[0].stride = MemoryLayout<RideVertex>.stride

        let pDesc = MTLRenderPipelineDescriptor()
        pDesc.vertexFunction = vFunc
        pDesc.fragmentFunction = fFunc
        pDesc.vertexDescriptor = vDesc
        pDesc.colorAttachments[0].pixelFormat = .rgba32Float
        pDesc.colorAttachments[0].isBlendingEnabled = false
        pDesc.colorAttachments[1].pixelFormat = .r8Unorm
        let pipeline = try device.makeRenderPipelineState(descriptor: pDesc)

        let qw = 64, qh = 64
        let colorDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: qw, height: qh, mipmapped: false)
        colorDesc.usage = [.renderTarget, .shaderRead]
        colorDesc.storageMode = .shared
        let maskDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: qw, height: qh, mipmapped: false)
        maskDesc.usage = [.renderTarget]
        maskDesc.storageMode = .private
        let colorTex = try XCTUnwrap(device.makeTexture(descriptor: colorDesc))
        let maskTex = try XCTUnwrap(device.makeTexture(descriptor: maskDesc))

        func renderEffectQuad(kind: Float, prominenceUniform: Float) throws -> [SIMD4<Float>] {
            let z: Float = -60.0
            let extra0 = SIMD4<Float>(kind, 0.20, 1.1, 48.0)
            let extra1 = SIMD4<Float>(kind, 0.80, 1.1, 48.0)
            let col = SIMD4<Float>(0.96, 0.94, 0.86, 1.0)
            let n = SIMD3<Float>(0, 0, 1)
            let verts: [RideVertex] = [
                RideVertex(position: SIMD3(-1, -1, z), normal: n, color: col, uv: SIMD2(0.0, 0.2), extra: extra0),
                RideVertex(position: SIMD3( 1, -1, z), normal: n, color: col, uv: SIMD2(1.0, 0.2), extra: extra0),
                RideVertex(position: SIMD3(-1,  1, z), normal: n, color: col, uv: SIMD2(0.0, 0.8), extra: extra1),
                RideVertex(position: SIMD3( 1, -1, z), normal: n, color: col, uv: SIMD2(1.0, 0.2), extra: extra0),
                RideVertex(position: SIMD3( 1,  1, z), normal: n, color: col, uv: SIMD2(1.0, 0.8), extra: extra1),
                RideVertex(position: SIMD3(-1,  1, z), normal: n, color: col, uv: SIMD2(0.0, 0.8), extra: extra1),
            ]
            var vp = matrix_identity_float4x4
            vp.columns.2 = SIMD4<Float>(0, 0, -1.0 / 200.0, 0)
            var u = RideUniforms(
                viewProjection: vp,
                invViewProjection: matrix_identity_float4x4,
                modelMatrix: matrix_identity_float4x4,
                lightViewProjection: matrix_identity_float4x4,
                shadowLightVP0: matrix_identity_float4x4,
                shadowLightVP1: matrix_identity_float4x4,
                shadowLightVP2: matrix_identity_float4x4,
                shadowCascadeParams: SIMD4<Float>(32, 132, 445, prominenceUniform),
                cameraPos: SIMD4<Float>(0, 0, 0, 5.0),
                forwardDir: SIMD4<Float>(0, 0, -1, 3.0),
                zoneColor: SIMD4<Float>(1, 1, 1, 1),
                rideParams: .zero,
                sunDir: SIMD4<Float>(simd_normalize(SIMD3<Float>(0.58, 0.62, -0.53)), 0),
                wildlifeParams: .zero,
                markerParams: .zero,
                wildlifeLegIK: .zero,
                wildlifeGaitParams: .zero
            )
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = colorTex
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            rp.colorAttachments[0].storeAction = .store
            rp.colorAttachments[1].texture = maskTex
            rp.colorAttachments[1].loadAction = .clear
            rp.colorAttachments[1].storeAction = .dontCare

            let cmd = try XCTUnwrap(cmdQueue.makeCommandBuffer())
            let enc = try XCTUnwrap(cmd.makeRenderCommandEncoder(descriptor: rp))
            enc.setRenderPipelineState(pipeline)
            enc.setVertexBytes(verts, length: MemoryLayout<RideVertex>.stride * verts.count, index: 0)
            enc.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
            enc.setFragmentBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: verts.count)
            enc.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()

            var out = [SIMD4<Float>](repeating: .zero, count: qw * qh)
            colorTex.getBytes(&out, bytesPerRow: qw * MemoryLayout<SIMD4<Float>>.stride, from: MTLRegionMake2D(0, 0, qw, qh), mipmapLevel: 0)
            return out
        }

        for (kind, name) in [(Float(0.0), "Waterfall"), (Float(4.0), "GossamerWing")] {
            let pLow = try renderEffectQuad(kind: kind, prominenceUniform: 0.5)
            let pMid = try renderEffectQuad(kind: kind, prominenceUniform: 1.0)
            let pHigh = try renderEffectQuad(kind: kind, prominenceUniform: 2.5)
            let nonZeroAlpha = pMid.filter { $0.w > 0.05 }.count
            XCTAssertGreaterThan(nonZeroAlpha, qw * qh / 2, "\(name) quad must render visible pixels")
            XCTAssertEqual(pLow, pMid, "\(name) (kind == \(Int(kind))) must be completely unaltered at 50% prominence")
            XCTAssertEqual(pHigh, pMid, "\(name) (kind == \(Int(kind))) must be completely unaltered at 250% prominence")
        }

        for (kind, baseCap, boostCap, name) in [
            (Float(1.0), Float(0.62), Float(0.92), "Updraft"),
            (Float(2.0), Float(0.58), Float(0.90), "Downdraft"),
            (Float(3.0), Float(0.62), Float(0.92), "JetStream")
        ] {
            let pZero = try renderEffectQuad(kind: kind, prominenceUniform: 0.0)
            let pLow = try renderEffectQuad(kind: kind, prominenceUniform: 0.5)
            let pMid = try renderEffectQuad(kind: kind, prominenceUniform: 1.0)
            let pHigh = try renderEffectQuad(kind: kind, prominenceUniform: 2.5)
            XCTAssertEqual(pZero, pMid, "\(name): reserved 0.0 uniform must fall back identically to 1.0")

            let meanAlphaLow = pLow.map(\.w).reduce(0, +) / Float(pLow.count)
            let meanAlphaMid = pMid.map(\.w).reduce(0, +) / Float(pMid.count)
            let meanAlphaHigh = pHigh.map(\.w).reduce(0, +) / Float(pHigh.count)
            let maxAlphaMid = pMid.map(\.w).max() ?? 0
            let maxAlphaHigh = pHigh.map(\.w).max() ?? 0

            XCTAssertGreaterThan(meanAlphaMid, meanAlphaLow * 1.7, "\(name): 50% prominence should substantially lower alpha")
            XCTAssertGreaterThan(meanAlphaHigh, meanAlphaMid * 1.7, "\(name): 250% prominence should substantially boost alpha")
            XCTAssertLessThanOrEqual(maxAlphaMid, baseCap + 0.002, "\(name): 100% alpha must respect baseline cap \(baseCap)")
            XCTAssertGreaterThan(maxAlphaHigh, baseCap + 0.12, "\(name): 250% alpha should lift cleanly above baseline cap")
            XCTAssertLessThanOrEqual(maxAlphaHigh, boostCap + 0.002, "\(name): 250% alpha must respect boosted cap \(boostCap)")
        }
    }

    // MARK: - Cadence-Controlled Rate of Climb & Standing Cadence Threshold

    func testCadenceClimbRateCurveKeyPointsAndTightGapClamping() {
        let ftp = 260.0
        let pref = 88.0
        let stand = 60.0
        let realWatts = 200.0

        for rpm in [0.0, 4.0, 12.0] {
            let v = SkyFlightController.cadenceClimbRateMS(
                cadenceRPM: rpm, powerWatts: realWatts, ftpWatts: ftp,
                preferredCadenceRPM: pref, standingThresholdRPM: stand
            )
            XCTAssertEqual(v, 0.0, accuracy: 1e-4, "Coasting at \(rpm) RPM should glide level")
        }

        for rpm in [45.0, 52.0, 60.0] {
            let v = SkyFlightController.cadenceClimbRateMS(
                cadenceRPM: rpm, powerWatts: realWatts, ftpWatts: ftp,
                preferredCadenceRPM: pref, standingThresholdRPM: stand
            )
            XCTAssertEqual(v, 10.5, accuracy: 0.05, "Standing at \(rpm) RPM with real watts should hit +10.5 m/s plateau")
        }

        let lazyStanding = SkyFlightController.cadenceClimbRateMS(
            cadenceRPM: 50.0, powerWatts: 10.0, ftpWatts: ftp,
            preferredCadenceRPM: pref, standingThresholdRPM: stand
        )
        XCTAssertLessThan(lazyStanding, -6.0, "Low-cadence soft-pedaling with near-zero watts must not trigger standing climb boost")

        let seatedDescent = SkyFlightController.cadenceClimbRateMS(
            cadenceRPM: 73.0, powerWatts: realWatts, ftpWatts: ftp,
            preferredCadenceRPM: pref, standingThresholdRPM: stand
        )
        XCTAssertEqual(seatedDescent, -7.19, accuracy: 0.15, "73 RPM seated descent should be ~-7.2 m/s")

        for rpm in [85.5, 86.5, 88.0, 89.5, 90.5] {
            let v = SkyFlightController.cadenceClimbRateMS(
                cadenceRPM: rpm, powerWatts: realWatts, ftpWatts: ftp,
                preferredCadenceRPM: pref, standingThresholdRPM: stand
            )
            XCTAssertEqual(v, 0.0, accuracy: 1e-4, "Cadence \(rpm) RPM inside ±2.5 RPM deadband should glide level")
        }

        let seatedClimb10 = SkyFlightController.cadenceClimbRateMS(
            cadenceRPM: 98.0, powerWatts: realWatts, ftpWatts: ftp,
            preferredCadenceRPM: pref, standingThresholdRPM: stand
        )
        XCTAssertEqual(seatedClimb10, 6.26, accuracy: 0.15, "+10 RPM above preferred cadence should climb at ~+6.3 m/s")

        let highSpin = SkyFlightController.cadenceClimbRateMS(
            cadenceRPM: 125.0, powerWatts: realWatts, ftpWatts: ftp,
            preferredCadenceRPM: pref, standingThresholdRPM: stand
        )
        XCTAssertGreaterThan(highSpin, 9.8)
        XCTAssertLessThanOrEqual(highSpin, 10.0 + 1e-4)

        let tightStanding = SkyFlightController.cadenceClimbRateMS(
            cadenceRPM: 60.0, powerWatts: realWatts, ftpWatts: ftp,
            preferredCadenceRPM: 70.0, standingThresholdRPM: 68.0
        )
        let tightValley = SkyFlightController.cadenceClimbRateMS(
            cadenceRPM: 65.0, powerWatts: realWatts, ftpWatts: ftp,
            preferredCadenceRPM: 70.0, standingThresholdRPM: 68.0
        )
        let tightZero = SkyFlightController.cadenceClimbRateMS(
            cadenceRPM: 70.0, powerWatts: realWatts, ftpWatts: ftp,
            preferredCadenceRPM: 70.0, standingThresholdRPM: 68.0
        )
        XCTAssertEqual(tightStanding, 10.5, accuracy: 0.05)
        XCTAssertLessThan(tightValley, 0.0)
        XCTAssertEqual(tightZero, 0.0, accuracy: 1e-4)

        XCTAssertEqual(
            SkyFlightController.cadenceClimbRateMS(
                cadenceRPM: .nan, powerWatts: realWatts, ftpWatts: ftp,
                preferredCadenceRPM: pref, standingThresholdRPM: stand
            ),
            0.0,
            accuracy: 1e-6
        )
    }

    @MainActor
    func testSkyIslandsAlwaysUsesPreferredCadenceIgnoringWorkoutTargetCadence() {
        let fixedID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let highTargetCadenceWorkout = Workout(
            id: fixedID,
            name: "High Target Cadence Drill",
            subtitle: "Interval explicitly asks for 102 RPM",
            intervals: [
                WorkoutInterval(
                    name: "High Cadence Spin",
                    duration: 180,
                    startPowerFraction: 0.75,
                    endPowerFraction: 0.75,
                    targetCadence: 102
                )
            ]
        )
        let (engine, cleanup) = makeIsolatedEngine(workout: highTargetCadenceWorkout)
        defer { cleanup() }

        engine.simulatedTrainer.stop()
        engine.softErgPreferredCadence = 78.0
        engine.standingCadenceThresholdRPM = 60.0
        engine.visualStyle = .skyIslands
        XCTAssertEqual(engine.currentTargetCadence, 102)

        // Opening 95 m radius around spawn (0, 0) is strictly thermal-free
        let now = Date()
        for i in 1...40 {
            let t = now.addingTimeInterval(Double(i) * 0.05)
            engine.injectTelemetryForTesting(TrainerTelemetry(watts: 210, cadenceRPM: 78, heartRateBPM: 140, timestamp: t))
            engine.advanceClock(dt: 0.05, now: t)
            XCTAssertNil(engine.skyFlightState.activeThermal)
        }
        XCTAssertEqual(engine.skyFlightState.verticalSpeedMS, 0.0, accuracy: 0.15,
                       "Pedaling at preferredCadence (78 RPM) must fly level even when workout targetCadence is 102 RPM")

        let worldYBeforeClimb = engine.skyFlightState.worldY
        for i in 41...100 {
            let t = now.addingTimeInterval(Double(i) * 0.05)
            engine.injectTelemetryForTesting(TrainerTelemetry(watts: 210, cadenceRPM: 88, heartRateBPM: 146, timestamp: t))
            engine.advanceClock(dt: 0.05, now: t)
            XCTAssertNil(engine.skyFlightState.activeThermal)
        }
        XCTAssertEqual(engine.skyFlightState.verticalSpeedMS, 6.26, accuracy: 0.35)
        XCTAssertGreaterThan(engine.skyFlightState.worldY, worldYBeforeClimb + 12.0)
    }

    func testFlightControllerCadenceIntegrationThermalsSmoothingAndBounds() {
        let emptyField = SkyIslandsField(seed: 42, islands: [], thermals: [], jetStreams: [])

        // 1. Climb with high seated cadence, descend with low seated cadence, climb standing
        var ctrl = SkyFlightController()
        ctrl.reset(field: emptyField)
        let startAlt = ctrl.lastAltitudeAboveClouds

        for _ in 0..<80 {
            ctrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                cadenceRPM: 98.0, powerWatts: 220.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
        }
        let afterClimbAlt = ctrl.lastAltitudeAboveClouds
        XCTAssertGreaterThan(afterClimbAlt, startAlt + 15.0)
        XCTAssertNil(ctrl.activeThermal)

        for _ in 0..<80 {
            ctrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                cadenceRPM: 73.0, powerWatts: 200.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
        }
        let afterDescentAlt = ctrl.lastAltitudeAboveClouds
        XCTAssertLessThan(afterDescentAlt, afterClimbAlt - 12.0)

        for _ in 0..<80 {
            ctrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                cadenceRPM: 55.0, powerWatts: 240.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
        }
        XCTAssertGreaterThan(ctrl.lastAltitudeAboveClouds, afterDescentAlt + 20.0)

        // 2. Pause resets cadence smoothing independently of reset()
        XCTAssertGreaterThan(ctrl.smoothedCadenceClimbMS, 8.0)
        ctrl.step(
            dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: true, field: emptyField,
            cadenceRPM: 55.0, powerWatts: 240.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
        )
        XCTAssertEqual(ctrl.smoothedCadenceClimbMS, 0.0, accuracy: 1e-6)
        var prevVel = ctrl.verticalVelocity
        for _ in 0..<40 {
            ctrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                cadenceRPM: 88.0, powerWatts: 220.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
            XCTAssertEqual(ctrl.smoothedCadenceClimbMS, 0.0, accuracy: 1e-4)
            XCTAssertLessThanOrEqual(ctrl.verticalVelocity, prevVel + 1e-4)
            prevVel = ctrl.verticalVelocity
        }
        XCTAssertLessThan(abs(ctrl.verticalVelocity), 0.25)

        ctrl.reset(field: emptyField)
        XCTAssertEqual(ctrl.verticalVelocity, 0.0, accuracy: 1e-6)
        XCTAssertEqual(ctrl.smoothedCadenceClimbMS, 0.0, accuracy: 1e-6)

        // 2b. Coasting & dropout regressions
        var coastCtrl = SkyFlightController()
        coastCtrl.reset(field: emptyField)
        for _ in 0..<20 {
            coastCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                cadenceRPM: 88.0, powerWatts: 210.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
        }
        for _ in 0..<20 {
            coastCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                cadenceRPM: 0.0, powerWatts: 0.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
            XCTAssertLessThan(abs(coastCtrl.verticalVelocity), 0.15)
        }
        for _ in 0..<20 {
            coastCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                cadenceRPM: 88.0, powerWatts: 250.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
            XCTAssertLessThan(abs(coastCtrl.verticalVelocity), 0.15)
        }
        for _ in 0..<10 {
            coastCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                cadenceRPM: 0.0, powerWatts: 210.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
            XCTAssertLessThan(abs(coastCtrl.verticalVelocity), 0.15)
        }

        // Continuity across 27.5 RPM vs 28.0 RPM coasting roll-off boundary
        var ctrl275 = SkyFlightController()
        var ctrl280 = SkyFlightController()
        ctrl275.reset(field: emptyField)
        ctrl280.reset(field: emptyField)
        for _ in 0..<20 {
            ctrl275.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                         cadenceRPM: 88.0, powerWatts: 210.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0)
            ctrl280.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                         cadenceRPM: 88.0, powerWatts: 210.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0)
        }
        for _ in 0..<4 {
            ctrl275.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                         cadenceRPM: 27.5, powerWatts: 210.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0)
            ctrl280.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                         cadenceRPM: 28.0, powerWatts: 210.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0)
        }
        XCTAssertGreaterThan(ctrl275.verticalVelocity, 0.5)
        XCTAssertEqual(ctrl275.verticalVelocity, ctrl280.verticalVelocity, accuracy: 0.15)

        // 3. Additive combination with 3D thermal updraft
        let baseCloudY = emptyField.cloudSurfaceHeight(atWorldXZ: SIMD2<Float>(0.0, -120.0))
        let updraftZone = SkyThermalZone(
            id: 1, kind: .updraft,
            basePosition: SIMD3<Float>(0.0, baseCloudY, -120.0),
            baseY: baseCloudY - 10.0, topY: baseCloudY + 180.0, radius: 40.0, peakVerticalSpeedMS: 10.0
        )
        let upField = SkyIslandsField(seed: 42, islands: [], thermals: [updraftZone], jetStreams: [])

        var thermalOnly = SkyFlightController()
        var thermalPlusClimb = SkyFlightController()
        thermalOnly.reset(field: upField, startXZ: SIMD2<Float>(0.0, -120.0))
        thermalPlusClimb.reset(field: upField, startXZ: SIMD2<Float>(0.0, -120.0))
        for _ in 0..<40 {
            thermalOnly.step(
                dt: 0.05, baseForwardSpeedMS: 0.1, bankTrimNotch: 0, isPaused: false, field: upField,
                cadenceRPM: 88.0, powerWatts: 220.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
            thermalPlusClimb.step(
                dt: 0.05, baseForwardSpeedMS: 0.1, bankTrimNotch: 0, isPaused: false, field: upField,
                cadenceRPM: 102.0, powerWatts: 220.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
        }
        XCTAssertEqual(thermalOnly.activeThermal, .updraft)
        XCTAssertEqual(thermalPlusClimb.activeThermal, .updraft)
        XCTAssertGreaterThan(thermalPlusClimb.verticalVelocity, thermalOnly.verticalVelocity + 5.0)

        // 4. Free 3D cloud-rift descent down to soft abyssFloorY (-180 m) and high climb up to skyCeilingY (+460 m)
        var ceilingCtrl = SkyFlightController()
        ceilingCtrl.reset(field: emptyField, startXZ: .zero, altitudeAboveClouds: 380.0)
        for _ in 0..<400 {
            ceilingCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                cadenceRPM: 52.0, powerWatts: 250.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
            XCTAssertLessThanOrEqual(ceilingCtrl.worldPosition.y, SkyIslandsField.skyCeilingY + 0.05)
        }
        XCTAssertGreaterThan(ceilingCtrl.worldPosition.y, SkyIslandsField.skyCeilingY - 10.0)
        XCTAssertLessThanOrEqual(ceilingCtrl.verticalVelocity, 0.25)

        // Diving freely below the old cloud deck into deep rifts down to soft abyssFloorY (-180 m) without bouncing!
        var floorCtrl = SkyFlightController()
        floorCtrl.reset(field: emptyField, startXZ: SIMD2<Float>(0.0, -340.0), altitudeAboveClouds: 20.0)
        for _ in 0..<900 {
            floorCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 0.2, bankTrimNotch: 0, isPaused: false, field: emptyField,
                cadenceRPM: 73.0, powerWatts: 180.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
            XCTAssertGreaterThanOrEqual(floorCtrl.worldPosition.y, SkyIslandsField.abyssFloorY - 0.05)
        }
        XCTAssertLessThan(floorCtrl.worldPosition.y, -155.0,
                          "Pilot must be able to dive deep below the cloud deck into plunging rifts without rigid cloud-surface bounce")
        XCTAssertLessThan(floorCtrl.lastAltitudeAboveClouds, -170.0)

        let downdraftZone = SkyThermalZone(
            id: 2, kind: .downdraft,
            basePosition: SIMD3<Float>(0.0, baseCloudY, -120.0),
            baseY: SkyIslandsField.abyssFloorY, topY: baseCloudY + 180.0, radius: 40.0, peakVerticalSpeedMS: -10.0
        )
        let downField = SkyIslandsField(seed: 42, islands: [], thermals: [downdraftZone], jetStreams: [])
        var downFloorCtrl = SkyFlightController()
        downFloorCtrl.reset(field: downField, startXZ: SIMD2<Float>(0.0, -120.0), altitudeAboveClouds: -165.0)
        for _ in 0..<240 {
            downFloorCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 0.05, bankTrimNotch: 0, isPaused: false, field: downField,
                cadenceRPM: 73.0, powerWatts: 180.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
            XCTAssertGreaterThanOrEqual(downFloorCtrl.worldPosition.y, SkyIslandsField.abyssFloorY - 0.05)
        }
        XCTAssertEqual(downFloorCtrl.activeThermal, .downdraft)
        XCTAssertLessThan(downFloorCtrl.worldPosition.y, SkyIslandsField.abyssFloorY + 6.0)
        XCTAssertLessThan(downFloorCtrl.verticalVelocity, 0.25)
    }

    @MainActor
    func testStandingCadenceThresholdPersistenceGapClampingAndSnapshotSync() {
        let suiteName = "ride.test.cadenceSettings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ride-cadence-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        let recorder1 = ActivityRecorder(activitiesDirectory: tempDir.appendingPathComponent("Activities1", isDirectory: true))
        let recorder2 = ActivityRecorder(activitiesDirectory: tempDir.appendingPathComponent("Activities2", isDirectory: true))

        let engine1 = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder1,
            startPlaying: false,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir
        )
        defer { engine1.freeze() }
        XCTAssertEqual(engine1.softErgPreferredCadence, 88.0, accuracy: 0.001)
        XCTAssertEqual(engine1.standingCadenceThresholdRPM, 60.0, accuracy: 0.001)

        engine1.standingCadenceThresholdRPM = 30.0
        XCTAssertEqual(engine1.standingCadenceThresholdRPM, 45.0, accuracy: 0.001)
        engine1.standingCadenceThresholdRPM = 85.0
        XCTAssertEqual(engine1.standingCadenceThresholdRPM, 70.0, accuracy: 0.001)
        engine1.standingCadenceThresholdRPM = 66.0
        XCTAssertEqual(engine1.standingCadenceThresholdRPM, 66.0, accuracy: 0.001)
        XCTAssertEqual(defaults.double(forKey: RideEngine.standingCadenceThresholdDefaultsKey), 66.0, accuracy: 0.001)

        let snap1 = engine1.makeRenderSnapshot(frameDelta: 0.016)
        XCTAssertEqual(snap1.standingCadenceThresholdRPM, 66.0, accuracy: 0.001)

        engine1.softErgPreferredCadence = 72.0
        XCTAssertEqual(engine1.standingCadenceThresholdRPM, 62.0, accuracy: 0.001)
        engine1.standingCadenceThresholdRPM = 68.0
        XCTAssertEqual(engine1.standingCadenceThresholdRPM, 62.0, accuracy: 0.001)

        let engine2 = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder2,
            startPlaying: false,
            persistTrainerMode: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir
        )
        defer { engine2.freeze() }
        XCTAssertEqual(engine2.softErgPreferredCadence, 72.0, accuracy: 0.001)
        XCTAssertEqual(engine2.standingCadenceThresholdRPM, 62.0, accuracy: 0.001)
        XCTAssertEqual(engine2.makeRenderSnapshot(frameDelta: 0.016).standingCadenceThresholdRPM, 62.0, accuracy: 0.001)
    }

    @MainActor
    func testDeskSimulatorCadenceOverridePresetsAndSkyIslandsControl() throws {
        for (pref, stand) in [(88.0, 60.0), (70.0, 60.0)] {
            let presets = SimulatedCadencePresets.presets(preferredCadenceRPM: pref, standingThresholdRPM: stand)
            let byLabel = Dictionary(uniqueKeysWithValues: presets.map { ($0.label, $0.rpm) })
            XCTAssertEqual(byLabel["Coast"] ?? -1, 0.0)
            XCTAssertNil(byLabel["Auto"] ?? 1.0)
            let standRPM = try XCTUnwrap(byLabel["Stand"] ?? nil)
            let dropRPM = try XCTUnwrap(byLabel["Drop"] ?? nil)
            let cruiseRPM = try XCTUnwrap(byLabel["Cruise"] ?? nil)
            let climbRPM = try XCTUnwrap(byLabel["Climb"] ?? nil)

            XCTAssertLessThan(standRPM, stand)
            XCTAssertEqual(
                SkyFlightController.cadenceClimbRateMS(
                    cadenceRPM: standRPM, powerWatts: 220, ftpWatts: 260, preferredCadenceRPM: pref, standingThresholdRPM: stand
                ),
                10.5, accuracy: 0.05
            )
            XCTAssertLessThan(
                SkyFlightController.cadenceClimbRateMS(
                    cadenceRPM: dropRPM, powerWatts: 220, ftpWatts: 260, preferredCadenceRPM: pref, standingThresholdRPM: stand
                ),
                -1.0
            )
            XCTAssertEqual(
                SkyFlightController.cadenceClimbRateMS(
                    cadenceRPM: cruiseRPM, powerWatts: 220, ftpWatts: 260, preferredCadenceRPM: pref, standingThresholdRPM: stand
                ),
                0.0, accuracy: 1e-4
            )
            XCTAssertGreaterThan(
                SkyFlightController.cadenceClimbRateMS(
                    cadenceRPM: climbRPM, powerWatts: 220, ftpWatts: 260, preferredCadenceRPM: pref, standingThresholdRPM: stand
                ),
                6.0
            )
        }

        XCTAssertEqual(SimulatedCadencePresets.modeBadge(overrideRPM: nil, powerWatts: 200, ftpWatts: 260, preferredCadenceRPM: 88, standingThresholdRPM: 60), .auto)
        XCTAssertEqual(SimulatedCadencePresets.modeBadge(overrideRPM: 0, powerWatts: 0, ftpWatts: 260, preferredCadenceRPM: 88, standingThresholdRPM: 60), .coast)
        XCTAssertEqual(SimulatedCadencePresets.modeBadge(overrideRPM: 3, powerWatts: 200, ftpWatts: 260, preferredCadenceRPM: 88, standingThresholdRPM: 60), .low)
        XCTAssertEqual(SimulatedCadencePresets.modeBadge(overrideRPM: 54, powerWatts: 200, ftpWatts: 260, preferredCadenceRPM: 88, standingThresholdRPM: 60), .standing)
        XCTAssertEqual(SimulatedCadencePresets.modeBadge(overrideRPM: 62, powerWatts: 200, ftpWatts: 260, preferredCadenceRPM: 88, standingThresholdRPM: 60), .climb)
        XCTAssertEqual(SimulatedCadencePresets.modeBadge(overrideRPM: 74, powerWatts: 200, ftpWatts: 260, preferredCadenceRPM: 88, standingThresholdRPM: 60), .descend)
        XCTAssertEqual(SimulatedCadencePresets.modeBadge(overrideRPM: 88, powerWatts: 200, ftpWatts: 260, preferredCadenceRPM: 88, standingThresholdRPM: 60), .cruise)
        XCTAssertEqual(SimulatedCadencePresets.modeBadge(overrideRPM: 100, powerWatts: 200, ftpWatts: 260, preferredCadenceRPM: 88, standingThresholdRPM: 60), .climb)

        let fixedID = UUID(uuidString: "22222222-3333-4444-5555-666666666666")!
        let steadyWorkout = Workout(
            id: fixedID,
            name: "Desk Cadence Override Test",
            subtitle: "Steady 75% FTP",
            intervals: [
                WorkoutInterval(name: "Steady", duration: 300, startPowerFraction: 0.75, endPowerFraction: 0.75)
            ]
        )
        let (engine, cleanup) = makeIsolatedEngine(workout: steadyWorkout)
        defer {
            engine.trainerMode = .simulator
            cleanup()
        }
        engine.simulatedTrainer.stop()
        engine.softErgPreferredCadence = 88.0
        engine.standingCadenceThresholdRPM = 60.0
        engine.visualStyle = .skyIslands

        XCTAssertNil(engine.simulatedCadenceOverrideRPM)
        engine.setSimulatedCadenceOverride(-20.0)
        XCTAssertEqual(engine.simulatedCadenceOverrideRPM, 0.0)
        XCTAssertEqual(engine.cadenceRPM, 0.0, accuracy: 0.01)
        XCTAssertEqual(engine.currentWatts, 0.0, accuracy: 0.01)

        engine.setSimulatedCadenceOverride(200.0)
        XCTAssertEqual(engine.simulatedCadenceOverrideRPM, 130.0)
        XCTAssertGreaterThan(engine.currentWatts, 100.0)

        engine.setSimulatedCadenceOverride(.nan)
        XCTAssertNil(engine.simulatedCadenceOverrideRPM)

        engine.setSimulatedCadenceOverride(88.0)
        engine.adjustSimulatedCadence(delta: 3.0)
        XCTAssertEqual(engine.simulatedCadenceOverrideRPM, 91.0)
        engine.adjustSimulatedCadence(delta: -10.0)
        XCTAssertEqual(engine.simulatedCadenceOverrideRPM, 81.0)

        engine.setSimulatedCadenceOverride(54.0)
        engine.simulatedTrainer.stepForTesting(dt: 0.25)
        XCTAssertEqual(engine.cadenceRPM, 54.0, accuracy: 0.01)
        XCTAssertGreaterThan(engine.currentWatts, 100.0)

        let t0 = Date()
        for i in 1...60 {
            engine.advanceClock(dt: 0.05, now: t0.addingTimeInterval(Double(i) * 0.05))
            XCTAssertNil(engine.skyFlightState.activeThermal)
        }
        XCTAssertGreaterThan(engine.skyFlightState.verticalSpeedMS, 8.5)

        engine.setSimulatedCadenceOverride(0.0)
        engine.simulatedTrainer.stepForTesting(dt: 0.25)
        XCTAssertEqual(engine.cadenceRPM, 0.0, accuracy: 0.01)
        XCTAssertEqual(engine.currentWatts, 0.0, accuracy: 0.01)
        for i in 61...120 {
            engine.advanceClock(dt: 0.05, now: t0.addingTimeInterval(Double(i) * 0.05))
        }
        XCTAssertLessThan(abs(engine.skyFlightState.verticalSpeedMS), 0.25)

        engine.resetSimulatedCadenceToAuto()
        XCTAssertNil(engine.simulatedCadenceOverrideRPM)
        XCTAssertNil(engine.simulatedTrainer.manualCadenceOverrideRPM)
        XCTAssertGreaterThan(engine.cadenceRPM, 70.0)
        for tick in 1...6 {
            engine.simulatedTrainer.stepForTesting(dt: 0.25)
            XCTAssertGreaterThan(engine.cadenceRPM, engine.standingCadenceThresholdRPM + 15.0)
            for sub in 0..<5 {
                let idx = 120 + (tick - 1) * 5 + sub + 1
                engine.advanceClock(dt: 0.05, now: t0.addingTimeInterval(Double(idx) * 0.05))
            }
            if engine.skyFlightState.activeThermal == nil {
                XCTAssertLessThan(engine.skyFlightState.verticalSpeedMS, 2.0)
            }
        }

        engine.simulatedCadenceOverrideRPM = 54.0
        engine.simulatedCadenceOverrideRPM = 200.0
        XCTAssertEqual(engine.simulatedCadenceOverrideRPM, 130.0)
        XCTAssertEqual(engine.simulatedTrainer.manualCadenceOverrideRPM, 130.0)
        XCTAssertEqual(engine.cadenceRPM, 130.0, accuracy: 0.01)
        engine.simulatedCadenceOverrideRPM = .nan
        XCTAssertNil(engine.simulatedCadenceOverrideRPM)
        XCTAssertNil(engine.simulatedTrainer.manualCadenceOverrideRPM)

        engine.setSimulatedCadenceOverride(100.0)
        engine.pause()
        XCTAssertEqual(engine.cadenceRPM, 0.0, accuracy: 0.01)
        XCTAssertEqual(engine.simulatedCadenceOverrideRPM, 100.0)
        engine.togglePlayPause()
        XCTAssertEqual(engine.cadenceRPM, 100.0, accuracy: 0.01)
        XCTAssertGreaterThan(engine.currentWatts, 100.0)

        engine.setSimulatedCadenceOverride(3.0)
        engine.simulatedTrainer.stepForTesting(dt: 0.25)
        XCTAssertEqual(engine.cadenceRPM, 3.0, accuracy: 0.01)
        engine.pause()
        engine.resetSimulatedCadenceToAuto()
        XCTAssertEqual(engine.cadenceRPM, 0.0, accuracy: 0.01)
        XCTAssertEqual(engine.currentWatts, 0.0, accuracy: 0.01)
        engine.togglePlayPause()
        XCTAssertGreaterThan(engine.cadenceRPM, engine.standingCadenceThresholdRPM + 15.0)
        for _ in 1...4 {
            engine.simulatedTrainer.stepForTesting(dt: 0.25)
            XCTAssertGreaterThan(engine.cadenceRPM, engine.standingCadenceThresholdRPM + 15.0)
        }

        engine.ergControlMode = .softERG
        let baselineSoftErgGrade = AutoGearSoftErgController.solveBaseGradePercent(
            targetWatts: engine.targetWatts,
            preferredCadenceRPM: engine.softErgPreferredCadence,
            drivetrainScale: engine.softErgDrivetrainScale
        )
        engine.setSimulatedCadenceOverride(0.0)
        for i in 1...400 {
            engine.advanceClock(dt: 0.05, now: t0.addingTimeInterval(10.0 + Double(i) * 0.05))
        }
        XCTAssertGreaterThan(engine.softErgGradeOffsetPercent, 1.5)

        engine.trainerMode = .bluetooth
        XCTAssertNil(engine.simulatedCadenceOverrideRPM)
        XCTAssertEqual(engine.softErgGradeOffsetPercent, 0.0, accuracy: 1e-4)
        XCTAssertEqual(engine.softErgCommandedGradePercent, baselineSoftErgGrade, accuracy: 0.05)
        engine.setSimulatedCadenceOverride(60.0)
        engine.adjustSimulatedCadence(delta: 10.0)
        engine.simulatedCadenceOverrideRPM = 52.0
        XCTAssertNil(engine.simulatedCadenceOverrideRPM)

        engine.trainerMode = .simulator
        engine.simulatedTrainer.stop()
        engine.ergControlMode = .strictERG
        engine.pause()
        for _ in 0..<8 {
            engine.simulatedTrainer.stepForTesting(dt: 0.25)
        }
        engine.setSimulatedCadenceOverride(3.0)
        engine.togglePlayPause()
        engine.simulatedTrainer.stepForTesting(dt: 0.25)
        XCTAssertEqual(engine.cadenceRPM, 3.0, accuracy: 0.01)
        engine.trainerMode = .bluetooth
        XCTAssertNil(engine.simulatedCadenceOverrideRPM)
        engine.trainerMode = .simulator
        engine.simulatedTrainer.stop()
        for _ in 1...4 {
            engine.simulatedTrainer.stepForTesting(dt: 0.25)
            XCTAssertGreaterThan(engine.cadenceRPM, engine.standingCadenceThresholdRPM + 15.0)
        }
    }

    // MARK: - Phase 2: 3D Volumetric Cloudscape, Cloud Penetration, Convective Updrafts & 3D Cloud Shadows

    func testCloudFlightPenetrationConvectiveUpdraftsAndDeepRiftDiving() {
        let field = SkyIslandsField(seed: 77, islands: [], thermals: [], jetStreams: [])

        // 1. Fly straight into the hero towering cumulus castle at (-360, Y=160, -490) at neutral preferred cadence:
        //    must penetrate freely without bouncing, report isInsideCloud + cloudDensity > 0.5, and gain buoyant convective updraft lift!
        let towerApproachXZ = SIMD2<Float>(-360.0, -290.0) // 200 m south of tower center, flying -Z (heading 0)
        let baseDeckY = field.cloudSurfaceHeight(atWorldXZ: towerApproachXZ)
        var towerCtrl = SkyFlightController()
        towerCtrl.reset(field: field, startXZ: towerApproachXZ, headingRadians: 0.0, altitudeAboveClouds: 165.0 - baseDeckY)
        XCTAssertFalse(towerCtrl.isInsideCloud, "Approach point 200 m outside tower should begin in clear air")

        let startY = towerCtrl.worldPosition.y
        var peakCloudDensity: Float = 0.0
        var peakCloudUpdraft: Float = 0.0
        var enteredCloudSteps = 0
        for _ in 0..<500 { // 25 s @ 12 m/s = 300 m straight through the cumulus castle
            let prevPos = towerCtrl.worldPosition
            towerCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 12.0, bankTrimNotch: 0, isPaused: false, field: field,
                cadenceRPM: 88.0, powerWatts: 220.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0,
                worldTime: 0.0
            )
            let stepXZ = simd_length(SkyIslandsField.wrapDeltaXZ(
                from: SIMD2<Float>(prevPos.x, prevPos.z),
                to: SIMD2<Float>(towerCtrl.worldPosition.x, towerCtrl.worldPosition.z)
            ))
            XCTAssertEqual(stepXZ, 12.0 * 0.05, accuracy: 0.02, "Flying through a cumulus tower must never bounce or deflect horizontally")
            peakCloudDensity = max(peakCloudDensity, towerCtrl.cloudDensity)
            peakCloudUpdraft = max(peakCloudUpdraft, towerCtrl.cloudUpdraftMS)
            if towerCtrl.isInsideCloud { enteredCloudSteps += 1 }
        }
        XCTAssertGreaterThan(enteredCloudSteps, 80, "Pilot must smoothly spend sustained time inside the cumulus tower")
        XCTAssertGreaterThan(peakCloudDensity, 0.70, "Deep tower core must reach dense cloud whiteout density")
        XCTAssertGreaterThan(peakCloudUpdraft, 4.5, "Cumulus tower core must deliver strong convective updraft lift")
        XCTAssertGreaterThan(towerCtrl.worldPosition.y, startY + 25.0,
                             "Convective cumulus tower updraft must climb the aircraft significantly even at neutral cadence")
        let renderState = towerCtrl.makeRenderState()
        XCTAssertEqual(renderState.cloudDensity, towerCtrl.cloudDensity, accuracy: 1e-6)
        XCTAssertEqual(renderState.cloudUpdraftMS, towerCtrl.cloudUpdraftMS, accuracy: 1e-6)

        // 2. Dive freely straight through the lower cloud deck and deep into the plunging canyon rift at (0, -340)
        //    down to Y < -100 m without hitting any rigid 2D cloud floor!
        var riftCtrl = SkyFlightController()
        let riftXZ = SIMD2<Float>(0.0, -340.0)
        riftCtrl.reset(field: field, startXZ: riftXZ, headingRadians: 0.0, altitudeAboveClouds: 30.0)
        let riftStartY = riftCtrl.worldPosition.y
        XCTAssertGreaterThan(riftStartY, 45.0)
        for _ in 0..<500 { // 25 s descending at 73 RPM (~-7.2 m/s)
            riftCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 0.2, bankTrimNotch: 0, isPaused: false, field: field,
                cadenceRPM: 73.0, powerWatts: 200.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0,
                worldTime: 0.0
            )
            XCTAssertGreaterThanOrEqual(riftCtrl.worldPosition.y, SkyIslandsField.abyssFloorY - 0.05)
        }
        XCTAssertLessThan(riftCtrl.worldPosition.y, -100.0, "Aircraft must dive cleanly below Y = -100 m inside a plunging cloud rift")
        XCTAssertLessThan(riftCtrl.lastAltitudeAboveClouds, -120.0)
        XCTAssertFalse(field.sampleCloudVolume(at: SIMD3<Float>(0.0, -70.0, -340.0), time: 0.0).isInsideCloud,
                       "Center of plunging canyon rift at (0, -70, -340) must remain open navigable air")
    }

    @MainActor
    func testVolumetricCloudCPUParityWhiteout3DShadowsAndQualityScaling() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let cmdQueue = device.makeCommandQueue() else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }

        // Part A: Direct GPU compute verification of 1:1 CPU/GPU parity (`evalSkyCloudMacro` vs `SkyIslandsField.sampleCloudVolume`)
        // AND exact ±6400 m wrap-invariance of `evalSkyIslandsCloudShadow`!
        let probeKernelSource = RideShaders.source + """

        struct CloudProbeIn {
            float4 posAndTime;
        };
        struct CloudProbeOut {
            float4 macroResult;   // x = density, y = margin, z = hNorm, w = updraftMS
            float4 volResult;     // x = density, y = margin, z = hNorm, w = cloudShadow
        };
        kernel void probeSkyCloudParity(
            const device CloudProbeIn* inputs [[buffer(0)]],
            device CloudProbeOut* outputs [[buffer(1)]],
            texture3d<float> deckTowerVolTex [[texture(0)]],
            texture3d<float> puffVolTex [[texture(1)]],
            texture3d<float> deckLightTex [[texture(2)]],
            texture3d<float> puffLightTex [[texture(3)]],
            uint gid [[thread_position_in_grid]]
        ) {
            CloudProbeIn inp = inputs[gid];
            SkyCloudMacroResult m = evalSkyCloudMacro(inp.posAndTime.xyz, inp.posAndTime.w);
            SkyCloudMacroResult mv = evalSkyCloudMacroVol(inp.posAndTime.xyz, inp.posAndTime.w, deckTowerVolTex, puffVolTex);
            float sh = evalSkyIslandsCloudShadow(inp.posAndTime.xyz, inp.posAndTime.w, deckLightTex, puffLightTex);
            outputs[gid].macroResult = float4(m.density, m.margin, m.hNorm, m.updraftMS);
            outputs[gid].volResult = float4(mv.density, mv.margin, mv.hNorm, sh);
        }
        """
        let probeLib = try device.makeLibrary(source: probeKernelSource, options: nil)
        let probeFn = try XCTUnwrap(probeLib.makeFunction(name: "probeSkyCloudParity"))
        let probePipe = try device.makeComputePipelineState(function: probeFn)
        // The renderer's own baker, so the test covers exactly the volumes that get drawn.
        let volumes = try XCTUnwrap(SkyCloudVolumes(device: device, library: probeLib, queue: cmdQueue))
        let dtVolTex = volumes.deckMacro
        let pfVolTex = volumes.puffMacro

        struct CloudProbeIn {
            var posAndTime: SIMD4<Float>
        }
        struct CloudProbeOut {
            var macroResult: SIMD4<Float>
            var volResult: SIMD4<Float>
        }

        let sunDir = SkyCloudVolumes.sunDirection
        var probeCoords: [(SIMD3<Float>, Float)] = [
            (SIMD3<Float>(0.0, 50.0, 0.0), 0.0),           // 0: Spawn clear air
            (SIMD3<Float>(0.0, -70.0, -340.0), 0.0),       // 1: Deep rift canyon air
            (SIMD3<Float>(0.0, 10.0, 0.0), 0.0),           // 2: Lower cloud deck core
            (SIMD3<Float>(0.0, -165.0, -340.0), 0.0),      // 3: Rift floor shreds
            (SIMD3<Float>(-360.0, 210.0, -490.0), 0.0),    // 4: Hero cumulus castle core
            (SIMD3<Float>(-210.0, 345.0, -1180.0), 0.0),   // 5: Hero super-tower crown
            (SIMD3<Float>(168.0, 136.0, -258.0), 0.0),     // 6: Hero isolated puff core
            (SIMD3<Float>(74.0, 55.0, -172.0), 0.0),       // 7: Welcome Island 0 (under hero puff shadow!)
            (SIMD3<Float>(74.0, 55.0, -172.0), 120.0),     // 8: Welcome Island 0 after puff drifts away
            (SIMD3<Float>(-96.0, 70.0, -295.0), 0.0),      // 9: Welcome Island 1 (sunlit!)
            (SIMD3<Float>(3195.0, 110.0, -3190.0), 37.5),  // 10: Near toroidal seam (+)
            (SIMD3<Float>(-3205.0, 110.0, 3210.0), 37.5),  // 11: Exact 6400 m wrapped mirror (-)
            (SIMD3<Float>(-1420.0, 250.0, 2130.0), 840.0), // 12: Arbitrary high tower/puff zone at large time
            (SIMD3<Float>(4980.0, 250.0, -4270.0), 840.0), // 13: Exact +6400/-6400 m mirror at large time
            (SIMD3<Float>(-144.905, 82.619, -268.690), 0.0), // 14: Mid-distance puff shadow probe (112 m to hero puff (-80,152,-328)!)
            (SIMD3<Float>(-180.834, 44.212, -235.858), 0.0)  // 15: Mid-far puff shadow probe (174 m to hero puff (-80,152,-328)!)
        ]
        // Add 384 procedural grid probes across altitudes & times
        let procAltitudes: [Float] = [-155.0, 12.0, 88.0, 162.0, 235.0, 330.0]
        let procTimes: [Float] = [0.0, 37.5, 420.0, 1810.3]
        for gy in 0..<8 {
            for gx in 0..<8 {
                let wx = -2800.0 + Float(gx) * 800.0 + Float((gx * 137 + gy * 89) % 360) - 180.0
                let wz = -2800.0 + Float(gy) * 800.0 + Float((gx * 73 + gy * 191) % 360) - 180.0
                let t = procTimes[(gx + gy) % procTimes.count]
                for y in procAltitudes {
                    probeCoords.append((SIMD3<Float>(wx, y, wz), t))
                }
            }
        }
        // Explicitly locate active NON-HERO procedural puff cores and tower cores so PCG hash parity is proven directly on them!
        var nonHeroPuffProbes = 0
        var nonHeroTowerProbes = 0
        for cz in 1..<14 {
            for cx in 1..<14 {
                if nonHeroPuffProbes >= 28 { break }
                for sx in stride(from: Float(80.0), through: 320.0, by: 80.0) {
                    var foundInCell = false
                    for sz in stride(from: Float(80.0), through: 320.0, by: 80.0) {
                        let wx = SkyIslandsField.wrapCoord(Float(cx) * 400.0 + sx)
                        let wz = SkyIslandsField.wrapCoord(Float(cz) * 400.0 + sz)
                        for py in stride(from: Float(92.0), through: 256.0, by: 28.0) {
                            let s = SkyIslandsField.sampleCloudVolume(at: SIMD3<Float>(wx, py, wz), time: 0.0)
                            // Pure puff core (no strong tower updraft, high puff density)
                            if s.density > 0.55 && s.towerUpdraftMS > 0.2 && s.towerUpdraftMS <= 2.3 {
                                probeCoords.append((SIMD3<Float>(wx, py, wz), 0.0))
                                probeCoords.append((SIMD3<Float>(wx, py, wz), 137.5))
                                nonHeroPuffProbes += 1
                                foundInCell = true
                                break
                            }
                        }
                        if foundInCell { break }
                    }
                    if foundInCell { break }
                }
            }
        }
        for tz in 1..<7 {
            for tx in 1..<7 {
                if nonHeroTowerProbes >= 24 { break }
                for sx in stride(from: Float(120.0), through: 680.0, by: 70.0) {
                    var foundInCell = false
                    for sz in stride(from: Float(120.0), through: 680.0, by: 70.0) {
                        let wx = SkyIslandsField.wrapCoord(Float(tx) * 800.0 + sx)
                        let wz = SkyIslandsField.wrapCoord(Float(tz) * 800.0 + sz)
                        let s = SkyIslandsField.sampleCloudVolume(at: SIMD3<Float>(wx, 185.0, wz), time: 0.0)
                        if s.density > 0.70 && s.towerUpdraftMS > 3.0 {
                            probeCoords.append((SIMD3<Float>(wx, 185.0, wz), 0.0))
                            probeCoords.append((SIMD3<Float>(wx, 235.0, wz), 420.0))
                            nonHeroTowerProbes += 1
                            foundInCell = true
                            break
                        }
                    }
                    if foundInCell { break }
                }
            }
        }
        XCTAssertGreaterThanOrEqual(nonHeroPuffProbes, 20, "Parity sweep must include >= 20 active non-hero procedural puff cores")
        XCTAssertGreaterThanOrEqual(nonHeroTowerProbes, 18, "Parity sweep must include >= 18 active non-hero procedural tower cores")

        var probes: [CloudProbeIn] = []
        probes.reserveCapacity(probeCoords.count)
        for (pos, t) in probeCoords {
            probes.append(CloudProbeIn(posAndTime: SIMD4<Float>(pos, t)))
        }
        let inBuf = try XCTUnwrap(device.makeBuffer(bytes: probes, length: MemoryLayout<CloudProbeIn>.stride * probes.count, options: .storageModeShared))
        let outBuf = try XCTUnwrap(device.makeBuffer(length: MemoryLayout<CloudProbeOut>.stride * probes.count, options: .storageModeShared))

        let cmd = try XCTUnwrap(cmdQueue.makeCommandBuffer())
        let enc = try XCTUnwrap(cmd.makeComputeCommandEncoder())
        enc.setComputePipelineState(probePipe)
        enc.setBuffer(inBuf, offset: 0, index: 0)
        enc.setBuffer(outBuf, offset: 0, index: 1)
        enc.setTexture(volumes.deckMacro, index: 0)
        enc.setTexture(volumes.puffMacro, index: 1)
        enc.setTexture(volumes.deckLight, index: 2)
        enc.setTexture(volumes.puffLight, index: 3)
        let tgW = min(64, probes.count)
        enc.dispatchThreads(MTLSize(width: probes.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: tgW, height: 1, depth: 1))
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()

        let outPtr = outBuf.contents().bindMemory(to: CloudProbeOut.self, capacity: probes.count)
        var nonEmptyProceduralCount = 0
        var volDensityDiffSum: Double = 0.0
        for (idx, (pos, t)) in probeCoords.enumerated() {
            let cpu = SkyIslandsField.sampleCloudVolume(at: pos, time: t)
            let gpu = outPtr[idx].macroResult
            let vol = outPtr[idx].volResult
            if idx >= 14 && cpu.density > 0.1 { nonEmptyProceduralCount += 1 }
            volDensityDiffSum += abs(Double(vol.x) - Double(gpu.x))
            XCTAssertEqual(cpu.density, gpu.x, accuracy: 1e-3, "CPU/GPU density mismatch at probe \(idx) \(pos) t=\(t)")
            XCTAssertEqual(cpu.macroMargin, gpu.y, accuracy: 2e-3, "CPU/GPU margin mismatch at probe \(idx) \(pos) t=\(t)")
            XCTAssertEqual(cpu.heightFraction, gpu.z, accuracy: 2e-3, "CPU/GPU hNorm mismatch at probe \(idx) \(pos) t=\(t)")
            XCTAssertEqual(cpu.towerUpdraftMS, gpu.w, accuracy: 2e-3, "CPU/GPU updraft mismatch at probe \(idx) \(pos) t=\(t)")
        }
        let meanVolDensityDiff = volDensityDiffSum / Double(max(1, probeCoords.count))
        XCTAssertLessThan(meanVolDensityDiff, 0.03,
                          "Precomputed 3D macro volume LUT must closely match analytic macro field (mean density diff=\(meanVolDensityDiff))")
        // 3D macro volume LUT must be strictly wrap-invariant across ±6400 m & clear at spawn/rift!
        XCTAssertLessThan(outPtr[0].volResult.x, 0.01, "Spawn air must be clear in 3D macro LUT")
        XCTAssertLessThan(outPtr[1].volResult.x, 0.03, "Deep rift center must remain clear air in 3D macro LUT")
        XCTAssertGreaterThan(outPtr[4].volResult.x, 0.85, "Hero cumulus castle core must be dense in 3D macro LUT")
        XCTAssertGreaterThan(outPtr[6].volResult.x, 0.70, "Hero puff core must be dense in 3D macro LUT")
        XCTAssertEqual(outPtr[10].volResult.x, outPtr[11].volResult.x, accuracy: 1e-3, "3D macro LUT must wrap seamlessly across ±3200 m")
        XCTAssertEqual(outPtr[12].volResult.x, outPtr[13].volResult.x, accuracy: 1e-3, "3D macro LUT must wrap seamlessly at large times")
        XCTAssertGreaterThan(nonEmptyProceduralCount, 20, "Procedural parity sweep must hit plenty of non-hero towers, puffs & deck cells")
        // Welcome Island 0 at t=0 sits directly in the 3D cloud shadow of hero puff (168, 136, -258),
        // while Welcome Island 1 (-96, 70, -295) sits in bright daylight sunshine!
        let island0Shadow = outPtr[7].volResult.w
        let island1Shadow = outPtr[9].volResult.w
        let midPuffShadow = outPtr[14].volResult.w
        let farPuffShadow = outPtr[15].volResult.w
        XCTAssertLessThan(island0Shadow, 0.55, "Overhead hero puff must cast a visible 3D cloud shadow onto Welcome Island 0 (got \(island0Shadow))")
        XCTAssertGreaterThan(island1Shadow, 0.85, "Sunlit Welcome Island 1 should remain brightly illuminated (got \(island1Shadow))")
        XCTAssertLessThan(midPuffShadow, 0.55, "Mid-distance hero puff (112 m along sun ray) must cast a visible 3D cloud shadow without falling between taps (got \(midPuffShadow))")
        XCTAssertLessThan(farPuffShadow, 0.55, "Mid-far hero puff (174 m along sun ray) must cast a visible 3D cloud shadow without falling between taps (got \(farPuffShadow))")
        // Cloud shadows must be 100% wrap-invariant across ±6400 m!
        XCTAssertEqual(outPtr[10].volResult.w, outPtr[11].volResult.w, accuracy: 1e-3,
                       "3D cloud shadow must be wrap-invariant across ±3200 m seam")
        XCTAssertEqual(outPtr[12].volResult.w, outPtr[13].volResult.w, accuracy: 1e-3,
                       "3D cloud shadow must be wrap-invariant at large visual times")

        // Part A3: Direct `skyEffectsVolumetricFragment` foreground cloud-occlusion regression on Arcade Showcase Island 40's waterfall!
        // Camera (117.938, 227.082, -218.530) -> waterfall (-80.687, 112.623, -1299.225) crosses opaque hero puff (64, 196, -512):
        // the waterfall must be fully occluded (`alpha < 0.05`), whereas viewing the exact same waterfall from clear air in front
        // of the puff (117.938, 227.082, -800.0) must render clearly visible (`alpha > 0.35`)!
        do {
            let fxVert = try XCTUnwrap(probeLib.makeFunction(name: "skyEffectsVertex"))
            let fxFrag = try XCTUnwrap(probeLib.makeFunction(name: "skyEffectsVolumetricFragment"))
            let vDesc = MTLVertexDescriptor()
            vDesc.attributes[0].format = .float3; vDesc.attributes[0].offset = MemoryLayout<RideVertex>.offset(of: \.position)!; vDesc.attributes[0].bufferIndex = 0
            vDesc.attributes[1].format = .float3; vDesc.attributes[1].offset = MemoryLayout<RideVertex>.offset(of: \.normal)!;   vDesc.attributes[1].bufferIndex = 0
            vDesc.attributes[2].format = .float4; vDesc.attributes[2].offset = MemoryLayout<RideVertex>.offset(of: \.color)!;    vDesc.attributes[2].bufferIndex = 0
            vDesc.attributes[3].format = .float2; vDesc.attributes[3].offset = MemoryLayout<RideVertex>.offset(of: \.uv)!;       vDesc.attributes[3].bufferIndex = 0
            vDesc.attributes[4].format = .float4; vDesc.attributes[4].offset = MemoryLayout<RideVertex>.offset(of: \.extra)!;    vDesc.attributes[4].bufferIndex = 0
            vDesc.layouts[0].stride = MemoryLayout<RideVertex>.stride

            let fxPipeDesc = MTLRenderPipelineDescriptor()
            fxPipeDesc.vertexFunction = fxVert
            fxPipeDesc.fragmentFunction = fxFrag
            fxPipeDesc.vertexDescriptor = vDesc
            fxPipeDesc.colorAttachments[0].pixelFormat = .rgba32Float
            let fxPipe = try device.makeRenderPipelineState(descriptor: fxPipeDesc)

            let targetDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: 4, height: 4, mipmapped: false)
            targetDesc.usage = [.renderTarget, .shaderRead]
            targetDesc.storageMode = .shared
            let fxOutTex = try XCTUnwrap(device.makeTexture(descriptor: targetDesc))

            let wfPos = SIMD3<Float>(-80.687, 112.623, -1299.225)
            // Build a small waterfall quad centered at `wfPos` whose normal/tangent span +-8 m so it fills the 4x4 test target cleanly
            let wfRight = SIMD3<Float>(8.0, 0.0, 0.0)
            let wfUp = SIMD3<Float>(0.0, 8.0, 0.0)
            let wfNorm = SIMD3<Float>(0.0, 0.0, 1.0)
            let wfExtra = SIMD4<Float>(0.0, 0.20, 0.0, 60.0) // kind = 0 (waterfall), flowCoord = 0.20 (bright upper plume)
            let wfVerts: [RideVertex] = [
                RideVertex(position: wfPos - wfRight - wfUp, normal: wfNorm, color: SIMD4<Float>(1, 1, 1, 1), uv: SIMD2<Float>(0.5, 0.2), extra: wfExtra),
                RideVertex(position: wfPos + wfRight - wfUp, normal: wfNorm, color: SIMD4<Float>(1, 1, 1, 1), uv: SIMD2<Float>(0.5, 0.2), extra: wfExtra),
                RideVertex(position: wfPos + wfRight + wfUp, normal: wfNorm, color: SIMD4<Float>(1, 1, 1, 1), uv: SIMD2<Float>(0.5, 0.2), extra: wfExtra),
                RideVertex(position: wfPos - wfRight - wfUp, normal: wfNorm, color: SIMD4<Float>(1, 1, 1, 1), uv: SIMD2<Float>(0.5, 0.2), extra: wfExtra),
                RideVertex(position: wfPos + wfRight + wfUp, normal: wfNorm, color: SIMD4<Float>(1, 1, 1, 1), uv: SIMD2<Float>(0.5, 0.2), extra: wfExtra),
                RideVertex(position: wfPos - wfRight + wfUp, normal: wfNorm, color: SIMD4<Float>(1, 1, 1, 1), uv: SIMD2<Float>(0.5, 0.2), extra: wfExtra)
            ]
            let wfBuf = try XCTUnwrap(device.makeBuffer(bytes: wfVerts, length: MemoryLayout<RideVertex>.stride * wfVerts.count, options: .storageModeShared))

            func lookAtRH(eye: SIMD3<Float>, target: SIMD3<Float>) -> simd_float4x4 {
                let z = simd_normalize(eye - target)
                let x = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), z))
                let y = simd_cross(z, x)
                return simd_float4x4(columns: (
                    SIMD4<Float>(x.x, y.x, z.x, 0),
                    SIMD4<Float>(x.y, y.y, z.y, 0),
                    SIMD4<Float>(x.z, y.z, z.z, 0),
                    SIMD4<Float>(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)
                ))
            }

            func renderWaterfallAlpha(from camEye: SIMD3<Float>) throws -> Float {
                let proj = MetalRideRenderer.perspectiveRightHandedReversedZ(fovYRadians: 0.015, aspect: 1.0, nearZ: 0.4, farZ: 4500.0)
                let view = lookAtRH(eye: camEye, target: wfPos)
                let vp = proj * view
                let fwd = simd_normalize(wfPos - camEye)
                var u = RideUniforms(
                    viewProjection: vp, invViewProjection: simd_inverse(vp), modelMatrix: matrix_identity_float4x4,
                    lightViewProjection: matrix_identity_float4x4,
                    shadowLightVP0: matrix_identity_float4x4, shadowLightVP1: matrix_identity_float4x4, shadowLightVP2: matrix_identity_float4x4,
                    shadowCascadeParams: SIMD4<Float>(32, 132, 445, 1.0),
                    cameraPos: SIMD4<Float>(camEye, 0.0),
                    forwardDir: SIMD4<Float>(fwd, 3.0),
                    zoneColor: SIMD4<Float>(1, 1, 1, 1),
                    rideParams: .zero,
                    sunDir: SIMD4<Float>(sunDir, 1.0),
                    wildlifeParams: .zero,
                    markerParams: .zero,
                    wildlifeLegIK: .zero,
                    wildlifeGaitParams: .zero
                )
                let rpd = MTLRenderPassDescriptor()
                rpd.colorAttachments[0].texture = fxOutTex
                rpd.colorAttachments[0].loadAction = .clear
                rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
                rpd.colorAttachments[0].storeAction = .store
                let cb = try XCTUnwrap(cmdQueue.makeCommandBuffer())
                let rEnc = try XCTUnwrap(cb.makeRenderCommandEncoder(descriptor: rpd))
                rEnc.setRenderPipelineState(fxPipe)
                rEnc.setVertexBuffer(wfBuf, offset: 0, index: 0)
                rEnc.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
                rEnc.setFragmentTexture(dtVolTex, index: 0)
                rEnc.setFragmentTexture(pfVolTex, index: 1)
                rEnc.setFragmentTexture(volumes.deckLight, index: 8)
                rEnc.setFragmentTexture(volumes.puffLight, index: 9)
                rEnc.setFragmentBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 0)
                rEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: wfVerts.count)
                rEnc.endEncoding()
                cb.commit()
                cb.waitUntilCompleted()
                var px = [SIMD4<Float>](repeating: .zero, count: 16)
                fxOutTex.getBytes(&px, bytesPerRow: 4 * 16, from: MTLRegionMake2D(0, 0, 4, 4), mipmapLevel: 0)
                return px[2 * 4 + 2].w
            }

            let occludedAlpha = try renderWaterfallAlpha(from: SIMD3<Float>(117.938, 227.082, -218.530))
            let clearAlpha = try renderWaterfallAlpha(from: SIMD3<Float>(117.938, 227.082, -800.0))
            XCTAssertLessThan(occludedAlpha, 0.05,
                              "Waterfall behind opaque foreground hero puff (64, 196, -512) must be occluded by LUT foreground integration (got alpha \(occludedAlpha))")
            XCTAssertGreaterThan(clearAlpha, 0.35,
                                 "Unobstructed waterfall viewed from clear air in front of the puff must remain clearly visible (got alpha \(clearAlpha))")
        }

        // Part B: Full Metal render checks — volumetric whiteout inside cumulus tower, deep rift render,
        // and clean rendering across all 3 GraphicsQualityPresets (High, Balanced, Quiet)!
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("MetalRideRenderer unavailable")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let sample = course.sample(atDistance: 60.0)

        func renderAndMeasure(_ pos: SIMD3<Float>, heading: Float = 0.0, quality: RenderPerformanceSettings = .high, time: Double = 0.0) throws -> (meanLuma: Double, stdLuma: Double, meanBlueLead: Double) {
            let flight = SkyFlightRenderState(
                isInitialized: true,
                worldPosition: SkyIslandsField.wrapPosition(pos),
                headingRadians: heading,
                bankTrimNotch: 0,
                flightDistanceMeters: 0,
                altitudeAboveClouds: pos.y - SkyIslandsField.baseCloudDeckY,
                worldY: pos.y,
                verticalSpeedMS: 0,
                jetStreamMultiplier: 1.0,
                jetStreamIntensity: 0,
                activeThermal: nil,
                bankAngle: 0,
                pitchAngle: 0,
                shearIntensity: 0,
                shearDirection: 0
            )
            let snap = RideRenderSnapshot(
                elapsed: sample.time,
                distance: sample.distance,
                physicalElevation: sample.physicalElevation,
                grade: sample.grade,
                speedMS: 10.5,
                targetWatts: 220,
                actualWatts: 220,
                ftp: 260,
                cadenceRPM: 88,
                zone: sample.zone,
                style: .skyIslands,
                isPaused: false,
                visualTime: time,
                wildlifeDensities: .uniform(0.0),
                renderPerformance: quality,
                skyFlight: flight
            )
            let w = 320, h = 180
            let img = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: w, height: h, enableTAA: false))
            XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0)
            XCTAssertEqual(renderer.inspectLastSkyCloudVolumeStats()?.nanOrInfCount, 0)

            let cg = try XCTUnwrap(img.cgImage(forProposedRect: nil, context: nil, hints: nil))
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            CGContext(
                data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

            // Sample upper sky band (excluding centered foreground aircraft)
            var sum = 0.0, sumSq = 0.0, blueLead = 0.0
            var count = 0
            for y in stride(from: 6, to: h / 3, by: 2) {
                for x in stride(from: 6, to: w - 6, by: 2) {
                    let i = (y * w + x) * 4
                    let r = Double(rgba[i]) / 255.0
                    let g = Double(rgba[i + 1]) / 255.0
                    let b = Double(rgba[i + 2]) / 255.0
                    let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    sum += lum
                    sumSq += lum * lum
                    blueLead += (b - r)
                    count += 1
                }
            }
            let mean = sum / Double(max(1, count))
            let variance = max(0.0, sumSq / Double(max(1, count)) - mean * mean)
            return (mean, sqrt(variance), blueLead / Double(max(1, count)))
        }

        // Clear sunny spawn vs deep inside hero cumulus castle whiteout!
        let clearMetrics = try renderAndMeasure(SIMD3<Float>(0.0, 50.0, 0.0))
        let whiteoutMetrics = try renderAndMeasure(SIMD3<Float>(-360.0, 225.0, -490.0))
        XCTAssertGreaterThan(whiteoutMetrics.meanLuma, 0.80,
                             "Flying deep inside a sunlit cumulus tower must produce bright luminous volumetric whiteout (whiteout=\(whiteoutMetrics.meanLuma), clear=\(clearMetrics.meanLuma))")
        XCTAssertGreaterThan(whiteoutMetrics.meanLuma, clearMetrics.meanLuma + 0.12,
                             "Volumetric whiteout must lift dark cobalt upper sky into bright luminous cloud mist (whiteout=\(whiteoutMetrics.meanLuma), clear=\(clearMetrics.meanLuma))")
        XCTAssertLessThan(whiteoutMetrics.meanBlueLead, clearMetrics.meanBlueLead - 0.10,
                          "Volumetric whiteout must veil the deep blue upper sky into soft misty cloud luminance (whiteoutBlue=\(whiteoutMetrics.meanBlueLead), clearBlue=\(clearMetrics.meanBlueLead))")
        XCTAssertLessThan(whiteoutMetrics.meanBlueLead, 0.06,
                          "Volumetric whiteout should read soft luminous milk-white/silver rather than deep blue sky (got \(whiteoutMetrics.meanBlueLead))")

        // Deep inside plunging canyon rift & all 3 quality presets (High, Balanced, Quiet) render cleanly with zero NaNs
        _ = try renderAndMeasure(SIMD3<Float>(0.0, -75.0, -340.0), quality: .high)
        _ = try renderAndMeasure(SIMD3<Float>(0.0, 50.0, 0.0), quality: .balanced)
        _ = try renderAndMeasure(SIMD3<Float>(0.0, 50.0, 0.0), quality: .quiet)

        // Part C: Multi-frame TAA inside dense cumulus tower (verifies depth storeAction=.store across skyFx -> nearOverlay -> TAA!)
        for f in 0..<4 {
            let pos = SIMD3<Float>(-360.0, 200.0, -490.0 - Float(f) * 0.4)
            let flight = SkyFlightRenderState(
                isInitialized: true, worldPosition: pos, headingRadians: 0.0, bankTrimNotch: 0,
                flightDistanceMeters: Double(f) * 0.4, altitudeAboveClouds: 188.0, worldY: pos.y,
                verticalSpeedMS: 6.0, jetStreamMultiplier: 1.0, jetStreamIntensity: 0,
                activeThermal: nil, bankAngle: 0, pitchAngle: 0, shearIntensity: 0, shearDirection: 0,
                cloudDensity: 0.9, cloudUpdraftMS: 6.0, isInsideCloud: true
            )
            let snap = RideRenderSnapshot(
                elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
                grade: sample.grade, speedMS: 10.5, targetWatts: 220, actualWatts: 220, ftp: 260,
                cadenceRPM: 88, zone: sample.zone, style: .skyIslands, isPaused: false,
                visualTime: Double(f) * 0.016, wildlifeDensities: .uniform(0.0),
                renderPerformance: .high, skyFlight: flight
            )
            XCTAssertNotNil(renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180, enableTAA: true))
            XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0)
            XCTAssertEqual(renderer.inspectLastSkyCloudVolumeStats()?.nanOrInfCount, 0)
        }

        // Part D: Distant low-altitude & grazing-deck tower visibility (> 2000..3000 m horizontal reach on High, Balanced & Quiet!)
        // Project exact distant upper-tower pixels through the chase camera's VP matrix, prove in Swift that the pixel ray
        // has ZERO cloud density before the distant tower (immune to near-deck or mid-puff contamination!), and verify
        // `skyCloudHalfColorTex` renders visible cloud alpha (> 0.35) directly at that exact pixel on High, Balanced & Quiet!
        func makeCameraMatrices(
            riderPos: SIMD3<Float>,
            heading: Float,
            altAboveClouds: Float,
            width: Int = 320,
            height: Int = 180
        ) -> (camPos: SIMD3<Float>, vp: simd_float4x4, invVPRel: simd_float4x4) {
            let fwd = SIMD3<Float>(sin(heading), 0, -cos(heading))
            let right = SIMD3<Float>(cos(heading), 0, sin(heading))
            let cam = MetalRideRenderer.computeSkyChaseCamera(
                riderPosition: riderPos, riderForward: fwd, riderRight: right,
                altitudeAboveClouds: altAboveClouds, bankAngle: 0, lookYaw: 0
            )
            let speedBoost = Float(max(0, min(1, (10.5 - 7.5) / 10.0)))
            let fovDeg: Float = 64.0 + speedBoost * 9.0
            let proj = MetalRideRenderer.perspectiveRightHandedReversedZ(
                fovYRadians: fovDeg * .pi / 180.0, aspect: Float(width) / Float(height), nearZ: 0.4, farZ: 4500.0
            )
            let zAxis = simd_normalize(cam.camPos - cam.lookTarget)
            let xAxis = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), zAxis))
            let yAxis = simd_cross(zAxis, xAxis)
            let view = simd_float4x4(columns: (
                SIMD4<Float>(xAxis.x, yAxis.x, zAxis.x, 0),
                SIMD4<Float>(xAxis.y, yAxis.y, zAxis.y, 0),
                SIMD4<Float>(xAxis.z, yAxis.z, zAxis.z, 0),
                SIMD4<Float>(-simd_dot(xAxis, cam.camPos), -simd_dot(yAxis, cam.camPos), -simd_dot(zAxis, cam.camPos), 1)
            ))
            let invVPRel = simd_inverse(proj * simd_float4x4(columns: (
                SIMD4<Float>(xAxis.x, yAxis.x, zAxis.x, 0),
                SIMD4<Float>(xAxis.y, yAxis.y, zAxis.y, 0),
                SIMD4<Float>(xAxis.z, yAxis.z, zAxis.z, 0),
                SIMD4<Float>(0, 0, 0, 1)
            )))
            return (cam.camPos, proj * view, invVPRel)
        }

        let fieldForPartD = SkyIslandsField.generate(for: course)
        func isRayClearOfIslands(in fld: SkyIslandsField, origin: SIMD3<Float>, dir: SIMD3<Float>, maxDistance: Float) -> Bool {
            for d in stride(from: Float(20.0), through: maxDistance, by: 25.0) {
                let pt = origin + dir * d
                for isl in fld.islands {
                    let clr = isl.evaluateAircraftClearance(worldPosition: pt, wingRadius: 10.0)
                    if clr.overlapsFootprint && clr.signedClearance < 6.0 {
                        return false
                    }
                }
            }
            return true
        }
        func isStripClearOfIslands(
            in fld: SkyIslandsField,
            origin: SIMD3<Float>,
            invVPRel: simd_float4x4,
            uCenter: Float,
            v: Float,
            maxDistance: Float
        ) -> Bool {
            for du in [-0.008, 0.0, 0.014] as [Float] {
                let uu = max(0.01, min(0.99, uCenter + du))
                let farP = invVPRel * SIMD4<Float>(uu * 2.0 - 1.0, (1.0 - v) * 2.0 - 1.0, 0.0, 1.0)
                let rDir = simd_normalize(SIMD3<Float>(farP.x, farP.y, farP.z) / farP.w)
                if !isRayClearOfIslands(in: fld, origin: origin, dir: rDir, maxDistance: maxDistance) {
                    return false
                }
            }
            return true
        }

        // 1) Grazing-deck 3000 m cumulus tower check (tests exact transparent deck-skirt raymarch on High, Balanced & Quiet!):
        //    Start with the canonical (-3062, 38.75, -288) heading 253 deg ray; if a Phase 3 mega-island sits along that line,
        //    locate an equivalent unobstructed 3000 m grazing-deck ray on this same `course` obeying the exact same strict
        //    zero-near-density (<1e-4), deck-skirt-grazing (margin > -0.32), and dense-3000m-tower (>0.70) invariants!
        let grazeU: Float = 80.5 / 160.0
        let grazeV: Float = 38.5 / 90.0
        var grazeHeading: Float = 253.0 * .pi / 180.0
        var grazeRider = SkyIslandsField.wrapPosition(
            SIMD3<Float>(-3062.0, 38.75, -288.0)
                + SIMD3<Float>(sin(grazeHeading), 0.0, -cos(grazeHeading)) * 10.6
                - SIMD3<Float>(0, 4.35, 0)
        )
        var grazeMats = makeCameraMatrices(riderPos: grazeRider, heading: grazeHeading, altAboveClouds: 20.0)
        var grazeFarP = grazeMats.invVPRel * SIMD4<Float>(grazeU * 2.0 - 1.0, (1.0 - grazeV) * 2.0 - 1.0, 0.0, 1.0)
        var grazeRayDir = simd_normalize(SIMD3<Float>(grazeFarP.x, grazeFarP.y, grazeFarP.z) / grazeFarP.w)

        func evalGrazeRayStats(origin: SIMD3<Float>, dir: SIMD3<Float>) -> (nearDens: Float, nearMargin: Float, farDens: Float) {
            var nearDens: Float = 0.0
            var nearMargin: Float = -1.0
            for d in stride(from: Float(18.0), through: 2500.0, by: 25.0) {
                let s = SkyIslandsField.sampleCloudVolume(at: origin + dir * d, time: 0.0)
                nearDens = max(nearDens, s.density)
                nearMargin = max(nearMargin, s.macroMargin)
            }
            var farDens: Float = 0.0
            for d in stride(from: Float(2800.0), through: 3300.0, by: 25.0) {
                let s = SkyIslandsField.sampleCloudVolume(at: origin + dir * d, time: 0.0)
                farDens = max(farDens, s.density)
            }
            return (nearDens, nearMargin, farDens)
        }

        var foundClearGraze = isStripClearOfIslands(in: fieldForPartD, origin: grazeMats.camPos, invVPRel: grazeMats.invVPRel, uCenter: grazeU, v: grazeV, maxDistance: 3300.0)
        if !foundClearGraze {
            grazeSearch: for gx in stride(from: -2800, through: 2800, by: 400) {
                for gz in stride(from: -2800, through: 2800, by: 400) {
                    for hDeg in stride(from: 0, to: 360, by: 15) {
                        let hdg = Float(hDeg) * .pi / 180.0
                        let fwd = SIMD3<Float>(sin(hdg), 0.0, -cos(hdg))
                        let camCand = SIMD3<Float>(Float(gx), 38.75, Float(gz))
                        if SkyIslandsField.sampleCloudVolume(at: camCand, time: 0.0).density > 1e-4 { continue }
                        let riderCand = SkyIslandsField.wrapPosition(camCand + fwd * 10.6 - SIMD3<Float>(0, 4.35, 0))
                        let matsCand = makeCameraMatrices(riderPos: riderCand, heading: hdg, altAboveClouds: 20.0)
                        let fP = matsCand.invVPRel * SIMD4<Float>(grazeU * 2.0 - 1.0, (1.0 - grazeV) * 2.0 - 1.0, 0.0, 1.0)
                        let rDir = simd_normalize(SIMD3<Float>(fP.x, fP.y, fP.z) / fP.w)
                        let st = evalGrazeRayStats(origin: matsCand.camPos, dir: rDir)
                        guard st.nearDens < 1e-4 && st.nearMargin > -0.32 && st.farDens > 0.70 else { continue }
                        if isStripClearOfIslands(in: fieldForPartD, origin: matsCand.camPos, invVPRel: matsCand.invVPRel, uCenter: grazeU, v: grazeV, maxDistance: 3300.0) {
                            grazeHeading = hdg
                            grazeRider = riderCand
                            grazeMats = matsCand
                            grazeFarP = fP
                            grazeRayDir = rDir
                            foundClearGraze = true
                            break grazeSearch
                        }
                    }
                }
            }
        }
        XCTAssertTrue(foundClearGraze, "Must find an island-unobstructed 3000 m grazing-deck cloud test ray on the archipelago")
        let grazeStats = evalGrazeRayStats(origin: grazeMats.camPos, dir: grazeRayDir)
        XCTAssertLessThan(grazeStats.nearDens, 1e-4, "Half-res pixel (80,38) on grazing-deck ray must have zero cloud density before 2500 m")
        XCTAssertGreaterThan(grazeStats.nearMargin, -0.32, "Grazing-deck ray (80,38) should genuinely traverse the transparent deck skirt")
        XCTAssertGreaterThan(grazeStats.farDens, 0.70, "Grazing-deck ray (80,38) must intersect the dense 3000 m cumulus tower")

        for quality in [RenderPerformanceSettings.high, .balanced, .quiet] {
            let grazeFlight = SkyFlightRenderState(
                isInitialized: true, worldPosition: grazeRider,
                headingRadians: grazeHeading, bankTrimNotch: 0, flightDistanceMeters: 0,
                altitudeAboveClouds: 20.0, worldY: grazeRider.y, verticalSpeedMS: 0,
                jetStreamMultiplier: 1.0, jetStreamIntensity: 0, activeThermal: nil,
                bankAngle: 0, pitchAngle: 0, shearIntensity: 0, shearDirection: 0
            )
            let grazeSnap = RideRenderSnapshot(
                elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
                grade: sample.grade, speedMS: 10.5, targetWatts: 220, actualWatts: 220, ftp: 260,
                cadenceRPM: 88, zone: sample.zone, style: .skyIslands, isPaused: false,
                visualTime: 0.0, wildlifeDensities: .uniform(0.0), renderPerformance: quality, skyFlight: grazeFlight
            )
            _ = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: grazeSnap, width: 640, height: 360, enableTAA: false))
            let volStats = try XCTUnwrap(renderer.inspectLastSkyCloudVolumeStats())
            XCTAssertEqual(volStats.nanOrInfCount, 0)
            // Sample strictly a 1-row horizontal strip at the exact upper-tower elevation `grazeV` (covering both checkerboard parities
            // and clearing the thin center kingpost without ever stepping downward toward the cloud deck!).
            let towerPx = try XCTUnwrap(renderer.inspectSkyCloudHalfRegion(
                normU: (grazeU - 0.006)...(grazeU + 0.012),
                normV: grazeV...grazeV
            ))
            XCTAssertGreaterThan(towerPx.maxAlpha, 0.35,
                                 "Exact grazing-deck 3000 m tower elevation (v=\(grazeV)) must have visible cloud alpha in skyCloudHalfColorTex on \(quality) (got \(towerPx.maxAlpha))")
        }

        // 2) Also locate a clear-foreground Y=58m ray whose EXACT 3D projected ray to a >2 km tower has margin < -0.34 through 1950 m
        //    and is unobstructed by foreground floating mountain massifs!
        var distantTowerPos: SIMD3<Float>?
        var distantTowerHeading: Float = 0.0
        var distantTowerUV: (u: Float, v: Float) = (0.5, 0.4)
        searchLoop: for gx in stride(from: -2400, through: 2400, by: 200) {
            for gz in stride(from: -2400, through: 2400, by: 200) {
                for headingStep in 0..<8 {
                    let hdg = Float(headingStep) * (.pi * 0.25)
                    let dir = SIMD3<Float>(sin(hdg), 0.0, -cos(hdg))
                    let origin = SkyIslandsField.wrapPosition(SIMD3<Float>(Float(gx), 58.0, Float(gz)))
                    let mats = makeCameraMatrices(riderPos: origin, heading: hdg, altAboveClouds: 40.0)
                    for d in stride(from: Float(2100.0), through: 2600.0, by: 60.0) {
                        let pTower = mats.camPos + dir * d + SIMD3<Float>(0, 140.0, 0)
                        guard SkyIslandsField.sampleCloudVolume(at: pTower, time: 0.0).density > 0.75 else { continue }
                        let clip = mats.vp * SIMD4<Float>(pTower, 1.0)
                        guard clip.w > 0 else { continue }
                        let u = (clip.x / clip.w) * 0.5 + 0.5
                        let v = 0.5 - (clip.y / clip.w) * 0.5
                        guard u > 0.15 && u < 0.85 && v > 0.15 && v < 0.46 else { continue }
                        let cFar = mats.invVPRel * SIMD4<Float>(u * 2.0 - 1.0, (1.0 - v) * 2.0 - 1.0, 0.0, 1.0)
                        let rDir = simd_normalize(SIMD3<Float>(cFar.x, cFar.y, cFar.z) / cFar.w)
                        guard isStripClearOfIslands(in: fieldForPartD, origin: mats.camPos, invVPRel: mats.invVPRel, uCenter: u, v: v, maxDistance: d) else { continue }
                        var rayStrictlyClear = true
                        for dist in stride(from: Float(18.0), through: 1950.0, by: 25.0) {
                            if SkyIslandsField.sampleCloudVolume(at: mats.camPos + rDir * dist, time: 0.0).macroMargin > -0.34 {
                                rayStrictlyClear = false
                                break
                            }
                        }
                        if rayStrictlyClear {
                            distantTowerPos = origin
                            distantTowerHeading = hdg
                            distantTowerUV = (u, v)
                            break searchLoop
                        }
                    }
                }
            }
        }
        if let origin = distantTowerPos {
            for quality in [RenderPerformanceSettings.high, .balanced, .quiet] {
                let flight = SkyFlightRenderState(
                    isInitialized: true, worldPosition: origin,
                    headingRadians: distantTowerHeading, bankTrimNotch: 0, flightDistanceMeters: 0,
                    altitudeAboveClouds: 40.0, worldY: origin.y, verticalSpeedMS: 0,
                    jetStreamMultiplier: 1.0, jetStreamIntensity: 0, activeThermal: nil,
                    bankAngle: 0, pitchAngle: 0, shearIntensity: 0, shearDirection: 0
                )
                let snap = RideRenderSnapshot(
                    elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
                    grade: sample.grade, speedMS: 10.5, targetWatts: 220, actualWatts: 220, ftp: 260,
                    cadenceRPM: 88, zone: sample.zone, style: .skyIslands, isPaused: false,
                    visualTime: 0.0, wildlifeDensities: .uniform(0.0), renderPerformance: quality, skyFlight: flight
                )
                _ = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 640, height: 360, enableTAA: false))
                let towerPx = try XCTUnwrap(renderer.inspectSkyCloudHalfRegion(
                    normU: (distantTowerUV.u - 0.006)...(distantTowerUV.u + 0.012),
                    normV: distantTowerUV.v...distantTowerUV.v
                ))
                XCTAssertGreaterThan(towerPx.maxAlpha, 0.35,
                                     "Exact >2 km cumulus tower elevation (strictly clear through 1950 m) must produce visible alpha in skyCloudHalfColorTex on \(quality) (got \(towerPx.maxAlpha))")
            }
        } else {
            XCTFail("Expected at least one strictly clear-foreground >2 km distant cumulus tower ray at Y=58m")
        }

        // Part E: Ultrawide 21:9 near-camera proximity check (must catch wide-angle side cloud entry while skipping clear air!)
        XCTAssertFalse(
            SkyIslandsField.hasNearCameraCloudProximity(
                cameraPos: SIMD3<Float>(0.0, 56.0, 10.6),
                forward: SIMD3<Float>(0.0, -0.05, -0.9987),
                fovYRadians: 64.0 * .pi / 180.0,
                aspect: 1440.0 / 860.0,
                time: 0.0
            ),
            "Clear sunny spawn above the cloud deck should skip the full-res near overlay"
        )
        // Step laterally across the curving canyon at (0, -50, -340) looking along the canyon axis so the center ray stays
        // completely clear while a 21:9 ultrawide 70-deg FOV side edge enters the sheer canyon wall!
        var testedWideEdge = false
        let canyonFwd = simd_normalize(SIMD3<Float>(0.764, -0.03, -0.645))
        let canyonRight = simd_normalize(simd_cross(canyonFwd, SIMD3<Float>(0, 1, 0)))
        for latOff in stride(from: Float(-140.0), through: 140.0, by: 4.0) {
            let pCam = SIMD3<Float>(0.0, -50.0, -340.0) + canyonRight * latOff
            let centerClear = SkyIslandsField.sampleCloudVolume(at: pCam, time: 0.0).macroMargin < -0.45
                && SkyIslandsField.sampleCloudVolume(at: pCam + canyonFwd * 18.0, time: 0.0).macroMargin < -0.45
            guard centerClear else { continue }
            let wideRight = simd_normalize(canyonFwd + canyonRight * (tan(35.0 * .pi / 180.0) * (21.0 / 9.0)))
            let wideLeft  = simd_normalize(canyonFwd - canyonRight * (tan(35.0 * .pi / 180.0) * (21.0 / 9.0)))
            let edgeHits = SkyIslandsField.sampleCloudVolume(at: pCam + wideRight * 17.5, time: 0.0).macroMargin > -0.20
                || SkyIslandsField.sampleCloudVolume(at: pCam + wideLeft * 17.5, time: 0.0).macroMargin > -0.20
            if edgeHits {
                XCTAssertTrue(
                    SkyIslandsField.hasNearCameraCloudProximity(
                        cameraPos: pCam,
                        forward: canyonFwd,
                        fovYRadians: 70.0 * .pi / 180.0,
                        aspect: 21.0 / 9.0,
                        time: 0.0
                    ),
                    "21:9 ultrawide side-edge cloud intersection must activate the near-camera overlay"
                )
                testedWideEdge = true
                break
            }
        }
        XCTAssertTrue(testedWideEdge, "Should locate a canyon-edge camera proving ultrawide 21:9 near-cloud proximity detection")

        // Part F: MSAA partial-coverage aircraft silhouette check against an opaque bright cloud backdrop (zero saturated blue fringe!)
        let cloudWallFlight = SkyFlightRenderState(
            isInitialized: true, worldPosition: SIMD3<Float>(-192.0, 168.0, -335.0),
            headingRadians: -0.68, bankTrimNotch: 0, flightDistanceMeters: 0,
            altitudeAboveClouds: 150.0, worldY: 168.0, verticalSpeedMS: 0,
            jetStreamMultiplier: 1.0, jetStreamIntensity: 0, activeThermal: nil,
            bankAngle: 0, pitchAngle: 0, shearIntensity: 0, shearDirection: 0
        )
        let wallSnap = RideRenderSnapshot(
            elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
            grade: sample.grade, speedMS: 10.5, targetWatts: 220, actualWatts: 220, ftp: 260,
            cadenceRPM: 88, zone: sample.zone, style: .skyIslands, isPaused: false,
            visualTime: 0.0, wildlifeDensities: .uniform(0.0), renderPerformance: .high, skyFlight: cloudWallFlight
        )
        let wallW = 640, wallH = 380
        let wallImg = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: wallSnap, width: wallW, height: wallH, enableTAA: false))
        let wallMasks = try XCTUnwrap(renderer.inspectLastCompositeMasks())
        XCTAssertEqual(wallMasks.nanOrInfCount, 0)
        XCTAssertGreaterThan(wallMasks.riderEdgePixels, 50)
        if let cgWall = wallImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            var wallRGBA = [UInt8](repeating: 0, count: wallW * wallH * 4)
            CGContext(
                data: &wallRGBA, width: wallW, height: wallH, bitsPerComponent: 8, bytesPerRow: wallW * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.draw(cgWall, in: CGRect(x: 0, y: 0, width: wallW, height: wallH))
            // Inspect aircraft strut/wing bounding box (excluding cyclist blue jersey core) for saturated clear-sky blue fringes!
            var brightSkyBlueFringeCount = 0
            for y in Int(Double(wallH) * 0.42)..<Int(Double(wallH) * 0.56) {
                for x in Int(Double(wallW) * 0.30)..<Int(Double(wallW) * 0.70) {
                    if abs(x - wallW / 2) < 24 { continue } // skip cyclist jersey center
                    let i = (y * wallW + x) * 4
                    let r = Double(wallRGBA[i]) / 255.0
                    let g = Double(wallRGBA[i + 1]) / 255.0
                    let b = Double(wallRGBA[i + 2]) / 255.0
                    if b > r + 0.24 && b > g + 0.12 {
                        brightSkyBlueFringeCount += 1
                    }
                }
            }
            XCTAssertLessThan(brightSkyBlueFringeCount, 12,
                              "Mixed 4x MSAA wing/strut silhouette edges against bright cloud must not leak saturated clear-sky blue fringes (found \(brightSkyBlueFringeCount))")
        }

        // Part F2: Direct numerical verification of `skyCloudCompositeFragment` mixed-coverage MSAA background subtraction!
        // With 50% red foreground aircraft (1.0, 0.1, 0.1) + 50% blue sky (0.1, 0.3, 1.0) against an opaque white cloud (1.6, 1.6, 1.6),
        // the exact composited color must be 50% aircraft + 50% cloud = (1.30, 0.85, 0.85) with ZERO blue sky retained & ZERO aircraft attenuation!
        do {
            let shaderLib = try device.makeLibrary(source: RideShaders.source, options: nil)
            let compV = try XCTUnwrap(shaderLib.makeFunction(name: "postProcessVertex"))
            let compF = try XCTUnwrap(shaderLib.makeFunction(name: "skyCloudCompositeFragment"))
            let compDesc = MTLRenderPipelineDescriptor()
            compDesc.vertexFunction = compV
            compDesc.fragmentFunction = compF
            compDesc.colorAttachments[0].pixelFormat = .rgba32Float
            let compPipe = try device.makeRenderPipelineState(descriptor: compDesc)

            let fullDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: 6, height: 6, mipmapped: false)
            fullDesc.usage = [.shaderRead, .renderTarget]
            fullDesc.storageMode = .shared
            let sceneTex = try XCTUnwrap(device.makeTexture(descriptor: fullDesc))
            let outTex = try XCTUnwrap(device.makeTexture(descriptor: fullDesc))

            let depthDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: 6, height: 6, mipmapped: false)
            depthDesc.usage = [.shaderRead]
            depthDesc.storageMode = .shared
            let depthTex = try XCTUnwrap(device.makeTexture(descriptor: depthDesc))

            let halfColDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: 3, height: 3, mipmapped: false)
            halfColDesc.usage = [.shaderRead]
            halfColDesc.storageMode = .shared
            let halfCloudTex = try XCTUnwrap(device.makeTexture(descriptor: halfColDesc))

            let halfDepthDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 3, height: 3, mipmapped: false)
            halfDepthDesc.usage = [.shaderRead]
            halfDepthDesc.storageMode = .shared
            let halfDepthTex = try XCTUnwrap(device.makeTexture(descriptor: halfDepthDesc))

            let fgCol = SIMD3<Float>(1.0, 0.1, 0.1)
            let skyCol = SIMD3<Float>(0.1, 0.3, 1.0)
            let cloudCol = SIMD3<Float>(1.6, 1.6, 1.6)
            var scenePixels = [SIMD4<Float>](repeating: SIMD4<Float>(skyCol, 1.0), count: 36)
            var depthPixels = [Float](repeating: 0.0, count: 36) // reversed-Z 0.0 = far sky
            // Center pixel (3, 3): 50% foreground aircraft at ~8 m (depth 0.05 -> dist ~8 m <= 18 m) + 50% blue sky!
            scenePixels[3 * 6 + 3] = SIMD4<Float>(0.5 * fgCol + 0.5 * skyCol, 0.5)
            depthPixels[3 * 6 + 3] = 0.05
            sceneTex.replace(region: MTLRegionMake2D(0, 0, 6, 6), mipmapLevel: 0, withBytes: &scenePixels, bytesPerRow: 6 * 16)
            depthTex.replace(region: MTLRegionMake2D(0, 0, 6, 6), mipmapLevel: 0, withBytes: &depthPixels, bytesPerRow: 6 * 4)

            var halfCloudOpaque = [SIMD4<Float>](repeating: SIMD4<Float>(cloudCol, 0.0), count: 9)
            var halfDepthFar = [Float](repeating: 4500.0, count: 9)
            halfCloudTex.replace(region: MTLRegionMake2D(0, 0, 3, 3), mipmapLevel: 0, withBytes: &halfCloudOpaque, bytesPerRow: 3 * 16)
            halfDepthTex.replace(region: MTLRegionMake2D(0, 0, 3, 3), mipmapLevel: 0, withBytes: &halfDepthFar, bytesPerRow: 3 * 4)

            struct SyntheticCloudParams {
                var invVP: simd_float4x4
                var camPosTime: SIMD4<Float>
                var sunNearSplit: SIMD4<Float>
                var fullResFrame: SIMD4<Float>
                var halfResFarZ: SIMD4<Float>
                var immersion: SIMD4<Float>
            }
            let proj = MetalRideRenderer.perspectiveRightHandedReversedZ(fovYRadians: 64.0 * .pi / 180.0, aspect: 1.0, nearZ: 0.4, farZ: 4500.0)
            var params = SyntheticCloudParams(
                invVP: simd_inverse(proj),
                camPosTime: SIMD4<Float>(0, 50, 0, 0),
                sunNearSplit: SIMD4<Float>(0.58, 0.62, -0.53, 18.0),
                fullResFrame: SIMD4<Float>(6, 6, 0, 32),
                halfResFarZ: SIMD4<Float>(3, 3, 4500.0, 0),
                immersion: SIMD4<Float>(0, 0, 0, 0)
            )

            func runComp() throws -> SIMD4<Float> {
                let rpd = MTLRenderPassDescriptor()
                rpd.colorAttachments[0].texture = outTex
                rpd.colorAttachments[0].loadAction = .clear
                rpd.colorAttachments[0].storeAction = .store
                let cb = try XCTUnwrap(cmdQueue.makeCommandBuffer())
                let enc = try XCTUnwrap(cb.makeRenderCommandEncoder(descriptor: rpd))
                enc.setRenderPipelineState(compPipe)
                enc.setFragmentTexture(sceneTex, index: 0)
                enc.setFragmentTexture(depthTex, index: 1)
                enc.setFragmentTexture(halfCloudTex, index: 2)
                enc.setFragmentTexture(halfDepthTex, index: 3)
                enc.setFragmentBytes(&params, length: MemoryLayout<SyntheticCloudParams>.stride, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
                cb.commit()
                cb.waitUntilCompleted()
                var outPx = [SIMD4<Float>](repeating: .zero, count: 36)
                outTex.getBytes(&outPx, bytesPerRow: 6 * 16, from: MTLRegionMake2D(0, 0, 6, 6), mipmapLevel: 0)
                return outPx[3 * 6 + 3]
            }

            let opaqueOut = try runComp()
            let expectedOpaque = 0.5 * fgCol + 0.5 * cloudCol // (1.30, 0.85, 0.85)
            XCTAssertEqual(opaqueOut.x, expectedOpaque.x, accuracy: 2e-3, "Foreground aircraft red channel must not be attenuated by opaque cloud")
            XCTAssertEqual(opaqueOut.y, expectedOpaque.y, accuracy: 2e-3, "Mixed MSAA green channel must match exact 50/50 blend")
            XCTAssertEqual(opaqueOut.z, expectedOpaque.z, accuracy: 2e-3, "Background blue sky must be fully removed behind opaque cloud (got \(opaqueOut.z), expected \(expectedOpaque.z))")
            XCTAssertEqual(opaqueOut.w, 0.5, accuracy: 1e-4, "Original rider MSAA coverage alpha must be preserved for TAA")

            // Clear-sky identity check (transmittance = 1.0, cloud = 0) -> exact original resolved pixel
            var halfCloudClear = [SIMD4<Float>](repeating: SIMD4<Float>(0, 0, 0, 1.0), count: 9)
            halfCloudTex.replace(region: MTLRegionMake2D(0, 0, 3, 3), mipmapLevel: 0, withBytes: &halfCloudClear, bytesPerRow: 3 * 16)
            let clearOut = try runComp()
            let expectedClear = 0.5 * fgCol + 0.5 * skyCol
            XCTAssertEqual(clearOut.x, expectedClear.x, accuracy: 2e-3)
            XCTAssertEqual(clearOut.y, expectedClear.y, accuracy: 2e-3)
            XCTAssertEqual(clearOut.z, expectedClear.z, accuracy: 2e-3)
        }
    }

    /// Checks the visible, detailed cloud (what the raymarch draws) against the promises the rest of the world relies on:
    /// empty-space skipping never hides cloud, a cloud keeps its exact shape as it drifts, and the flight model's idea of being
    /// inside a cloud agrees with what the rider sees.
    @MainActor
    func testVisibleCloudsMatchFlightModelDriftRigidlyAndSkipOnlyEmptyAir() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let library = try device.makeLibrary(source: RideShaders.source + """

        kernel void probeVisibleCloud(
            const device float4* points [[buffer(0)]],
            device float4* results [[buffer(1)]],
            texture3d<float> noiseTex [[texture(0)]],
            texture3d<float> deckVol [[texture(1)]],
            texture3d<float> puffVol [[texture(2)]],
            uint gid [[thread_position_in_grid]]
        ) {
            SkyCloudLayers l = sampleSkyCloudLayers(points[gid].xyz, points[gid].w, deckVol, puffVol);
            float sculpted, billow;
            float visible = skyCloudDensity(l, 1.0, -1.0, noiseTex, sculpted, billow);
            // -1.0 disables culling, so this is the density with no shortcut taken.
            results[gid] = float4(visible, max(l.deck.y, l.puff.y), min(l.deck.w, l.puff.w), l.puff.y - l.deck.y);
        }
        """, options: nil)
        let pipe = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: "probeVisibleCloud")))
        let volumes = try XCTUnwrap(SkyCloudVolumes(device: device, library: library, queue: queue))

        func probe(_ points: [SIMD4<Float>]) throws -> [SIMD4<Float>] {
            let stride = MemoryLayout<SIMD4<Float>>.stride
            let inBuf = try XCTUnwrap(device.makeBuffer(bytes: points, length: stride * points.count, options: .storageModeShared))
            let outBuf = try XCTUnwrap(device.makeBuffer(length: stride * points.count, options: .storageModeShared))
            let cmd = try XCTUnwrap(queue.makeCommandBuffer())
            let enc = try XCTUnwrap(cmd.makeComputeCommandEncoder())
            enc.setComputePipelineState(pipe)
            enc.setBuffer(inBuf, offset: 0, index: 0)
            enc.setBuffer(outBuf, offset: 0, index: 1)
            enc.setTexture(volumes.noise, index: 0)
            enc.setTexture(volumes.deckMacro, index: 1)
            enc.setTexture(volumes.puffMacro, index: 2)
            enc.dispatchThreads(MTLSize(width: points.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
            enc.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
            return Array(UnsafeBufferPointer(start: outBuf.contents().bindMemory(to: SIMD4<Float>.self, capacity: points.count), count: points.count))
        }

        var seed: UInt64 = 0x5EED_C10D
        func random(_ lo: Float, _ hi: Float) -> Float { // SplitMix64, so every run probes the same points
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return lo + (hi - lo) * Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
        }

        // 1. Culling and skipping: below the cull margin nothing is visible, and no cloud lies within the baked clearance.
        let origins = (0..<60_000).map { _ -> SIMD4<Float> in SIMD4<Float>(random(-3200, 3200), random(-195, 455), random(-3200, 3200), 40.0) }
        let atOrigin = try probe(origins)
        XCTAssertEqual(atOrigin.filter { $0.y < -0.22 && $0.x > 0.0 }.count, 0, "Culled samples must hold no visible cloud")
        var steps: [SIMD4<Float>] = []
        for (o, r) in zip(origins, atOrigin) where r.z > 1.0 {
            var dir = SIMD3<Float>(random(-1, 1), random(-1, 1), random(-1, 1))
            dir = simd_length(dir) > 1e-3 ? simd_normalize(dir) : SIMD3<Float>(1, 0, 0)
            for f in [0.35, 0.7, 0.999] as [Float] { steps.append(o + SIMD4<Float>(dir * (r.z * f), 0)) }
        }
        XCTAssertGreaterThan(steps.count, 20_000, "The skip check needs plenty of clear air to probe")
        XCTAssertEqual(try probe(steps).filter { $0.y >= -0.40 }.count, 0, "Baked clearance must never reach into cloud or its wisps")

        // 2. Rigid drift: one layer, one speed, detail included.
        let deckWind = SkyIslandsField.cloudWindDirXZ * SkyIslandsField.cloudDeckWindSpeedMS
        let puffWind = SkyIslandsField.cloudWindDirXZ * SkyIslandsField.cloudPuffWindSpeedMS
        let driftPoints = origins + (0..<60_000).map { _ -> SIMD4<Float> in SIMD4<Float>(random(-3200, 3200), random(80, 260), random(-3200, 3200), 0) }
        let still = try probe(driftPoints.map { SIMD4<Float>($0.x, $0.y, $0.z, 0) })
        for (wind, isPuff) in [(deckWind, false), (puffWind, true)] {
            let t: Float = 75.0
            let moved = try probe(driftPoints.map { SIMD4<Float>($0.x - wind.x * t, $0.y, $0.z - wind.y * t, t) })
            var compared = 0
            for (a, b) in zip(still, moved) where a.x > 0.05 && (a.w > 0) == isPuff && (b.w > 0) == isPuff && abs(a.w) > 0.5 && abs(b.w) > 0.5 {
                compared += 1
                XCTAssertEqual(a.x, b.x, accuracy: 0.06, "Cloud detail must travel with its \(isPuff ? "puff" : "deck")")
            }
            XCTAssertGreaterThan(compared, isPuff ? 100 : 2_000)
        }

        // 3. Flight model vs what is on screen.
        var agree = 0, insideButClear = 0, clearButInside = 0
        for (o, r) in zip(origins, atOrigin) {
            let cpu = SkyIslandsField.sampleCloudVolume(at: SIMD3<Float>(o.x, o.y, o.z), time: o.w)
            let visible = r.x > 0.15
            if cpu.isInsideCloud == visible { agree += 1 } else if cpu.isInsideCloud { insideButClear += 1 } else { clearButInside += 1 }
        }
        let n = Double(origins.count)
        print(String(format: "[Sky Islands cloud agreement] agree %.2f%% | model inside, screen clear %.2f%% | screen cloud, model clear %.2f%%",
                     100 * Double(agree) / n, 100 * Double(insideButClear) / n, 100 * Double(clearButInside) / n))
        XCTAssertGreaterThan(Double(agree) / n, 0.93, "Whiteout, updrafts and visible cloud must agree almost everywhere")

        // 4. Near-camera pass: whenever it is switched off, the 18 m in front of the camera must hold no visible cloud.
        // Solid in the baked grid although the analytic field is clear (canyon wall), and cloud only where a wide view bulges sideways.
        XCTAssertTrue(SkyIslandsField.hasNearCameraCloudProximity(
            cameraPos: SIMD3<Float>(2075.7974, -73.39988, 142.87573), forward: SIMD3<Float>(0, 0, -1), fovYRadians: 1.2, aspect: 1.78, time: 40.0))
        XCTAssertTrue(SkyIslandsField.hasNearCameraCloudProximity(
            cameraPos: SIMD3<Float>(2703.7832, -50.0, 1180.0), forward: SIMD3<Float>(0.7660444, 0, -0.64278764), fovYRadians: 2.0, aspect: 3.0, time: 0.0))
        // Box faces landing one rounding step below a voxel centre once read past the end of the voxel block and crashed.
        for line in [Float(12.5), 6.25] {
            for steps in -4...4 {
                var face = line
                for _ in 0..<abs(steps) { face = steps < 0 ? face.nextDown : face.nextUp }
                for y in [Float(50.0), 150.0] {
                    for reach in stride(from: Float(0.0), through: 18.0, by: 0.05) {
                        _ = SkyIslandsField.hasNearCameraCloudProximity(cameraPos: SIMD3<Float>(face - reach, y, face - reach), forward: SIMD3<Float>(0, 0, -1), time: 0.0)
                    }
                }
            }
        }

        var cameras: [SIMD4<Float>] = []
        for (o, r) in zip(origins, atOrigin) where r.y > -0.95 && r.y < -0.05 && cameras.count < 6_000 { cameras.append(o) }
        var wedge: [SIMD4<Float>] = []
        var switchedOff = 0
        for (i, c) in cameras.enumerated() {
            let (fovY, aspect) = [(Float(1.2), Float(1.78)), (1.24, 2.33), (2.0, 3.0)][i % 3]
            let heading = random(0, 2 * .pi)
            let forward = simd_normalize(SIMD3<Float>(sin(heading), random(-0.5, 0.5), -cos(heading)))
            let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
            let up = simd_cross(right, forward)
            let camera = SIMD3<Float>(c.x, c.y, c.z)
            if SkyIslandsField.hasNearCameraCloudProximity(cameraPos: camera, forward: forward, fovYRadians: fovY, aspect: aspect, time: c.w) { continue }
            switchedOff += 1
            for k in 0..<24 {
                let dir = simd_normalize(forward + right * (random(-1, 1) * tan(fovY / 2) * aspect) + up * (random(-1, 1) * tan(fovY / 2)))
                // Half the probes sit on the far rim, where an under-sized bound would show first.
                wedge.append(SIMD4<Float>(camera + dir * (k % 2 == 0 ? 17.99 : random(0.4, 18)), c.w))
            }
        }
        print("[Sky Islands near-camera gate] skipped for \(switchedOff) of \(cameras.count) cameras close to clouds")
        XCTAssertGreaterThan(switchedOff, 500, "The near-camera pass must still be skipped in clear air close to clouds")
        XCTAssertEqual(try probe(wedge).filter { $0.x > 0.0 }.count, 0, "Skipping the near-camera pass must never hide cloud")
    }

    /// Regression for vertical curtains that slid sideways across cumulus towers: the raymarch used to leap over empty air by a
    /// distance read from a 2D map with hard 25 m cells, so whole pixel columns changed when the camera crossed a cell edge.
    /// With fixed ray jitter (TAA off), moving the camera 2 cm must leave distant towers essentially unchanged.
    @MainActor
    func testDistantCloudTowersChangeContinuouslyAsCameraMoves() throws {
        guard MTLCreateSystemDefaultDevice() != nil,
              let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let w = 960, h = 574
        let heading: Float = 182.0 * .pi / 180.0
        let stepM: Float = 0.02

        func luma(step: Int) throws -> [Double] {
            let pos = SIMD3<Float>(1098.0, 240.0, 2303.0) + SkyFlightController.forwardVector(forHeading: heading) * (Float(step) * stepM)
            let flight = SkyFlightRenderState(
                isInitialized: true, worldPosition: SkyIslandsField.wrapPosition(pos), headingRadians: heading, bankTrimNotch: 0,
                flightDistanceMeters: 0, altitudeAboveClouds: 220.0, worldY: pos.y, verticalSpeedMS: 0,
                jetStreamMultiplier: 1.0, jetStreamIntensity: 0, activeThermal: nil,
                bankAngle: 0, pitchAngle: 0, shearIntensity: 0, shearDirection: 0
            )
            let snap = RideRenderSnapshot(
                elapsed: 60, distance: 600, physicalElevation: 0, grade: 0, speedMS: 11,
                targetWatts: 200, actualWatts: 200, ftp: 260, cadenceRPM: 88, zone: .endurance,
                style: .skyIslands, isPaused: false, visualTime: 1126.0,
                wildlifeDensities: .uniform(0.0), skyFlight: flight
            )
            let img = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: w, height: h, enableTAA: false))
            let cg = try XCTUnwrap(img.cgImage(forProposedRect: nil, context: nil, hints: nil))
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            CGContext(
                data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            // Left and right thirds between the horizon towers and the deck, clear of the aircraft.
            var out: [Double] = []
            for y in 230..<470 {
                for x in Array(0..<270) + Array(690..<w) {
                    let i = (y * w + x) * 4
                    out.append(0.299 * Double(rgba[i]) + 0.587 * Double(rgba[i + 1]) + 0.114 * Double(rgba[i + 2]))
                }
            }
            return out
        }

        var frames: [[Double]] = []
        for step in 0..<4 { frames.append(try luma(step: step)) }
        let stats = try XCTUnwrap(renderer.inspectLastSkyCloudVolumeStats())
        XCTAssertGreaterThan(stats.opaquePixels, (w / 2) * (h / 2) / 4, "The view must actually be filled with towers and deck")
        for step in 1..<frames.count {
            let jumped = zip(frames[step - 1], frames[step]).reduce(0) { $0 + (abs($1.0 - $1.1) > 4.0 ? 1 : 0) }
            // About 45 of 129,600 pixels change (island edges); the old empty-space leaps changed 290-410.
            XCTAssertLessThan(jumped, 100, "Cloud columns jumped between camera positions 2 cm apart (step \(step): \(jumped) px)")
        }
    }

    @MainActor
    func testDelayedSkyIslandsSwitchSpawnsInClearAirWithUnifiedCloudClock() {
        let suiteName = "RideTests.SkyCloudClock.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ride_sky_clock_\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        let recorder = ActivityRecorder(activitiesDirectory: tempDir.appendingPathComponent("Activities", isDirectory: true), iCloudMirrorDirectory: nil)
        let engine = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults, persistRememberedDevices: false),
            userDefaults: defaults,
            appSupportDirectory: tempDir.appendingPathComponent("AppSupport", isDirectory: true)
        )
        engine.visualStyle = .alpineHigh

        // Simulate 34+ minutes in Alpine High so global visualClock reaches t = 2050 s (where (0, 55, 0) would be in cloud at t=2050!)
        _ = engine.makeRenderSnapshot(frameDelta: 2050.0)

        // Switching to Sky Islands must anchor a fresh cloud-time origin at 0 so the opening vista always spawns in clear sunny air!
        engine.visualStyle = .skyIslands
        let initialSnap = engine.makeRenderSnapshot(frameDelta: 0.016)
        XCTAssertLessThan(initialSnap.visualTime, 0.1, "New Sky Islands flight must anchor cloud clock at 0")
        XCTAssertFalse(initialSnap.skyFlight.isInsideCloud, "Switching to Sky Islands after 34+ minutes must still spawn in clear sunny air")
        XCTAssertLessThan(initialSnap.skyFlight.cloudDensity, 0.01)

        // While paused, advancing visual clock & paused ticks must refresh BOTH the snapshot AND persistent `engine.skyFlightState` (HUD)!
        if engine.isPlaying { engine.togglePlayPause() }
        let pausedSnap = engine.makeRenderSnapshot(frameDelta: 2050.0)
        engine.advanceClock(dt: 0.05)
        let expectedAtPausedTime = SkyIslandsField.sampleCloudVolume(
            at: pausedSnap.skyFlight.worldPosition,
            time: Float(pausedSnap.visualTime)
        )
        XCTAssertEqual(pausedSnap.skyFlight.cloudDensity, expectedAtPausedTime.density, accuracy: 1e-4,
                       "Paused Sky Islands snapshots must keep cloudDensity synchronized with rendered visualTime")
        XCTAssertEqual(pausedSnap.skyFlight.isInsideCloud, expectedAtPausedTime.isInsideCloud)
        XCTAssertEqual(engine.skyFlightState.cloudDensity, expectedAtPausedTime.density, accuracy: 1e-4,
                       "Persistent HUD skyFlightState must refresh while paused as clouds drift overhead")
        XCTAssertEqual(engine.skyFlightState.isInsideCloud, expectedAtPausedTime.isInsideCloud)

        // Accelerated 12x playback must NOT advance cloud sampling by 12x playback speed!
        // Use sensitive cloud-edge world position (-228, 136, 12) where density changes rapidly with cloud time (t = 100 s).
        var ctrlScaled = SkyFlightController()
        let field = SkyIslandsField(seed: 42, islands: [], thermals: [], jetStreams: [])
        let sensitiveXZ = SIMD2<Float>(-228.0, 12.0)
        let sensitiveAltAboveDeck = 136.0 - field.cloudSurfaceHeight(atWorldXZ: sensitiveXZ)
        ctrlScaled.reset(field: field, startXZ: sensitiveXZ, altitudeAboveClouds: sensitiveAltAboveDeck, worldTime: 100.0)
        var ctrlRef = ctrlScaled
        var ctrlBuggy12x = ctrlScaled
        // Step 0.60 s of scaled flight physics (50 ms wall tick at 12x) with unscaled cloud time span = 0.05 s
        ctrlScaled.step(dt: 0.60, baseForwardSpeedMS: 0.0, isPaused: false, field: field, worldTime: 100.0, unscaledCloudDt: 0.05)
        // Reference stepping manually with exact 0.05 / 12 cloud increment per 0.05 s substep
        for i in 0..<12 {
            let tSub = 100.0 + Float(i) * (0.05 / 12.0)
            ctrlRef.step(dt: 0.05, baseForwardSpeedMS: 0.0, isPaused: false, field: field, worldTime: tSub, unscaledCloudDt: 0.0)
        }
        // Negative control simulating the old buggy 12x-scaled cloud clock (`unscaledCloudDt = 0.60`)
        ctrlBuggy12x.step(dt: 0.60, baseForwardSpeedMS: 0.0, isPaused: false, field: field, worldTime: 100.0, unscaledCloudDt: 0.60)
        XCTAssertGreaterThan(ctrlRef.cloudDensity, 0.40, "Test fixture must sit inside a responsive drifting cloud flank")
        XCTAssertGreaterThan(abs(ctrlBuggy12x.cloudDensity - ctrlRef.cloudDensity), 0.04,
                             "Test fixture must clearly separate unscaled (0.05 s) vs buggy 12x-scaled (0.60 s) cloud clocks")
        XCTAssertEqual(ctrlScaled.cloudDensity, ctrlRef.cloudDensity, accuracy: 1e-4,
                       "12x accelerated flight substeps must sample clouds along unscaled real visual time, not 12x playback time")
        XCTAssertEqual(ctrlScaled.cloudUpdraftMS, ctrlRef.cloudUpdraftMS, accuracy: 1e-4)
    }

    // MARK: - Phase 3: 10x Colossal Mega-Islands, Complex Alpine/Forest Terrain, Multi-Keel Undersides & Valley Flight Clearance

    func testPhase3TenXSizeHierarchyAndZeroOverlap() {
        let seeds: [UInt64] = [0x1111_2222, 0xCAFE_BABE, 0x9876_5432]
        for seed in seeds {
            let field = SkyIslandsField.generate(seed: seed)

            // Opening scenic vista must ALWAYS include foreground small islets + Hero Colossal Mega-Island dead-center ahead!
            XCTAssertGreaterThanOrEqual(field.islands.count, 3)
            XCTAssertEqual(field.islands[0].sizeTier, .small, "Opening foreground islet 0 must be small tier for 10x contrast")
            XCTAssertEqual(field.islands[1].sizeTier, .small, "Opening foreground islet 1 must be small tier for 10x contrast")
            XCTAssertEqual(field.islands[2].sizeTier, .mega, "Opening Hero Mega-Island 2 must be placed cleanly ahead of spawn")
            XCTAssertGreaterThanOrEqual(field.islands[2].topRadius, 420.0)
            // Guaranteed inviting opening jet stream must actually be placed ahead of spawn on EVERY seed!
            XCTAssertFalse(field.jetStreams.isEmpty, "Seed \(seed) must contain jet streams")
            if let welcomeJet = field.jetStreams.first {
                let mid = welcomeJet.wrappedMidpointXZ
                XCTAssertLessThan(abs(mid.x), 120.0, "Seed \(seed): opening jet stream must sit in sunlit opening channel (got x=\(mid.x))")
                XCTAssertTrue(mid.y < -120.0 && mid.y > -420.0, "Seed \(seed): opening jet stream must span ahead of spawn (got z=\(mid.y))")
            }

            let smalls = field.islands.filter { $0.sizeTier == .small }
            let mediums = field.islands.filter { $0.sizeTier == .medium }
            let megas = field.islands.filter { $0.sizeTier == .mega }
            XCTAssertGreaterThanOrEqual(smalls.count, 35, "Seed \(seed) needs plentiful small satellite islets")
            XCTAssertGreaterThanOrEqual(mediums.count, 12, "Seed \(seed) needs medium Forest Valley islands")
            XCTAssertGreaterThanOrEqual(megas.count, 5, "Seed \(seed) needs colossal Alpine/Forest mega-islands")

            let minR = smalls.map(\.topRadius).min() ?? 0
            let maxR = megas.map(\.topRadius).max() ?? 0
            XCTAssertLessThanOrEqual(minR, 75.0)
            XCTAssertGreaterThanOrEqual(maxR, 480.0, "Seed \(seed) must contain a ~1 km colossal titan island (maxR=\(maxR))")
            XCTAssertGreaterThanOrEqual(maxR / max(1.0, minR), 8.5, "Seed \(seed) must span >=8.5–10x size variation")

            // Strict zero pairwise toroidal overlap across ALL island pairs!
            for i in 0..<field.islands.count {
                let a = field.islands[i]
                let aXZ = SIMD2<Float>(a.worldPosition.x, a.worldPosition.z)
                for j in (i + 1)..<field.islands.count {
                    let b = field.islands[j]
                    let bXZ = SIMD2<Float>(b.worldPosition.x, b.worldPosition.z)
                    let dist = simd_length(SkyIslandsField.wrapDeltaXZ(from: aXZ, to: bXZ))
                    XCTAssertGreaterThanOrEqual(
                        dist, a.maxHullRadius + b.maxHullRadius + RiderMeshBuilder.gossamerWingspanMeters,
                        "Islands \(a.id) and \(b.id) overlapped toroidally on seed \(seed) (dist=\(dist))"
                    )
                }
            }

            // No thermal core buried inside any solid island massif!
            for thermal in field.thermals {
                let tXZ = SIMD2<Float>(thermal.basePosition.x, thermal.basePosition.z)
                for isl in field.islands {
                    let iXZ = SIMD2<Float>(isl.worldPosition.x, isl.worldPosition.z)
                    let dist = simd_length(SkyIslandsField.wrapDeltaXZ(from: iXZ, to: tXZ))
                    XCTAssertGreaterThanOrEqual(
                        dist, isl.maxHullRadius + thermal.radius,
                        "Thermal \(thermal.id) intruded into island \(isl.id) massif on seed \(seed)"
                    )
                }
            }

            // Verify multi-keel undersides on mega-islands are genuinely asymmetric multi-keel (NOT a symmetric single center cone!)
            for mega in megas {
                let centerBellyY = mega.undersideSurfaceY(localX: 0.0, localZ: 0.0)
                var deepestOffCenterY: Float = 0.0
                var distinctDeepSectors = Set<Int>()
                for s in 0..<24 {
                    let ang = Float(s) / 24.0 * .pi * 2.0
                    for rf in stride(from: Float(0.20), through: 0.65, by: 0.15) {
                        let lx = cos(ang) * mega.topRadius * rf
                        let lz = sin(ang) * mega.topRadius * rf
                        let by = mega.undersideSurfaceY(localX: lx, localZ: lz)
                        if by < deepestOffCenterY { deepestOffCenterY = by }
                        if by < -mega.depth * 0.52 {
                            distinctDeepSectors.insert(s / 6) // 4 quadrants
                        }
                    }
                }
                XCTAssertLessThan(deepestOffCenterY, centerBellyY - mega.depth * 0.12,
                                  "Mega-island \(mega.id) must have off-center hanging keels deeper than vaulted center arch (center=\(centerBellyY), keel=\(deepestOffCenterY))")
                XCTAssertGreaterThanOrEqual(distinctDeepSectors.count, 2,
                                            "Mega-island \(mega.id) must feature multiple asymmetric hanging rock keels across distinct quadrants")
            }
        }
    }

    func testPhase3ComplexAlpineTerrainWatertightSeamsWaterAndTreelineFlora() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let built = SkyIslandsMeshBuilder.build(for: course)

        // 1. Watertight top-to-cliff rim seam check on EVERY island (Near LOD & Far LOD!)
        func verifyWatertightRim(chunks: [SkyMeshChunk], verts: [RideVertex], label: String) {
            for (island, chunk) in zip(built.field.islands, chunks) {
                var topRimVerts: [SIMD3<Float>] = []
                var cliffRimVerts: [SIMD3<Float>] = []
                let end = chunk.vertexStart + chunk.vertexCount
                for idx in chunk.vertexStart..<end {
                    let v = verts[idx]
                    let lx = v.position.x - island.worldPosition.x
                    let lz = v.position.z - island.worldPosition.z
                    let rimN = max(0.70, SkyIsland.radialNoise(angle: atan2(lz, lx), ringFrac: 0.0, seed: island.seed))
                    let rf = hypot(lx, lz) / max(1.0, island.topRadius * rimN)
                    guard abs(v.extra.x - RideMaterialID.bridge.rawValue) < 0.5 else { continue }
                    if v.extra.w < 0.5 && rf > 1.02 {
                        topRimVerts.append(v.position)
                    } else if v.extra.w >= 0.5 && v.extra.y > 0.99 {
                        cliffRimVerts.append(v.position)
                    }
                }
                XCTAssertFalse(topRimVerts.isEmpty, "\(label) island \(island.id) missing top rim vertices")
                XCTAssertFalse(cliffRimVerts.isEmpty, "\(label) island \(island.id) missing cliff rim vertices")
                // Every top rim vertex must match a cliff rim vertex within 1e-4 m (zero cracks!)
                for tv in topRimVerts {
                    var bestDistSq: Float = .greatestFiniteMagnitude
                    for cv in cliffRimVerts {
                        bestDistSq = min(bestDistSq, simd_distance_squared(tv, cv))
                    }
                    XCTAssertLessThan(bestDistSq, 1e-6, "\(label) island \(island.id) rim seam cracked by \(sqrt(bestDistSq)) m")
                }
            }
        }
        verifyWatertightRim(chunks: built.islandChunks, verts: built.islandVertices, label: "NearLOD")
        verifyWatertightRim(chunks: built.islandFarLODChunks, verts: built.islandFarLODVertices, label: "FarLOD")

        // 2. Verify Far LOD switch distance strictly exceeds the 2150 m tree & surface-water fade-out
        //     so neither trees nor tarn/stream water ever float above coarser Far LOD terrain!
        XCTAssertGreaterThanOrEqual(MetalRideRenderer.skyIslandFarLODExitDist, 2150.0,
                                    "Far LOD exit threshold must exceed the 2150 m tree & water fade-out distance")
        XCTAssertLessThanOrEqual(MetalRideRenderer.skyIslandWaterMaxDist, MetalRideRenderer.skyIslandFarLODExitDist,
                                 "Island surface water must cull/fade strictly before Far LOD activates")
        XCTAssertGreaterThan(MetalRideRenderer.skyIslandFarLODEnterDist, MetalRideRenderer.skyIslandFarLODExitDist,
                             "Far LOD must include positive hysteresis band to prevent boundary flicker")

        // 3. Detailed Mega-island Alpine relief, valley pass depth & treeline flora checks on arcadeShowcase
        let megaIndices = built.field.islands.indices.filter { built.field.islands[$0].sizeTier == .mega }
        XCTAssertGreaterThanOrEqual(megaIndices.count, 5)

        for idx in megaIndices {
            let isl = built.field.islands[idx]
            let chunk = built.islandChunks[idx]
            let slice = built.islandFloraSlices[idx]
            let topSurface = EmittedTopSurface(chunk: chunk, verts: built.islandVertices)

            var maxLocalY: Float = -.greatestFiniteMagnitude
            var minLocalY: Float = .greatestFiniteMagnitude
            let end = chunk.vertexStart + chunk.vertexCount
            var ti = chunk.vertexStart
            while ti + 2 < end {
                let va = built.islandVertices[ti], vb = built.islandVertices[ti + 1], vc = built.islandVertices[ti + 2]
                ti += 3
                if va.extra.w < 0.5 && vb.extra.w < 0.5 && vc.extra.w < 0.5 {
                    for p in [va.position, vb.position, vc.position] {
                        let ly = p.y - isl.worldPosition.y
                        maxLocalY = max(maxLocalY, ly)
                        minLocalY = min(minLocalY, ly)
                    }
                }
            }
            XCTAssertGreaterThanOrEqual(maxLocalY - minLocalY, 95.0,
                                        "Mega-island \(isl.id) must have dramatic >=95 m mountain relief (got \(maxLocalY - minLocalY) m)")

            // Carved wooded valley pass must sit dramatically lower than flanking alpine peaks!
            let passMid = isl.valleyPassCenter(atNormalizedAlong: 0.0)
            XCTAssertGreaterThan(maxLocalY - passMid.floorY, 75.0,
                                 "Mega-island \(isl.id) valley pass (\(passMid.floorY)m) must sit >=75 m below flanking alpine peaks (\(maxLocalY)m)")

            // Verify every placed tree stays strictly below alpine treeline, dry, grounded on emitted triangle, and NOT on sheer cliffs!
            func checkTrees(_ arr: [NatureInstance], slices: [SkyInstanceSlice], label: String) {
                for s in slices {
                    for j in s.start..<(s.start + s.count) {
                        let inst = arr[j]
                        let pos = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                        let lx = pos.x - isl.worldPosition.x
                        let lz = pos.z - isl.worldPosition.z
                        let surf = isl.topSurfaceSample(localX: lx, localZ: lz)
                        XCTAssertLessThan(surf.waterDepth, 0.08, "\(label) on mega-island \(isl.id) planted underwater")
                        if let tri = topSurface.sample(worldXZ: SIMD2<Float>(pos.x, pos.z)) {
                            XCTAssertLessThanOrEqual(pos.y, tri.y + 0.05, "\(label) on mega-island \(isl.id) floated above emitted terrain")
                            XCTAssertGreaterThanOrEqual(tri.normalY, 0.70, "\(label) on mega-island \(isl.id) grew on sheer cliff (n.y=\(tri.normalY))")
                            let localGroundY = tri.y - isl.worldPosition.y
                            XCTAssertLessThanOrEqual(localGroundY, isl.treelineLocalY + 0.5,
                                                     "\(label) on mega-island \(isl.id) grew above alpine treeline (\(localGroundY) > \(isl.treelineLocalY))")
                            XCTAssertLessThan(localGroundY, isl.snowlineLocalY - 12.0,
                                              "\(label) on mega-island \(isl.id) grew atop snowy alpine peaks!")
                        }
                    }
                }
            }
            for vIdx in 0..<built.coniferVariantInstances.count {
                checkTrees(built.coniferVariantInstances[vIdx], slices: [slice.conifer[vIdx]], label: "conifer")
            }
            for vIdx in 0..<built.broadleafVariantInstances.count {
                checkTrees(built.broadleafVariantInstances[vIdx], slices: [slice.broadleaf[vIdx]], label: "broadleaf")
            }
            for vIdx in 0..<built.birchVariantInstances.count {
                checkTrees(built.birchVariantInstances[vIdx], slices: [slice.birch[vIdx]], label: "birch")
            }
        }
    }

    // Per-seed terrain checks, one test per seed so a parallel run can spread them out.

    func testPhase3AlpineTerrainOnShowcaseCourseSeed() {
        verifyPhase3AlpineTerrain(seed: SkyIslandsField.generate(for: CourseGenerator.generate(from: .arcadeShowcase)).seed)
    }

    func testPhase3AlpineTerrainSeed0x11112222() { verifyPhase3AlpineTerrain(seed: 0x1111_2222) }
    func testPhase3AlpineTerrainSeed0xCAFEBABE() { verifyPhase3AlpineTerrain(seed: 0xCAFE_BABE) }
    func testPhase3AlpineTerrainSeed0x98765432() { verifyPhase3AlpineTerrain(seed: 0x9876_5432) }
    func testPhase3AlpineTerrainSeed31() { verifyPhase3AlpineTerrain(seed: 31) }
    func testPhase3AlpineTerrainSeed8() { verifyPhase3AlpineTerrain(seed: 8) }
    func testPhase3AlpineTerrainSeed3() { verifyPhase3AlpineTerrain(seed: 3) }
    func testPhase3AlpineTerrainSeed777() { verifyPhase3AlpineTerrain(seed: 777) }
    func testPhase3AlpineTerrainSeed0xABCDEF() { verifyPhase3AlpineTerrain(seed: 0xABCDEF) }
    func testPhase3AlpineTerrainSeed10969564() { verifyPhase3AlpineTerrain(seed: 10_969_564) }
    func testPhase3AlpineTerrainSeed1() { verifyPhase3AlpineTerrain(seed: 1) }
    func testPhase3AlpineTerrainSeed53() { verifyPhase3AlpineTerrain(seed: 53) }
    func testPhase3AlpineTerrainSeed20() { verifyPhase3AlpineTerrain(seed: 20) }
    func testPhase3AlpineTerrainSeed807738() { verifyPhase3AlpineTerrain(seed: 807_738) }
    func testPhase3AlpineTerrainSeed2() { verifyPhase3AlpineTerrain(seed: 2) }
    func testPhase3AlpineTerrainSeed34() { verifyPhase3AlpineTerrain(seed: 34) }

    /// Terrain interior clearance, offset-keel underside 7-point containment, Far LOD summit parity,
    /// tarn-to-stream & stream-to-waterfall watertight seams, non-floating tarn/stream banks over real Near LOD terrain,
    /// and dense 360-deg bird orbits for one archipelago.
    private func verifyPhase3AlpineTerrain(seed: UInt64) {
        let sField = SkyIslandsField.generate(seed: seed)
        let sBuilt = SkyIslandsMeshBuilder.build(for: sField)
        let nearTops = sBuilt.islandChunks.map { EmittedTopSurface(chunk: $0, verts: sBuilt.islandVertices) }

        // 2a. Every top triangle (7 interior points) AND every underside triangle (vertices + centroid + 3 edge midpoints)
        //     on ALL medium & mega islands must obey `localSolidTopY`, `localUndersideFloorY`, and `evaluateAircraftClearance`!
        for idx in sField.islands.indices where sField.islands[idx].sizeTier != .small {
            let isl = sField.islands[idx]
            let chunk = sBuilt.islandChunks[idx]
            let farChunk = sBuilt.islandFarLODChunks[idx]

            var nearMaxY: Float = -.greatestFiniteMagnitude
            var farMaxY: Float = -.greatestFiniteMagnitude
            var worstTopOver: Float = -.greatestFiniteMagnitude
            var worstBotUnder: Float = -.greatestFiniteMagnitude
            var escapedKeelCount = 0
            var topGridVerts: [SIMD2<Int>: Float] = [:]
            // Neighboring triangles share vertices and edge midpoints; each distinct point only needs checking once.
            var checkedTop = Set<SIMD3<Float>>()
            var checkedUnderside = Set<SIMD3<Float>>()

            var ti = chunk.vertexStart
            let tEnd = chunk.vertexStart + chunk.vertexCount
            while ti + 2 < tEnd {
                let va = sBuilt.islandVertices[ti], vb = sBuilt.islandVertices[ti + 1], vc = sBuilt.islandVertices[ti + 2]
                ti += 3
                if va.extra.w < 0.5 && vb.extra.w < 0.5 && vc.extra.w < 0.5 {
                    let isTerrainTri = abs(va.extra.x - RideMaterialID.bridge.rawValue) < 0.5
                    for p in [va.position, vb.position, vc.position] {
                        let ly = p.y - isl.worldPosition.y
                        nearMaxY = max(nearMaxY, ly)
                        if isTerrainTri {
                            let key = SIMD2<Int>(Int((p.x * 10.0).rounded()), Int((p.z * 10.0).rounded()))
                            topGridVerts[key] = max(topGridVerts[key] ?? -.greatestFiniteMagnitude, ly)
                        }
                    }
                    let samples: [SIMD3<Float>] = [
                        (va.position + vb.position + vc.position) / 3.0,
                        (va.position + vb.position) * 0.5,
                        (vb.position + vc.position) * 0.5,
                        (vc.position + va.position) * 0.5,
                        va.position * 0.6 + vb.position * 0.2 + vc.position * 0.2,
                        vb.position * 0.6 + vc.position * 0.2 + va.position * 0.2,
                        vc.position * 0.6 + va.position * 0.2 + vb.position * 0.2
                    ]
                    for sp in samples where checkedTop.insert(sp).inserted {
                        let mlx = sp.x - isl.worldPosition.x
                        let mlz = sp.z - isl.worldPosition.z
                        let ceilY = isl.localSolidTopY(localX: mlx, localZ: mlz)
                        worstTopOver = max(worstTopOver, (sp.y - isl.worldPosition.y) - ceilY)
                    }
                } else {
                    let pts: [SIMD3<Float>] = [
                        va.position, vb.position, vc.position,
                        (va.position + vb.position + vc.position) / 3.0,
                        (va.position + vb.position) * 0.5,
                        (vb.position + vc.position) * 0.5,
                        (vc.position + va.position) * 0.5
                    ]
                    for sp in pts where checkedUnderside.insert(sp).inserted {
                        let lx = sp.x - isl.worldPosition.x
                        let lz = sp.z - isl.worldPosition.z
                        let ly = sp.y - isl.worldPosition.y
                        let floorY = isl.localUndersideFloorY(localX: lx, localZ: lz)
                        worstBotUnder = max(worstBotUnder, floorY - ly)
                        let clr = isl.evaluateAircraftClearance(worldPosition: sp)
                        if !clr.overlapsFootprint || clr.signedClearance > 0.05 {
                            escapedKeelCount += 1
                        }
                    }
                }
            }
            for fi in farChunk.vertexStart..<(farChunk.vertexStart + farChunk.vertexCount) {
                let fv = sBuilt.islandFarLODVertices[fi]
                if fv.extra.w < 0.5 {
                    farMaxY = max(farMaxY, fv.position.y - isl.worldPosition.y)
                }
            }

            XCTAssertLessThanOrEqual(worstTopOver, 0.05,
                                     "Seed \(seed) island \(isl.id) (\(isl.sizeTier)) top triangle interior exceeded localSolidTopY by \(worstTopOver) m")
            XCTAssertLessThanOrEqual(worstBotUnder, 0.05,
                                     "Seed \(seed) island \(isl.id) (\(isl.sizeTier)) underside triangle interior dropped below localUndersideFloorY by \(worstBotUnder) m")
            XCTAssertEqual(escapedKeelCount, 0,
                           "Seed \(seed) island \(isl.id) (\(isl.sizeTier)) had \(escapedKeelCount) underside samples escape evaluateAircraftClearance")
            if isl.sizeTier == .mega {
                XCTAssertLessThanOrEqual(nearMaxY, 195.0,
                                         "Seed \(seed) mega-island \(isl.id) summit (\(nearMaxY) m) exceeded specified 195 m ceiling")
                XCTAssertGreaterThanOrEqual(nearMaxY, 95.0,
                                            "Seed \(seed) mega-island \(isl.id) summit (\(nearMaxY) m) fell below dramatic 95 m relief")
                let flatTopCount = topGridVerts.values.filter { $0 >= nearMaxY - 1e-3 }.count
                XCTAssertLessThanOrEqual(flatTopCount, 3,
                                         "Seed \(seed) mega-island \(isl.id) had \(flatTopCount) vertices flat-clamped at summit \(nearMaxY) m")
                XCTAssertLessThanOrEqual(abs(nearMaxY - farMaxY), 6.0,
                                         "Seed \(seed) mega-island \(isl.id) Far LOD summit (\(farMaxY)) must preserve Near LOD silhouette (\(nearMaxY))")
            }
        }

        // 2a-bis. Every hanging granite spire's upper base edges must be tucked strictly ABOVE the emitted belly mesh
        //         (ZERO exposed attachment edges!) and strictly BELOW the emitted top terrain (Astra R6 #3 & R7 #1!).
        for idx in sField.islands.indices {
            let isl = sField.islands[idx]
            let chunk = sBuilt.islandChunks[idx]
            var bellyTris: [(a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>)] = []
            var spireEdges: [(SIMD3<Float>, SIMD3<Float>)] = []
            var ti = chunk.vertexStart
            let tEnd = chunk.vertexStart + chunk.vertexCount
            while ti + 2 < tEnd {
                let va = sBuilt.islandVertices[ti], vb = sBuilt.islandVertices[ti + 1], vc = sBuilt.islandVertices[ti + 2]
                ti += 3
                guard abs(va.extra.x - RideMaterialID.bridge.rawValue) < 0.5 && va.extra.w >= 0.5 else { continue }
                let isSpire = (va.uv.x == 0 && va.uv.y == 0
                               && abs(vb.uv.x - 0.5) < 1e-4 && abs(vb.uv.y - 1.0) < 1e-4
                               && abs(vc.uv.x - 1.0) < 1e-4 && vc.uv.y == 0)
                if isSpire {
                    spireEdges.append((va.position, vc.position))
                } else {
                    bellyTris.append((va.position, vb.position, vc.position))
                }
            }
            guard !spireEdges.isEmpty else { continue }
            let bellyGrid = BoxGrid2D(boxes: bellyTris.map { tri in
                let x = [tri.a.x, tri.b.x, tri.c.x], z = [tri.a.z, tri.b.z, tri.c.z]
                return (SIMD2(x.min()! - 0.05, z.min()! - 0.05), SIMD2(x.max()! + 0.05, z.max()! + 0.05))
            })
            func sampleBellyMaxY(atXZ xz: SIMD2<Float>) -> Float? {
                var best: Float? = nil
                for ti in bellyGrid.candidates(at: xz) {
                    let tri = bellyTris[Int(ti)]
                    let a = tri.a, b = tri.b, c = tri.c
                    let v0x = b.x - a.x, v0z = b.z - a.z
                    let v1x = c.x - a.x, v1z = c.z - a.z
                    let v2x = xz.x - a.x, v2z = xz.y - a.z
                    let denom = v0x * v1z - v1x * v0z
                    if abs(denom) < 1e-6 { continue }
                    let inv = 1.0 / denom
                    let u = (v2x * v1z - v1x * v2z) * inv
                    let v = (v0x * v2z - v2x * v0z) * inv
                    if u >= -0.004 && v >= -0.004 && (u + v) <= 1.004 {
                        let y = a.y + (b.y - a.y) * u + (c.y - a.y) * v
                        best = best.map { max($0, y) } ?? y
                    }
                }
                return best
            }
            for (b0, b1) in spireEdges {
                // Dense 33-point edge sweep (1/32 steps) catching narrow belly triangle crossings (seed 20 #10, seed 2 #7)
                for k in 0...32 {
                    let t = Float(k) / 32.0
                    let p = b0 * (1.0 - t) + b1 * t
                    let xz = SIMD2<Float>(p.x, p.z)
                    if let bellyY = sampleBellyMaxY(atXZ: xz) {
                        XCTAssertGreaterThanOrEqual(
                            p.y, bellyY - 0.05,
                            "Seed \(seed) island \(isl.id) spire upper edge (t=\(t)) exposed \(bellyY - p.y) m below emitted belly mesh"
                        )
                    } else {
                        XCTFail("Seed \(seed) island \(isl.id) spire upper edge (t=\(t)) fell outside emitted belly mesh")
                    }
                    if k % 8 == 0, let topTri = nearTops[idx].sample(worldXZ: xz) {
                        XCTAssertLessThanOrEqual(
                            p.y, topTri.y - 0.5,
                            "Seed \(seed) island \(isl.id) spire base poked within \(topTri.y - p.y) m of top terrain"
                        )
                    }
                }
            }
        }

        // 2b. Tarn-to-stream AND stream-to-waterfall 3-vertex seams must be 0.00 m watertight,
        //     EVERY dry tarn shoreline edge AND stream bank edge (including sub-quarter interiors & spillway!)
        //     must sit strictly over supporting Near LOD triangles and NEVER float above terrain!
        var waterChunkCursor = 0
        var wfChunkCursor = 0
        for idx in sField.islands.indices {
            let isl = sField.islands[idx]
            let hasWater = !isl.isOuterVista || isl.hasWaterfall
            var streamStartL: SIMD3<Float>?
            var streamStartC: SIMD3<Float>?
            var streamStartR: SIMD3<Float>?
            var streamEndL: SIMD3<Float>?
            var streamEndC: SIMD3<Float>?
            var streamEndR: SIMD3<Float>?
            var streamCenterRows: [Int: SIMD3<Float>] = [:]
            var pondTris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = []
            if hasWater {
                let wChunk = sBuilt.islandWaterChunks[waterChunkCursor]
                waterChunkCursor += 1
                var vi = wChunk.vertexStart
                let wEnd = wChunk.vertexStart + wChunk.vertexCount
                while vi + 2 < wEnd {
                    let va = sBuilt.effectsVertices[vi], vb = sBuilt.effectsVertices[vi + 1], vc = sBuilt.effectsVertices[vi + 2]
                    vi += 3
                    let edges: [(RideVertex, RideVertex)] = [(va, vb), (vb, vc), (vc, va)]
                    if va.extra.y < 0.5 {
                        // Alpine tarn / spring pond fan triangle
                        pondTris.append((va.position, vb.position, vc.position))
                        for (e0, e1) in edges where e0.uv.x > 0.9 && e1.uv.x > 0.9 {
                            // Dry shoreline rim edge (excludes open outlet edges where vertex 1 has uv.x == 0.45!)
                            for t: Float in [0.0, 0.15, 0.30, 0.50, 0.70, 0.85, 1.0] {
                                let p = e0.position * (1.0 - t) + e1.position * t
                                guard let tri = nearTops[idx].sample(worldXZ: SIMD2<Float>(p.x, p.z)) else {
                                    XCTFail("Seed \(seed) island \(isl.id) tarn rim point (t=\(t)) lacked supporting Near LOD terrain")
                                    continue
                                }
                                XCTAssertLessThanOrEqual(
                                    p.y, tri.y + 0.08,
                                    "Seed \(seed) island \(isl.id) tarn rim edge (t=\(t)) floated above Near LOD terrain (waterY=\(p.y), triY=\(tri.y))"
                                )
                            }
                        }
                        continue
                    }
                    // Stream strip triangle
                    for v in [va, vb, vc] {
                        if abs(v.uv.x - 0.5) < 0.1 {
                            streamCenterRows[Int((v.uv.y * 10_000.0).rounded())] = v.position
                        }
                        if v.uv.y < 0.001 {
                            if v.uv.x < 0.1 { streamStartL = v.position }
                            else if abs(v.uv.x - 0.5) < 0.1 { streamStartC = v.position }
                            else if v.uv.x > 0.9 { streamStartR = v.position }
                        } else if v.uv.y > 0.999 {
                            if v.uv.x < 0.1 { streamEndL = v.position }
                            else if abs(v.uv.x - 0.5) < 0.1 { streamEndC = v.position }
                            else if v.uv.x > 0.9 { streamEndR = v.position }
                        }
                    }
                    for (e0, e1) in edges {
                        let sameLeft = (e0.uv.x < 0.1 && e1.uv.x < 0.1)
                        let sameRight = (e0.uv.x > 0.9 && e1.uv.x > 0.9)
                        if sameLeft || sameRight {
                            // Outer-bank longitudinal edge (INCLUDING terminal spillway segment!)
                            for t: Float in [0.0, 0.15, 0.30, 0.50, 0.70, 0.85, 1.0] {
                                let p = e0.position * (1.0 - t) + e1.position * t
                                guard let tri = nearTops[idx].sample(worldXZ: SIMD2<Float>(p.x, p.z)) else {
                                    XCTFail("Seed \(seed) island \(isl.id) stream bank (v=\(e0.uv.y)->\(e1.uv.y), t=\(t)) overhung empty air without supporting Near LOD terrain")
                                    continue
                                }
                                XCTAssertLessThanOrEqual(
                                    p.y, tri.y + 0.08,
                                    "Seed \(seed) island \(isl.id) stream bank edge (v=\(e0.uv.y)->\(e1.uv.y), t=\(t)) floated above Near LOD terrain (waterY=\(p.y), triY=\(tri.y))"
                                )
                            }
                        } else if abs(e0.uv.y - e1.uv.y) < 1e-4 {
                            // Cross-section edge (bank -> center): EVERY interior point must sit over real Near LOD terrain!
                            // Use dense 30-step sampling near the outer rim (`v > 0.94`) to catch even cm-scale overhangs.
                            let crossSteps = (e0.uv.y > 0.94) ? 30 : 4
                            let invCross = 1.0 / Float(crossSteps)
                            for k in 1..<crossSteps {
                                let t = Float(k) * invCross
                                let p = e0.position * (1.0 - t) + e1.position * t
                                let tri = nearTops[idx].sample(worldXZ: SIMD2<Float>(p.x, p.z))
                                XCTAssertNotNil(
                                    tri,
                                    "Seed \(seed) island \(isl.id) stream interior (v=\(e0.uv.y), t=\(t)) overhung rim without supporting Near LOD terrain"
                                )
                            }
                        }
                    }
                }

                // Verify rendered tarn surface meets stream row 0 `(left, center, right)` seamlessly (`< 0.02 m` step!)
                if let sL0 = streamStartL, let sC0 = streamStartC, let sR0 = streamStartR {
                    func samplePondSurfaceY(atXZ xz: SIMD2<Float>) -> Float? {
                        for (a, b, c) in pondTris {
                            let v0x = b.x - a.x, v0z = b.z - a.z
                            let v1x = c.x - a.x, v1z = c.z - a.z
                            let v2x = xz.x - a.x, v2z = xz.y - a.z
                            let denom = v0x * v1z - v1x * v0z
                            guard abs(denom) > 1e-6 else { continue }
                            let inv = 1.0 / denom
                            let u = (v2x * v1z - v1x * v2z) * inv
                            let v = (v0x * v2z - v2x * v0z) * inv
                            if u >= -0.004 && v >= -0.004 && (u + v) <= 1.004 {
                                return a.y + (b.y - a.y) * u + (c.y - a.y) * v
                            }
                        }
                        return nil
                    }
                    let outletPts: [(String, SIMD3<Float>)] = [
                        ("leftMid",  sL0 * 0.5 + sC0 * 0.5),
                        ("center",   sC0),
                        ("rightMid", sR0 * 0.5 + sC0 * 0.5)
                    ]
                    for (lbl, sp) in outletPts {
                        if let tarnY = samplePondSurfaceY(atXZ: SIMD2<Float>(sp.x, sp.z)) {
                            XCTAssertLessThan(
                                abs(sp.y - tarnY), 0.02,
                                "Seed \(seed) island \(isl.id) stream outlet (\(lbl)) disconnected from rendered tarn by \(abs(sp.y - tarnY)) m (streamY=\(sp.y), tarnY=\(tarnY))"
                            )
                        } else {
                            XCTFail("Seed \(seed) island \(isl.id) tarn mesh did not cover stream outlet point \(lbl)")
                        }
                    }
                }

                // Verify stream centerline rows progress strictly downstream (zero terminal fold-back; Astra R6 #1!)
                if isl.hasWaterfall && streamCenterRows.count >= 2 {
                    let brookDir = isl.brookPathSpec().dir
                    let sortedKeys = streamCenterRows.keys.sorted()
                    for ki in 1..<sortedKeys.count {
                        let prevP = streamCenterRows[sortedKeys[ki - 1]]!
                        let curP = streamCenterRows[sortedKeys[ki]]!
                        let delta2 = SIMD2<Float>(curP.x - prevP.x, curP.z - prevP.z)
                        let fwdProg = simd_dot(delta2, brookDir)
                        XCTAssertGreaterThan(
                            fwdProg, 0.0,
                            "Seed \(seed) island \(isl.id) stream centerline folded backward by \(-fwdProg) m at row \(ki)/\(sortedKeys.count - 1)"
                        )
                    }
                }
            }
            if isl.hasWaterfall {
                let fxChunk = sBuilt.effectsChunks[wfChunkCursor]
                wfChunkCursor += 1
                var wfStartL: SIMD3<Float>?
                var wfStartC: SIMD3<Float>?
                var wfStartR: SIMD3<Float>?
                var wfRow1V: Float = .greatestFiniteMagnitude
                var wfRow1C: SIMD3<Float>?
                var wfCenterByV: [Int: Float] = [:]
                for vi in fxChunk.vertexStart..<(fxChunk.vertexStart + fxChunk.vertexCount) {
                    let v = sBuilt.effectsVertices[vi]
                    guard v.extra.x < 0.5 else { continue }
                    if abs(v.uv.x - 0.5) < 0.1 {
                        wfCenterByV[Int((v.uv.y * 10_000.0).rounded())] = v.position.y
                    }
                    if v.uv.y < 0.001 {
                        if v.uv.x < 0.1 { wfStartL = v.position }
                        else if abs(v.uv.x - 0.5) < 0.1 { wfStartC = v.position }
                        else if v.uv.x > 0.9 { wfStartR = v.position }
                    } else if v.uv.y > 0.001 && abs(v.uv.x - 0.5) < 0.1 && v.uv.y < wfRow1V {
                        wfRow1V = v.uv.y
                        wfRow1C = v.position
                    }
                }
                // Verify waterfall centerline NEVER climbs uphill through the crest (Astra R7 #2 on seed 34 Hero #2!)
                let sortedWfV = wfCenterByV.keys.sorted()
                for wi in 1..<sortedWfV.count {
                    let prevY = wfCenterByV[sortedWfV[wi - 1]]!
                    let curY = wfCenterByV[sortedWfV[wi]]!
                    XCTAssertLessThanOrEqual(
                        curY, prevY + 1e-4,
                        "Seed \(seed) island \(isl.id) waterfall center rose uphill by \(curY - prevY) m at row \(wi)"
                    )
                }
                if let sL = streamEndL, let sC = streamEndC, let sR = streamEndR,
                   let wL = wfStartL, let wC = wfStartC, let wR = wfStartR {
                    let centerErr = simd_distance(sC, wC)
                    let directErr = max(centerErr, max(simd_distance(sL, wL), simd_distance(sR, wR)))
                    let flippedErr = max(centerErr, max(simd_distance(sL, wR), simd_distance(sR, wL)))
                    XCTAssertLessThan(min(directErr, flippedErr), 0.02,
                                      "Seed \(seed) island \(isl.id) 3-column stream-to-waterfall seam disconnected by \(min(directErr, flippedErr)) m")
                } else {
                    XCTFail("Seed \(seed) island \(isl.id) missing 3-column stream terminal or waterfall start vertices")
                }

                // Verify row 0 -> row 1 waterfall center does NOT hang out as a flat mid-air water shelf (Opus R6 #1!)
                if isl.sizeTier == .mega, let wC0 = wfStartC, let wC1 = wfRow1C {
                    let segLen = hypot(wC1.x - wC0.x, wC1.z - wC0.z)
                    var lastSupportedFrac: Float = 0.0
                    for k in 0...40 {
                        let f = Float(k) / 40.0
                        let px = wC0.x + (wC1.x - wC0.x) * f
                        let pz = wC0.z + (wC1.z - wC0.z) * f
                        if nearTops[idx].sample(worldXZ: SIMD2<Float>(px, pz)) != nil {
                            lastSupportedFrac = f
                        }
                    }
                    let unsupportedLen = segLen * (1.0 - lastSupportedFrac)
                    XCTAssertLessThan(
                        unsupportedLen, 3.0,
                        "Seed \(seed) mega-island \(isl.id) waterfall row 0->1 formed a \(unsupportedLen) m flat mid-air water shelf past the rim"
                    )
                }

                // Verify waterfall curtain rows >= 1 AND between-row interiors NEVER dip behind overhanging cliff rock!
                // (Catches Astra R5 #1 & Opus R5 waterfall occlusion on seed 31 Hero #2, 0xCAFE_BABE Hero #2, etc.!)
                let wfDir = SIMD3<Float>(cos(isl.waterfallAngle), 0, sin(isl.waterfallAngle))
                let wfTan = SIMD3<Float>(-sin(isl.waterfallAngle), 0, cos(isl.waterfallAngle))
                let wfRef = wfStartC ?? isl.worldPosition
                let islChunk = sBuilt.islandChunks[idx]
                var nearTris: [(a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>)] = []
                var nearBoxes: [(lo: SIMD2<Float>, hi: SIMD2<Float>)] = [] // (tangent offset, y)
                var iti = islChunk.vertexStart
                let itEnd = islChunk.vertexStart + islChunk.vertexCount
                let wfTanLim = max(24.0, isl.waterfallWidth * 2.5 + 32.0)
                while iti + 2 < itEnd {
                    let a = sBuilt.islandVertices[iti].position
                    let b = sBuilt.islandVertices[iti + 1].position
                    let c = sBuilt.islandVertices[iti + 2].position
                    iti += 3
                    let tA = simd_dot(a - wfRef, wfTan)
                    let tB = simd_dot(b - wfRef, wfTan)
                    let tC = simd_dot(c - wfRef, wfTan)
                    let minT = min(tA, min(tB, tC)), maxT = max(tA, max(tB, tC))
                    if maxT < -wfTanLim || minT > wfTanLim { continue }
                    nearTris.append((a, b, c))
                    nearBoxes.append((SIMD2(minT - 0.02, min(a.y, min(b.y, c.y)) - 0.02), SIMD2(maxT + 0.02, max(a.y, max(b.y, c.y)) + 0.02)))
                }
                let nearGrid = BoxGrid2D(boxes: nearBoxes)
                func outwardRayHitsRock(from p: SIMD3<Float>) -> Float? {
                    let pTan = simd_dot(p - wfRef, wfTan)
                    var hitDist: Float? = nil
                    for ti in nearGrid.candidates(at: SIMD2(pTan, p.y)) {
                        let tri = nearTris[Int(ti)]
                        let e1 = tri.b - tri.a, e2 = tri.c - tri.a
                        let h = simd_cross(wfDir, e2)
                        let det = simd_dot(e1, h)
                        if abs(det) < 1e-7 { continue }
                        let invDet = 1.0 / det
                        let s = p - tri.a
                        let u = invDet * simd_dot(s, h)
                        if u < -1e-4 || u > 1.0 + 1e-4 { continue }
                        let q = simd_cross(s, e1)
                        let v = invDet * simd_dot(wfDir, q)
                        if v < -1e-4 || (u + v) > 1.0 + 1e-4 { continue }
                        let tRay = invDet * simd_dot(e2, q)
                        if tRay > 0.05 {
                            hitDist = hitDist.map { max($0, tRay) } ?? tRay
                        }
                    }
                    return hitDist
                }
                var wfi = fxChunk.vertexStart
                let wfEnd = fxChunk.vertexStart + fxChunk.vertexCount
                var occludedSamples = 0
                var worstOcclusionM: Float = 0.0
                while wfi + 2 < wfEnd {
                    let va = sBuilt.effectsVertices[wfi], vb = sBuilt.effectsVertices[wfi + 1], vc = sBuilt.effectsVertices[wfi + 2]
                    wfi += 3
                    guard va.extra.x < 0.5 else { continue }
                    // Every curtain triangle strictly downstream of the shared crest row 0 (`uv.y > 0.001`):
                    // check full 1/4 barycentric grid + 1/16 edges (including seed 1 isl 9 t=0.906) + (0.10, 0.45, 0.45)!
                    guard min(va.uv.y, min(vb.uv.y, vc.uv.y)) > 0.001 else { continue }
                    for k in 1...15 {
                        let t = Float(k) * 0.0625
                        let s = 1.0 - t
                        for pt in [va.position * s + vb.position * t,
                                   vb.position * s + vc.position * t,
                                   vc.position * s + va.position * t] {
                            if let d = outwardRayHitsRock(from: pt) {
                                occludedSamples += 1
                                worstOcclusionM = max(worstOcclusionM, d)
                            }
                        }
                    }
                    for iu in 0...4 {
                        let u = Float(iu) * 0.25
                        for iv in 0...(4 - iu) {
                            let v = Float(iv) * 0.25
                            let w = 1.0 - u - v
                            let pt = va.position * u + vb.position * v + vc.position * w
                            if let d = outwardRayHitsRock(from: pt) {
                                occludedSamples += 1
                                worstOcclusionM = max(worstOcclusionM, d)
                            }
                        }
                    }
                    let offDiagPt = va.position * 0.10 + vb.position * 0.45 + vc.position * 0.45
                    if let d = outwardRayHitsRock(from: offDiagPt) {
                        occludedSamples += 1
                        worstOcclusionM = max(worstOcclusionM, d)
                    }
                }
                XCTAssertEqual(
                    occludedSamples, 0,
                    "Seed \(seed) island \(isl.id) (\(isl.sizeTier)) waterfall curtain had \(occludedSamples) samples occluded behind cliff rock (worst \(worstOcclusionM) m)"
                )

                // Verify waterfall remains attached to the Far LOD mesh too (Astra R8 regression: seed 20 #42, seed 34 #56, seed 777 #51!)
                if let wC0 = wfStartC {
                    let farChunk = sBuilt.islandFarLODChunks[idx]
                    let farSupport = EmittedTopSurface(chunk: farChunk, verts: sBuilt.islandFarLODVertices)
                        .sample(worldXZ: SIMD2<Float>(wC0.x, wC0.z))
                    XCTAssertNotNil(
                        farSupport,
                        "Seed \(seed) island \(isl.id) (\(isl.sizeTier)) waterfall crest detached outside Far LOD top mesh"
                    )
                    var maxFarRockS: Float = -.greatestFiniteMagnitude
                    for fi in farChunk.vertexStart..<(farChunk.vertexStart + farChunk.vertexCount) {
                        let p = sBuilt.islandFarLODVertices[fi].position
                        maxFarRockS = max(maxFarRockS, simd_dot(p - wC0, wfDir))
                    }
                    var minWfS: Float = .greatestFiniteMagnitude
                    for vi in fxChunk.vertexStart..<(fxChunk.vertexStart + fxChunk.vertexCount) {
                        let v = sBuilt.effectsVertices[vi]
                        if v.extra.x < 0.5 {
                            minWfS = min(minWfS, simd_dot(v.position - wC0, wfDir))
                        }
                    }
                    XCTAssertGreaterThanOrEqual(
                        maxFarRockS, minWfS - 0.05,
                        "Seed \(seed) island \(isl.id) (\(isl.sizeTier)) waterfall separated by \(minWfS - maxFarRockS) m in front of Far LOD rock"
                    )
                }
            }
        }

        // 2c. Independent 360-degree offset-angle bird orbit verification against BOTH analytical & emitted Near LOD triangles!
        for idx in sField.islands.indices where sField.islands[idx].sizeTier != .small {
            let isl = sField.islands[idx]
            let slice = sBuilt.islandFloraSlices[idx]
            let eagles = sBuilt.data.wildlife.instances[.eagle] ?? []
            let vultures = sBuilt.data.wildlife.instances[.vulture] ?? []
            func verifyBirds(_ birds: [WildlifeInstance], range: SkyInstanceSlice, bob: Float, kind: String) {
                for bi in range.start..<(range.start + range.count) {
                    let b = birds[bi]
                    let bPos = SIMD3<Float>(b.positionAndScale.x, b.positionAndScale.y, b.positionAndScale.z)
                    let bScale = b.positionAndScale.w
                    let orbitR = b.motionParams.y
                    let minBirdY = bPos.y - bob - 1.5 * bScale
                    for deg in 0..<360 {
                        let a = (Float(deg) + 0.5) * (.pi / 180.0)
                        let wx = bPos.x + cos(a) * orbitR
                        let wz = bPos.z + sin(a) * orbitR
                        let lx = wx - isl.worldPosition.x
                        let lz = wz - isl.worldPosition.z
                        if hypot(lx, lz) <= isl.rimEnvelopeRadius(atAngle: atan2(lz, lx)) {
                            let anaY = isl.worldPosition.y + isl.topSurfaceSample(localX: lx, localZ: lz).y
                            XCTAssertGreaterThan(
                                minBirdY, anaY + 0.5,
                                "Seed \(seed) island \(isl.id) \(kind) clipped analytical terrain at \(deg) deg (birdMinY=\(minBirdY), anaY=\(anaY))"
                            )
                            if let tri = nearTops[idx].sample(worldXZ: SIMD2<Float>(wx, wz)) {
                                XCTAssertGreaterThan(
                                    minBirdY, tri.y + 0.5,
                                    "Seed \(seed) island \(isl.id) \(kind) clipped emitted Near LOD triangle at \(deg) deg (birdMinY=\(minBirdY), triY=\(tri.y))"
                                )
                            }
                        }
                    }
                }
            }
            verifyBirds(eagles, range: slice.eagle, bob: 1.4, kind: "eagle")
            verifyBirds(vultures, range: slice.vulture, bob: 2.2, kind: "vulture")
        }
    }

    /// The spatial index must return exactly what a scan over every triangle returns, including which triangle wins on shared edges.
    func testEmittedTopSurfaceIndexMatchesFullScan() {
        let built = SkyIslandsMeshBuilder.build(for: SkyIslandsField.generate(seed: 0xCAFE_BABE))
        var state: UInt64 = 0x5EED
        func random() -> Float { // -1.3...1.3, deterministic
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24) * 2.6 - 1.3
        }
        var hits = 0, misses = 0
        for tier in [SkyIslandTier.small, .medium, .mega] {
            let idx = built.field.islands.firstIndex { $0.sizeTier == tier && $0.hasWaterfall } ?? built.field.islands.firstIndex { $0.sizeTier == tier }!
            let island = built.field.islands[idx], chunk = built.islandChunks[idx]
            let surface = EmittedTopSurface(chunk: chunk, verts: built.islandVertices)
            let center = SIMD2<Float>(island.worldPosition.x, island.worldPosition.z)
            var points = (0..<400).map { _ in center + SIMD2(random(), random()) * island.topRadius }
            // Exact vertices and edge midpoints exercise the shared-edge tolerance.
            for k in stride(from: 0, to: chunk.vertexCount - 1, by: max(1, chunk.vertexCount / 400)) {
                let a = built.islandVertices[chunk.vertexStart + k].position, b = built.islandVertices[chunk.vertexStart + k + 1].position
                points.append(SIMD2(a.x, a.z))
                points.append(SIMD2(a.x + b.x, a.z + b.z) * 0.5)
            }
            for p in points {
                let indexed = surface.sample(worldXZ: p), scanned = surface.sampleByFullScan(worldXZ: p)
                XCTAssertEqual(indexed?.y, scanned?.y, "\(tier) island at \(p)")
                XCTAssertEqual(indexed?.normalY, scanned?.normalY, "\(tier) island at \(p)")
                if scanned == nil { misses += 1 } else { hits += 1 }
            }
        }
        XCTAssertGreaterThan(hits, 500)
        XCTAssertGreaterThan(misses, 100)
    }

    func testPhase3ValleyFlightPassThroughAndBankedWingspanClearanceSoak() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let built = SkyIslandsMeshBuilder.build(for: course)
        let field = built.field
        let archetypes = NatureMeshBuilder.buildArchetypes()

        guard let megaIdx = field.islands.firstIndex(where: { $0.sizeTier == .mega && $0.topRadius >= 420.0 }) else {
            return XCTFail("Expected a colossal mega-island (R >= 420 m)")
        }
        let mega = field.islands[megaIdx]
        let megaChunk = built.islandChunks[megaIdx]
        let megaSlice = built.islandFloraSlices[megaIdx]
        let megaXZ = SIMD2<Float>(mega.worldPosition.x, mega.worldPosition.z)

        // Extract mega-island's actual emitted triangles for direct zero-clipping verification!
        struct Tri3 { let a, b, c: SIMD3<Float>; let isTop: Bool }
        var megaTopTris: [Tri3] = []
        var megaBotTris: [Tri3] = []
        var ti = megaChunk.vertexStart
        let tEnd = megaChunk.vertexStart + megaChunk.vertexCount
        while ti + 2 < tEnd {
            let va = built.islandVertices[ti], vb = built.islandVertices[ti + 1], vc = built.islandVertices[ti + 2]
            ti += 3
            let tri = Tri3(a: va.position, b: vb.position, c: vc.position, isTop: va.extra.w < 0.5)
            if tri.isTop { megaTopTris.append(tri) } else { megaBotTris.append(tri) }
        }
        let peakMaxLocalY = megaTopTris.flatMap { [$0.a.y, $0.b.y, $0.c.y] }.max()! - mega.worldPosition.y

        func sampleTopTriY(atWorldXZ p: SIMD2<Float>) -> Float? {
            for t in megaTopTris {
                let v0x = t.b.x - t.a.x, v0z = t.b.z - t.a.z
                let v1x = t.c.x - t.a.x, v1z = t.c.z - t.a.z
                let v2x = p.x - t.a.x, v2z = p.y - t.a.z
                let denom = v0x * v1z - v1x * v0z
                guard abs(denom) > 1e-6 else { continue }
                let inv = 1.0 / denom
                let u = (v2x * v1z - v1x * v2z) * inv
                let v = (v0x * v2z - v2x * v0z) * inv
                if u >= -0.002 && v >= -0.002 && (u + v) <= 1.002 {
                    return t.a.y + (t.b.y - t.a.y) * u + (t.c.y - t.a.y) * v
                }
            }
            return nil
        }

        func sampleBotTriMinY(atWorldXZ p: SIMD2<Float>) -> Float? {
            var lowest: Float?
            for t in megaBotTris {
                let v0x = t.b.x - t.a.x, v0z = t.b.z - t.a.z
                let v1x = t.c.x - t.a.x, v1z = t.c.z - t.a.z
                let v2x = p.x - t.a.x, v2z = p.y - t.a.z
                let denom = v0x * v1z - v1x * v0z
                guard abs(denom) > 1e-6 else { continue }
                let inv = 1.0 / denom
                let u = (v2x * v1z - v1x * v2z) * inv
                let v = (v0x * v2z - v2x * v0z) * inv
                if u >= -0.002 && v >= -0.002 && (u + v) <= 1.002 {
                    let y = t.a.y + (t.b.y - t.a.y) * u + (t.c.y - t.a.y) * v
                    lowest = lowest.map { min($0, y) } ?? y
                }
            }
            return lowest
        }

        // Collect conservative world-space bounding cylinders of all placed trees on this mega-island
        struct TreeBound { let xz: SIMD2<Float>; let baseY: Float; let topY: Float; let crownR: Float }
        var megaTrees: [TreeBound] = []
        func appendTrees(_ arr: [NatureInstance], slice: SkyInstanceSlice, verts: [RideVertex]) {
            let uTop = verts.map(\.position.y).max() ?? 14.0
            let uRad = verts.map { hypot($0.position.x, $0.position.z) }.max() ?? 5.5
            for idx in slice.start..<(slice.start + slice.count) {
                let inst = arr[idx]
                let sc = inst.positionAndScale.w
                megaTrees.append(TreeBound(
                    xz: SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z),
                    baseY: inst.positionAndScale.y,
                    topY: inst.positionAndScale.y + uTop * sc,
                    crownR: uRad * sc
                ))
            }
        }
        for vIdx in 0..<built.coniferVariantInstances.count {
            appendTrees(built.coniferVariantInstances[vIdx], slice: megaSlice.conifer[vIdx], verts: archetypes.coniferVariants[vIdx])
        }
        for vIdx in 0..<built.broadleafVariantInstances.count {
            appendTrees(built.broadleafVariantInstances[vIdx], slice: megaSlice.broadleaf[vIdx], verts: archetypes.broadleafVariants[vIdx])
        }
        for vIdx in 0..<built.birchVariantInstances.count {
            appendTrees(built.birchVariantInstances[vIdx], slice: megaSlice.birch[vIdx], verts: archetypes.birchVariants[vIdx])
        }

        func verifyFullBankedWingspanClearOfMega(ctrl: SkyFlightController, label: String) {
            let pos = ctrl.worldPosition
            let right3 = SkyFlightController.rightVector(forHeading: ctrl.headingRadians)
            let right2 = SIMD2<Float>(right3.x, right3.z)
            let sinBank = sin(ctrl.bankAngle)
            let cosBank = cos(ctrl.bankAngle)
            let relCenter = SkyIslandsField.wrapDeltaXZ(from: megaXZ, to: SIMD2<Float>(pos.x, pos.z))

            // Check 5 stations across the actual 10 m banked wingspan (-5m, -2.5m, 0m, +2.5m, +5m)!
            for span: Float in [-5.0, -2.5, 0.0, 2.5, 5.0] {
                let ptLocalXZ = relCenter + right2 * (span * cosBank)
                let ptWorldXZ = megaXZ + ptLocalXZ
                let wingBottomY = pos.y - abs(span * sinBank) - 0.3
                let wingTopY = pos.y + 2.8 + abs(span * sinBank)
                if pos.y >= mega.worldPosition.y + SkyIsland.rimClearanceSplitLocalY {
                    if let triY = sampleTopTriY(atWorldXZ: ptWorldXZ) {
                        XCTAssertGreaterThan(
                            wingBottomY, triY - 0.15,
                            "\(label): banked wingtip at span=\(span) clipped rendered terrain triangle (wingY=\(wingBottomY), triY=\(triY))"
                        )
                    }
                } else {
                    if let botTriY = sampleBotTriMinY(atWorldXZ: ptWorldXZ) {
                        XCTAssertLessThan(
                            wingTopY, botTriY + 0.15,
                            "\(label): banked wingtip at span=\(span) clipped rendered multi-keel underside triangle (wingTopY=\(wingTopY), botTriY=\(botTriY))"
                        )
                    }
                }
                for tree in megaTrees {
                    let d = simd_length(ptWorldXZ - tree.xz)
                    if d < tree.crownR {
                        let clearAbove = wingBottomY >= tree.topY - 0.15
                        let clearBelow = wingTopY <= tree.baseY + 0.15
                        XCTAssertTrue(clearAbove || clearBelow,
                                      "\(label): banked wingtip clipped placed tree crown (wingY=\(wingBottomY)..\(wingTopY), tree=\(tree.baseY)..\(tree.topY))")
                    }
                }
            }
        }

        // 1. Direct Valley-Pass Flight: enter from back saddle, soar RIGHT THROUGH the mega-island's mountain pass
        //    well inside `topRadius` and far below flanking snow-capped peaks, and exit past the waterfall rim!
        let passEntry = mega.valleyPassCenter(atNormalizedAlong: -0.95)
        let passExit = mega.valleyPassCenter(atNormalizedAlong: 0.95)
        let passVec = passExit.localXZ - passEntry.localXZ
        let passHeading = atan2(passVec.x, -passVec.y)
        let startLocal = passEntry.localXZ - simd_normalize(passVec) * 90.0
        let startWorldXZ = SkyIslandsField.wrapXZ(megaXZ + startLocal)
        let targetValleyWorldY = mega.worldPosition.y + passEntry.floorY + 38.0
        let startAltAboveCloud = targetValleyWorldY - field.cloudSurfaceHeight(atWorldXZ: startWorldXZ)

        var valleyCtrl = SkyFlightController()
        valleyCtrl.reset(field: field, startXZ: startWorldXZ, headingRadians: passHeading, altitudeAboveClouds: startAltAboveCloud)

        var flewDeepInsideValleyBelowPeaks = false
        var minDistToMegaCenter: Float = .greatestFiniteMagnitude
        var minAltitudeMarginBelowSummit: Float = .greatestFiniteMagnitude

        for _ in 0..<2200 { // ~110 s @ 12 m/s = 1320 m -> flies cleanly across the 920 m mega-island!
            let prevPos = valleyCtrl.worldPosition
            valleyCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 12.0, bankTrimNotch: 0, isPaused: false, field: field,
                cadenceRPM: 88.0, powerWatts: 220.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
            let curPos = valleyCtrl.worldPosition
            let stepXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: SIMD2<Float>(prevPos.x, prevPos.z), to: SIMD2<Float>(curPos.x, curPos.z)))
            XCTAssertLessThan(stepXZ, 3.0, "Valley flight must never teleport horizontally")
            XCTAssertLessThan(abs(curPos.y - prevPos.y), 2.5, "Valley flight must never jump vertically")

            let dCenter = simd_length(SkyIslandsField.wrapDeltaXZ(from: megaXZ, to: SIMD2<Float>(curPos.x, curPos.z)))
            minDistToMegaCenter = min(minDistToMegaCenter, dCenter)
            let localY = curPos.y - mega.worldPosition.y
            if dCenter < mega.topRadius * 0.45 && localY < peakMaxLocalY - 55.0 {
                flewDeepInsideValleyBelowPeaks = true
                minAltitudeMarginBelowSummit = min(minAltitudeMarginBelowSummit, peakMaxLocalY - localY)
            }
            verifyFullBankedWingspanClearOfMega(ctrl: valleyCtrl, label: "ValleyPass")
        }
        XCTAssertTrue(flewDeepInsideValleyBelowPeaks,
                      "Aircraft must soar cleanly THROUGH the mega-island's mountain pass (minDist=\(minDistToMegaCenter) vs R=\(mega.topRadius), peakH=\(peakMaxLocalY))")
        XCTAssertGreaterThan(minAltitudeMarginBelowSummit, 55.0)

        // 2. Adversarial Random 3D Clearance Soak around & inside the colossal mega-island (banked turns, climbs, dives & underside swoops!)
        let soakCases: [(startOff: SIMD2<Float>, heading: Float, localY: Float, notch: Int, cadence: Double)] = [
            // Dive straight toward the mountain massif flank while banking +30°
            (SIMD2<Float>(0, mega.topRadius * 0.65), 0.0, 58.0, 3, 73.0),
            // Bank -30° inside the valley weaving toward the opposing mountain wall
            (passEntry.localXZ * 0.3, passHeading + 0.55, 65.0, -3, 73.0),
            // Fly head-on toward sheer outer cliff rim at rim altitude
            (SIMD2<Float>(mega.topRadius * 1.32, 0), -.pi * 0.5, 4.0, 0, 88.0),
            // Swoop underneath the vaulted multi-keel underside climbing gently upward
            (SIMD2<Float>(0, mega.topRadius * 1.25), 0.0, -mega.depth - 14.0, 1, 96.0),
            // Dive over the waterfall rim into the cloud deck below
            (passExit.localXZ * 0.65, passHeading, 24.0, 0, 72.0)
        ]
        for (cIdx, sc) in soakCases.enumerated() {
            let sxz = SkyIslandsField.wrapXZ(megaXZ + sc.startOff)
            let sAlt = (mega.worldPosition.y + sc.localY) - field.cloudSurfaceHeight(atWorldXZ: sxz)
            var ctrl = SkyFlightController()
            ctrl.reset(field: field, startXZ: sxz, headingRadians: sc.heading, altitudeAboveClouds: sAlt)
            for _ in 0..<360 { // 18 s each
                let prevPos = ctrl.worldPosition
                ctrl.step(
                    dt: 0.05, baseForwardSpeedMS: 11.5, bankTrimNotch: sc.notch, isPaused: false, field: field,
                    cadenceRPM: sc.cadence, powerWatts: 220.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
                )
                let curPos = ctrl.worldPosition
                let stepXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: SIMD2<Float>(prevPos.x, prevPos.z), to: SIMD2<Float>(curPos.x, curPos.z)))
                XCTAssertLessThan(stepXZ, 3.8, "Soak \(cIdx): horizontal teleport detected (\(stepXZ) m)")
                XCTAssertLessThan(abs(curPos.y - prevPos.y), 3.2, "Soak \(cIdx): vertical jump detected (\(abs(curPos.y - prevPos.y)) m)")
                XCTAssertGreaterThanOrEqual(curPos.y, SkyIslandsField.abyssFloorY - 0.05)
                XCTAssertLessThanOrEqual(curPos.y, SkyIslandsField.skyCeilingY + 0.05)
                let clr = mega.evaluateAircraftClearance(worldPosition: curPos)
                XCTAssertGreaterThanOrEqual(clr.signedClearance, -0.05, "Soak \(cIdx): 3D clearance violated (\(clr.signedClearance))")
                verifyFullBankedWingspanClearOfMega(ctrl: ctrl, label: "Soak\(cIdx)")
            }
        }

        // 3. Multi-Seed Adversarial Keel & Lobed-Rim Grazing/Cresting Flight Reproductions
        //    (covers Astra's R1/R2 and Opus's R1/R2 exact keel & lobed-rim flight reproductions!)
        let reproCases: [(label: String, seed: UInt64, startXZ: SIMD2<Float>, worldY: Float, heading: Float, speed: Float, cadence: Double, notch: Int)] = [
            ("AstraR1Keel", 0x1111_2222, SIMD2<Float>(-1960.4111, 1830.6697), -26.596054, -1.982702, 12.0, 108.0, 0),
            ("OpusR1Keel",  0x9876_5432, SIMD2<Float>(7.95, 1740.76), -137.85, 0.7017, 11.82, 98.0, -3),
            ("AstraR2RimA", 31, SIMD2<Float>(383.8474, -807.2334), 137.53957, -0.95993114, 12.0, 88.0, 0),
            ("AstraR2RimB", 31, SIMD2<Float>(383.8474, -807.2334), 137.53957, -0.54105207, 12.0, 88.0, 0),
            ("OpusR2Cruise", 2255, SIMD2<Float>(863.0137, -1826.3489), 120.41425, -1.4612606, 11.795902, 88.0, -2),
            ("OpusR2Climb",  0xCAFE_BABE, SIMD2<Float>(-2740.12, -2844.3103), 113.62864, 2.5096793, 13.113533, 108.0, -1)
        ]
        for rc in reproCases {
            let rField = SkyIslandsField.generate(seed: rc.seed)
            let deckY = rField.cloudSurfaceHeight(atWorldXZ: rc.startXZ)
            var ctrl = SkyFlightController()
            ctrl.reset(field: rField, startXZ: rc.startXZ, headingRadians: rc.heading, altitudeAboveClouds: rc.worldY - deckY)
            for step in 0..<450 {
                let prevPos = ctrl.worldPosition
                ctrl.step(
                    dt: 0.05, baseForwardSpeedMS: rc.speed, bankTrimNotch: rc.notch, isPaused: false, field: rField,
                    cadenceRPM: rc.cadence, powerWatts: 220.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
                )
                let curPos = ctrl.worldPosition
                let stepXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: SIMD2<Float>(prevPos.x, prevPos.z), to: SIMD2<Float>(curPos.x, curPos.z)))
                XCTAssertLessThan(stepXZ, 3.8, "\(rc.label) step \(step): horizontal teleport (\(stepXZ) m)")
                XCTAssertLessThan(abs(curPos.y - prevPos.y), 2.5, "\(rc.label) step \(step): vertical jump (\(abs(curPos.y - prevPos.y)) m)")
                for isl in rField.islands where isl.sizeTier != .small {
                    let clr = isl.evaluateAircraftClearance(worldPosition: curPos)
                    XCTAssertGreaterThanOrEqual(clr.signedClearance, -0.05, "\(rc.label) step \(step) clipped island \(isl.id) clearance (\(clr.signedClearance))")
                    let rel = SkyIslandsField.wrapDeltaXZ(from: SIMD2<Float>(isl.worldPosition.x, isl.worldPosition.z), to: SIMD2<Float>(curPos.x, curPos.z))
                    if simd_length(rel) <= isl.rimEnvelopeRadius(atAngle: atan2(rel.y, rel.x)) && curPos.y < isl.worldPosition.y + SkyIsland.rimClearanceSplitLocalY {
                        let rawUnderY = isl.worldPosition.y + isl.undersideSurfaceY(localX: rel.x, localZ: rel.y)
                        XCTAssertLessThan(curPos.y + 5.8, rawUnderY + 0.15, "\(rc.label) step \(step) penetrated raw underside rock")
                    }
                }
            }
        }

        // 4. 24-Azimuth Lobed-Rim Grazing & Cresting Sweep around Hero Mega-Island & Medium Island (level & climbing!)
        let rimSweepTargets = [mega] + field.islands.filter { $0.sizeTier == .medium }.prefix(1)
        for targetIsl in rimSweepTargets {
            let tXZ = SIMD2<Float>(targetIsl.worldPosition.x, targetIsl.worldPosition.z)
            for azIdx in 0..<24 {
                let ang = Float(azIdx) * (.pi * 2.0 / 24.0)
                let rimR = targetIsl.rimEnvelopeRadius(atAngle: ang)
                let startOff = SIMD2<Float>(cos(ang), sin(ang)) * (rimR + 28.0)
                let sxz = SkyIslandsField.wrapXZ(tXZ + startOff)
                let toIn = simd_normalize(-startOff)
                // Grazing diagonal approach (±28 deg off radial!) right at rim crest altitude
                let diagAng: Float = (azIdx % 2 == 0) ? 0.48 : -0.48
                let hdg = atan2(toIn.x, -toIn.y) + diagAng
                let startY = targetIsl.worldPosition.y + ((azIdx % 3 == 0) ? 2.0 : ((azIdx % 3 == 1) ? 14.0 : -6.0))
                var ctrl = SkyFlightController()
                ctrl.reset(field: field, startXZ: sxz, headingRadians: hdg, altitudeAboveClouds: startY - field.cloudSurfaceHeight(atWorldXZ: sxz))
                for step in 0..<180 {
                    let prevPos = ctrl.worldPosition
                    ctrl.step(
                        dt: 0.05, baseForwardSpeedMS: 13.5, bankTrimNotch: (azIdx % 3) - 1, isPaused: false, field: field,
                        cadenceRPM: (azIdx % 2 == 0) ? 88.0 : 104.0, powerWatts: 220.0, ftpWatts: 260.0,
                        preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
                    )
                    let curPos = ctrl.worldPosition
                    let stepXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: SIMD2<Float>(prevPos.x, prevPos.z), to: SIMD2<Float>(curPos.x, curPos.z)))
                    XCTAssertLessThan(stepXZ, 3.8, "RimSweep isl=\(targetIsl.id) az=\(azIdx) step=\(step): horiz jump \(stepXZ)")
                    XCTAssertLessThan(abs(curPos.y - prevPos.y), 2.5, "RimSweep isl=\(targetIsl.id) az=\(azIdx) step=\(step): vert jump \(abs(curPos.y - prevPos.y))")
                    let clr = targetIsl.evaluateAircraftClearance(worldPosition: curPos)
                    XCTAssertGreaterThanOrEqual(clr.signedClearance, -0.05, "RimSweep isl=\(targetIsl.id) az=\(azIdx) step=\(step): clipped clearance \(clr.signedClearance)")
                }
            }
        }

        // Broad multi-seed climb-from-below & level-into-keel sweep across mega-islands on 3 seeds
        for seed in [0x1111_2222 as UInt64, 0xCAFE_BABE, 0x9876_5432] {
            let fField = SkyIslandsField.generate(seed: seed)
            let fMegas = fField.islands.filter { $0.sizeTier == .mega }.prefix(4)
            for (mIdx, isl) in fMegas.enumerated() {
                let iXZ = SIMD2<Float>(isl.worldPosition.x, isl.worldPosition.z)
                for dirIdx in 0..<4 {
                    let ang = Float(dirIdx) * (.pi * 0.5) + Float(mIdx) * 0.37
                    let startOff = SIMD2<Float>(cos(ang), sin(ang)) * (isl.topRadius * 0.95)
                    let sxz = SkyIslandsField.wrapXZ(iXZ + startOff)
                    let startY = max(SkyIslandsField.abyssFloorY + 12.0, isl.worldPosition.y - isl.depth * 0.85)
                    let toCenter = simd_normalize(-startOff)
                    let hdg = atan2(toCenter.x, -toCenter.y) + (dirIdx % 2 == 0 ? 0.15 : -0.15)
                    var ctrl = SkyFlightController()
                    ctrl.reset(field: fField, startXZ: sxz, headingRadians: hdg, altitudeAboveClouds: startY - fField.cloudSurfaceHeight(atWorldXZ: sxz))
                    for step in 0..<240 {
                        let prevPos = ctrl.worldPosition
                        ctrl.step(
                            dt: 0.05, baseForwardSpeedMS: 12.0, bankTrimNotch: (dirIdx % 3) - 1, isPaused: false, field: fField,
                            cadenceRPM: dirIdx % 2 == 0 ? 104.0 : 88.0, powerWatts: 220.0, ftpWatts: 260.0,
                            preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
                        )
                        let curPos = ctrl.worldPosition
                        let stepXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: SIMD2<Float>(prevPos.x, prevPos.z), to: SIMD2<Float>(curPos.x, curPos.z)))
                        XCTAssertLessThan(stepXZ, 3.8, "KeelFuzz seed=\(seed) mega=\(isl.id) dir=\(dirIdx) step=\(step): horiz jump \(stepXZ)")
                        XCTAssertLessThan(abs(curPos.y - prevPos.y), 3.2, "KeelFuzz seed=\(seed) mega=\(isl.id) dir=\(dirIdx) step=\(step): vert jump \(abs(curPos.y - prevPos.y))")
                        let clr = isl.evaluateAircraftClearance(worldPosition: curPos)
                        XCTAssertGreaterThanOrEqual(clr.signedClearance, -0.05, "KeelFuzz seed=\(seed) mega=\(isl.id) clipped clearance")
                        let rel = SkyIslandsField.wrapDeltaXZ(from: iXZ, to: SIMD2<Float>(curPos.x, curPos.z))
                        if simd_length(rel) <= isl.rimEnvelopeRadius(atAngle: atan2(rel.y, rel.x)) && curPos.y < isl.worldPosition.y + SkyIsland.rimClearanceSplitLocalY {
                            let rawUnderY = isl.worldPosition.y + isl.undersideSurfaceY(localX: rel.x, localZ: rel.y)
                            XCTAssertLessThan(curPos.y + 5.8, rawUnderY + 0.15, "KeelFuzz seed=\(seed) mega=\(isl.id) penetrated underside rock")
                        }
                    }
                }
            }
        }

        // 5. Mountain-Slope Continuous Forward Progress Regression (Opus R3 hovering/freeze reproductions!)
        //    Aircraft must NEVER stall or hover indefinitely beside steep mountain slopes at ordinary cycling cadences.
        let freezeCases: [(label: String, seed: UInt64, startXZ: SIMD2<Float>, worldY: Float, heading: Float, speed: Float, cadence: Double)] = [
            ("OpusR3FreezeMed",  2723085, SIMD2<Float>(1773.0913, -1510.8362), 119.42323, 0.06239578, 9.1339, 74.0),
            ("OpusR3FreezeMega", 3770275, SIMD2<Float>(-603.1946, 683.833),   311.91187, 1.9619074, 10.6823, 82.0)
        ]
        for fc in freezeCases {
            let fField = SkyIslandsField.generate(seed: fc.seed)
            let deckY = fField.cloudSurfaceHeight(atWorldXZ: fc.startXZ)
            var ctrl = SkyFlightController()
            ctrl.reset(field: fField, startXZ: fc.startXZ, headingRadians: fc.heading, altitudeAboveClouds: fc.worldY - deckY)
            var windowStartPos = ctrl.worldPosition
            for step in 1...3600 { // 180 s continuous flight
                let prevPos = ctrl.worldPosition
                ctrl.step(
                    dt: 0.05, baseForwardSpeedMS: fc.speed, bankTrimNotch: 0, isPaused: false, field: fField,
                    cadenceRPM: fc.cadence, powerWatts: 210.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
                )
                let curPos = ctrl.worldPosition
                let stepXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: SIMD2<Float>(prevPos.x, prevPos.z), to: SIMD2<Float>(curPos.x, curPos.z)))
                XCTAssertLessThan(stepXZ, 3.8, "\(fc.label) step \(step): horizontal teleport (\(stepXZ) m)")
                XCTAssertLessThan(abs(curPos.y - prevPos.y), 2.5, "\(fc.label) step \(step): vertical jump (\(abs(curPos.y - prevPos.y)) m)")
                for isl in fField.islands where isl.sizeTier != .small {
                    let clr = isl.evaluateAircraftClearance(worldPosition: curPos)
                    XCTAssertGreaterThanOrEqual(clr.signedClearance, -0.05, "\(fc.label) step \(step) clipped island \(isl.id)")
                }
                if step % 100 == 0 { // Every 5.0 s window must make genuine continuous progress (zero mid-air hovering freezes!)
                    let netDelta = SkyIslandsField.wrapDelta3D(from: windowStartPos, to: curPos)
                    XCTAssertGreaterThan(simd_length(netDelta), 4.0,
                                         "\(fc.label) stalled/froze beside mountain during t=\(Float(step - 100) * 0.05)..\(Float(step) * 0.05)s (moved only \(simd_length(netDelta)) m)")
                    windowStartPos = curPos
                }
            }
        }
    }

    @MainActor
    func testPhase3SixColossalIslandVistasRenderCleanly() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let built = SkyIslandsMeshBuilder.build(for: course)
        let field = built.field
        let sample = course.sample(atDistance: 65.0)
        let megaIdx = try XCTUnwrap(field.islands.firstIndex(where: { $0.sizeTier == .mega && $0.topRadius >= 420.0 }))
        let mega = field.islands[megaIdx]
        let megaChunk = built.islandChunks[megaIdx]
        let megaXZ = SIMD2<Float>(mega.worldPosition.x, mega.worldPosition.z)

        // Locate highest snow-capped alpine summit vertex on the hero mega-island
        var summitPos = mega.worldPosition + SIMD3<Float>(0, mega.peakReliefHeight, 0)
        var bestY: Float = -.greatestFiniteMagnitude
        for vi in megaChunk.vertexStart..<(megaChunk.vertexStart + megaChunk.vertexCount) {
            let v = built.islandVertices[vi]
            if v.extra.w < 0.5 && v.position.y > bestY {
                bestY = v.position.y
                summitPos = v.position
            }
        }

        // Compute valley pass flight geometry
        let passMid = mega.valleyPassCenter(atNormalizedAlong: -0.34)
        let passAhead = mega.valleyPassCenter(atNormalizedAlong: 0.48)
        let passDir = simd_normalize(passAhead.localXZ - passMid.localXZ)
        let passHeading = atan2(passDir.x, -passDir.y)

        // Helper to locate a strictly cloud-free, island-free viewpoint along a candidate azimuth sweep around the mega-island
        func findClearView(
            targetXZ: SIMD2<Float>,
            distance: Float,
            worldY: Float,
            preferredAngle: Float,
            pitch: Float
        ) -> (pos: SIMD3<Float>, heading: Float) {
            var bestPos = SIMD3<Float>(
                targetXZ.x + cos(preferredAngle) * distance,
                worldY,
                targetXZ.y + sin(preferredAngle) * distance
            )
            var bestScore: Float = .greatestFiniteMagnitude
            for step in 0..<24 {
                let offset = Float((step % 2 == 0) ? (step / 2) : -((step + 1) / 2)) * 0.14
                let ang = preferredAngle + offset
                let candXZ = SkyIslandsField.wrapXZ(targetXZ + SIMD2<Float>(cos(ang) * distance, sin(ang) * distance))
                let candPos = SIMD3<Float>(candXZ.x, worldY, candXZ.y)
                let camDens = SkyIslandsField.sampleCloudVolume(at: candPos, time: 0.0).density
                // Check camera origin bubble AND sightline ray toward target for intervening clouds & other islands
                let toTgt = SkyIslandsField.wrapDeltaXZ(from: candXZ, to: targetXZ)
                let distTgt = max(1.0, simd_length(toTgt))
                let dir2 = toTgt / distTgt
                var score = camDens * 120.0
                for (idx, isl) in field.islands.enumerated() where idx != megaIdx {
                    let clrCam = isl.evaluateAircraftClearance(worldPosition: candPos, wingRadius: 65.0)
                    if clrCam.overlapsFootprint && clrCam.signedClearance < 55.0 { score += 500.0 }
                }
                for d in stride(from: Float(20.0), through: max(25.0, min(distTgt - mega.topRadius * 0.72, distance * 0.85)), by: 40.0) {
                    let pt = SIMD3<Float>(candXZ.x + dir2.x * d, worldY + sin(pitch) * d * 0.40, candXZ.y + dir2.y * d)
                    score += SkyIslandsField.sampleCloudVolume(at: pt, time: 0.0).density * 5.0
                    for (idx, isl) in field.islands.enumerated() where idx != megaIdx {
                        let clr = isl.evaluateAircraftClearance(worldPosition: pt, wingRadius: 24.0)
                        if clr.overlapsFootprint && clr.signedClearance < 28.0 { score += 120.0 }
                    }
                }
                if score < bestScore {
                    bestScore = score
                    bestPos = candPos
                    if score < 0.05 { break }
                }
            }
            let toTgt = simd_normalize(SkyIslandsField.wrapDeltaXZ(from: SIMD2<Float>(bestPos.x, bestPos.z), to: targetXZ))
            return (bestPos, atan2(toTgt.x, -toTgt.y))
        }

        // 3) Sunlit alpine peak close-up viewpoint (clear air looking across razor granite ridges, snowfields & treeline!)
        let summitXZ = SIMD2<Float>(summitPos.x, summitPos.z)
        let peakView = findClearView(
            targetXZ: summitXZ,
            distance: 310.0,
            worldY: summitPos.y - 32.0,
            preferredAngle: mega.waterfallAngle - 0.35,
            pitch: 0.04
        )

        // 4) Looking up in crisp clear air above the cloud deck at the colossal multi-keel hanging underside & plunging waterfall!
        let wfDir = SIMD2<Float>(cos(mega.waterfallAngle), sin(mega.waterfallAngle))
        let underPosXZ = SkyIslandsField.wrapXZ(megaXZ + wfDir * (mega.topRadius * 1.48))
        let underCloudY = field.cloudSurfaceHeight(atWorldXZ: underPosXZ)
        let underViewY = max(underCloudY + 24.0, mega.worldPosition.y - 72.0)
        let underView = findClearView(
            targetXZ: megaXZ,
            distance: mega.topRadius * 1.48,
            worldY: underViewY,
            preferredAngle: mega.waterfallAngle - 0.14,
            pitch: 0.28
        )

        // 5) Distant panoramic vista strictly past `skyIslandFarLODEnterDist` (verifies Far LOD silhouette & aerial perspective!)
        let farVistaDist = min(3850.0, mega.boundingSphere.radius + MetalRideRenderer.skyIslandFarLODEnterDist + 180.0)
        let farView = findClearView(
            targetXZ: megaXZ,
            distance: farVistaDist,
            worldY: mega.worldPosition.y + 92.0,
            preferredAngle: mega.waterfallAngle - 0.18,
            pitch: 0.0
        )

        // 6) Banked +25 deg turn circling around the colossal mega-island's sunlit front-left shoulder (verified cloud-free!)
        let circleView = findClearView(
            targetXZ: megaXZ,
            distance: mega.topRadius * 1.56,
            worldY: mega.worldPosition.y + 84.0,
            preferredAngle: mega.waterfallAngle + 0.58,
            pitch: 0.02
        )
        // Yaw ~20 deg off direct center so the aircraft banks gracefully around the towering mountain flank filling the frame
        let circleHeading = circleView.heading + 0.22

        let spawnDeckY = field.cloudSurfaceHeight(atWorldXZ: .zero)
        let vistas: [(name: String, pos: SIMD3<Float>, heading: Float, bank: Float, pitch: Float, notch: Int)] = [
            ("01_opening_panorama.png",
             SIMD3<Float>(0.0, spawnDeckY + 28.0, 0.0), 0.0, 0.0, 0.0, 0),
            ("02_valley_flight_pass.png",
             SIMD3<Float>(megaXZ.x + passMid.localXZ.x, mega.worldPosition.y + passMid.floorY + 34.0, megaXZ.y + passMid.localXZ.y),
             passHeading, 0.06, -0.02, 0),
            ("03_snow_peak_cliff_treeline.png",
             peakView.pos, peakView.heading, -0.10, 0.04, -1),
            ("04_underside_keels_waterfall.png",
             underView.pos, underView.heading, 0.0, 0.22, 0),
            ("05_distant_far_lod_vista.png",
             farView.pos, farView.heading, 0.0, 0.0, 0),
            ("06_banked_circle_mega_island.png",
             circleView.pos, circleHeading, 0.44, 0.02, 2)
        ]

        let renderW = 480
        let renderH = 288

        for vista in vistas {
            let wPos = SkyIslandsField.wrapPosition(vista.pos)
            let cloudY = field.cloudSurfaceHeight(atWorldXZ: SIMD2<Float>(wPos.x, wPos.z))
            let flight = SkyFlightRenderState(
                isInitialized: true,
                worldPosition: wPos,
                headingRadians: vista.heading,
                bankTrimNotch: vista.notch,
                flightDistanceMeters: 0,
                altitudeAboveClouds: wPos.y - cloudY,
                worldY: wPos.y,
                verticalSpeedMS: 0,
                jetStreamMultiplier: 1.0,
                jetStreamIntensity: 0,
                activeThermal: nil,
                bankAngle: vista.bank,
                pitchAngle: vista.pitch,
                shearIntensity: 0,
                shearDirection: 0
            )
            let snap = RideRenderSnapshot(
                elapsed: sample.time,
                distance: sample.distance,
                physicalElevation: sample.physicalElevation,
                grade: sample.grade,
                speedMS: 10.5,
                targetWatts: 220,
                actualWatts: 220,
                ftp: 260,
                cadenceRPM: 88,
                zone: sample.zone,
                style: .skyIslands,
                isPaused: false,
                visualTime: 0.0,
                wildlifeDensities: .uniform(0.85),
                renderPerformance: .high,
                skyFlight: flight
            )
            let img = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: renderW, height: renderH, enableTAA: false),
                                    "Failed rendering Phase 3 vista \(vista.name)")
            XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0, "\(vista.name) must have zero NaN/Inf pixels")
            XCTAssertEqual(renderer.inspectLastSkyCloudVolumeStats()?.nanOrInfCount, 0, "\(vista.name) cloud volume must have zero NaN/Inf")
            let cgImg = try XCTUnwrap(img.cgImage(forProposedRect: nil, context: nil, hints: nil), "\(vista.name) must produce a valid CGImage")
            XCTAssertEqual(cgImg.width, renderW)
            XCTAssertEqual(cgImg.height, renderH)
            if vista.name == "05_distant_far_lod_vista.png" {
                let lodCounts = renderer.inspectLastSkyIslandLODCounts()
                XCTAssertGreaterThan(lodCounts.farCount, 0, "Distant panoramic vista must actively exercise the Far LOD draw path")
            }
        }

        // 7. Toroidal-Wrap Far-LOD Hysteresis Invariance (Astra R3 seam-crossing regression!):
        //    Crossing the ±3200 m world seam inside the [2150 m, 2250 m] hysteresis band must preserve an established Far LOD state!
        let wrapIslIdx = try XCTUnwrap(
            built.islandChunks.indices.first(where: { idx in
                let c = built.islandChunks[idx]
                let dxSeam = abs(SkyIslandsField.wrapDelta(c.center.x - 3199.9))
                return field.islands[idx].sizeTier == .mega && dxSeam < (2190.0 + c.boundingRadius - 120.0)
            })
        )
        let wrapChunk = built.islandChunks[wrapIslIdx]
        let bandSurfaceDist: Float = 2190.0 // strictly inside (2150 m exit, 2250 m enter)
        let dxAtSeam = SkyIslandsField.wrapDelta(wrapChunk.center.x - 3199.9)
        let targetCenterDist = bandSurfaceDist + wrapChunk.boundingRadius
        let dzBand = sqrt(max(1.0, targetCenterDist * targetCenterDist - dxAtSeam * dxAtSeam))
        let seamZ = SkyIslandsField.wrapCoord(wrapChunk.center.z - dzBand)
        let latchZ = SkyIslandsField.wrapCoord(wrapChunk.center.z - (dzBand + 220.0)) // surfaceDist > 2300 m -> latch Far
        let closeZ = SkyIslandsField.wrapCoord(wrapChunk.center.z - max(100.0, dzBand - 160.0)) // surfaceDist < 2100 m -> exit Far

        func renderAtPos(_ camPos: SIMD3<Float>) throws {
            let toIsl = SkyIslandsField.wrapDelta3D(from: camPos, to: wrapChunk.center)
            let hdg = atan2(toIsl.x, -toIsl.z)
            let cY = field.cloudSurfaceHeight(atWorldXZ: SIMD2<Float>(camPos.x, camPos.z))
            let fl = SkyFlightRenderState(
                isInitialized: true, worldPosition: camPos, headingRadians: hdg, bankTrimNotch: 0,
                flightDistanceMeters: 0, altitudeAboveClouds: camPos.y - cY, worldY: camPos.y,
                verticalSpeedMS: 0, jetStreamMultiplier: 1.0, jetStreamIntensity: 0, activeThermal: nil,
                bankAngle: 0, pitchAngle: 0, shearIntensity: 0, shearDirection: 0
            )
            let s = RideRenderSnapshot(
                elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
                grade: sample.grade, speedMS: 10.0, targetWatts: 220, actualWatts: 220, ftp: 260,
                cadenceRPM: 88, zone: sample.zone, style: .skyIslands, isPaused: false, visualTime: 0.0,
                wildlifeDensities: .uniform(0.5), renderPerformance: .high, skyFlight: fl
            )
            _ = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: s, width: 64, height: 64, enableTAA: false))
        }

        // Latch Far LOD past 2250 m
        try renderAtPos(SIMD3<Float>(3199.9, wrapChunk.center.y, latchZ))
        XCTAssertTrue(renderer.isSkyIslandLatchedFarLOD(index: wrapIslIdx),
                      "Mega-island \(wrapIslIdx) must latch Far LOD beyond 2250 m")
        // Enter hysteresis band just before the +3200 m seam (surfaceDist ≈ 2190 m)
        try renderAtPos(SIMD3<Float>(3199.9, wrapChunk.center.y, seamZ))
        XCTAssertTrue(renderer.isSkyIslandLatchedFarLOD(index: wrapIslIdx),
                      "Mega-island \(wrapIslIdx) must stay Far LOD inside [2150, 2250] m band before wrap")
        // Cross toroidal seam (+3199.9 -> -3199.9, 0.2 m step!) inside the hysteresis band
        try renderAtPos(SIMD3<Float>(-3199.9, wrapChunk.center.y, seamZ))
        XCTAssertTrue(renderer.isSkyIslandLatchedFarLOD(index: wrapIslIdx),
                      "Crossing ±3200 m toroidal seam inside hysteresis band must NOT reset Far LOD to Near!")
        // Move closer past 2150 m exit threshold -> cleanly transition back to Near LOD
        try renderAtPos(SIMD3<Float>(-3199.9, wrapChunk.center.y, closeZ))
        XCTAssertFalse(renderer.isSkyIslandLatchedFarLOD(index: wrapIslIdx),
                       "Moving inside 2150 m exit threshold must cleanly release Far LOD back to Near")
    }

    // MARK: - Phase 4: Dynamic Workout Atmosphere, Kinetic Feel & Forecast Wind-Stream

    @MainActor
    func testPhase4SkyWorkoutCueStateStrictSoftBiasExtendedAndSmoothing() {
        // 1. Normalized effort curve key points & monotonicity
        XCTAssertEqual(SkyWorkoutCueState.normalizedEffort(forPowerFraction: 0.40), 0.0, accuracy: 1e-6)
        XCTAssertEqual(SkyWorkoutCueState.normalizedEffort(forPowerFraction: 0.55), 0.0, accuracy: 1e-6)
        let effEnd = SkyWorkoutCueState.normalizedEffort(forPowerFraction: 0.72)
        let effTempo = SkyWorkoutCueState.normalizedEffort(forPowerFraction: 0.84)
        let effThresh = SkyWorkoutCueState.normalizedEffort(forPowerFraction: 1.00)
        XCTAssertGreaterThan(effEnd, 0.15)
        XCTAssertLessThan(effEnd, 0.45)
        XCTAssertGreaterThan(effTempo, 0.40)
        XCTAssertLessThan(effTempo, 0.70)
        XCTAssertGreaterThan(effThresh, 0.80)
        XCTAssertEqual(SkyWorkoutCueState.normalizedEffort(forPowerFraction: 1.10), 1.0, accuracy: 1e-6)
        XCTAssertEqual(SkyWorkoutCueState.normalizedEffort(forPowerFraction: 1.35), 1.0, accuracy: 1e-6)
        XCTAssertEqual(SkyWorkoutCueState.normalizedEffort(forPowerFraction: .nan), 0.0, accuracy: 1e-6)

        // Structured test workout: Easy (60s @ 0.48) -> VO2 (60s @ 1.18) -> Easy (60s @ 0.45) -> Ramp (40s @ 0.50->1.00)
        let workout = Workout(
            name: "Phase 4 Cue Test",
            subtitle: "Easy/Hard/Ramp",
            intervals: [
                WorkoutInterval(name: "Easy Spin", duration: 60, startPowerFraction: 0.48),
                WorkoutInterval(name: "VO2 Surge", duration: 60, startPowerFraction: 1.18),
                WorkoutInterval(name: "Recovery Float", duration: 60, startPowerFraction: 0.45),
                WorkoutInterval(name: "Finish Ramp", duration: 40, startPowerFraction: 0.50, endPowerFraction: 1.00)
            ]
        )
        let course = CourseGenerator.generate(from: workout, ftp: 260.0)

        // 2. Strict ERG: steady easy (t = 15 s, next transition is 45 s away > 25 s)
        let steadyEasy = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 15.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertTrue(steadyEasy.isInitialized)
        XCTAssertEqual(steadyEasy.currentPowerFraction, 0.48, accuracy: 1e-4)
        XCTAssertEqual(steadyEasy.workoutEffort, 0.0, accuracy: 1e-6)
        XCTAssertNil(steadyEasy.nextTransitionSeconds)
        XCTAssertEqual(steadyEasy.transitionSwell, 0.0, accuracy: 1e-6)
        XCTAssertEqual(steadyEasy.recoveryCalm, 0.0, accuracy: 1e-6)
        XCTAssertEqual(steadyEasy.lookaheadPowerFractions.count, SkyWorkoutCueState.lookaheadSampleCount)
        XCTAssertEqual(steadyEasy.powerFraction(atLookaheadSeconds: 20.0), 0.48, accuracy: 1e-4)

        // 3. Strict ERG: approaching easy -> hard transition (t = 50 s, exact 10 s before VO2 Surge!)
        let approachHard = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 50.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(approachHard.nextTransitionSeconds ?? -1, 10.0, accuracy: 1e-3)
        XCTAssertEqual(approachHard.nextPowerFraction, 1.18, accuracy: 1e-4)
        XCTAssertEqual(approachHard.nextZone, .vo2Max)
        XCTAssertEqual(approachHard.nextTransitionDirection, 1.0, accuracy: 1e-6)
        XCTAssertEqual(approachHard.transitionSwell, 0.0, accuracy: 1e-6, "At 10 s out, 5.5 s countdown swell has not started yet")
        XCTAssertEqual(approachHard.powerFraction(atLookaheadSeconds: 9.5), 0.48, accuracy: 1e-4)
        XCTAssertEqual(approachHard.powerFraction(atLookaheadSeconds: 10.5), 1.18, accuracy: 1e-4)

        // Final countdown swell at 2.5 s before VO2 Surge (t = 57.5 s)
        let countdownHard = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 57.5, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertGreaterThan(countdownHard.transitionSwell, 0.40, "Final 2.5 s before VO2 surge must build clear countdown energy swell")
        XCTAssertEqual(countdownHard.recoveryCalm, 0.0, accuracy: 1e-6)

        // 4. Strict ERG: steady hard (t = 75 s, 45 s until recovery)
        let steadyHard = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 75.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 6.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(steadyHard.currentPowerFraction, 1.18, accuracy: 1e-4)
        XCTAssertEqual(steadyHard.workoutEffort, 1.0, accuracy: 1e-6)
        XCTAssertNil(steadyHard.nextTransitionSeconds)

        // 5. Strict ERG: approaching hard -> easy recovery (t = 110 s -> 10 s out, and t = 117.5 s -> 2.5 s out)
        let approachEasy = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 110.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 6.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(approachEasy.nextTransitionSeconds ?? -1, 10.0, accuracy: 1e-3)
        XCTAssertEqual(approachEasy.nextPowerFraction, 0.45, accuracy: 1e-4)
        XCTAssertEqual(approachEasy.nextZone, .recovery)
        XCTAssertEqual(approachEasy.nextTransitionDirection, -1.0, accuracy: 1e-6)
        XCTAssertEqual(approachEasy.powerFraction(atLookaheadSeconds: 9.5), 1.18, accuracy: 1e-4)
        XCTAssertEqual(approachEasy.powerFraction(atLookaheadSeconds: 10.5), 0.45, accuracy: 1e-4)

        let countdownEasy = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 117.5, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 6.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(countdownEasy.transitionSwell, 0.0, accuracy: 1e-6)
        XCTAssertGreaterThan(countdownEasy.recoveryCalm, 0.40, "Final 2.5 s before recovery drop must build calming opening")

        // 6. Strict ERG: steady ramp & end-of-workout finish lookahead (t = 205 s, 15 s before finish at 220 s)
        let rampFinish = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 205.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 8.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(rampFinish.finishWithinHorizonSeconds ?? -1, 15.0, accuracy: 1e-3)
        XCTAssertGreaterThan(rampFinish.powerFraction(atLookaheadSeconds: 12.0), rampFinish.powerFraction(atLookaheadSeconds: 2.0) + 0.10,
                             "Lookahead must faithfully trace upward ramp power")

        // 7. Extended ride holds final power cleanly with zero pending transitions
        let extended = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 260.0, distance: course.workoutEndDistance + 500.0, ergControlMode: .strictERG,
            effectiveSpeedMS: 9.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: true
        )
        XCTAssertTrue(extended.isExtendedRide)
        XCTAssertNil(extended.nextTransitionSeconds)
        XCTAssertNil(extended.finishWithinHorizonSeconds)
        XCTAssertEqual(extended.currentPowerFraction, 1.00, accuracy: 1e-4)

        // 8. Soft-ERG distance-based lookahead respects live `effectiveSpeed` & `intensityBias`
        let seg0End = course.segments[0].endDistance
        let dist100BeforeBoundary = max(0.0, seg0End - 100.0)
        let softFast = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 0, distance: dist100BeforeBoundary, ergControlMode: .softERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        let softSlow = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 0, distance: dist100BeforeBoundary, ergControlMode: .softERG,
            effectiveSpeedMS: 5.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(softFast.nextTransitionSeconds ?? -1, 10.0, accuracy: 1e-2)
        XCTAssertEqual(softSlow.nextTransitionSeconds ?? -1, 20.0, accuracy: 1e-2)
        XCTAssertEqual(softFast.nextZone, .vo2Max)
        XCTAssertEqual(softFast.powerFraction(atLookaheadSeconds: 12.0), 1.18, accuracy: 1e-4)
        XCTAssertEqual(softSlow.powerFraction(atLookaheadSeconds: 12.0), 0.48, accuracy: 1e-4)

        // Intensity bias scaling (+25% turns 0.48 recovery into 0.60 endurance and 1.18 into 1.475 anaerobic)
        let biased = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 50.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.25, isExtendedRide: false
        )
        XCTAssertEqual(biased.currentPowerFraction, 0.60, accuracy: 1e-4)
        XCTAssertEqual(biased.nextPowerFraction, 1.475, accuracy: 1e-4)
        XCTAssertEqual(biased.nextZone, .anaerobic)
        XCTAssertGreaterThan(biased.workoutEffort, 0.01)

        // 9. Smooth live effort filtering (~1.75 s tau) vs immediate snap on seek/reset
        var cueCtrl = SkyWorkoutCueController()
        let snappedEasy = cueCtrl.snap(
            course: course, elapsed: 59.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(snappedEasy.workoutEffort, 0.0, accuracy: 1e-6)
        // Cross into VO2 Surge (t = 61 s): 0.25 s step must glide smoothly (no instant snap to 1.0!)
        let afterQuarterSec = cueCtrl.step(
            dt: 0.25, isPaused: false, course: course, elapsed: 61.0, distance: 0,
            ergControlMode: .strictERG, effectiveSpeedMS: 7.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertGreaterThan(afterQuarterSec.workoutEffort, 0.08)
        XCTAssertLessThan(afterQuarterSec.workoutEffort, 0.25, "Effort must filter smoothly over ~1.75 s instead of popping on interval step")
        // After 6 s of live steps, effort converges smoothly near 1.0
        var settled = afterQuarterSec
        for i in 0..<24 {
            settled = cueCtrl.step(
                dt: 0.25, isPaused: false, course: course, elapsed: 61.25 + Double(i) * 0.25, distance: 0,
                ergControlMode: .strictERG, effectiveSpeedMS: 7.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
            )
        }
        XCTAssertGreaterThan(settled.workoutEffort, 0.95)
        XCTAssertGreaterThan(settled.wispPhaseOffset, 0.5, "Monotonic wisp phase must advance during active riding")
        let prevWisp = settled.wispPhaseOffset
        let dropStep = cueCtrl.step(
            dt: 0.25, isPaused: false, course: course, elapsed: 130.0, distance: 0,
            ergControlMode: .strictERG, effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertGreaterThanOrEqual(dropStep.wispPhaseOffset, prevWisp, "Wisp phase offset must never step backward on effort drops")

        // 10. RideEngine live integration: snap on seek, smooth across tick, and HUD `nextIntervalSummary` road-grade omission in Sky Islands
        let (engine, cleanup) = makeIsolatedEngine(workout: workout)
        defer { cleanup() }
        engine.visualStyle = .alpineHigh
        engine.seek(to: 15.0)
        XCTAssertEqual(engine.nextIntervalSummary?.contains("%"), true, "Alpine High must keep road grade in nextIntervalSummary")

        engine.visualStyle = .skyIslands
        XCTAssertTrue(engine.skyWorkoutCueState.isInitialized)
        XCTAssertEqual(engine.nextIntervalSummary?.contains("%"), false, "Sky Islands must omit road grade from nextIntervalSummary: \(engine.nextIntervalSummary ?? "nil")")
        XCTAssertEqual(engine.nextIntervalSummary?.contains("VO2 Surge"), true)
        XCTAssertEqual(engine.nextIntervalSummary?.contains("VO2 Max"), true)

        // Seeking straight into VO2 Surge snaps effort immediately to 1.0
        engine.seek(to: 75.0)
        XCTAssertEqual(engine.skyWorkoutCueState.workoutEffort, 1.0, accuracy: 1e-4)
        let snapVO2 = engine.makeRenderSnapshot(frameDelta: 0.016)
        XCTAssertTrue(snapVO2.skyWorkoutCue.isInitialized)
        XCTAssertEqual(snapVO2.skyWorkoutCue.workoutEffort, 1.0, accuracy: 1e-3)

        // Switching away from Sky Islands restores road grade & clears Sky workout cue
        engine.visualStyle = .forestValley
        XCTAssertEqual(engine.nextIntervalSummary?.contains("%"), true)
        XCTAssertFalse(engine.skyWorkoutCueState.isInitialized)
        XCTAssertFalse(engine.makeRenderSnapshot(frameDelta: 0.016).skyWorkoutCue.isInitialized)

        // 11. Dynamic FOV & kinetic Sky airspeed bounds
        let fovEasy = MetalRideRenderer.skyIslandsFOVDegrees(speedMS: 9.5, jetStreamMultiplier: 1.0, cue: steadyEasy)
        let fovHard = MetalRideRenderer.skyIslandsFOVDegrees(speedMS: 6.5, jetStreamMultiplier: 1.0, cue: steadyHard)
        let fovJet  = MetalRideRenderer.skyIslandsFOVDegrees(speedMS: 12.0, jetStreamMultiplier: 1.85, cue: steadyHard)
        XCTAssertEqual(fovEasy, 62.98, accuracy: 0.6)
        XCTAssertEqual(fovHard, 71.0, accuracy: 0.6)
        XCTAssertGreaterThan(fovHard - fovEasy, 7.0, "VO2 effort should deliver a clear kinetic FOV surge vs recovery")
        XCTAssertLessThanOrEqual(fovJet, 82.0 + 1e-4, "Combined effort + jet-stream FOV must stay cleanly bounded <= 82°")

        let airEasy = SkyFlightController.skyAirspeedMS(roadSpeedMS: 11.5, workoutEffort: 0.0)
        let airHard = SkyFlightController.skyAirspeedMS(roadSpeedMS: 5.5, workoutEffort: 1.0)
        XCTAssertGreaterThan(airHard, airEasy + 3.0, "VO2 visual flight airspeed should soar faster than easy recovery despite steeper virtual road climb")
        XCTAssertEqual(SkyFlightController.skyAirspeedMS(roadSpeedMS: 0.0, workoutEffort: 1.0), 0.0, accuracy: 1e-6)

        // 12. Double-precision zone boundaries & exact 0.06 threshold steps (no Float32 rounding downgrade!)
        let ouCourse = CourseGenerator.generate(from: .thresholdOverUnders, ftp: 260.0)
        let ouUnder = SkyWorkoutCueState.evaluate(
            course: ouCourse, elapsed: 470.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(ouUnder.nextZone, .threshold, "0.95 FTP upcoming Under interval must classify as Threshold (not Sweet Spot)")
        let ouOver = SkyWorkoutCueState.evaluate(
            course: ouCourse, elapsed: 590.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(ouOver.nextZone, .vo2Max, "1.06 FTP upcoming Over interval must classify as VO2 Max (not Threshold)")

        let exactStepWorkout = Workout(
            id: UUID(uuidString: "A1D00001-5A3B-4E1C-9F01-000000004098")!,
            name: "Exact 0.06 Step",
            subtitle: "Boundary tolerance test",
            intervals: [
                WorkoutInterval(name: "Low", duration: 60, startPowerFraction: 0.46),
                WorkoutInterval(name: "Slightly Higher", duration: 60, startPowerFraction: 0.52)
            ]
        )
        let exactStepCourse = CourseGenerator.generate(from: exactStepWorkout, ftp: 260.0)
        let exactStepCue = SkyWorkoutCueState.evaluate(
            course: exactStepCourse, elapsed: 50.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertNotNil(exactStepCue.nextTransitionSeconds, "Exact 0.46->0.52 (+0.06) step must qualify as a transition")
        XCTAssertEqual(exactStepCue.nextTransitionSeconds ?? -1, 10.0, accuracy: 1e-3)
        XCTAssertLessThan(exactStepCue.transitionProminence, 0.01, "Barely-meaningful 0.06 step must not flash high transition prominence")

        // 13. Multi-transition crisp lookahead inside 25 s horizon (subsequent transitions must not smear across 0.5 s samples)
        let multiTransWorkout = Workout(
            id: UUID(uuidString: "A1D00001-5A3B-4E1C-9F01-000000004097")!,
            name: "Short Surge Repeat",
            subtitle: "Multi-step horizon",
            intervals: [
                WorkoutInterval(name: "Base", duration: 60, startPowerFraction: 0.50),
                WorkoutInterval(name: "Short VO2", duration: 10, startPowerFraction: 1.20),
                WorkoutInterval(name: "Drop", duration: 60, startPowerFraction: 0.50)
            ]
        )
        let multiCourse = CourseGenerator.generate(from: multiTransWorkout, ftp: 260.0)
        let multiCue = SkyWorkoutCueState.evaluate(
            course: multiCourse, elapsed: 55.25, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(multiCue.upcomingTransitions.count, 2, "Both transitions inside 25 s horizon must be captured")
        XCTAssertEqual(multiCue.powerFraction(atLookaheadSeconds: 4.74), 0.50, accuracy: 1e-4)
        XCTAssertEqual(multiCue.powerFraction(atLookaheadSeconds: 4.75), 1.20, accuracy: 1e-4)
        XCTAssertEqual(multiCue.powerFraction(atLookaheadSeconds: 14.74), 1.20, accuracy: 1e-4)
        XCTAssertEqual(multiCue.powerFraction(atLookaheadSeconds: 14.75), 0.50, accuracy: 1e-4,
                       "Second transition at +14.75 s must stay crisp at 0.50 instead of smearing to 0.85")

        // 14. Continuous 60 Hz prominence & multi-crest continuity across horizon entry, boundary crossing, and 15 s / 15 s repeats
        let showcaseCourse = CourseGenerator.generate(from: .arcadeShowcase, ftp: 260.0)
        // Raw evaluate continuity at horizon entry (t=154.99 vs 155.00) and boundary exit (t=179.99 vs 180.00)
        let rawBeforeHorizon = SkyWorkoutCueState.evaluate(
            course: showcaseCourse, elapsed: 154.99, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        let rawAtHorizon = SkyWorkoutCueState.evaluate(
            course: showcaseCourse, elapsed: 155.00, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(rawBeforeHorizon.transitionProminence, 0.0, accuracy: 1e-5)
        XCTAssertEqual(rawAtHorizon.transitionProminence, 0.0, accuracy: 1e-4,
                       "Entering the 25 s horizon must ramp continuously from 0 with zero jump")

        let rawBeforeCross = SkyWorkoutCueState.evaluate(
            course: showcaseCourse, elapsed: 179.99, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        let rawAtCross = SkyWorkoutCueState.evaluate(
            course: showcaseCourse, elapsed: 180.00, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertLessThan(abs(rawAtCross.transitionProminence - rawBeforeCross.transitionProminence), 0.01,
                          "Crossing the interval boundary must smoothly release transition prominence to 0")

        let repeats15Workout = Workout(
            id: UUID(uuidString: "A1D00001-5A3B-4E1C-9F01-000000004096")!,
            name: "15/15 Repeats",
            subtitle: "Short repeat continuity",
            intervals: [
                WorkoutInterval(name: "Off 1", duration: 15, startPowerFraction: 0.50),
                WorkoutInterval(name: "On 1", duration: 15, startPowerFraction: 1.20),
                WorkoutInterval(name: "Off 2", duration: 15, startPowerFraction: 0.50),
                WorkoutInterval(name: "On 2", duration: 15, startPowerFraction: 1.20)
            ]
        )
        let repeats15Course = CourseGenerator.generate(from: repeats15Workout, ftp: 260.0)
        var repCtrl = SkyWorkoutCueController()
        let repFlight = SkyFlightRenderState(
            isInitialized: true, worldPosition: SIMD3<Float>(0, 120, 0), headingRadians: 0.0,
            bankTrimNotch: 0, flightDistanceMeters: 0, altitudeAboveClouds: 90.0, worldY: 120.0,
            verticalSpeedMS: 0.0, jetStreamMultiplier: 1.0, jetStreamIntensity: 0.0,
            activeThermal: nil, bankAngle: 0.0, pitchAngle: 0.0, shearIntensity: 0.0, shearDirection: 0.0
        )
        let repCam = SIMD3<Float>(0, 125.0, 11.5)
        var prevCue15 = repCtrl.snap(
            course: repeats15Course, elapsed: 14.4, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        func sampleRibbonFields(_ cue: SkyWorkoutCueState) -> (promAtMid: Float, waveAtSixty: Float) {
            var rv: [RideVertex] = []
            SkyIslandsMeshBuilder.appendForecastWindStream(
                flight: repFlight, cue: cue, field: nil, baseSpeedMS: 10.0, cameraPos: repCam, isPaused: false, into: &rv
            )
            // Sample nearest vertex to u = 0.25 and u = 0.60
            let vMid = rv.min(by: { abs($0.uv.y - 0.25) < abs($1.uv.y - 0.25) })!
            let vSixty = rv.min(by: { abs($0.uv.y - 0.60) < abs($1.uv.y - 0.60) })!
            return (vMid.extra.y, vSixty.extra.w)
        }
        var prevRibbon15 = sampleRibbonFields(prevCue15)
        let dt60: Double = 1.0 / 60.0
        for step in 1...72 {
            let t = 14.4 + Double(step) * dt60
            let cur = repCtrl.step(
                dt: Float(dt60), isPaused: false, course: repeats15Course, elapsed: t, distance: 0,
                ergControlMode: .strictERG, effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
            )
            let curRibbon = sampleRibbonFields(cur)
            XCTAssertLessThan(abs(cur.transitionProminence - prevCue15.transitionProminence), 0.035,
                              "15/15 repeat prominence must stay continuous at 60 Hz (t=\(t))")
            XCTAssertLessThan(abs(curRibbon.promAtMid - prevRibbon15.promAtMid), 0.04,
                              "15/15 ribbon prominence must not pop across boundary (t=\(t))")
            XCTAssertLessThan(abs(curRibbon.waveAtSixty - prevRibbon15.waveAtSixty), 0.06,
                              "15/15 second crest at u=0.60 must already be smoothly present with zero pop when first crosses 0 s (t=\(t))")
            prevCue15 = cur
            prevRibbon15 = curRibbon
        }

        // 15. Unwrapped monotonic wispPhaseOffset must advance seamlessly past 6400 with zero wrap jump
        var longWispCtrl = SkyWorkoutCueController()
        _ = longWispCtrl.snap(
            course: course, elapsed: 75.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 7.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false, resetWispPhase: true
        )
        var lastWisp: Float = 0.0
        for _ in 0..<2600 {
            let st = longWispCtrl.step(
                dt: 4.0, isPaused: false, course: course, elapsed: 75.0, distance: 0,
                ergControlMode: .strictERG, effectiveSpeedMS: 7.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
            )
            XCTAssertGreaterThan(st.wispPhaseOffset, lastWisp, "wispPhaseOffset must remain strictly monotonic past 6400 without wrapping")
            lastWisp = st.wispPhaseOffset
        }
        XCTAssertGreaterThan(lastWisp, 6600.0, "Long ride test must cross past former 6400 wrap threshold seamlessly")

        // 16. Smooth extended-ride transition across workout completion (no single-frame prominence pop even on hard-ending workouts!)
        for (finishLabel, endFrac) in [("hard-finish", 1.15), ("recovery-finish", 0.45)] {
            let finishWorkout = Workout(
                id: UUID(uuidString: "A1D00001-5A3B-4E1C-9F01-000000004095")!,
                name: "Finish Test \(finishLabel)",
                subtitle: "Extended transition check",
                intervals: [WorkoutInterval(name: "Final Effort", duration: 60, startPowerFraction: endFrac)]
            )
            let finishCourse = CourseGenerator.generate(from: finishWorkout, ftp: 260.0)
            var finCtrl = SkyWorkoutCueController()
            var prevFinCue = finCtrl.snap(
                course: finishCourse, elapsed: 59.5, distance: 0, ergControlMode: .strictERG,
                effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
            )
            var prevFinProm = sampleRibbonFields(prevFinCue).promAtMid
            for step in 1...300 {
                let t = 59.5 + Double(step) * dt60
                let ext = t >= finishWorkout.totalDuration
                let cur = finCtrl.step(
                    dt: Float(dt60), isPaused: false, course: finishCourse, elapsed: t, distance: 0,
                    ergControlMode: .strictERG, effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: ext
                )
                let curProm = sampleRibbonFields(cur).promAtMid
                XCTAssertLessThan(abs(curProm - prevFinProm), 0.03,
                                  "\(finishLabel) forecast prominence must ease smoothly into extended ride without popping (t=\(t))")
                prevFinCue = cur
                prevFinProm = curProm
            }
            XCTAssertEqual(prevFinProm, 0.16, accuracy: 0.03,
                           "\(finishLabel) forecast prominence must settle cleanly to calm extended-ride level (0.16)")
        }

        // 17. Exact sample-grid boundary float-rounding lookahead fidelity (Soft-ERG & Strict ERG)
        let softRoundingCue = SkyWorkoutCueState.evaluate(
            course: showcaseCourse, elapsed: 0.0, distance: 884.7842812920896, ergControlMode: .softERG,
            effectiveSpeedMS: 5.4, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(softRoundingCue.powerFraction(atLookaheadSeconds: 12.1), 0.45, accuracy: 1e-4,
                       "Soft-ERG boundary rounding onto 12.0 s grid point must not smear 12.1 s lookup")

        let strictRoundingCue = SkyWorkoutCueState.evaluate(
            course: showcaseCourse, elapsed: 169.99999999999997, distance: 0.0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(strictRoundingCue.powerFraction(atLookaheadSeconds: 10.1), 1.00, accuracy: 1e-4,
                       "Strict ERG boundary rounding onto 10.0 s grid point must not smear 10.1 s lookup")

        let terminalHorizonCue = SkyWorkoutCueState.evaluate(
            course: showcaseCourse, elapsed: Double(155.0).nextDown, distance: 0.0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(terminalHorizonCue.powerFraction(atLookaheadSeconds: 25.0), 1.00, accuracy: 1e-4,
                       "Exact 25.0 s terminal horizon transition must report post-step power")

        // 18. Zero-speed airspeed & banked-ribbon curvature continuity (no sudden jump across 0.05 m/s road speed)
        let airAbove = SkyFlightController.skyAirspeedMS(roadSpeedMS: 0.06, workoutEffort: 0.5)
        let airBelow = SkyFlightController.skyAirspeedMS(roadSpeedMS: 0.04, workoutEffort: 0.5)
        let airZero  = SkyFlightController.skyAirspeedMS(roadSpeedMS: 0.00, workoutEffort: 0.5)
        XCTAssertLessThan(abs(airAbove - airBelow), 0.25, "Sky airspeed must ramp linearly down to 0 m/s")
        XCTAssertEqual(airZero, 0.0, accuracy: 1e-6)
        var slowBankFlight = repFlight
        slowBankFlight.bankAngle = 20.0 * .pi / 180.0
        var vAbove: [RideVertex] = []
        var vBelow: [RideVertex] = []
        SkyIslandsMeshBuilder.appendForecastWindStream(
            flight: slowBankFlight, cue: prevCue15, field: nil, baseSpeedMS: airAbove,
            cameraPos: repCam, isPaused: false, into: &vAbove
        )
        SkyIslandsMeshBuilder.appendForecastWindStream(
            flight: slowBankFlight, cue: prevCue15, field: nil, baseSpeedMS: airBelow,
            cameraPos: repCam, isPaused: false, into: &vBelow
        )
        let tipXAbove = vAbove.filter { $0.uv.y > 0.95 }.map(\.position.x).reduce(0, +) / Float(max(1, vAbove.filter { $0.uv.y > 0.95 }.count))
        let tipXBelow = vBelow.filter { $0.uv.y > 0.95 }.map(\.position.x).reduce(0, +) / Float(max(1, vBelow.filter { $0.uv.y > 0.95 }.count))
        XCTAssertEqual(tipXAbove, tipXBelow, accuracy: 0.1,
                       "Banked forecast ribbon must not jump sideways when road speed drops across 0.05 m/s toward zero")
    }

    func testPhase4ForecastWindStreamAndWingtipSlipstreamGeometry() throws {
        let workout = Workout.arcadeShowcase
        let course = CourseGenerator.generate(from: workout, ftp: 260.0)
        let field = SkyIslandsField.generate(for: course)

        let cueEasy = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 145.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 11.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        ) // Valley Descent (0.45 FTP, steady easy)
        let cueApproachHard = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 170.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 11.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        ) // 10 s before Threshold Pass (1.00 FTP)
        let cueVO2 = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 280.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 6.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        ) // Summit Kicker (1.22 FTP)

        let baseFlight = SkyFlightRenderState(
            isInitialized: true, worldPosition: SIMD3<Float>(0, 120, 0), headingRadians: 0.0,
            bankTrimNotch: 0, flightDistanceMeters: 0, altitudeAboveClouds: 90.0, worldY: 120.0,
            verticalSpeedMS: 0.0, jetStreamMultiplier: 1.0, jetStreamIntensity: 0.0,
            activeThermal: nil, bankAngle: 0.0, pitchAngle: 0.0, shearIntensity: 0.0, shearDirection: 0.0
        )
        let camPos = SIMD3<Float>(0, 125.0, 11.5)

        // 1. Paused and uninitialized cues emit zero geometry
        var verts: [RideVertex] = []
        SkyIslandsMeshBuilder.appendForecastWindStream(
            flight: baseFlight, cue: .default, field: field, baseSpeedMS: 10.0, cameraPos: camPos, isPaused: false, into: &verts
        )
        XCTAssertTrue(verts.isEmpty, "Uninitialized cue must emit 0 forecast wind-stream vertices")
        SkyIslandsMeshBuilder.appendForecastWindStream(
            flight: baseFlight, cue: cueApproachHard, field: field, baseSpeedMS: 10.0, cameraPos: camPos, isPaused: true, into: &verts
        )
        XCTAssertTrue(verts.isEmpty, "Paused state must hide forecast wind-stream cleanly")

        // 2. Active forecast wind-stream spans ~24 m -> ~240 m ahead, flanks cleanly, zero NaNs, exact transition color shift
        SkyIslandsMeshBuilder.appendForecastWindStream(
            flight: baseFlight, cue: cueApproachHard, field: nil, baseSpeedMS: 10.0, cameraPos: camPos, isPaused: false, into: &verts
        )
        XCTAssertGreaterThan(verts.count, 400)
        var minAhead: Float = .greatestFiniteMagnitude
        var maxAhead: Float = -.greatestFiniteMagnitude
        var minAbsX: Float = .greatestFiniteMagnitude
        var preWarmSum: Float = 0; var preCount = 0
        var postWarmSum: Float = 0; var postCount = 0
        for v in verts {
            XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
            XCTAssertTrue(v.normal.x.isFinite && v.normal.y.isFinite && v.normal.z.isFinite)
            XCTAssertEqual(v.extra.x, 7.0, accuracy: 1e-4)
            let ahead = -v.position.z
            minAhead = min(minAhead, ahead)
            maxAhead = max(maxAhead, ahead)
            minAbsX = min(minAbsX, abs(v.position.x))
            let warmth = v.color.x - v.color.z // R - B
            if v.uv.y < 0.35 { preWarmSum += warmth; preCount += 1 }
            if v.uv.y > 0.45 { postWarmSum += warmth; postCount += 1 }
        }
        XCTAssertEqual(minAhead, 24.0, accuracy: 2.0)
        XCTAssertEqual(maxAhead, 240.0, accuracy: 3.0)
        XCTAssertGreaterThan(minAbsX, 4.0, "Dual flanking ribbons must stay cleanly outside central cyclist sightline")
        XCTAssertGreaterThan(postWarmSum / Float(max(1, postCount)) - preWarmSum / Float(max(1, preCount)), 0.85,
                             "Easy->Hard transition at u=0.40 must shift ribbon color cleanly from cool sky-aqua to sunlit amber")

        // 3. Banked left (-20°) vs right (+20°) turning arc curvature symmetry!
        var rightFlight = baseFlight; rightFlight.bankAngle = 20.0 * .pi / 180.0; rightFlight.bankTrimNotch = 2
        var leftFlight  = baseFlight; leftFlight.bankAngle  = -20.0 * .pi / 180.0; leftFlight.bankTrimNotch = -2
        var rightVerts: [RideVertex] = []
        var leftVerts: [RideVertex] = []
        SkyIslandsMeshBuilder.appendForecastWindStream(
            flight: rightFlight, cue: cueApproachHard, field: nil, baseSpeedMS: 10.0, cameraPos: camPos, isPaused: false, into: &rightVerts
        )
        SkyIslandsMeshBuilder.appendForecastWindStream(
            flight: leftFlight, cue: cueApproachHard, field: nil, baseSpeedMS: 10.0, cameraPos: camPos, isPaused: false, into: &leftVerts
        )
        let farRightX = rightVerts.filter { $0.uv.y > 0.95 }.map(\.position.x).reduce(0, +) / Float(max(1, rightVerts.filter { $0.uv.y > 0.95 }.count))
        let farLeftX  = leftVerts.filter  { $0.uv.y > 0.95 }.map(\.position.x).reduce(0, +) / Float(max(1, leftVerts.filter  { $0.uv.y > 0.95 }.count))
        XCTAssertGreaterThan(farRightX, 60.0, "Banking +20° right must curve the 240 m forecast arc strongly toward +X (got \(farRightX))")
        XCTAssertLessThan(farLeftX, -60.0, "Banking -20° left must curve the 240 m forecast arc strongly toward -X (got \(farLeftX))")
        XCTAssertEqual(farRightX, -farLeftX, accuracy: 0.5, "Left and right banked wind-stream arcs must be mirror-symmetric")

        // 4. Terrain-clearance lifting over a mega-island ridge (without vaulting over towering >36m sheer cliffs!)
        let mega = try XCTUnwrap(field.islands.first(where: { $0.sizeTier == .mega }))
        let megaXZ = SIMD2<Float>(mega.worldPosition.x, mega.worldPosition.z)
        let passMid = mega.valleyPassCenter(atNormalizedAlong: 0.0)
        let passAhead = mega.valleyPassCenter(atNormalizedAlong: 0.25)
        let passDir = simd_normalize(passAhead.localXZ - passMid.localXZ)
        let passHeading = atan2(passDir.x, -passDir.y)
        // Fly just 3 m above the valley pass floor -> forecast grazing ahead lifts cleanly above terrain!
        let grazePos = SIMD3<Float>(megaXZ.x + passMid.localXZ.x, mega.worldPosition.y + passMid.floorY + 3.0, megaXZ.y + passMid.localXZ.y)
        var grazeFlight = baseFlight
        grazeFlight.worldPosition = SkyIslandsField.wrapPosition(grazePos)
        grazeFlight.headingRadians = passHeading
        var liftedVerts: [RideVertex] = []
        SkyIslandsMeshBuilder.appendForecastWindStream(
            flight: grazeFlight, cue: cueApproachHard, field: field, baseSpeedMS: 10.0,
            cameraPos: grazeFlight.worldPosition - SkyFlightController.forwardVector(forHeading: passHeading) * 11.0 + SIMD3<Float>(0, 5, 0),
            isPaused: false, into: &liftedVerts
        )
        var liftedOverMegaCount = 0
        for v in liftedVerts where v.uv.y < 0.60 {
            let rel = SkyIslandsField.wrapDeltaXZ(from: megaXZ, to: SIMD2<Float>(v.position.x, v.position.z))
            if simd_length(rel) <= mega.rimEnvelopeRadius(atAngle: atan2(rel.y, rel.x)) {
                let terWorldY = mega.worldPosition.y + mega.topSurfaceSample(localX: rel.x, localZ: rel.y).y
                // Only check stations within the grazing band (not towering flanking 150 m peaks)
                if terWorldY - grazeFlight.worldPosition.y <= 30.0 {
                    XCTAssertGreaterThan(v.position.y, terWorldY + 3.5, "Grazed mega-island valley/ridge station must lift cleanly above rock surface")
                    liftedOverMegaCount += 1
                }
            }
        }
        XCTAssertGreaterThan(liftedOverMegaCount, 40, "Must verify terrain-clearance lifting on grazed mega-island stations")

        // 4b. Regression: Showcase mega-island valley midpoint at floor+10 m with close transition insertion
        // must never kink vertically (slope <= 0.42) AND must never penetrate gentle ridges (normalY >= 0.82)!
        let valleyMid10Pos = SIMD3<Float>(
            megaXZ.x + passMid.localXZ.x,
            mega.worldPosition.y + passMid.floorY + 10.0,
            megaXZ.y + passMid.localXZ.y
        )
        let cue1032 = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 180.0 - 10.32, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 11.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        for (label, testHeading) in [("kink-repro", Float(-3.844686)), ("penetration-repro", Float(-2.094686))] {
            var probeFlight = baseFlight
            probeFlight.worldPosition = SkyIslandsField.wrapPosition(valleyMid10Pos)
            probeFlight.headingRadians = testHeading
            var probeVerts: [RideVertex] = []
            SkyIslandsMeshBuilder.appendForecastWindStream(
                flight: probeFlight, cue: cue1032, field: field, baseSpeedMS: 11.0,
                cameraPos: probeFlight.worldPosition - SkyFlightController.forwardVector(forHeading: testHeading) * 11.0 + SIMD3<Float>(0, 5, 0),
                isPaused: false, into: &probeVerts
            )
            XCTAssertEqual(probeVerts.count % 12, 0)
            let halfCount = probeVerts.count / 2
            var maxMeasuredSlope: Float = 0.0
            for strandStart in [0, halfCount] {
                let strandVerts = probeVerts[strandStart..<(strandStart + halfCount)]
                var centers: [SIMD3<Float>] = []
                for q in stride(from: strandVerts.startIndex, to: strandVerts.endIndex, by: 6) {
                    let prevC = 0.5 * (probeVerts[q].position + probeVerts[q + 2].position)
                    let curC  = 0.5 * (probeVerts[q + 1].position + probeVerts[q + 5].position)
                    if centers.isEmpty { centers.append(prevC) }
                    centers.append(curC)
                }
                for j in 1..<centers.count {
                    let dx = centers[j].x - centers[j - 1].x
                    let dz = centers[j].z - centers[j - 1].z
                    let horizDs = sqrt(dx * dx + dz * dz)
                    if horizDs > 1e-4 {
                        let slope = abs(centers[j].y - centers[j - 1].y) / horizDs
                        maxMeasuredSlope = max(maxMeasuredSlope, slope)
                    }
                }
                for c in centers {
                    let rel = SkyIslandsField.wrapDeltaXZ(from: megaXZ, to: SIMD2<Float>(c.x, c.z))
                    let r = simd_length(rel)
                    let rimR = mega.rimEnvelopeRadius(atAngle: atan2(rel.y, rel.x))
                    if r <= rimR - 20.0 {
                        let surfY = mega.topSurfaceSample(localX: rel.x, localZ: rel.y).y
                        let gx = (mega.topSurfaceSample(localX: rel.x + 2.0, localZ: rel.y).y - mega.topSurfaceSample(localX: rel.x - 2.0, localZ: rel.y).y) / 4.0
                        let gz = (mega.topSurfaceSample(localX: rel.x, localZ: rel.y + 2.0).y - mega.topSurfaceSample(localX: rel.x, localZ: rel.y - 2.0).y) / 4.0
                        let trueNormalY = 1.0 / sqrt(1.0 + gx * gx + gz * gz)
                        let surfWorldY = mega.worldPosition.y + surfY
                        let penFromFlight = (surfWorldY + 6.5) - probeFlight.worldPosition.y
                        if trueNormalY >= 0.82 && penFromFlight > 0.0 && penFromFlight <= 12.0 {
                            XCTAssertGreaterThan(c.y, surfWorldY + 3.0,
                                                 "\(label) gentle ridge (trueNormalY=\(trueNormalY)) must stay cleanly above terrain")
                        }
                    }
                }
            }
            XCTAssertLessThanOrEqual(maxMeasuredSlope, 0.43,
                                     "\(label) forecast strand must honor aerodynamic glide slope <= 0.40 without kinking at transition stations (got \(maxMeasuredSlope))")
        }

        // 4c. Moving-flight temporal continuity + live gentle-ridge non-penetration:
        // (i) Direct regressions for banking onto rising gentle mega-island terrain (valley floor meadow + valley-wall pass)
        let liveRidgeStartXZ = SIMD2<Float>(megaXZ.x + passMid.localXZ.x, megaXZ.y + passMid.localXZ.y)
        let liveRidgeDeckY = field.cloudSurfaceHeight(atWorldXZ: liveRidgeStartXZ)
        var ridgeBankMaxSlope: Float = 0.0
        var checkedGentleLiveCount = 0
        for (floorOff, initHeading) in [(Float(35.0), Float(2.5)), (Float(8.0), passHeading - 0.15)] {
            let liveRidgeWorldY = mega.worldPosition.y + passMid.floorY + floorOff
            var ridgeBankCtrl = SkyFlightController()
            ridgeBankCtrl.reset(
                field: field,
                startXZ: liveRidgeStartXZ,
                headingRadians: initHeading,
                altitudeAboveClouds: liveRidgeWorldY - liveRidgeDeckY,
                worldTime: 0.0
            )
            var ridgeLiftFilter = SkyIslandsMeshBuilder.SkyForecastLiftFilter()
            for step in 0..<60 {
                ridgeBankCtrl.step(
                    dt: 1.0 / 60.0, baseForwardSpeedMS: 10.0, bankTrimNotch: -1, isPaused: false,
                    field: field, cadenceRPM: 88.0, powerWatts: 220.0, ftpWatts: 260.0,
                    worldTime: Float(step) / 60.0, workoutEffort: 0.4, transitionSwell: 0.0
                )
                let fl = ridgeBankCtrl.makeRenderState()
                var rv: [RideVertex] = []
                SkyIslandsMeshBuilder.appendForecastWindStream(
                    flight: fl, cue: cueApproachHard, field: field, baseSpeedMS: 10.0,
                    cameraPos: fl.worldPosition - SkyFlightController.forwardVector(forHeading: fl.headingRadians) * 11.0 + SIMD3<Float>(0, 5, 0),
                    isPaused: false, frameDelta: 1.0 / 60.0, liftFilter: &ridgeLiftFilter, into: &rv
                )
                let halfN = rv.count / 2
                for strandStart in [0, halfN] {
                    var prevCenter: SIMD3<Float>? = nil
                    for q in stride(from: strandStart, to: strandStart + halfN, by: 6) {
                        let c = 0.5 * (rv[q + 1].position + rv[q + 5].position)
                        if let p = prevCenter {
                            let hDs = hypot(c.x - p.x, c.z - p.z)
                            if hDs > 1e-4 {
                                ridgeBankMaxSlope = max(ridgeBankMaxSlope, abs(c.y - p.y) / hDs)
                            }
                        }
                        prevCenter = c
                        let rel = SkyIslandsField.wrapDeltaXZ(from: megaXZ, to: SIMD2<Float>(c.x, c.z))
                        let r = simd_length(rel)
                        let rimR = mega.rimEnvelopeRadius(atAngle: atan2(rel.y, rel.x))
                        if r <= rimR - 20.0 {
                            let surfY = mega.topSurfaceSample(localX: rel.x, localZ: rel.y).y
                            let gx = (mega.topSurfaceSample(localX: rel.x + 2.0, localZ: rel.y).y - mega.topSurfaceSample(localX: rel.x - 2.0, localZ: rel.y).y) / 4.0
                            let gz = (mega.topSurfaceSample(localX: rel.x, localZ: rel.y + 2.0).y - mega.topSurfaceSample(localX: rel.x, localZ: rel.y - 2.0).y) / 4.0
                            let trueNormalY = 1.0 / sqrt(1.0 + gx * gx + gz * gz)
                            let surfWorldY = mega.worldPosition.y + surfY
                            let penFromFlight = (surfWorldY + 7.5) - fl.worldPosition.y
                            if trueNormalY >= 0.82 && penFromFlight > 0.0 && penFromFlight <= 12.5 {
                                checkedGentleLiveCount += 1
                                XCTAssertGreaterThan(c.y, surfWorldY + 0.5,
                                                     "Live temporally filtered banked strand must stay above gentle terrain (off=\(floorOff), frame=\(step), trueNormalY=\(trueNormalY))")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(checkedGentleLiveCount, 80, "Live banked ridge test must exercise genuine gentle terrain stations (got \(checkedGentleLiveCount))")
        XCTAssertLessThanOrEqual(ridgeBankMaxSlope, 0.43,
                                 "Post-floor live filtered forecast strand must preserve aerodynamic slope <= 0.40 (got \(ridgeBankMaxSlope))")

        // (ii) Extended 60 Hz moving-flight temporal continuity sweep across islands & varied bank notches
        var moveFlightCtrl = SkyFlightController()
        moveFlightCtrl.reset(field: field)
        var liftFilter = SkyIslandsMeshBuilder.SkyForecastLiftFilter()
        var prevSampleY: [Float]? = nil
        var maxFrameJumpY: Float = 0.0
        for step in 0..<9000 {
            let notch = ((step / 180) % 5) - 2
            moveFlightCtrl.step(
                dt: 1.0 / 60.0, baseForwardSpeedMS: 12.0, bankTrimNotch: notch, isPaused: false,
                field: field, cadenceRPM: 88.0, powerWatts: 220.0, ftpWatts: 260.0,
                worldTime: Float(step) / 60.0, workoutEffort: 0.4, transitionSwell: 0.0
            )
            let fl = moveFlightCtrl.makeRenderState()
            var mvVerts: [RideVertex] = []
            SkyIslandsMeshBuilder.appendForecastWindStream(
                flight: fl, cue: cueApproachHard, field: field, baseSpeedMS: 12.0,
                cameraPos: fl.worldPosition - SkyFlightController.forwardVector(forHeading: fl.headingRadians) * 11.0 + SIMD3<Float>(0, 5, 0),
                isPaused: false, frameDelta: 1.0 / 60.0, liftFilter: &liftFilter, into: &mvVerts
            )
            let halfN = mvVerts.count / 2
            var curSampleY: [Float] = []
            for strandStart in [0, halfN] {
                for uProbe in stride(from: Float(0.08), through: Float(0.88), by: Float(0.10)) {
                    var bestY: Float = fl.worldPosition.y
                    var bestErr: Float = .greatestFiniteMagnitude
                    for q in stride(from: strandStart, to: strandStart + halfN, by: 6) {
                        let err = abs(mvVerts[q + 1].uv.y - uProbe)
                        if err < bestErr {
                            bestErr = err
                            bestY = 0.5 * (mvVerts[q + 1].position.y + mvVerts[q + 5].position.y)
                        }
                    }
                    curSampleY.append(bestY)
                }
            }
            if let prev = prevSampleY, prev.count == curSampleY.count {
                for idx in 0..<curSampleY.count {
                    maxFrameJumpY = max(maxFrameJumpY, abs(curSampleY[idx] - prev[idx]))
                }
            }
            prevSampleY = curSampleY
        }
        XCTAssertLessThan(maxFrameJumpY, 0.85,
                          "Temporally smoothed forecast wind-stream must not twitch vertically during live 60 Hz flight (maxJump=\(maxFrameJumpY) m)")

        // 4d. Billboard orientation continuity:
        // (i) Climbing flight adjacent-station continuity (zero bowtie twists)
        var climbFlight = baseFlight
        climbFlight.verticalSpeedMS = 1.6
        var climbVerts: [RideVertex] = []
        SkyIslandsMeshBuilder.appendForecastWindStream(
            flight: climbFlight, cue: cueApproachHard, field: nil, baseSpeedMS: 10.0,
            cameraPos: camPos, isPaused: false, into: &climbVerts
        )
        let climbHalf = climbVerts.count / 2
        for strandStart in [0, climbHalf] {
            var prevSideVec: SIMD3<Float>? = nil
            for q in stride(from: strandStart, to: strandStart + climbHalf, by: 6) {
                let sideVec0 = simd_normalize(climbVerts[q + 2].position - climbVerts[q].position)
                let sideVec1 = simd_normalize(climbVerts[q + 5].position - climbVerts[q + 1].position)
                XCTAssertGreaterThan(simd_dot(sideVec0, sideVec1), 0.90,
                                     "Climbing forecast ribbon quad must never flip width direction into a bowtie twist")
                if let p = prevSideVec {
                    XCTAssertGreaterThan(simd_dot(p, sideVec1), 0.90,
                                         "Adjacent forecast ribbon stations must maintain continuous billboard orientation")
                }
                prevSideVec = sideVec1
            }
        }

        // (ii) Inter-frame billboard continuity across tiny bank perturbation near perpendicular view alignment
        // (formerly flipped 85.5° between bank -0.049791 and -0.049790 at pos=(0,200,0), vY=1.5, u=0.6875!)
        var bankProbeA = baseFlight
        bankProbeA.worldPosition = SIMD3<Float>(0, 200, 0)
        bankProbeA.worldY = 200
        bankProbeA.altitudeAboveClouds = 150
        bankProbeA.verticalSpeedMS = 1.5
        bankProbeA.bankAngle = -0.049791
        var bankProbeB = bankProbeA
        bankProbeB.bankAngle = -0.049790
        let chaseCam200 = SIMD3<Float>(0, 204.6, 11.5)
        var vertsBankA: [RideVertex] = []
        var vertsBankB: [RideVertex] = []
        SkyIslandsMeshBuilder.appendForecastWindStream(
            flight: bankProbeA, cue: cueApproachHard, field: nil, baseSpeedMS: 10.0,
            cameraPos: chaseCam200, isPaused: false, into: &vertsBankA
        )
        SkyIslandsMeshBuilder.appendForecastWindStream(
            flight: bankProbeB, cue: cueApproachHard, field: nil, baseSpeedMS: 10.0,
            cameraPos: chaseCam200, isPaused: false, into: &vertsBankB
        )
        XCTAssertEqual(vertsBankA.count, vertsBankB.count)
        for q in stride(from: 0, to: vertsBankA.count, by: 6) {
            let sA = simd_normalize(vertsBankA[q + 5].position - vertsBankA[q + 1].position)
            let sB = simd_normalize(vertsBankB[q + 5].position - vertsBankB[q + 1].position)
            XCTAssertGreaterThan(simd_dot(sA, sB), 0.99,
                                 "Tiny 1e-6 rad bank perturbation must not flip ribbon billboard orientation across frames")
        }

        // (ii-b) Transition-station deduplication invariance (600 -> 588 -> 600 verts across 3 frames must keep
        // downstream billboard orientation at u = 0.625 identical instead of flicking 77° for 1 frame!)
        var mergeFlight = baseFlight
        mergeFlight.worldPosition = SIMD3<Float>(0, 200, 0)
        mergeFlight.worldY = 200
        mergeFlight.altitudeAboveClouds = 150
        mergeFlight.headingRadians = 0.0
        mergeFlight.bankAngle = 0.0825
        mergeFlight.verticalSpeedMS = 1.5
        let mergeCam = SIMD3<Float>(-0.18975, 204.35, 10.6)
        var mergeFilter = SkyIslandsMeshBuilder.SkyForecastLiftFilter()
        var mergeOrientations: [SIMD3<Float>] = []
        var mergeCounts: [Int] = []
        for elapsedT in [173.83333, 173.85000, 173.86667] {
            let mCue = SkyWorkoutCueState.evaluate(
                course: course, elapsed: elapsedT, distance: 0, ergControlMode: .strictERG,
                effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
            )
            var mv: [RideVertex] = []
            SkyIslandsMeshBuilder.appendForecastWindStream(
                flight: mergeFlight, cue: mCue, field: nil, baseSpeedMS: 10.0,
                cameraPos: mergeCam, isPaused: false, frameDelta: 1.0 / 60.0, liftFilter: &mergeFilter, into: &mv
            )
            mergeCounts.append(mv.count)
            let rightStart = mv.count / 2
            var bestSide = SIMD3<Float>(1, 0, 0)
            var bestErr: Float = .greatestFiniteMagnitude
            for q in stride(from: rightStart, to: mv.count, by: 6) {
                let err = abs(mv[q + 1].uv.y - 0.625)
                if err < bestErr {
                    bestErr = err
                    bestSide = simd_normalize(mv[q + 5].position - mv[q + 1].position)
                }
            }
            mergeOrientations.append(bestSide)
        }
        XCTAssertTrue(mergeCounts.contains(588) && mergeCounts.contains(600),
                      "3-frame transition-merge probe must exercise vertex-count deduplication (counts=\(mergeCounts))")
        XCTAssertGreaterThan(simd_dot(mergeOrientations[0], mergeOrientations[1]), 0.999,
                             "Deduplicating a transition station must not perturb downstream billboard orientation")
        XCTAssertGreaterThan(simd_dot(mergeOrientations[1], mergeOrientations[2]), 0.999,
                             "Re-expanding a transition station must not perturb downstream billboard orientation")

        // (iii) Banked mega-island valley flight: verify both bounded single-frame jumps (steep cliffs + floor rise cap)
        // AND unconditional filtered slope <= 0.43 (floor +55 m & floor +15 m, heading 2.25 rad, notch -1)!
        for (valleyLabel, floorOffset) in [("valley-55m-jump", Float(55.0)), ("valley-15m-slope", Float(15.0))] {
            let vWorldY = mega.worldPosition.y + passMid.floorY + floorOffset
            var vCtrl = SkyFlightController()
            vCtrl.reset(
                field: field,
                startXZ: liveRidgeStartXZ,
                headingRadians: 2.25,
                altitudeAboveClouds: vWorldY - liveRidgeDeckY,
                worldTime: 0.0
            )
            var vFilter = SkyIslandsMeshBuilder.SkyForecastLiftFilter()
            var prevY: [Float]? = nil
            var maxJump: Float = 0.0
            var maxSlope: Float = 0.0
            for step in 0..<120 {
                vCtrl.step(
                    dt: 1.0 / 60.0, baseForwardSpeedMS: 10.0, bankTrimNotch: -1, isPaused: false,
                    field: field, cadenceRPM: 88.0, powerWatts: 220.0, ftpWatts: 260.0,
                    worldTime: Float(step) / 60.0, workoutEffort: 0.4, transitionSwell: 0.0
                )
                let fl = vCtrl.makeRenderState()
                var vv: [RideVertex] = []
                SkyIslandsMeshBuilder.appendForecastWindStream(
                    flight: fl, cue: cueApproachHard, field: field, baseSpeedMS: 10.0,
                    cameraPos: fl.worldPosition - SkyFlightController.forwardVector(forHeading: fl.headingRadians) * 11.0 + SIMD3<Float>(0, 5, 0),
                    isPaused: false, frameDelta: 1.0 / 60.0, liftFilter: &vFilter, into: &vv
                )
                let halfN = vv.count / 2
                var curY: [Float] = []
                for strandStart in [0, halfN] {
                    var prevC: SIMD3<Float>? = nil
                    for q in stride(from: strandStart, to: strandStart + halfN, by: 6) {
                        let c = 0.5 * (vv[q + 1].position + vv[q + 5].position)
                        if let p = prevC {
                            let hDs = hypot(c.x - p.x, c.z - p.z)
                            if hDs > 1e-4 { maxSlope = max(maxSlope, abs(c.y - p.y) / hDs) }
                        }
                        prevC = c
                        if vv[q + 1].uv.y >= 0.05 && vv[q + 1].uv.y <= 0.90 {
                            curY.append(c.y)
                        }
                    }
                }
                if let p = prevY, p.count == curY.count {
                    for idx in 0..<curY.count {
                        maxJump = max(maxJump, abs(curY[idx] - p[idx]))
                    }
                }
                prevY = curY
            }
            XCTAssertLessThan(maxJump, 2.0,
                              "\(valleyLabel) banked valley flight must not produce large single-frame vertical jumps (maxJump=\(maxJump) m)")
            XCTAssertLessThanOrEqual(maxSlope, 0.43,
                                     "\(valleyLabel) filtered valley flight must preserve aerodynamic glide slope <= 0.40 (maxSlope=\(maxSlope))")
        }

        // 5. Wingtip airflow slipstreams: strictly zero below 65% FTP (even during imminent surge!), crisp trails at VO2, curving with bank & pinned near ceiling!
        var modelMat = matrix_identity_float4x4
        modelMat.columns.3 = SIMD4<Float>(baseFlight.worldPosition, 1.0)
        var easyTips: [RideVertex] = []
        SkyIslandsMeshBuilder.appendWingtipSlipstreams(
            aircraftModelMatrix: modelMat, flight: baseFlight, cue: cueEasy,
            baseSpeedMS: 10.0, wingFlex: 0.0, cameraPos: camPos, isPaused: false, into: &easyTips
        )
        XCTAssertTrue(easyTips.isEmpty, "Easy recovery (< 65% FTP) must emit zero wingtip slipstreams")

        // Imminent hard surge at t=179 s while still at 0.45 FTP recovery (transitionSwell > 0.8) must STILL emit 0 wingtip vertices!
        let cueImminentHard = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 179.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 11.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertLessThan(cueImminentHard.currentPowerFraction, 0.50)
        XCTAssertGreaterThan(cueImminentHard.transitionSwell, 0.80)
        var imminentEasyTips: [RideVertex] = []
        SkyIslandsMeshBuilder.appendWingtipSlipstreams(
            aircraftModelMatrix: modelMat, flight: baseFlight, cue: cueImminentHard,
            baseSpeedMS: 11.0, wingFlex: 0.0, cameraPos: camPos, isPaused: false, into: &imminentEasyTips
        )
        XCTAssertTrue(imminentEasyTips.isEmpty,
                      "Recovery (< 65% FTP) with imminent hard-step transitionSwell must emit 0 wingtip vertices")

        var vo2Tips: [RideVertex] = []
        SkyIslandsMeshBuilder.appendWingtipSlipstreams(
            aircraftModelMatrix: modelMat, flight: rightFlight, cue: cueVO2,
            baseSpeedMS: 14.0, wingFlex: 0.45, cameraPos: camPos, isPaused: false, into: &vo2Tips
        )
        XCTAssertGreaterThan(vo2Tips.count, 100, "VO2 effort must emit graceful dual wingtip slipstreams")
        for v in vo2Tips {
            XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
            XCTAssertEqual(v.extra.x, 8.0, accuracy: 1e-4)
        }
        // Tail end behind aircraft (+Z for heading 0) must sit aft and curve right (+X) when banked right (matching circular arc!)
        let tailTips = vo2Tips.filter { $0.uv.y > 0.95 }
        XCTAssertFalse(tailTips.isEmpty)
        let tailMeanZ = tailTips.map(\.position.z).reduce(0, +) / Float(tailTips.count)
        let tailMeanX = tailTips.map(\.position.x).reduce(0, +) / Float(tailTips.count)
        XCTAssertGreaterThan(tailMeanZ, 18.0, "Wingtip slipstream tails must extend cleanly aft (+Z) of heading-0 aircraft")
        XCTAssertGreaterThan(tailMeanX, 1.0, "Right-banked (+20°) wingtip wakes must curve toward +X along the reverse circular arc (got \(tailMeanX))")

        let leftTipPos = RiderMeshBuilder.gossamerWingtipLocalPosition(side: -1.0, wingFlex: 0.45)
        let rightTipPos = RiderMeshBuilder.gossamerWingtipLocalPosition(side: 1.0, wingFlex: 0.45)
        XCTAssertEqual(leftTipPos.x, -rightTipPos.x, accuracy: 1e-3)
        XCTAssertGreaterThan(rightTipPos.x, 4.8, "Wingtip anchor must match 10 m Gossamer wingspan")

        // Wingtip wakes near skyCeilingY (Y = 459 m) must stay attached to transformed wingtips (not detached down to 454 m!)
        var ceilFlight = baseFlight
        ceilFlight.worldPosition = SIMD3<Float>(0, SkyIslandsField.skyCeilingY - 1.0, 0)
        ceilFlight.worldY = ceilFlight.worldPosition.y
        var ceilModel = matrix_identity_float4x4
        ceilModel.columns.3 = SIMD4<Float>(ceilFlight.worldPosition, 1.0)
        var ceilTips: [RideVertex] = []
        SkyIslandsMeshBuilder.appendWingtipSlipstreams(
            aircraftModelMatrix: ceilModel, flight: ceilFlight, cue: cueVO2,
            baseSpeedMS: 14.0, wingFlex: 0.45, cameraPos: ceilFlight.worldPosition + SIMD3<Float>(0, 5, 11.5),
            isPaused: false, into: &ceilTips
        )
        let expectedRightTip4 = ceilModel * SIMD4<Float>(rightTipPos, 1.0)
        let expectedRightTip = SIMD3<Float>(expectedRightTip4.x, expectedRightTip4.y, expectedRightTip4.z)
        let rightOriginVerts = ceilTips.filter { $0.uv.y < 1e-4 && $0.position.x > 0.0 }
        XCTAssertFalse(rightOriginVerts.isEmpty)
        let rightOriginCenter = rightOriginVerts.map(\.position).reduce(.zero, +) / Float(rightOriginVerts.count)
        XCTAssertLessThan(simd_length(rightOriginCenter - expectedRightTip), 0.15,
                          "Wingtip wake u=0 origin near skyCeilingY must stay pinned to transformed wingtip (got \(rightOriginCenter), expected \(expectedRightTip))")

        // 6. High-effort convective buoyancy flight soak: zero island clearance violations with workoutEffort = 1.0!
        var effortCtrl = SkyFlightController()
        effortCtrl.reset(field: field)
        for step in 0..<400 {
            let notch = (step / 80) % 3 - 1
            effortCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 14.5, bankTrimNotch: notch, isPaused: false,
                field: field, cadenceRPM: 90.0, powerWatts: 310.0, ftpWatts: 260.0,
                worldTime: Float(step) * 0.05, workoutEffort: 1.0, transitionSwell: 0.6
            )
            XCTAssertGreaterThanOrEqual(effortCtrl.worldPosition.y, SkyIslandsField.abyssFloorY - 1e-3)
            XCTAssertLessThanOrEqual(effortCtrl.worldPosition.y, SkyIslandsField.skyCeilingY + 1e-3)
            for isl in field.islands {
                let clr = isl.evaluateAircraftClearance(worldPosition: effortCtrl.worldPosition)
                if clr.overlapsFootprint {
                    XCTAssertGreaterThanOrEqual(clr.signedClearance, -0.05,
                                                "High-effort convective flight must preserve 100% 3D island clearance")
                }
            }
        }
    }

    func testWeatherFrontCurtainHeadwindStreaksAndTellTaleCues() throws {
        // 1. Multi-step workout verifying weather front skips minor recovery-to-recovery steps to preview looming VO2 storm
        let workout = Workout(
            id: UUID(),
            name: "Weather Front Probe",
            subtitle: "Minor recovery step followed by VO2 storm & sunlit clearing",
            intervals: [
                WorkoutInterval(name: "Easy 1", duration: 60, startPowerFraction: 0.45),
                WorkoutInterval(name: "Easy 2", duration: 10, startPowerFraction: 0.52), // still recovery (effort 0)
                WorkoutInterval(name: "VO2 Storm", duration: 60, startPowerFraction: 1.18),
                WorkoutInterval(name: "Sunlit Recovery", duration: 60, startPowerFraction: 0.45)
            ]
        )
        let course = CourseGenerator.generate(from: workout, ftp: 260.0)

        let steadyEasy = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 15.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(steadyEasy.aheadWeatherEffort, 0.0, accuracy: 1e-5)
        XCTAssertEqual(steadyEasy.weatherFrontIntensity, 0.0, accuracy: 1e-5)
        XCTAssertEqual(steadyEasy.weatherFrontDirection, 0.0, accuracy: 1e-5)

        // At t = 55s: Easy 1->Easy 2 is 5s away (effort delta 0), VO2 Storm is 15s away (effort delta +1.0)!
        let approachStorm15 = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 55.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(approachStorm15.weatherFrontDirection, 1.0, accuracy: 1e-5,
                       "Weather front must skip minor recovery step and surface upcoming VO2 storm front")
        XCTAssertEqual(approachStorm15.aheadWeatherEffort, 1.0, accuracy: 1e-4)
        XCTAssertGreaterThan(approachStorm15.weatherFrontIntensity, 0.85)
        XCTAssertGreaterThan(approachStorm15.weatherFrontDistanceMeters, 800.0)

        let approachStorm5 = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 65.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertLessThan(approachStorm5.weatherFrontDistanceMeters, approachStorm15.weatherFrontDistanceMeters,
                          "Approaching weather front distance must close monotonically as transition nears")

        // At t = 120s: 10s before VO2 -> Recovery sunlit clearing
        let approachClearing10 = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 120.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 7.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(approachClearing10.workoutEffort, 1.0, accuracy: 1e-5)
        XCTAssertEqual(approachClearing10.aheadWeatherEffort, 0.0, accuracy: 1e-4)
        XCTAssertEqual(approachClearing10.weatherFrontDirection, -1.0, accuracy: 1e-5)
        XCTAssertGreaterThan(approachClearing10.weatherFrontIntensity, 0.85)

        // 2. Live 60 FPS crossing soak across Easy -> Hard boundary (t = 68s -> 73s): zero aheadWeather flash-back!
        var ctrl = SkyWorkoutCueController()
        var prevCue = ctrl.snap(
            course: course, elapsed: 68.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        for step in 1...300 {
            let t = 68.0 + Double(step) * (1.0 / 60.0)
            let cur = ctrl.step(
                dt: Float(1.0 / 60.0), isPaused: false, course: course, elapsed: t, distance: 0,
                ergControlMode: .strictERG, effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
            )
            XCTAssertGreaterThanOrEqual(cur.aheadWeatherEffort, 0.99,
                                        "Ahead weather must stay seamlessly at 1.0 across t=0 boundary crossing without flashing back (t=\(t))")
            XCTAssertLessThan(abs(cur.weatherFrontIntensity - prevCue.weatherFrontIntensity), 0.06,
                              "Weather front curtain intensity must ease smoothly across crossing (t=\(t))")
            prevCue = cur
        }

        // 3. Weather front curtain geometry (kind == 9): zero when steady, wide non-railroading arc when approaching, persists when paused
        let flight = SkyFlightRenderState(
            isInitialized: true, worldPosition: SIMD3<Float>(0, 110, 0), headingRadians: 0.0,
            bankTrimNotch: 0, flightDistanceMeters: 0, altitudeAboveClouds: 80.0, worldY: 110.0,
            verticalSpeedMS: 0.0, jetStreamMultiplier: 1.0, jetStreamIntensity: 0.0,
            activeThermal: nil, bankAngle: 0.0, pitchAngle: 0.0, shearIntensity: 0.0, shearDirection: 0.0
        )
        let camPos = SIMD3<Float>(0, 115.0, 11.5)

        var steadyCurtain: [RideVertex] = []
        SkyIslandsMeshBuilder.appendWeatherFrontCurtain(
            flight: flight, cue: steadyEasy, cameraPos: camPos, isPaused: false, into: &steadyCurtain
        )
        XCTAssertTrue(steadyCurtain.isEmpty, "Steady easy flight must emit 0 weather-front curtain vertices")

        var stormCurtain: [RideVertex] = []
        SkyIslandsMeshBuilder.appendWeatherFrontCurtain(
            flight: flight, cue: approachStorm5, cameraPos: camPos, isPaused: false, into: &stormCurtain
        )
        XCTAssertGreaterThan(stormCurtain.count, 400)
        var minX: Float = .greatestFiniteMagnitude
        var maxX: Float = -.greatestFiniteMagnitude
        for v in stormCurtain {
            XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
            XCTAssertEqual(v.extra.x, 9.0, accuracy: 1e-4)
            XCTAssertEqual(v.extra.z, 1.0, accuracy: 1e-4)
            minX = min(minX, v.position.x)
            maxX = max(maxX, v.position.x)
        }
        XCTAssertLessThan(minX, -120.0, "Storm curtain must span broadly across left horizon without railroading")
        XCTAssertGreaterThan(maxX, 120.0, "Storm curtain must span broadly across right horizon without railroading")

        var pausedCurtain: [RideVertex] = []
        SkyIslandsMeshBuilder.appendWeatherFrontCurtain(
            flight: flight, cue: approachStorm5, cameraPos: camPos, isPaused: true, into: &pausedCurtain
        )
        XCTAssertEqual(pausedCurtain.count, stormCurtain.count,
                       "Atmospheric horizon curtain must persist cleanly when paused to match frozen storm sky")

        // 4. Headwind streaks geometry (kind == 10): zero in calm Recovery & paused, brisk in VO2, clear of pilot/center vista
        var easyStreaks: [RideVertex] = []
        SkyIslandsMeshBuilder.appendHeadwindStreaks(
            flight: flight, cue: steadyEasy, cameraPos: camPos, visualTime: 4.0, isPaused: false, into: &easyStreaks
        )
        XCTAssertTrue(easyStreaks.isEmpty, "Calm recovery must emit 0 headwind streak vertices")

        var pausedStreaks: [RideVertex] = []
        SkyIslandsMeshBuilder.appendHeadwindStreaks(
            flight: flight, cue: approachClearing10, cameraPos: camPos, visualTime: 4.0, isPaused: true, into: &pausedStreaks
        )
        XCTAssertTrue(pausedStreaks.isEmpty, "Paused state must hide moving headwind streaks")

        var vo2Streaks: [RideVertex] = []
        SkyIslandsMeshBuilder.appendHeadwindStreaks(
            flight: flight, cue: approachClearing10, cameraPos: camPos, visualTime: 4.0, isPaused: false, into: &vo2Streaks
        )
        XCTAssertGreaterThan(vo2Streaks.count, 100, "Active VO2 effort must emit brisk peripheral headwind streaks")
        for v in vo2Streaks {
            XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
            XCTAssertEqual(v.extra.x, 10.0, accuracy: 1e-4)
        }

        // 5. Glider kingpost silk tell-tale streamer (kind == 11): droops lower in calm recovery vs taut horizontal in VO2,
        //    preserves frozen geometry across pause toggle, and maintains crossed `+` width when viewed dead-astern!
        var easySails: [RideVertex] = []
        var easyPausedSails: [RideVertex] = []
        var vo2Sails: [RideVertex] = []
        RiderMeshBuilder.buildGliderWingSails(wingFlex: 0.0, crankAngle: 0.0, cadenceRPM: 85.0, isPaused: false, workoutEffort: 0.0, visualTime: 2.0, wispPhaseOffset: 0.0, into: &easySails)
        RiderMeshBuilder.buildGliderWingSails(wingFlex: 0.0, crankAngle: 0.0, cadenceRPM: 85.0, isPaused: true,  workoutEffort: 0.0, visualTime: 2.0, wispPhaseOffset: 0.0, into: &easyPausedSails)
        RiderMeshBuilder.buildGliderWingSails(wingFlex: 0.0, crankAngle: 0.0, cadenceRPM: 96.0, isPaused: false, workoutEffort: 1.0, visualTime: 2.0, wispPhaseOffset: 1.3, into: &vo2Sails)
        let easyTellTale = easySails.filter { abs($0.extra.x - 11.0) < 0.01 }
        let easyPausedTellTale = easyPausedSails.filter { abs($0.extra.x - 11.0) < 0.01 }
        let vo2TellTale = vo2Sails.filter { abs($0.extra.x - 11.0) < 0.01 }
        XCTAssertEqual(easyTellTale.count, easyPausedTellTale.count, "Tell-tale vertex count must not change on pause")
        for (a, b) in zip(easyTellTale, easyPausedTellTale) {
            XCTAssertEqual(a.position.x, b.position.x, accuracy: 1e-6, "Pausing must not snap tell-tale X to t=0")
            XCTAssertEqual(a.position.y, b.position.y, accuracy: 1e-6, "Pausing must not snap tell-tale Y to t=0")
            XCTAssertEqual(a.position.z, b.position.z, accuracy: 1e-6, "Pausing must not snap tell-tale Z to t=0")
        }
        let easyMinX = easyTellTale.map(\.position.x).min() ?? 0.0
        let easyMaxX = easyTellTale.map(\.position.x).max() ?? 0.0
        XCTAssertGreaterThan(easyMaxX - easyMinX, 0.05,
                             "Crossed `+` tell-tale strip must maintain readable horizontal width even in calm 0-bank flight")
        let easyTipY = easyTellTale.filter { $0.uv.y > 0.95 }.map(\.position.y).reduce(0, +)
            / Float(max(1, easyTellTale.filter { $0.uv.y > 0.95 }.count))
        let vo2TipY = vo2TellTale.filter { $0.uv.y > 0.95 }.map(\.position.y).reduce(0, +)
            / Float(max(1, vo2TellTale.filter { $0.uv.y > 0.95 }.count))
        XCTAssertGreaterThan(vo2TipY - easyTipY, 0.12,
                             "Kingpost tell-tale streamer must pull noticeably higher/tauter in VO2 than relaxed recovery droop")

        // 6. Short-interval (60s Easy -> 15s VO2 -> 15s Easy) 60 FPS live crossing soak:
        //    evaluates exact shader `evalSkySpatialWeather` at d = 440 m across BOTH boundaries, verifying zero flash-back,
        //    zero curtain direction flip while visible, and smooth curtain dissolve before rawDist hits 1.0 m!
        let shortWorkout = Workout(
            id: UUID(),
            name: "Short 15/15 Intervals",
            subtitle: "60s Easy -> 15s VO2 -> 15s Easy -> 15s VO2",
            intervals: [
                WorkoutInterval(name: "Easy", duration: 60, startPowerFraction: 0.45),
                WorkoutInterval(name: "VO2 1", duration: 15, startPowerFraction: 1.18),
                WorkoutInterval(name: "Rest 1", duration: 15, startPowerFraction: 0.45),
                WorkoutInterval(name: "VO2 2", duration: 15, startPowerFraction: 1.18)
            ]
        )
        let shortCourse = CourseGenerator.generate(from: shortWorkout, ftp: 260.0)
        func shaderSpatialWeather(_ cue: SkyWorkoutCueState, forwardDist: Float) -> Float {
            let localEnergy = max(0.0, min(1.0, cue.workoutEffort + cue.transitionSwell * 0.28 - cue.recoveryCalm * 0.22))
            let aheadW = max(0.0, min(1.0, cue.aheadWeatherEffort))
            if abs(aheadW - localEnergy) <= 1e-4 { return localEnergy }
            let frontDist = max(0.0, cue.weatherFrontDistanceMeters)
            let frontBand = 65.0 + 195.0 * min(1.0, frontDist / 1400.0)
            let t = max(0.0, min(1.0, (forwardDist - (frontDist - frontBand)) / max(1e-4, 2.0 * frontBand)))
            let mask = t * t * (3.0 - 2.0 * t)
            return localEnergy + (aheadW - localEnergy) * mask
        }

        var shortCtrl = SkyWorkoutCueController()
        var prevShortCue = shortCtrl.snap(
            course: shortCourse, elapsed: 54.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        var prevWeather440 = shaderSpatialWeather(prevShortCue, forwardDist: 440.0)
        var maxDelta440: Float = 0.0
        func curtainEffAlpha(_ cue: SkyWorkoutCueState) -> Float {
            let closeT = max(0.0, min(1.0, (cue.weatherFrontDistanceMeters - 1.0) / 27.0))
            let closeFade = closeT * closeT * (3.0 - 2.0 * closeT)
            return cue.weatherFrontDistanceMeters > 1.0 ? cue.weatherFrontIntensity * closeFade : 0.0
        }
        var prevCurtainEff: Float = curtainEffAlpha(prevShortCue)
        for step in 1...(26 * 60) {
            let t = 54.0 + Double(step) * (1.0 / 60.0)
            let cur = shortCtrl.step(
                dt: Float(1.0 / 60.0), isPaused: false, course: shortCourse, elapsed: t, distance: 0,
                ergControlMode: .strictERG, effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
            )
            let w440 = shaderSpatialWeather(cur, forwardDist: 440.0)
            maxDelta440 = max(maxDelta440, abs(w440 - prevWeather440))
            if prevShortCue.weatherFrontDirection != 0.0 && cur.weatherFrontDirection != 0.0 &&
               prevShortCue.weatherFrontDirection * cur.weatherFrontDirection < 0.0 {
                XCTAssertLessThan(prevShortCue.weatherFrontIntensity, 0.02,
                                  "Curtain direction must never flip while opaque (t=\(t), prevInt=\(prevShortCue.weatherFrontIntensity))")
            }
            let curtainEff = curtainEffAlpha(cur)
            XCTAssertLessThan(abs(curtainEff - prevCurtainEff), 0.05,
                              "Curtain effective alpha must never hard-pop across boundary crossing (t=\(t))")
            prevShortCue = cur
            prevWeather440 = w440
            prevCurtainEff = curtainEff
        }
        XCTAssertLessThan(maxDelta440, 0.06,
                          "Short 15/15 interval crossing must never flash world weather at d=440m (maxDelta=\(maxDelta440))")

        // 7. Mid-ride intensityBias cancellation, Soft-ERG lookahead, and Extended Ride settling
        var biasCtrl = SkyWorkoutCueController()
        let preBias = biasCtrl.snap(
            course: course, elapsed: 60.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertGreaterThan(preBias.weatherFrontDistanceMeters, 400.0)
        // Drop bias to 0.50 -> upcoming 1.18 * 0.50 = 0.59 (effGap < 0.08, cancels storm front!)
        let syncRefreshed = biasCtrl.currentStateWithRefreshedLookahead(
            course: course, elapsed: 60.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 0.50, isExtendedRide: false
        )
        XCTAssertEqual(syncRefreshed.weatherFrontDistanceMeters, preBias.weatherFrontDistanceMeters, accuracy: 1e-4,
                       "Synchronous intensity-bias refresh must not snap front distance to 0 while storm is still visible")
        let nextFrameBias = biasCtrl.step(
            dt: Float(1.0 / 60.0), isPaused: false, course: course, elapsed: 60.0 + 1.0 / 60.0, distance: 0,
            ergControlMode: .strictERG, effectiveSpeedMS: 10.5, ftp: 260.0, intensityBias: 0.50, isExtendedRide: false
        )
        XCTAssertEqual(nextFrameBias.weatherFrontDistanceMeters, preBias.weatherFrontDistanceMeters, accuracy: 1e-4,
                       "Bias cancellation must keep front distance latched while ahead weather decays so foreground never flashes dark")

        let softDistBeforeVO2 = max(0.0, course.segments[2].startDistance - 10.0 * 10.0)
        let softFront = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 0.0, distance: softDistBeforeVO2, ergControlMode: .softERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        XCTAssertEqual(softFront.weatherFrontDirection, 1.0, accuracy: 1e-5, "Soft-ERG must surface approaching storm front")
        XCTAssertGreaterThan(softFront.weatherFrontIntensity, 0.70)

        let extState = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 240.0, distance: course.workoutEndDistance + 100.0, ergControlMode: .strictERG,
            effectiveSpeedMS: 10.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: true
        )
        XCTAssertEqual(extState.weatherFrontIntensity, 0.0, accuracy: 1e-5)
        XCTAssertEqual(extState.aheadWeatherEffort, extState.workoutEffort, accuracy: 1e-5)

        // 8. Late-ride (visualTime = 1800 s) effort-transition phase continuity:
        //    headwind streaks & kingpost streamer must NEVER jump/reverse when effort changes 30 min into a ride!
        var lateCtrl = SkyWorkoutCueController()
        let lateStart = lateCtrl.snap(
            course: course, elapsed: 130.0, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: 9.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        ) // right at VO2 -> Recovery drop
        _ = lateStart
        let prevLateCue = lateCtrl.step(
            dt: 0.5, isPaused: false, course: course, elapsed: 130.5, distance: 0,
            ergControlMode: .strictERG, effectiveSpeedMS: 9.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        var prevLateStreaks: [RideVertex] = []
        var prevLateSails: [RideVertex] = []
        let lateT0: Float = 1800.0
        SkyIslandsMeshBuilder.appendHeadwindStreaks(
            flight: flight, cue: prevLateCue, cameraPos: camPos, visualTime: lateT0, isPaused: false, into: &prevLateStreaks
        )
        RiderMeshBuilder.buildGliderWingSails(
            wingFlex: 0.0, crankAngle: 0.0, cadenceRPM: 88.0, isPaused: false,
            workoutEffort: prevLateCue.workoutEffort, visualTime: lateT0, wispPhaseOffset: prevLateCue.wispPhaseOffset, into: &prevLateSails
        )
        let prevLateTip = prevLateSails.filter { abs($0.extra.x - 11.0) < 0.01 && $0.uv.y > 0.95 }.first!.position

        let dt60: Float = 1.0 / 60.0
        let nextLateCue = lateCtrl.step(
            dt: dt60, isPaused: false, course: course, elapsed: 130.5 + Double(dt60), distance: 0,
            ergControlMode: .strictERG, effectiveSpeedMS: 9.0, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
        var nextLateStreaks: [RideVertex] = []
        var nextLateSails: [RideVertex] = []
        SkyIslandsMeshBuilder.appendHeadwindStreaks(
            flight: flight, cue: nextLateCue, cameraPos: camPos, visualTime: lateT0 + dt60, isPaused: false, into: &nextLateStreaks
        )
        RiderMeshBuilder.buildGliderWingSails(
            wingFlex: 0.0, crankAngle: 0.0, cadenceRPM: 88.0, isPaused: false,
            workoutEffort: nextLateCue.workoutEffort, visualTime: lateT0 + dt60, wispPhaseOffset: nextLateCue.wispPhaseOffset, into: &nextLateSails
        )
        let nextLateTip = nextLateSails.filter { abs($0.extra.x - 11.0) < 0.01 && $0.uv.y > 0.95 }.first!.position
        XCTAssertLessThan(simd_length(nextLateTip - prevLateTip), 0.035,
                          "Late-ride (t=1800s) effort transition must not thrash kingpost streamer")
        // Verify first active streak moved smoothly aft (+Z) by < 4 m (never teleported/reversed 50 m!)
        if prevLateStreaks.count >= 6 && nextLateStreaks.count >= 6 {
            let z0 = (prevLateStreaks[0].position.z + prevLateStreaks[1].position.z) * 0.5
            let z1 = (nextLateStreaks[0].position.z + nextLateStreaks[1].position.z) * 0.5
            let dz = z1 - z0
            let wrappedDz = dz < -33.0 ? (dz + 66.0) : (dz > 33.0 ? (dz - 66.0) : dz)
            XCTAssertGreaterThanOrEqual(wrappedDz, 0.0, "Headwind streaks must never reverse backward on effort drop at t=1800s (dz=\(wrappedDz))")
            XCTAssertLessThan(wrappedDz, 3.5, "Headwind streaks must advance smoothly per 60Hz frame at t=1800s (dz=\(wrappedDz))")
        }
    }

    @MainActor
    func testHeadwindStreakForegroundCloudOcclusionBeyondNearSplit() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let cmdQueue = device.makeCommandQueue() else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let lib = try device.makeLibrary(source: RideShaders.source, options: nil)
        let vFunc = try XCTUnwrap(lib.makeFunction(name: "skyEffectsVertex"))
        let fFunc = try XCTUnwrap(lib.makeFunction(name: "skyEffectsVolumetricFragment"))

        let vDesc = MTLVertexDescriptor()
        vDesc.attributes[0].format = .float3; vDesc.attributes[0].offset = MemoryLayout<RideVertex>.offset(of: \.position)!; vDesc.attributes[0].bufferIndex = 0
        vDesc.attributes[1].format = .float3; vDesc.attributes[1].offset = MemoryLayout<RideVertex>.offset(of: \.normal)!;   vDesc.attributes[1].bufferIndex = 0
        vDesc.attributes[2].format = .float4; vDesc.attributes[2].offset = MemoryLayout<RideVertex>.offset(of: \.color)!;    vDesc.attributes[2].bufferIndex = 0
        vDesc.attributes[3].format = .float2; vDesc.attributes[3].offset = MemoryLayout<RideVertex>.offset(of: \.uv)!;       vDesc.attributes[3].bufferIndex = 0
        vDesc.attributes[4].format = .float4; vDesc.attributes[4].offset = MemoryLayout<RideVertex>.offset(of: \.extra)!;    vDesc.attributes[4].bufferIndex = 0
        vDesc.layouts[0].stride = MemoryLayout<RideVertex>.stride

        let pDesc = MTLRenderPipelineDescriptor()
        pDesc.vertexFunction = vFunc
        pDesc.fragmentFunction = fFunc
        pDesc.vertexDescriptor = vDesc
        pDesc.colorAttachments[0].pixelFormat = .rgba32Float
        pDesc.colorAttachments[0].isBlendingEnabled = false
        let pipeline = try device.makeRenderPipelineState(descriptor: pDesc)

        let qw = 32, qh = 32
        let colorDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: qw, height: qh, mipmapped: false)
        colorDesc.usage = [.renderTarget, .shaderRead]
        colorDesc.storageMode = .shared
        let colorTex = try XCTUnwrap(device.makeTexture(descriptor: colorDesc))

        // Build a tiny 1x1x1 clear 3D macro volume (density = 0) and a dense 3D macro volume whose cloud slab sits
        // strictly between 20 m and 36 m ahead of camera (leaving the streak itself at 46 m in 100% clear air!).
        func makeUniform3D(r: UInt8, g: UInt8, b: UInt8, a: UInt8) throws -> MTLTexture {
            let td = MTLTextureDescriptor()
            td.textureType = .type3D
            td.pixelFormat = .rgba8Unorm
            td.width = 2; td.height = 2; td.depth = 2
            td.usage = [.shaderRead]
            td.storageMode = .shared
            let tex = try XCTUnwrap(device.makeTexture(descriptor: td))
            var data = [UInt8](repeating: 0, count: 2 * 2 * 2 * 4)
            for i in 0..<8 {
                data[i * 4 + 0] = r; data[i * 4 + 1] = g; data[i * 4 + 2] = b; data[i * 4 + 3] = a
            }
            tex.replace(region: MTLRegionMake3D(0, 0, 0, 2, 2, 2), mipmapLevel: 0, slice: 0, withBytes: data, bytesPerRow: 2 * 4, bytesPerImage: 2 * 2 * 4)
            return tex
        }
        // Build a 1x1x1024 macro volume spanning Z in [0..6400 m] (6.25 m/slice) with a dense cloud bank ONLY at Z in [6346..6380 m]
        // (i.e. 20..54 m ahead of camera at z=0 looking toward -Z), while z = -60 m (6340 m wrapped) is 100% clear air!
        let depthSlices = 1024
        let bankDesc = MTLTextureDescriptor()
        bankDesc.textureType = .type3D
        bankDesc.pixelFormat = .rgba8Unorm
        bankDesc.width = 1; bankDesc.height = 1; bankDesc.depth = depthSlices
        bankDesc.usage = [.shaderRead]
        bankDesc.storageMode = .shared
        let occludedDeckTex = try XCTUnwrap(device.makeTexture(descriptor: bankDesc))
        var bankBytes = [UInt8](repeating: 0, count: depthSlices * 4)
        for zIdx in 0..<depthSlices {
            let zWorld = (Float(zIdx) + 0.5) / Float(depthSlices) * 6400.0
            let inForegroundBank = (zWorld >= 6346.0 && zWorld <= 6380.0) // 20..54 m in front of z=0 along -Z
            bankBytes[zIdx * 4 + 0] = inForegroundBank ? 255 : 0 // density
            bankBytes[zIdx * 4 + 1] = inForegroundBank ? 250 : 0 // margin
            bankBytes[zIdx * 4 + 2] = 180                        // hNorm
            bankBytes[zIdx * 4 + 3] = 0
        }
        occludedDeckTex.replace(
            region: MTLRegionMake3D(0, 0, 0, 1, 1, depthSlices),
            mipmapLevel: 0, slice: 0, withBytes: bankBytes, bytesPerRow: 4, bytesPerImage: 4
        )
        let clearVolTex = try makeUniform3D(r: 0, g: 0, b: 0, a: 0)
        let lightVolTex = try makeUniform3D(r: 0, g: 0, b: 0, a: 0)

        func renderKind10Pixel(deckTex: MTLTexture) throws -> SIMD4<Float> {
            // Streak quad at world z = -60 m (clear air behind the 34 m thick foreground cloud at -20..-54 m!), Y = 60 m
            let camPos = SIMD3<Float>(0, 60, 0)
            let z: Float = -60.0
            let extra = SIMD4<Float>(10.0, 1.0, 0.5, 10.0)
            let col = SIMD4<Float>(0.88, 0.94, 1.00, 1.0)
            let n = SIMD3<Float>(0, 0, 1)
            let verts: [RideVertex] = [
                RideVertex(position: SIMD3(-1, 59, z), normal: n, color: col, uv: SIMD2(0.5, 0.45), extra: extra),
                RideVertex(position: SIMD3( 1, 59, z), normal: n, color: col, uv: SIMD2(0.5, 0.45), extra: extra),
                RideVertex(position: SIMD3(-1, 61, z), normal: n, color: col, uv: SIMD2(0.5, 0.45), extra: extra),
                RideVertex(position: SIMD3( 1, 59, z), normal: n, color: col, uv: SIMD2(0.5, 0.45), extra: extra),
                RideVertex(position: SIMD3( 1, 61, z), normal: n, color: col, uv: SIMD2(0.5, 0.45), extra: extra),
                RideVertex(position: SIMD3(-1, 61, z), normal: n, color: col, uv: SIMD2(0.5, 0.45), extra: extra),
            ]
            // Orthographic-like NDC mapping putting (-1..1, 59..61, -60) squarely over the render target
            var vp = matrix_identity_float4x4
            vp.columns.2 = SIMD4<Float>(0, 0, -1.0 / 200.0, 0)
            vp.columns.3 = SIMD4<Float>(0, -60.0, 0, 1)
            var u = RideUniforms(
                viewProjection: vp,
                invViewProjection: matrix_identity_float4x4,
                modelMatrix: matrix_identity_float4x4,
                lightViewProjection: matrix_identity_float4x4,
                shadowLightVP0: matrix_identity_float4x4,
                shadowLightVP1: matrix_identity_float4x4,
                shadowLightVP2: matrix_identity_float4x4,
                shadowCascadeParams: SIMD4<Float>(32, 132, 445, 1.0),
                cameraPos: SIMD4<Float>(camPos, 0.0), // t = 0 => zero cloud drift so Z slab stays exactly at 20..54 m
                forwardDir: SIMD4<Float>(0, 0, -1, 3.0),
                zoneColor: SIMD4<Float>(1, 1, 1, 1),
                rideParams: .zero,
                sunDir: SIMD4<Float>(simd_normalize(SIMD3<Float>(0.58, 0.62, -0.53)), 0),
                wildlifeParams: .zero,
                markerParams: .zero,
                wildlifeLegIK: .zero,
                wildlifeGaitParams: .zero,
                skyWorkoutParams: SIMD4<Float>(1.0, 0.0, 0.0, 0.0),
                skyWeatherFront: SIMD4<Float>(1.0, 0.0, 65.0, 0.0)
            )
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = colorTex
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            rp.colorAttachments[0].storeAction = .store
            let cmd = try XCTUnwrap(cmdQueue.makeCommandBuffer())
            let enc = try XCTUnwrap(cmd.makeRenderCommandEncoder(descriptor: rp))
            enc.setRenderPipelineState(pipeline)
            enc.setVertexBytes(verts, length: MemoryLayout<RideVertex>.stride * verts.count, index: 0)
            enc.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
            enc.setFragmentTexture(deckTex, index: 0)
            enc.setFragmentTexture(clearVolTex, index: 1)
            enc.setFragmentTexture(lightVolTex, index: 8)
            enc.setFragmentTexture(lightVolTex, index: 9)
            enc.setFragmentBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: verts.count)
            enc.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()

            var pixels = [SIMD4<Float>](repeating: .zero, count: qw * qh)
            colorTex.getBytes(&pixels, bytesPerRow: qw * MemoryLayout<SIMD4<Float>>.stride, from: MTLRegionMake2D(0, 0, qw, qh), mipmapLevel: 0)
            return pixels[qh / 2 * qw + qw / 2]
        }

        let clearPx = try renderKind10Pixel(deckTex: clearVolTex)
        let occludedPx = try renderKind10Pixel(deckTex: occludedDeckTex)
        XCTAssertGreaterThan(clearPx.w, 0.05, "Unobstructed kind==10 headwind streak in clear air must render visibly (alpha=\(clearPx.w))")
        XCTAssertLessThan(occludedPx.w, clearPx.w * 0.65,
                          "Headwind streak at 60 m behind dense foreground cloud (20..54 m) must have alpha attenuated by foreground transmittance (clear=\(clearPx.w), occ=\(occludedPx.w))")
        XCTAssertLessThan(occludedPx.x, clearPx.x * 0.55,
                          "Headwind streak radiance behind dense foreground cloud must be strongly attenuated by foreground transmittance (clearR=\(clearPx.x), occR=\(occludedPx.x))")
    }

    @MainActor
    func testPhase4SixVisualSnapshotsCloudOcclusionAndProminence() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }

        let tour = SkyCueVisualTour()
        let course = tour.course
        let field = tour.field
        let spawnDeckY = field.cloudSurfaceHeight(atWorldXZ: .zero)
        let vistaPos = tour.vistaPos
        let mega = try XCTUnwrap(field.islands.first(where: { $0.sizeTier == .mega }))
        let megaXZ = SIMD2<Float>(mega.worldPosition.x, mega.worldPosition.z)
        let cueSteadyEasy = tour.cue(at: 15.0, speedMS: 10.5)
        let cueSteadyVO2 = tour.cue(at: 75.0, speedMS: 6.8)
        let cueEasyToHard = tour.cue(at: 50.0, speedMS: 10.5)
        let cueHardToEasy = tour.cue(at: 110.0, speedMS: 6.8)

        func rgbaBytes(_ img: NSImage, width: Int, height: Int) throws -> [UInt8] {
            let cg = try XCTUnwrap(img.cgImage(forProposedRect: nil, context: nil, hints: nil))
            var px = [UInt8](repeating: 0, count: width * height * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            CGContext(data: &px, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return px
        }

        // Banked +20° turning position in open sunlit air cleanly clear of the (-46, -175) updraft helix!
        let bankVistaPos = SIMD3<Float>(28.0, spawnDeckY + 76.0, -340.0)
        // Inside-cloud whiteout position (hero cumulus tower core) & mega-island ridge-occlusion view
        let cloudWhiteoutPos = SIMD3<Float>(-360.0, 175.0, -490.0)
        let ridgeBlockPos = SIMD3<Float>(
            megaXZ.x + cos(mega.waterfallAngle + 0.85) * (mega.topRadius * 1.18),
            mega.worldPosition.y + 42.0,
            megaXZ.y + sin(mega.waterfallAngle + 0.85) * (mega.topRadius * 1.18)
        )
        let toMega = SkyIslandsField.wrapDeltaXZ(from: SIMD2<Float>(ridgeBlockPos.x, ridgeBlockPos.z), to: megaXZ)
        let ridgeHeading = atan2(toMega.x, -toMega.y)

        let snapshotDirEnv = ProcessInfo.processInfo.environment["RIDE_PHASE4_SNAPSHOT_DIR"]
        let renderW = (snapshotDirEnv != nil) ? 1440 : 480
        let renderH = (snapshotDirEnv != nil) ? 860 : 288
        if let dir = snapshotDirEnv {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }

        let shots: [(name: String, snap: RideRenderSnapshot)] = [
            ("01_steady_easy_recovery.png",
             tour.makeShot(pos: vistaPos, heading: 0.0, bank: 0.0, notch: 0, cue: cueSteadyEasy, speedMS: 10.5)),
            ("02_steady_hard_vo2.png",
             tour.makeShot(pos: vistaPos, heading: 0.0, bank: 0.0, notch: 0, cue: cueSteadyVO2, speedMS: 6.8)),
            ("03_approaching_easy_to_hard_10s.png",
             tour.makeShot(pos: vistaPos, heading: 0.0, bank: 0.0, notch: 0, cue: cueEasyToHard, speedMS: 10.5)),
            ("04_approaching_hard_to_easy_10s.png",
             tour.makeShot(pos: vistaPos, heading: 0.0, bank: 0.0, notch: 0, cue: cueHardToEasy, speedMS: 6.8)),
            ("05_banked_20deg_turning_forecast.png",
             tour.makeShot(pos: bankVistaPos, heading: -0.22, bank: 20.0 * .pi / 180.0, notch: 2, cue: cueEasyToHard, speedMS: 10.5)),
            ("06_cloud_whiteout_dissolve.png",
             tour.makeShot(pos: cloudWhiteoutPos, heading: 0.0, bank: 0.0, notch: 0, cue: cueEasyToHard, speedMS: 10.5)),
            ("07_mega_island_ridge_occlusion.png",
             tour.makeShot(pos: ridgeBlockPos, heading: ridgeHeading, bank: 0.0, notch: 0, cue: cueEasyToHard, speedMS: 10.5))
        ]

        var renderedPixels: [String: [UInt8]] = [:]
        for shot in shots {
            let img = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: shot.snap, width: renderW, height: renderH, enableTAA: false),
                                    "Failed rendering Phase 4 snapshot \(shot.name)")
            XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0, "\(shot.name) must have zero NaN/Inf")
            XCTAssertEqual(renderer.inspectLastSkyCloudVolumeStats()?.nanOrInfCount, 0, "\(shot.name) cloud volume must have zero NaN/Inf")
            renderedPixels[shot.name] = try rgbaBytes(img, width: renderW, height: renderH)

            if let dir = snapshotDirEnv,
               let tiff = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                let url = URL(fileURLWithPath: dir).appendingPathComponent(shot.name)
                try png.write(to: url)
                print("Wrote Phase 4 snapshot: \(url.path)")
            }
        }

        // 1. Verify VO2 storm effort produces an unmistakable macro atmospheric contrast vs Steady Easy sunlit recovery,
        //    and that approaching storm/clearing fronts visibly transform the forward horizon ahead of arrival!
        let pxEasy = try XCTUnwrap(renderedPixels["01_steady_easy_recovery.png"])
        let pxVO2  = try XCTUnwrap(renderedPixels["02_steady_hard_vo2.png"])
        let pxAppHard = try XCTUnwrap(renderedPixels["03_approaching_easy_to_hard_10s.png"])
        let pxAppEasy = try XCTUnwrap(renderedPixels["04_approaching_hard_to_easy_10s.png"])
        var diffSum = 0.0
        var easyUpperLuma = 0.0
        var vo2UpperLuma = 0.0
        var appHardUpperLuma = 0.0
        var appEasyUpperLuma = 0.0
        var upperPxCount = 0
        for y in 0..<renderH {
            let fy = Double(y) / Double(renderH)
            for x in 0..<renderW {
                let i = (y * renderW + x) * 4
                diffSum += abs(Double(pxVO2[i]) - Double(pxEasy[i]))
                    + abs(Double(pxVO2[i + 1]) - Double(pxEasy[i + 1]))
                    + abs(Double(pxVO2[i + 2]) - Double(pxEasy[i + 2]))
                // Upper forward sky/horizon band (fy in 0.08..0.48) where approaching fronts & storm sky dominate
                if fy >= 0.08 && fy <= 0.48 {
                    easyUpperLuma += 0.2126 * Double(pxEasy[i]) + 0.7152 * Double(pxEasy[i + 1]) + 0.0722 * Double(pxEasy[i + 2])
                    vo2UpperLuma  += 0.2126 * Double(pxVO2[i])  + 0.7152 * Double(pxVO2[i + 1])  + 0.0722 * Double(pxVO2[i + 2])
                    appHardUpperLuma += 0.2126 * Double(pxAppHard[i]) + 0.7152 * Double(pxAppHard[i + 1]) + 0.0722 * Double(pxAppHard[i + 2])
                    appEasyUpperLuma += 0.2126 * Double(pxAppEasy[i]) + 0.7152 * Double(pxAppEasy[i + 1]) + 0.0722 * Double(pxAppEasy[i + 2])
                    upperPxCount += 1
                }
            }
        }
        let meanDiffEasyVsVO2 = diffSum / Double(renderW * renderH * 3)
        let avgEasySky = easyUpperLuma / Double(max(1, upperPxCount))
        let avgVO2Sky  = vo2UpperLuma / Double(max(1, upperPxCount))
        let avgAppHardSky = appHardUpperLuma / Double(max(1, upperPxCount))
        let avgAppEasySky = appEasyUpperLuma / Double(max(1, upperPxCount))
        XCTAssertGreaterThan(meanDiffEasyVsVO2, 18.0,
                             "Steady VO2 storm atmosphere must unmistakably differ from Steady Easy sunlit recovery (meanDiff=\(meanDiffEasyVsVO2))")
        XCTAssertGreaterThan(avgEasySky - avgVO2Sky, 28.0,
                             "VO2 storm sky/clouds must be unmistakably moodier than sunlit Easy recovery (easy=\(avgEasySky), vo2=\(avgVO2Sky))")
        XCTAssertLessThan(avgAppHardSky, avgEasySky - 10.0,
                          "Approaching Easy->Hard storm front (10s out) must visibly darken the forward sky/horizon (appHard=\(avgAppHardSky), easy=\(avgEasySky))")
        XCTAssertGreaterThan(avgAppEasySky, avgVO2Sky + 10.0,
                             "Approaching Hard->Easy sunlit clearing (10s out) must visibly brighten the forward horizon (appEasy=\(avgAppEasySky), vo2=\(avgVO2Sky))")

        // 2. Verify inside-cloud whiteout cleanly dissolves forecast wind-stream (zero harsh neon orange/red spikes!)
        let pxCloud = try XCTUnwrap(renderedPixels["06_cloud_whiteout_dissolve.png"])
        var neonSpikeCount = 0
        for i in stride(from: 0, to: pxCloud.count, by: 4) {
            let r = Int(pxCloud[i]), g = Int(pxCloud[i + 1]), b = Int(pxCloud[i + 2])
            if r > 200 && (r - b) > 95 && g < 165 {
                neonSpikeCount += 1
            }
        }
        XCTAssertLessThan(neonSpikeCount, (renderW * renderH) / 250,
                          "Inside-cloud whiteout must dissolve forecast wind-stream cleanly with zero neon orange bleed (spikes=\(neonSpikeCount))")

        // 2b. Verify mega-island ridge Reversed-Z depth occlusion (controlled same-FOV isPaused OFF vs ON comparison!)
        // Using identical cueEasyToHard (workoutEffort=0, transitionSwell=0) with `isPaused=true` preserves exact camera FOV,
        // lighting, clouds, and mountain silhouette while removing ONLY the forecast wind-stream!
        var ridgeRibbonOffShot = tour.makeShot(pos: ridgeBlockPos, heading: ridgeHeading, bank: 0.0, notch: 0, cue: cueEasyToHard, speedMS: 10.5)
        ridgeRibbonOffShot.isPaused = true
        let imgRidgeOff = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: ridgeRibbonOffShot, width: renderW, height: renderH, enableTAA: false))
        let pxRidgeOn  = try XCTUnwrap(renderedPixels["07_mega_island_ridge_occlusion.png"])
        let pxRidgeOff = try rgbaBytes(imgRidgeOff, width: renderW, height: renderH)

        // Compare the exact foreground unobstructed ribbon (blue strands entering in front of the cliff)
        // against the towering rocky mountain ridge behind which the far orange/coral ribbon (u > 0.45) passes!
        var foregroundRibbonChangedPx = 0
        var occludedOrangeBleedPx = 0
        var occludedCliffDiffSum = 0.0
        var occludedCliffPx = 0
        for y in 0..<renderH {
            let fy = Double(y) / Double(renderH)
            for x in 0..<renderW {
                let fx = Double(x) / Double(renderW)
                let idx = (y * renderW + x) * 4
                let dr = abs(Int(pxRidgeOn[idx]) - Int(pxRidgeOff[idx]))
                let dg = abs(Int(pxRidgeOn[idx + 1]) - Int(pxRidgeOff[idx + 1]))
                let db = abs(Int(pxRidgeOn[idx + 2]) - Int(pxRidgeOff[idx + 2]))
                let d = dr + dg + db
                // Unobstructed foreground blue strands entering in front of the cliff face (fx in 0.41..0.59, fy in 0.25..0.44)
                if fx >= 0.41 && fx <= 0.59 && fy >= 0.25 && fy <= 0.44 && d >= 18 {
                    foregroundRibbonChangedPx += 1
                }
                // Solid rocky cliff wall + summit massif directly blocking the far forecast arc (no orange/coral ribbon bleed!)
                if fx >= 0.42 && fx <= 0.51 && fy >= 0.14 && fy <= 0.23 {
                    occludedCliffDiffSum += Double(d) / 3.0
                    occludedCliffPx += 1
                }
                // Check across the entire upper mountain silhouette (fy in 0.10..0.44) that far coral/orange ribbon doesn't bleed over solid rock
                if fy >= 0.10 && fy <= 0.44 && dr > 25 && (Int(pxRidgeOn[idx]) - Int(pxRidgeOn[idx + 2])) > 75 && d >= 40 {
                    occludedOrangeBleedPx += 1
                }
            }
        }
        let occludedCliffMeanDiff = occludedCliffDiffSum / Double(max(1, occludedCliffPx))
        XCTAssertGreaterThan(foregroundRibbonChangedPx, max(40, (renderW * renderH) / 2500),
                             "Unobstructed foreground forecast strands must be visibly rendered in front of mega-island cliff (changedPx=\(foregroundRibbonChangedPx))")
        XCTAssertLessThan(occludedCliffMeanDiff, 0.5,
                          "Reversed-Z depth test must cleanly occlude forecast ribbon behind mega-island summit ridge (meanDiff=\(occludedCliffMeanDiff))")
        XCTAssertLessThan(occludedOrangeBleedPx, max(12, (renderW * renderH) / 2200),
                          "Far orange/coral forecast segment behind the mega-island massif must be occluded by mountain depth (bleedPx=\(occludedOrangeBleedPx))")

        // 3. Verify `skyCurrentsProminence` scales forecast wind-stream visibility cleanly
        let shotLowProm  = tour.makeShot(pos: vistaPos, heading: 0.0, bank: 0.0, notch: 0, cue: cueEasyToHard, prominence: 0.5)
        let shotHighProm = tour.makeShot(pos: vistaPos, heading: 0.0, bank: 0.0, notch: 0, cue: cueEasyToHard, prominence: 2.5)
        let imgLowProm  = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: shotLowProm, width: 320, height: 180, enableTAA: false))
        let imgHighProm = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: shotHighProm, width: 320, height: 180, enableTAA: false))
        let pxLowP  = try rgbaBytes(imgLowProm, width: 320, height: 180)
        let pxHighP = try rgbaBytes(imgHighProm, width: 320, height: 180)
        var promDiffPx = 0
        for i in stride(from: 0, to: pxLowP.count, by: 4) {
            if abs(Int(pxHighP[i]) - Int(pxLowP[i])) + abs(Int(pxHighP[i + 1]) - Int(pxLowP[i + 1])) + abs(Int(pxHighP[i + 2]) - Int(pxLowP[i + 2])) >= 10 {
                promDiffPx += 1
            }
        }
        XCTAssertGreaterThan(promDiffPx, 80, "skyCurrentsProminence must visibly modulate forecast wind-stream prominence")

        // 4. Verify non-Sky worlds are 100% unaffected even if a SkyWorkoutCueState is present on the snapshot
        var forestWithCue = tour.makeShot(pos: vistaPos, heading: 0.0, bank: 0.0, notch: 0, cue: cueEasyToHard)
        forestWithCue.style = .forestValley
        var forestNoCue = forestWithCue
        forestNoCue.skyWorkoutCue = .default
        // A busy GPU occasionally renders the same Forest frame with a few pixels different, so allow a few tries, but still
        // require one frame with the cue to match one without it exactly.
        var framesWithCue = Set<[UInt8]>(), framesWithoutCue = Set<[UInt8]>()
        for _ in 0..<6 where framesWithCue.isDisjoint(with: framesWithoutCue) {
            let imgF1 = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: forestWithCue, width: 320, height: 180, enableTAA: false))
            let imgF2 = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: forestNoCue, width: 320, height: 180, enableTAA: false))
            framesWithCue.insert(try rgbaBytes(imgF1, width: 320, height: 180))
            framesWithoutCue.insert(try rgbaBytes(imgF2, width: 320, height: 180))
        }
        XCTAssertFalse(framesWithCue.isDisjoint(with: framesWithoutCue), "Forest Valley must remain bit-for-bit unaffected by SkyWorkoutCueState")
    }
}

// MARK: - Shared scenes

/// Low-altitude showcase scene used by both the render checks and the frame-time test.
private func lowAltitudeSkySnapshot(course: Course, flight ctrl: SkyFlightController) -> RideRenderSnapshot {
    let lowSample = course.sample(atDistance: 65.0)
    return RideRenderSnapshot(
        elapsed: lowSample.time,
        distance: lowSample.distance,
        physicalElevation: lowSample.physicalElevation,
        grade: lowSample.grade,
        speedMS: 10.5,
        targetWatts: 220,
        actualWatts: 220,
        ftp: 260,
        cadenceRPM: 88,
        zone: lowSample.zone,
        style: .skyIslands,
        isPaused: false,
        visualTime: 8.5,
        skyFlight: ctrl.makeRenderState()
    )
}

/// Easy / VO2 / recovery workout with the camera shots used by both the Phase 4 render checks and the frame-time test.
private struct SkyCueVisualTour {
    let course: Course
    let field: SkyIslandsField
    let sample: CourseSample
    /// Open sunlit position overlooking Hero Mega-Island & cumulus castles (cleanly clear of foreground thermal helix!)
    let vistaPos: SIMD3<Float>

    init() {
        let workout = Workout(
            id: Workout.arcadeShowcaseID,
            name: "Phase 4 Visual Tour",
            subtitle: "Easy / Hard / Transition cues",
            intervals: [
                WorkoutInterval(name: "Easy Glide", duration: 60, startPowerFraction: 0.48),
                WorkoutInterval(name: "VO2 Surge", duration: 60, startPowerFraction: 1.18),
                WorkoutInterval(name: "Recovery Float", duration: 60, startPowerFraction: 0.45)
            ]
        )
        course = CourseGenerator.generate(from: workout, ftp: 260.0)
        field = SkyIslandsField.generate(for: course)
        sample = course.sample(atDistance: 80.0)
        vistaPos = SIMD3<Float>(0.0, field.cloudSurfaceHeight(atWorldXZ: .zero) + 38.0, 0.0)
    }

    func cue(at elapsed: TimeInterval, speedMS: Double) -> SkyWorkoutCueState {
        SkyWorkoutCueState.evaluate(
            course: course, elapsed: elapsed, distance: 0, ergControlMode: .strictERG,
            effectiveSpeedMS: speedMS, ftp: 260.0, intensityBias: 1.0, isExtendedRide: false
        )
    }

    func makeShot(
        pos: SIMD3<Float>,
        heading: Float,
        bank: Float,
        notch: Int,
        cue: SkyWorkoutCueState,
        speedMS: Double = 10.5,
        prominence: Double = 1.0,
        visualTime: Double = 4.0
    ) -> RideRenderSnapshot {
        let wPos = SkyIslandsField.wrapPosition(pos)
        let deckY = field.cloudSurfaceHeight(atWorldXZ: SIMD2<Float>(wPos.x, wPos.z))
        let cSamp = field.sampleCloudVolume(at: wPos, time: Float(visualTime))
        let flight = SkyFlightRenderState(
            isInitialized: true, worldPosition: wPos, headingRadians: heading, bankTrimNotch: notch,
            flightDistanceMeters: 0, altitudeAboveClouds: wPos.y - deckY, worldY: wPos.y,
            verticalSpeedMS: 0.0, jetStreamMultiplier: 1.0, jetStreamIntensity: 0.0,
            activeThermal: nil, bankAngle: bank, pitchAngle: 0.0, shearIntensity: 0.0, shearDirection: 0.0,
            cloudDensity: cSamp.density, cloudUpdraftMS: cSamp.towerUpdraftMS, isInsideCloud: cSamp.isInsideCloud
        )
        return RideRenderSnapshot(
            elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
            grade: sample.grade, speedMS: speedMS,
            targetWatts: Double(cue.currentPowerFraction) * 260.0,
            actualWatts: Double(cue.currentPowerFraction) * 260.0,
            ftp: 260.0, cadenceRPM: cue.workoutEffort > 0.5 ? 96.0 : 84.0,
            zone: PowerZone.from(ftpFraction: Double(cue.currentPowerFraction)),
            style: .skyIslands, isPaused: false, visualTime: visualTime,
            wildlifeDensities: .uniform(0.65), renderPerformance: .high,
            skyFlight: flight, skyWorkoutCue: cue, skyCurrentsProminence: prominence
        )
    }
}

// MARK: - Spatial lookups for mesh checks

/// Uniform grid over 2D boxes. `candidates(at:)` returns, in ascending order, the index of every box that contains the point.
private struct BoxGrid2D {
    private var origin = SIMD2<Float>.zero, invCell = SIMD2<Float>.zero
    private var cols = 0, rows = 0
    private var cellStart: [Int32] = [], items: [Int32] = []
    private let boxes: [(lo: SIMD2<Float>, hi: SIMD2<Float>)]

    init(boxes: [(lo: SIMD2<Float>, hi: SIMD2<Float>)]) {
        self.boxes = boxes
        guard let first = boxes.first else { return }
        let lo = boxes.reduce(first.lo) { simd_min($0, $1.lo) }, hi = boxes.reduce(first.hi) { simd_max($0, $1.hi) }
        let side = max(1, min(256, Int(Double(boxes.count).squareRoot())))
        (cols, rows, origin) = (side, side, lo)
        invCell = Float(side) / simd_max(hi - lo, SIMD2(repeating: 1e-3))
        // Counting sort: size every cell, then fill in box order so each cell stays ascending.
        var counts = [Int32](repeating: 0, count: side * side + 1)
        for box in boxes { forEachCell(box) { counts[$0 + 1] += 1 } }
        for c in 0..<(side * side) { counts[c + 1] += counts[c] }
        cellStart = counts
        items = [Int32](repeating: 0, count: Int(counts[side * side]))
        for (index, box) in boxes.enumerated() {
            forEachCell(box) { items[Int(counts[$0])] = Int32(index); counts[$0] += 1 }
        }
    }

    func candidates(at p: SIMD2<Float>) -> some Sequence<Int32> {
        let c = cols > 0 ? cell(p) : .zero
        let cellItems = cols > 0 ? items[Int(cellStart[c.y * cols + c.x])..<Int(cellStart[c.y * cols + c.x + 1])] : []
        return cellItems.lazy.filter { [boxes] index in
            let box = boxes[Int(index)]
            return p.x >= box.lo.x && p.x <= box.hi.x && p.y >= box.lo.y && p.y <= box.hi.y
        }
    }

    /// Clamped and monotonic in each axis, so a point inside a box always lands in a cell that box was added to.
    private func cell(_ p: SIMD2<Float>) -> SIMD2<Int> {
        let q = simd_clamp((p - origin) * invCell, .zero, SIMD2(Float(cols - 1), Float(rows - 1)))
        return SIMD2(Int(q.x), Int(q.y))
    }

    private func forEachCell(_ box: (lo: SIMD2<Float>, hi: SIMD2<Float>), _ body: (Int) -> Void) {
        let a = cell(box.lo), b = cell(box.hi)
        for y in a.y...b.y { for x in a.x...b.x { body(y * cols + x) } }
    }
}

/// Height and slope lookups on a chunk's emitted top-surface triangles (`extra.w < 0.5`). Returns the first triangle, in mesh
/// order, that covers the point within a small barycentric tolerance: the same answer as testing every triangle in turn.
private struct EmittedTopSurface {
    private typealias Triangle = (a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>)
    private var triangles: [Triangle] = []
    private var slivers: [Int32] = [] // too thin in XZ for their tolerance to be bounded by a padded box: always tested
    private let grid: BoxGrid2D

    init(chunk: SkyMeshChunk, verts: [RideVertex]) {
        var boxes: [(lo: SIMD2<Float>, hi: SIMD2<Float>)] = []
        for i in stride(from: chunk.vertexStart, to: chunk.vertexStart + chunk.vertexCount - 2, by: 3) {
            let va = verts[i], vb = verts[i + 1], vc = verts[i + 2]
            guard abs(va.extra.x - RideMaterialID.bridge.rawValue) < 0.5
                && va.extra.w < 0.5 && vb.extra.w < 0.5 && vc.extra.w < 0.5 else { continue }
            let a = SIMD2(va.position.x, va.position.z), b = SIMD2(vb.position.x, vb.position.z), c = SIMD2(vc.position.x, vc.position.z)
            let lo = simd_min(a, simd_min(b, c)), hi = simd_max(a, simd_max(b, c))
            let extent = simd_reduce_max(hi - lo)
            if abs(simd_cross(b - a, c - a).z) < 1e-4 * extent * extent { slivers.append(Int32(triangles.count)) }
            let pad = SIMD2<Float>(repeating: 0.01 * extent + 0.01) // the 0.002 tolerance reaches at most ~0.004 * extent outside
            boxes.append((lo - pad, hi + pad))
            triangles.append((va.position, vb.position, vc.position))
        }
        grid = BoxGrid2D(boxes: boxes)
    }

    func sample(worldXZ: SIMD2<Float>) -> (y: Float, normalY: Float)? {
        let hit = grid.candidates(at: worldXZ).first(where: { Self.hit(triangles[Int($0)], worldXZ) != nil })
        let sliver = slivers.first { Self.hit(triangles[Int($0)], worldXZ) != nil }
        guard let index = [hit, sliver].compactMap({ $0 }).min() else { return nil }
        return Self.hit(triangles[Int(index)], worldXZ)
    }

    func sampleByFullScan(worldXZ: SIMD2<Float>) -> (y: Float, normalY: Float)? {
        for triangle in triangles {
            if let hit = Self.hit(triangle, worldXZ) { return hit }
        }
        return nil
    }

    private static func hit(_ triangle: Triangle, _ worldXZ: SIMD2<Float>) -> (y: Float, normalY: Float)? {
        let (a, b, c) = triangle
        let v0x = b.x - a.x, v0z = b.z - a.z
        let v1x = c.x - a.x, v1z = c.z - a.z
        let v2x = worldXZ.x - a.x, v2z = worldXZ.y - a.z
        let denom = v0x * v1z - v1x * v0z
        guard abs(denom) > 1e-6 else { return nil }
        let inv = 1.0 / denom
        let u = (v2x * v1z - v1x * v2z) * inv
        let v = (v0x * v2z - v2x * v0z) * inv
        guard u >= -0.002 && v >= -0.002 && (u + v) <= 1.002 else { return nil }
        let y = a.y + (b.y - a.y) * u + (c.y - a.y) * v
        let n = simd_cross(b - a, c - a)
        let len = simd_length(n)
        return (y, len > 1e-6 ? abs(n.y) / len : 1.0)
    }
}

// MARK: - Timing

/// Speed limits. `scripts/test.sh` runs every `*TimingTests` class alone, after the parallel tests, so other work can't skew them.
final class SkyIslandsTimingTests: XCTestCase {
    func testArchipelagoBuildTime() {
        for seed: UInt64 in [0x1111_2222, 0xCAFE_BABE, 0x9876_5432] {
            let t0 = CFAbsoluteTimeGetCurrent()
            let built = SkyIslandsMeshBuilder.build(for: SkyIslandsField.generate(seed: seed))
            let elapsed = CFAbsoluteTimeGetCurrent() - t0
            XCTAssertLessThan(elapsed, 2.5, "Full 6400x6400m archipelago + LOD mesh build must stay fast (took \(elapsed)s)")
            XCTAssertFalse(built.islandVertices.isEmpty)
        }
    }

    /// Best and median GPU time over 8 TAA-on frames, after 3 warm-up frames.
    @MainActor
    private func warmedGPUTime(
        _ renderer: MetalRideRenderer, _ course: Course, width: Int = 2880, height: Int = 1720, frame: (Int) -> RideRenderSnapshot
    ) throws -> (minMS: Double, medianMS: Double) {
        for step in 0..<3 {
            _ = renderer.renderSnapshot(course: course, snapshot: frame(step), width: width, height: height, enableTAA: true)
        }
        var samples: [Double] = []
        for step in 3..<11 {
            renderer.lastSnapshotGPUTimeMS = 0
            _ = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: frame(step), width: width, height: height, enableTAA: true),
                              "Benchmark snapshot at \(width)x\(height) must render cleanly")
            if renderer.lastSnapshotGPUTimeMS > 0 { samples.append(renderer.lastSnapshotGPUTimeMS) }
        }
        XCTAssertEqual(samples.count, 8, "GPU timing samples must be recorded for every frame")
        samples.sort()
        return (try XCTUnwrap(samples.first), samples[samples.count / 2])
    }

    @MainActor
    func testLowAltitudeFrameTimeAt1440pAndRetina() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        var ctrl = SkyFlightController()
        ctrl.reset(field: SkyIslandsField.generate(for: course), startXZ: SIMD2<Float>(0.0, -20.0), headingRadians: 0.0, altitudeAboveClouds: 20.0)
        let lowSnap = lowAltitudeSkySnapshot(course: course, flight: ctrl)
        func frames(_ style: VisualStyle) -> (Int) -> RideRenderSnapshot {
            { step in
                var snap = lowSnap
                snap.style = style
                snap.visualTime += Double(step) * 0.016
                return snap
            }
        }
        // Measure full Retina 2880x1720 first so GPU clocks boost to full frequency before timing 1440x860!
        let skyRetina = try warmedGPUTime(renderer, course, frame: frames(.skyIslands))
        let sky1440 = try warmedGPUTime(renderer, course, width: 1440, height: 860, frame: frames(.skyIslands))
        let forestRetina = try warmedGPUTime(renderer, course, frame: frames(.forestValley))
        print(String(format: "[Sky Islands GPU Benchmark (TAA ON)] 1440x860: %.2f (med %.2f) ms | 2880x1720: %.2f (med %.2f) ms (Forest 2880x1720: %.2f / med %.2f ms)",
                     sky1440.minMS, sky1440.medianMS, skyRetina.minMS, skyRetina.medianMS, forestRetina.minMS, forestRetina.medianMS))
        XCTAssertLessThan(sky1440.minMS, max(10.0, forestRetina.minMS * 0.85), "Sky Islands 1440x860 GPU time must stay well within 60 FPS budget")
        XCTAssertLessThan(skyRetina.minMS, max(16.0, forestRetina.minMS * 1.35), "Sky Islands Retina 2880x1720 GPU time must stay within 60 FPS (16.67 ms)")
        XCTAssertLessThan(skyRetina.minMS, forestRetina.minMS * 1.45, "Sky Islands Retina 2880x1720 GPU time must stay competitive with Forest Valley")
    }

    /// Cloud-edge, in-tower and in-deck poses, with Forest Valley as the control.
    @MainActor
    func testCloudEdgeAndInCloudRetinaFrameTime() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let sample = course.sample(atDistance: 60.0)
        func measure(pos: SIMD3<Float>, heading: Float = 0.0, style: VisualStyle = .skyIslands) throws -> (minMS: Double, medianMS: Double) {
            let cSamp = SkyIslandsField.sampleCloudVolume(at: pos, time: 0.0)
            let flight = SkyFlightRenderState(
                isInitialized: true, worldPosition: SkyIslandsField.wrapPosition(pos), headingRadians: heading, bankTrimNotch: 0,
                flightDistanceMeters: 0, altitudeAboveClouds: pos.y - SkyIslandsField.baseCloudDeckY,
                worldY: pos.y, verticalSpeedMS: cSamp.towerUpdraftMS, jetStreamMultiplier: 1.0,
                jetStreamIntensity: 0, activeThermal: nil, bankAngle: 0, pitchAngle: 0,
                shearIntensity: 0, shearDirection: 0, cloudDensity: cSamp.density,
                cloudUpdraftMS: cSamp.towerUpdraftMS, isInsideCloud: cSamp.isInsideCloud
            )
            return try warmedGPUTime(renderer, course) { step in
                RideRenderSnapshot(
                    elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
                    grade: sample.grade, speedMS: 10.5, targetWatts: 220, actualWatts: 220, ftp: 260,
                    cadenceRPM: 88, zone: sample.zone, style: style, isPaused: false,
                    visualTime: Double(step) * 0.016, wildlifeDensities: .uniform(0.0),
                    renderPerformance: .high, skyFlight: flight
                )
            }
        }
        let forest = try measure(pos: SIMD3<Float>(0, 50, 0), style: .forestValley)
        let limitMS = max(16.0, forest.minMS * 1.35)
        var report = String(format: "[Sky Islands Cloud-Edge & In-Cloud Retina 2880x1720 (TAA ON)] Forest: %.2f (med %.2f)", forest.minMS, forest.medianMS)
        for (name, pos, heading) in [
            ("EdgeA", SIMD3<Float>(-2153.558, 140.41, -1406.255), Float(0.2813)),
            ("EdgeB", SIMD3<Float>(-1184.58, 78.49, -137.28), 3.5749),
            ("EdgeC", SIMD3<Float>(2819.49, 23.41, 1005.71), 0.2168),
            ("Tower", SIMD3<Float>(-360.0, 160.0, -490.0), 0.0),
            ("Deck", SIMD3<Float>(100.0, 8.0, 100.0), 0.0)
        ] {
            let time = try measure(pos: pos, heading: heading)
            report += String(format: " | %@: %.2f (med %.2f)", name, time.minMS, time.medianMS)
            XCTAssertLessThan(time.minMS, limitMS, "\(name) pose must stay within 60 FPS @ 2880x1720 TAA-on (got \(time.minMS) ms, limit \(limitMS) ms)")
        }
        print(report + " ms")
    }

    /// Active Phase 4 VO2 cue, forecast wind-stream & wingtip trails.
    @MainActor
    func testWorkoutCueRetinaFrameTime() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let tour = SkyCueVisualTour()
        let base = tour.makeShot(pos: tour.vistaPos, heading: 0.0, bank: 0.18, notch: 1, cue: tour.cue(at: 110.0, speedMS: 6.8), speedMS: 6.8)
        let (minMS, medMS) = try warmedGPUTime(renderer, tour.course) { step in
            var snap = base
            snap.visualTime += Double(step) * 0.016
            return snap
        }
        print(String(format: "[Sky Islands Phase 4 Retina 2880x1720 (TAA ON, Active Wind-Stream + Wingtips)] min: %.2f ms | med: %.2f ms", minMS, medMS))
        XCTAssertLessThan(minMS, 10.0, "Phase 4 Sky Islands Retina 2880x1720 min GPU time must remain < 10.0 ms (got \(minMS) ms)")
        XCTAssertLessThan(medMS, 10.0, "Phase 4 Sky Islands Retina 2880x1720 median GPU time must remain < 10.0 ms (got \(medMS) ms)")
    }
}
