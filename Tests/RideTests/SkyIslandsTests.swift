import AppKit
import Metal
import XCTest
import simd
@testable import Ride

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
                        XCTAssertEqual(s0.towerUpdraftMS, sDiag.towerUpdraftMS, accuracy: 1e-4)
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
        if spireField.islands.count > 4 {
            let spireIsl = spireField.islands[4]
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
                let hullR = spireIsl.maxHullRadius(inLocalYRange: localY - 1.5, localY + 5.2)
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
                        let localY = ctrl.worldPosition.y - isl.worldPosition.y
                        let hullR = isl.maxHullRadius(inLocalYRange: localY - 1.5, localY + 5.2)
                        if hullR > 0.1 {
                            XCTAssertGreaterThanOrEqual(
                                simd_length(rel),
                                hullR + 5.0,
                                "Wingtip clearance violated on seed=\(seed) island \(isl.id)"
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
        XCTAssertEqual(built.field.islands.count, built.islandFloraSlices.count)

        // Verify island scale is 5x-10x the Gossamer airplane wingspan
        let wingspan = RiderMeshBuilder.gossamerWingspanMeters
        let playableIslands = built.field.islands.filter { !$0.isOuterVista }
        XCTAssertFalse(playableIslands.isEmpty)
        for isl in playableIslands {
            let diameter = isl.topRadius * 2.0
            XCTAssertGreaterThanOrEqual(diameter, wingspan * 5.0 - 0.01,
                                        "Playable island \(isl.id) diameter should be at least 5x wingspan")
            XCTAssertLessThanOrEqual(diameter, wingspan * 10.0 + 0.01,
                                     "Playable island \(isl.id) diameter should be at most 10x wingspan")
        }

        // Verify shimmering island pond/brook water features (effectKind == 6) are emitted
        let islandWaterVertCount = built.effectsVertices.filter { Int(round($0.extra.x)) == 6 }.count
        XCTAssertGreaterThan(islandWaterVertCount, 100, "Islands should include pond & meandering stream water features")

        var grassTopVertexCount = 0
        for (island, chunk) in zip(built.field.islands, built.islandChunks) {
            let start = chunk.vertexStart
            let end = start + chunk.vertexCount
            var minTopY: Float = .greatestFiniteMagnitude
            var maxTopY: Float = -.greatestFiniteMagnitude
            for idx in start..<end {
                let v = built.islandVertices[idx]
                if v.extra.w < 0.5 {
                    grassTopVertexCount += 1
                    minTopY = min(minTopY, v.position.y)
                    maxTopY = max(maxTopY, v.position.y)
                    XCTAssertGreaterThan(v.normal.y, 0.25,
                                         "Every grassy island-top vertex normal must face upward (+Y)")
                }
                let localY = v.position.y - island.worldPosition.y
                let dXZ = hypot(v.position.x - island.worldPosition.x, v.position.z - island.worldPosition.z)
                let hullR = island.hullRadius(atLocalY: localY)
                XCTAssertLessThanOrEqual(
                    dXZ, hullR + 0.05,
                    "Island \(island.id) mesh vertex at localY=\(localY) (dXZ=\(dXZ)) exceeded hullRadius=\(hullR)"
                )
            }
            if !island.isOuterVista {
                XCTAssertGreaterThan(maxTopY - minTopY, 2.0,
                                     "Playable island \(island.id) ground should be smoothly contoured with hills & water basins")
            }
        }
        XCTAssertGreaterThan(grassTopVertexCount, 5000)

        // Verify per-island flora slices exactly partition the emitted flora arrays and every flora vertex stays inside its island's hull!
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
                    for v in verts {
                        let p = v.position * sc
                        let wp = ip + SIMD3<Float>(p.x * c - p.z * sSin, p.y, p.x * sSin + p.z * c)
                        let localY = wp.y - island.worldPosition.y
                        let dXZ = hypot(wp.x - island.worldPosition.x, wp.z - island.worldPosition.z)
                        let hullR = island.hullRadius(atLocalY: localY)
                        XCTAssertLessThanOrEqual(
                            dXZ, hullR + 0.25,
                            "Island \(island.id) \(label) vertex at localY=\(localY) (dXZ=\(dXZ)) exceeded hullRadius=\(hullR)"
                        )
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
                guard va.extra.w < 0.5 && vb.extra.w < 0.5 && vc.extra.w < 0.5 else { continue }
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
        let lowSnap = RideRenderSnapshot(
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

        // 6. Verify warmed TAA-enabled GPU frame time at 1440x860 and full Retina 2880x1720 stays within 60 FPS (16.67 ms)
        func measureWarmedMS(_ snap: RideRenderSnapshot, width: Int, height: Int, warmup: Int = 3, runs: Int = 8) -> (minMS: Double, medianMS: Double)? {
            for w in 0..<warmup {
                var ws = snap
                ws.visualTime += Double(w) * 0.016
                _ = renderer.renderSnapshot(course: course, snapshot: ws, width: width, height: height, enableTAA: true)
            }
            var samples: [Double] = []
            samples.reserveCapacity(runs)
            for r in 0..<runs {
                var s = snap
                s.visualTime += Double(warmup + r) * 0.016
                renderer.lastSnapshotGPUTimeMS = 0
                let rendered = renderer.renderSnapshot(course: course, snapshot: s, width: width, height: height, enableTAA: true)
                XCTAssertNotNil(rendered, "Benchmark snapshot at \(width)x\(height) must render cleanly")
                if renderer.lastSnapshotGPUTimeMS > 0 {
                    samples.append(renderer.lastSnapshotGPUTimeMS)
                }
            }
            guard !samples.isEmpty else { return nil }
            samples.sort()
            let med = samples[samples.count / 2]
            return (samples[0], med)
        }
        // Measure full Retina 2880x1720 first so GPU clocks boost to full frequency before timing 1440x860!
        if let skyRetina = measureWarmedMS(lowSnap, width: 2880, height: 1720),
           let sky1440 = measureWarmedMS(lowSnap, width: 1440, height: 860) {
            var forestSnap = lowSnap
            forestSnap.style = .forestValley
            let forestRetina = measureWarmedMS(forestSnap, width: 2880, height: 1720)
            let forestStr = forestRetina.map { String(format: "%.2f / med %.2f ms", $0.minMS, $0.medianMS) } ?? "n/a"
            print(String(format: "[Sky Islands GPU Benchmark (TAA ON)] 1440x860: %.2f (med %.2f) ms | 2880x1720: %.2f (med %.2f) ms (Forest 2880x1720: %@)",
                         sky1440.minMS, sky1440.medianMS, skyRetina.minMS, skyRetina.medianMS, forestStr))
            let retinaLimit = forestRetina.map { max(16.0, $0.minMS * 1.35) } ?? 16.0
            let res1440Limit = forestRetina.map { max(10.0, $0.minMS * 0.85) } ?? 10.0
            XCTAssertLessThan(sky1440.minMS, res1440Limit, "Sky Islands 1440x860 GPU time must stay well within 60 FPS budget")
            XCTAssertLessThan(skyRetina.minMS, retinaLimit, "Sky Islands Retina 2880x1720 GPU time must stay within 60 FPS (16.67 ms)")
            if let forestRetina {
                XCTAssertLessThan(skyRetina.minMS, forestRetina.minMS * 1.45,
                                  "Sky Islands Retina 2880x1720 GPU time must stay competitive with Forest Valley")
            }
        }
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

        XCTAssertEqual(MemoryLayout<RideUniforms>.stride, 608)
        XCTAssertEqual(MemoryLayout<RideUniforms>.offset(of: \.shadowCascadeParams), 448)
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
        //    Pick a jet stream whose immediate forward view cone isn't dominated by an adjacent warm updraft.
        let isolatedJet = field.jetStreams.first(where: { jet in
            let start = jet.continuousCenterPosition(in: field, atU: 0.0)
            let dir = simd_normalize(jet.directionXZ)
            let cam = SIMD2<Float>(start.x - dir.x * 26.0, start.z - dir.y * 26.0)
            return !field.thermals.contains { th in
                let rel = SkyIslandsField.wrapDeltaXZ(from: cam, to: SIMD2<Float>(th.basePosition.x, th.basePosition.z))
                let ahead = simd_dot(rel, dir)
                let side = abs(rel.x * -dir.y + rel.y * dir.x)
                return ahead > 0 && ahead < 450 && side < ahead * 0.75 + th.radius + 20.0
            }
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
            float4 sunDirAndPad;
        };
        struct CloudProbeOut {
            float4 macroResult;   // x = density, y = margin, z = hNorm, w = updraftMS
            float4 fastResult;    // x = density, y = margin, z = hNorm, w = cloudShadow
            float4 volResult;     // x = density, y = margin, z = hNorm, w = 0
        };
        kernel void probeSkyCloudParity(
            const device CloudProbeIn* inputs [[buffer(0)]],
            device CloudProbeOut* outputs [[buffer(1)]],
            texture2d<float> deckTowerBoundsTex [[texture(0)]],
            texture2d<float> puffBoundsTex [[texture(1)]],
            texture3d<float> deckTowerVolTex [[texture(2)]],
            texture3d<float> puffVolTex [[texture(3)]],
            uint gid [[thread_position_in_grid]]
        ) {
            CloudProbeIn inp = inputs[gid];
            SkyCloudMacroResult m = evalSkyCloudMacro(inp.posAndTime.xyz, inp.posAndTime.w);
            float clearT = 0.0, clearP = 0.0;
            SkyCloudMacroResult mf = evalSkyCloudMacroFast(inp.posAndTime.xyz, inp.posAndTime.w, deckTowerBoundsTex, puffBoundsTex, clearT, clearP);
            SkyCloudMacroResult mv = evalSkyCloudMacroVol(inp.posAndTime.xyz, inp.posAndTime.w, deckTowerVolTex, puffVolTex);
            float sh = evalSkyIslandsCloudShadow(inp.posAndTime.xyz, normalize(inp.sunDirAndPad.xyz), inp.posAndTime.w);
            outputs[gid].macroResult = float4(m.density, m.margin, m.hNorm, m.updraftMS);
            outputs[gid].fastResult = float4(mf.density, mf.margin, mf.hNorm, sh);
            outputs[gid].volResult = float4(mv.density, mv.margin, mv.hNorm, 0.0);
        }
        """
        let probeLib = try device.makeLibrary(source: probeKernelSource, options: nil)
        let probeFn = try XCTUnwrap(probeLib.makeFunction(name: "probeSkyCloudParity"))
        let boundsFn = try XCTUnwrap(probeLib.makeFunction(name: "generateSkyCloudBounds2D"))
        let dtVolFn = try XCTUnwrap(probeLib.makeFunction(name: "generateSkyCloudDeckTowerVol3D"))
        let pfVolFn = try XCTUnwrap(probeLib.makeFunction(name: "generateSkyCloudPuffVol3D"))
        let probePipe = try device.makeComputePipelineState(function: probeFn)
        let boundsPipe = try device.makeComputePipelineState(function: boundsFn)
        let dtVolPipe = try device.makeComputePipelineState(function: dtVolFn)
        let pfVolPipe = try device.makeComputePipelineState(function: pfVolFn)

        let boundsDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 256, height: 256, mipmapped: false)
        boundsDesc.usage = [.shaderRead, .shaderWrite]
        boundsDesc.storageMode = .private
        let dtBoundsTex = try XCTUnwrap(device.makeTexture(descriptor: boundsDesc))
        let pfBoundsTex = try XCTUnwrap(device.makeTexture(descriptor: boundsDesc))

        let dtVolDesc = MTLTextureDescriptor()
        dtVolDesc.textureType = .type3D
        dtVolDesc.pixelFormat = .rgba8Unorm
        dtVolDesc.width = 256; dtVolDesc.height = 64; dtVolDesc.depth = 256
        dtVolDesc.usage = [.shaderRead, .shaderWrite]
        dtVolDesc.storageMode = .private
        let dtVolTex = try XCTUnwrap(device.makeTexture(descriptor: dtVolDesc))

        let pfVolDesc = MTLTextureDescriptor()
        pfVolDesc.textureType = .type3D
        pfVolDesc.pixelFormat = .rgba8Unorm
        pfVolDesc.width = 256; pfVolDesc.height = 32; pfVolDesc.depth = 256
        pfVolDesc.usage = [.shaderRead, .shaderWrite]
        pfVolDesc.storageMode = .private
        let pfVolTex = try XCTUnwrap(device.makeTexture(descriptor: pfVolDesc))

        struct CloudProbeIn {
            var posAndTime: SIMD4<Float>
            var sunDirAndPad: SIMD4<Float>
        }
        struct CloudProbeOut {
            var macroResult: SIMD4<Float>
            var fastResult: SIMD4<Float>
            var volResult: SIMD4<Float>
        }

        let sunDir = simd_normalize(SIMD3<Float>(0.58, 0.62, -0.53))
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
                for sx in stride(from: Float(120.0), through: 680.0, by: 140.0) {
                    var foundInCell = false
                    for sz in stride(from: Float(120.0), through: 680.0, by: 140.0) {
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
            probes.append(CloudProbeIn(posAndTime: SIMD4<Float>(pos, t), sunDirAndPad: SIMD4<Float>(sunDir, 0)))
        }
        let inBuf = try XCTUnwrap(device.makeBuffer(bytes: probes, length: MemoryLayout<CloudProbeIn>.stride * probes.count, options: .storageModeShared))
        let outBuf = try XCTUnwrap(device.makeBuffer(length: MemoryLayout<CloudProbeOut>.stride * probes.count, options: .storageModeShared))

        let cmd = try XCTUnwrap(cmdQueue.makeCommandBuffer())
        let enc = try XCTUnwrap(cmd.makeComputeCommandEncoder())
        enc.setComputePipelineState(boundsPipe)
        enc.setTexture(dtBoundsTex, index: 0)
        enc.setTexture(pfBoundsTex, index: 1)
        enc.dispatchThreads(MTLSize(width: 256, height: 256, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.memoryBarrier(resources: [dtBoundsTex, pfBoundsTex])

        enc.setComputePipelineState(dtVolPipe)
        enc.setTexture(dtBoundsTex, index: 0)
        enc.setTexture(dtVolTex, index: 1)
        enc.dispatchThreads(MTLSize(width: 256, height: 64, depth: 256), threadsPerThreadgroup: MTLSize(width: 8, height: 4, depth: 8))

        enc.setComputePipelineState(pfVolPipe)
        enc.setTexture(pfBoundsTex, index: 0)
        enc.setTexture(pfVolTex, index: 1)
        enc.dispatchThreads(MTLSize(width: 256, height: 32, depth: 256), threadsPerThreadgroup: MTLSize(width: 8, height: 4, depth: 8))
        enc.memoryBarrier(resources: [dtVolTex, pfVolTex])

        enc.setComputePipelineState(probePipe)
        enc.setBuffer(inBuf, offset: 0, index: 0)
        enc.setBuffer(outBuf, offset: 0, index: 1)
        enc.setTexture(dtBoundsTex, index: 0)
        enc.setTexture(pfBoundsTex, index: 1)
        enc.setTexture(dtVolTex, index: 2)
        enc.setTexture(pfVolTex, index: 3)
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
            let fast = outPtr[idx].fastResult
            let vol = outPtr[idx].volResult
            if idx >= 14 && cpu.density > 0.1 { nonEmptyProceduralCount += 1 }
            volDensityDiffSum += abs(Double(vol.x) - Double(gpu.x))
            XCTAssertEqual(cpu.density, gpu.x, accuracy: 1e-3, "CPU/GPU density mismatch at probe \(idx) \(pos) t=\(t)")
            XCTAssertEqual(cpu.macroMargin, gpu.y, accuracy: 2e-3, "CPU/GPU margin mismatch at probe \(idx) \(pos) t=\(t)")
            XCTAssertEqual(cpu.heightFraction, gpu.z, accuracy: 2e-3, "CPU/GPU hNorm mismatch at probe \(idx) \(pos) t=\(t)")
            XCTAssertEqual(cpu.towerUpdraftMS, gpu.w, accuracy: 2e-3, "CPU/GPU updraft mismatch at probe \(idx) \(pos) t=\(t)")
            XCTAssertEqual(fast.x, gpu.x, accuracy: 1e-4, "Bounds-accelerated density mismatch at probe \(idx) \(pos) t=\(t)")
            if gpu.y > -0.32 {
                XCTAssertEqual(fast.y, gpu.y, accuracy: 1e-4, "Bounds-accelerated margin mismatch inside active cloud at probe \(idx) \(pos)")
                XCTAssertEqual(fast.z, gpu.z, accuracy: 1e-4, "Bounds-accelerated hNorm mismatch inside active cloud at probe \(idx) \(pos)")
            }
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
        let island0Shadow = outPtr[7].fastResult.w
        let island1Shadow = outPtr[9].fastResult.w
        let midPuffShadow = outPtr[14].fastResult.w
        let farPuffShadow = outPtr[15].fastResult.w
        XCTAssertLessThan(island0Shadow, 0.55, "Overhead hero puff must cast a visible 3D cloud shadow onto Welcome Island 0 (got \(island0Shadow))")
        XCTAssertGreaterThan(island1Shadow, 0.85, "Sunlit Welcome Island 1 should remain brightly illuminated (got \(island1Shadow))")
        XCTAssertLessThan(midPuffShadow, 0.55, "Mid-distance hero puff (112 m along sun ray) must cast a visible 3D cloud shadow without falling between taps (got \(midPuffShadow))")
        XCTAssertLessThan(farPuffShadow, 0.55, "Mid-far hero puff (174 m along sun ray) must cast a visible 3D cloud shadow without falling between taps (got \(farPuffShadow))")
        // Cloud shadows must be 100% wrap-invariant across ±6400 m!
        XCTAssertEqual(outPtr[10].fastResult.w, outPtr[11].fastResult.w, accuracy: 1e-3,
                       "3D cloud shadow must be wrap-invariant across ±3200 m seam")
        XCTAssertEqual(outPtr[12].fastResult.w, outPtr[13].fastResult.w, accuracy: 1e-3,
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

        // 1) Grazing-deck camera (-3062, 38.75, -288) heading 253 deg: inspect exact half-res pixel (80, 38) on 160x90
        //    (which traverses the transparent deck skirt with 0 density through 2500 m and hits the dense 3000 m tower!)
        let grazeHeading: Float = 253.0 * .pi / 180.0
        let grazeFwd = SIMD3<Float>(sin(grazeHeading), 0.0, -cos(grazeHeading))
        let grazeCam = SIMD3<Float>(-3062.0, 38.75, -288.0)
        let grazeRider = SkyIslandsField.wrapPosition(grazeCam + grazeFwd * 10.6 - SIMD3<Float>(0, 4.35, 0))
        let grazeMats = makeCameraMatrices(riderPos: grazeRider, heading: grazeHeading, altAboveClouds: 20.0)
        let grazeU: Float = 80.5 / 160.0
        let grazeV: Float = 38.5 / 90.0
        let grazeFarP = grazeMats.invVPRel * SIMD4<Float>(grazeU * 2.0 - 1.0, (1.0 - grazeV) * 2.0 - 1.0, 0.0, 1.0)
        let grazeRayDir = simd_normalize(SIMD3<Float>(grazeFarP.x, grazeFarP.y, grazeFarP.z) / grazeFarP.w)
        var maxNearGrazeDens: Float = 0.0
        var maxNearGrazeMargin: Float = -1.0
        for d in stride(from: Float(18.0), through: 2500.0, by: 25.0) {
            let s = SkyIslandsField.sampleCloudVolume(at: grazeMats.camPos + grazeRayDir * d, time: 0.0)
            maxNearGrazeDens = max(maxNearGrazeDens, s.density)
            maxNearGrazeMargin = max(maxNearGrazeMargin, s.macroMargin)
        }
        var maxFarGrazeTowerDens: Float = 0.0
        for d in stride(from: Float(2800.0), through: 3300.0, by: 25.0) {
            let s = SkyIslandsField.sampleCloudVolume(at: grazeMats.camPos + grazeRayDir * d, time: 0.0)
            maxFarGrazeTowerDens = max(maxFarGrazeTowerDens, s.density)
        }
        XCTAssertLessThan(maxNearGrazeDens, 1e-4, "Half-res pixel (80,38) on grazing-deck ray must have zero cloud density before 2500 m")
        XCTAssertGreaterThan(maxNearGrazeMargin, -0.32, "Grazing-deck ray (80,38) should genuinely traverse the transparent deck skirt")
        XCTAssertGreaterThan(maxFarGrazeTowerDens, 0.70, "Grazing-deck ray (80,38) must intersect the dense 3000 m cumulus tower")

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

        // 2) Also locate a clear-foreground Y=58m ray whose EXACT 3D projected ray to a >2 km tower has margin < -0.34 through 1950 m!
        var distantTowerPos: SIMD3<Float>?
        var distantTowerHeading: Float = 0.0
        var distantTowerUV: (u: Float, v: Float) = (0.5, 0.4)
        searchLoop: for gx in stride(from: -2400, through: 2400, by: 400) {
            for gz in stride(from: -2400, through: 2400, by: 400) {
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

        // Part G: Warmed TAA-ON Retina 2880x1720 GPU Performance Benchmark across Cloud-Edge, In-Tower, In-Deck & Forest control!
        func measurePoseRetinaMS(pos: SIMD3<Float>, heading: Float = 0.0, style: VisualStyle = .skyIslands, warmup: Int = 3, runs: Int = 8) -> (minMS: Double, medianMS: Double)? {
            let cSamp = SkyIslandsField.sampleCloudVolume(at: pos, time: 0.0)
            let flight = SkyFlightRenderState(
                isInitialized: true, worldPosition: SkyIslandsField.wrapPosition(pos), headingRadians: heading, bankTrimNotch: 0,
                flightDistanceMeters: 0, altitudeAboveClouds: pos.y - SkyIslandsField.baseCloudDeckY,
                worldY: pos.y, verticalSpeedMS: cSamp.towerUpdraftMS, jetStreamMultiplier: 1.0,
                jetStreamIntensity: 0, activeThermal: nil, bankAngle: 0, pitchAngle: 0,
                shearIntensity: 0, shearDirection: 0, cloudDensity: cSamp.density,
                cloudUpdraftMS: cSamp.towerUpdraftMS, isInsideCloud: cSamp.isInsideCloud
            )
            func makeSnap(step: Int) -> RideRenderSnapshot {
                RideRenderSnapshot(
                    elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
                    grade: sample.grade, speedMS: 10.5, targetWatts: 220, actualWatts: 220, ftp: 260,
                    cadenceRPM: 88, zone: sample.zone, style: style, isPaused: false,
                    visualTime: Double(step) * 0.016, wildlifeDensities: .uniform(0.0),
                    renderPerformance: .high, skyFlight: flight
                )
            }
            for w in 0..<warmup {
                _ = renderer.renderSnapshot(course: course, snapshot: makeSnap(step: w), width: 2880, height: 1720, enableTAA: true)
            }
            var samples: [Double] = []
            samples.reserveCapacity(runs)
            for r in 0..<runs {
                renderer.lastSnapshotGPUTimeMS = 0
                _ = renderer.renderSnapshot(course: course, snapshot: makeSnap(step: warmup + r), width: 2880, height: 1720, enableTAA: true)
                if renderer.lastSnapshotGPUTimeMS > 0 {
                    samples.append(renderer.lastSnapshotGPUTimeMS)
                }
            }
            guard !samples.isEmpty else { return nil }
            samples.sort()
            return (samples[0], samples[samples.count / 2])
        }
        if let forestCtrl = measurePoseRetinaMS(pos: SIMD3<Float>(0, 50, 0), style: .forestValley),
           let edgeA = measurePoseRetinaMS(pos: SIMD3<Float>(-2153.558, 140.41, -1406.255), heading: 0.2813),
           let edgeB = measurePoseRetinaMS(pos: SIMD3<Float>(-1184.58, 78.49, -137.28), heading: 3.5749),
           let edgeC = measurePoseRetinaMS(pos: SIMD3<Float>(2819.49, 23.41, 1005.71), heading: 0.2168),
           let inTower = measurePoseRetinaMS(pos: SIMD3<Float>(-360.0, 160.0, -490.0), heading: 0.0),
           let inDeck = measurePoseRetinaMS(pos: SIMD3<Float>(100.0, 8.0, 100.0), heading: 0.0) {
            print(String(format: "[Sky Islands Cloud-Edge & In-Cloud Retina 2880x1720 (TAA ON)] Forest: %.2f (med %.2f) | EdgeA: %.2f (med %.2f) | EdgeB: %.2f (med %.2f) | EdgeC: %.2f (med %.2f) | Tower: %.2f (med %.2f) | Deck: %.2f (med %.2f) ms",
                         forestCtrl.minMS, forestCtrl.medianMS,
                         edgeA.minMS, edgeA.medianMS, edgeB.minMS, edgeB.medianMS, edgeC.minMS, edgeC.medianMS,
                         inTower.minMS, inTower.medianMS, inDeck.minMS, inDeck.medianMS))
            let limitMS = max(16.0, forestCtrl.minMS * 1.35)
            XCTAssertLessThan(edgeA.minMS, limitMS, "Cloud-edge pose A must stay within 60 FPS @ 2880x1720 TAA-on (got \(edgeA.minMS) ms, limit \(limitMS) ms)")
            XCTAssertLessThan(edgeB.minMS, limitMS, "Cloud-edge pose B must stay within 60 FPS @ 2880x1720 TAA-on (got \(edgeB.minMS) ms, limit \(limitMS) ms)")
            XCTAssertLessThan(edgeC.minMS, limitMS, "Cloud-edge pose C must stay within 60 FPS @ 2880x1720 TAA-on (got \(edgeC.minMS) ms, limit \(limitMS) ms)")
            XCTAssertLessThan(inTower.minMS, limitMS, "In-tower pose must stay within 60 FPS @ 2880x1720 TAA-on (got \(inTower.minMS) ms, limit \(limitMS) ms)")
            XCTAssertLessThan(inDeck.minMS, limitMS, "In-deck pose must stay within 60 FPS @ 2880x1720 TAA-on (got \(inDeck.minMS) ms, limit \(limitMS) ms)")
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
}
