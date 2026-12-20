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
        let engine = RideEngine(
            workout: workout,
            loadPersistedCustomJersey: false,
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
        XCTAssertEqual(ClickAction.worldSkyIslands.category, .world)
        XCTAssertEqual(ClickAction.worldSkyIslands.title, "World: Sky Islands")
    }

    func testWorkoutPowerDrivesCloudMountainsAndNavigableGaps() {
        let workout = Workout(
            name: "Cloud Peaks Test",
            subtitle: "Recovery valley followed by VO2 cloud mountain",
            intervals: [
                WorkoutInterval(name: "Cloud Valley", duration: 120, startPowerFraction: 0.45, endPowerFraction: 0.45),
                WorkoutInterval(name: "Cloud Mountain", duration: 120, startPowerFraction: 1.18, endPowerFraction: 1.18)
            ]
        )
        let course = CourseGenerator.generate(from: workout)
        let field = SkyIslandsField.generate(for: course)

        XCTAssertFalse(field.islands.isEmpty)
        XCTAssertFalse(field.thermals.isEmpty)
        XCTAssertFalse(field.jetStreams.isEmpty)
        XCTAssertTrue(field.thermals.contains(where: { $0.kind == SkyThermalKind.updraft }))
        XCTAssertTrue(field.thermals.contains(where: { $0.kind == SkyThermalKind.downdraft }))

        let lowSample = course.sample(atTime: 60)
        let highSample = course.sample(atTime: 220)
        // Sample ridge crests across the playable lateral corridor (outside carved cloud gaps)
        let lateralProbes: [Float] = stride(from: -75.0, through: 75.0, by: 15.0).map { Float($0) }
        let lowRidgeLift = lateralProbes.map { field.cloudSurfaceHeight(sample: lowSample, lateral: $0) - lowSample.position.y }.max() ?? 0
        let highRidgeLift = lateralProbes.map { field.cloudSurfaceHeight(sample: highSample, lateral: $0) - highSample.position.y }.max() ?? 0
        XCTAssertGreaterThan(highRidgeLift, lowRidgeLift + 8.0,
                             "Higher power intervals should swell higher cloud mountains relative to baseline")

        // Verify carved cloud gap is meaningfully lower than flanking ridges on the high-power mountain
        let gapLat = field.primaryCloudGapLateral(atDistance: Float(highSample.distance))
        let inGapY = field.cloudSurfaceHeight(sample: highSample, lateral: gapLat)
        let flankLeftY = field.cloudSurfaceHeight(sample: highSample, lateral: gapLat - 38.0)
        let flankRightY = field.cloudSurfaceHeight(sample: highSample, lateral: gapLat + 38.0)
        XCTAssertLessThan(inGapY, max(flankLeftY, flankRightY) - 6.0,
                          "Cloud mountains should feature navigable carved cloud gaps")
    }

    @MainActor
    func testContextAwareSteeringViaKeyboardAndZwiftClickWithoutAffectingERG() {
        let (engine, cleanup) = makeIsolatedEngine()
        defer { cleanup() }

        engine.ergControlMode = .strictERG
        engine.visualStyle = .skyIslands
        let initialWatts = engine.targetWatts
        let initialElapsed = engine.elapsed

        // Keyboard right arrow / D steers right in Sky Islands instead of snapping head lookYaw
        engine.setLookRightHeld(true)
        XCTAssertEqual(engine.skySteerInput, 1.0, accuracy: 0.001)
        XCTAssertEqual(engine.lookYawTarget, 0.0, accuracy: 0.001)

        for _ in 0..<40 {
            engine.advanceClock(dt: 0.05)
        }
        let latAfterRight = engine.skyFlightState.lateralOffset
        XCTAssertGreaterThan(latAfterRight, 6.0, "Holding right should steer the sky-bike laterally right")
        XCTAssertGreaterThan(engine.skyFlightState.bankAngle, 0.05, "Steering right should bank wings right")
        engine.setLookRightHeld(false)

        // Zwift Click minus (default lookLeft) steers left in Sky Islands
        engine.setClickHeld(.minus)
        XCTAssertEqual(engine.skySteerInput, -1.0, accuracy: 0.001)
        for _ in 0..<50 {
            engine.advanceClock(dt: 0.05)
        }
        XCTAssertLessThan(engine.skyFlightState.lateralOffset, latAfterRight - 8.0,
                          "Holding Zwift Click minus should steer laterally left")
        engine.setClickHeld([])

        // Strict ERG interval timing and target watts remain strictly governed by workout time
        XCTAssertEqual(engine.elapsed - initialElapsed, 4.5, accuracy: 0.05)
        XCTAssertEqual(engine.targetWatts, initialWatts, accuracy: 5.0)

        // Switching back to Alpine High restores hold-to-look behavior immediately
        engine.visualStyle = .alpineHigh
        engine.setClickHeld(.plus)
        XCTAssertEqual(engine.skySteerInput, 0.0, accuracy: 0.001)
        XCTAssertEqual(engine.lookYawTarget, RideEngine.maxLookYawRadians, accuracy: 0.001)
        engine.setClickHeld([])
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
        upCtrl.reset(toCourseDistance: Double(max(0, updraft.courseDistance - 4.0)), field: field)
        let startUpAlt = upCtrl.lastAltitudeAboveClouds
        // Steer into updraft column laterally and step with low forward speed so we spend time inside the column
        for _ in 0..<80 {
            let steer: Float = upCtrl.lateralOffset < updraft.lateralOffset - 1.0 ? 1.0 :
                               (upCtrl.lateralOffset > updraft.lateralOffset + 1.0 ? -1.0 : 0.0)
            upCtrl.step(dt: 0.05, baseForwardSpeedMS: 1.2, steerInput: steer, isPaused: false, field: field)
        }
        XCTAssertGreaterThan(upCtrl.lastAltitudeAboveClouds, startUpAlt + 8.0,
                             "Flying inside an updraft should climb substantially above the clouds")

        // 2. Start high inside a downdraft column and verify smooth descent
        var downCtrl = SkyFlightController()
        downCtrl.reset(toCourseDistance: Double(max(0, downdraft.courseDistance - 2.0)), field: field)
        // Construct a temporary field with a guaranteed high-altitude start by stepping a synthetic updraft first
        let sample = course.sample(atDistance: Double(downdraft.courseDistance))
        let syntheticUp = SkyThermalZone(
            id: 999,
            kind: .updraft,
            courseDistance: downdraft.courseDistance,
            lateralOffset: downdraft.lateralOffset,
            basePosition: downdraft.basePosition,
            baseY: downdraft.baseY - 10.0,
            topY: downdraft.topY + 20.0,
            radius: 30.0,
            peakVerticalSpeedMS: 15.0
        )
        let synthUpField = SkyIslandsField(course: course, seed: 1, islands: [], thermals: [syntheticUp], jetStreams: [])
        for _ in 0..<100 {
            let steer: Float = downCtrl.lateralOffset < downdraft.lateralOffset - 1.0 ? 1.0 :
                               (downCtrl.lateralOffset > downdraft.lateralOffset + 1.0 ? -1.0 : 0.0)
            downCtrl.step(dt: 0.05, baseForwardSpeedMS: 0.1, steerInput: steer, isPaused: false, field: synthUpField)
        }
        let highAlt = downCtrl.lastAltitudeAboveClouds
        XCTAssertGreaterThan(highAlt, 30.0)

        let synthDownField = SkyIslandsField(course: course, seed: 1, islands: [], thermals: [downdraft], jetStreams: [])
        for _ in 0..<80 {
            let steer: Float = downCtrl.lateralOffset < downdraft.lateralOffset - 1.0 ? 1.0 :
                               (downCtrl.lateralOffset > downdraft.lateralOffset + 1.0 ? -1.0 : 0.0)
            downCtrl.step(dt: 0.05, baseForwardSpeedMS: 0.1, steerInput: steer, isPaused: false, field: synthDownField)
        }
        XCTAssertLessThan(downCtrl.lastAltitudeAboveClouds, highAlt - 8.0,
                          "Flying inside a downdraft should smoothly lower altitude toward the clouds")
        _ = sample
    }

    func testJetStreamBoostsVisualFlightSpeedWithoutAlteringBaseSpeed() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let sample = course.sample(atDistance: 120.0)
        let jet = SkyJetStream(
            id: 1,
            startDistance: 100.0,
            endDistance: 360.0,
            baseLateral: 0.0,
            lateralSwayAmp: 0.0,
            lateralSwayPhase: 0.0,
            altitudeAboveCourse: 14.0,
            tubeRadius: 18.0,
            speedBoost: 0.80
        )
        let jetField = SkyIslandsField(course: course, seed: 42, islands: [], thermals: [], jetStreams: [jet])
        let emptyField = SkyIslandsField(course: course, seed: 42, islands: [], thermals: [], jetStreams: [])

        var inJet = SkyFlightController()
        var outJet = SkyFlightController()
        inJet.reset(toCourseDistance: 120.0, field: jetField)
        outJet.reset(toCourseDistance: 120.0, field: emptyField)

        for _ in 0..<80 { // 4 seconds at 10 m/s nominal
            inJet.step(dt: 0.05, baseForwardSpeedMS: 10.0, steerInput: 0.0, isPaused: false, field: jetField)
            outJet.step(dt: 0.05, baseForwardSpeedMS: 10.0, steerInput: 0.0, isPaused: false, field: emptyField)
        }

        XCTAssertGreaterThan(inJet.jetStreamMultiplier, 1.55, "Jet stream should substantially boost visual speed multiplier")
        XCTAssertEqual(outJet.jetStreamMultiplier, 1.0, accuracy: 0.01)
        XCTAssertGreaterThan(inJet.visualDistance - outJet.visualDistance, 18.0,
                             "Visual flight distance in a jet stream should pull smoothly ahead of nominal distance")
        _ = sample
    }

    func testIslandShearForcesPreventContactAndSlideAround() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let targetDist: Double = 140.0
        let sample = course.sample(atDistance: targetDist)
        let cloudY = SkyIslandsField(course: course, seed: 7, islands: [], thermals: [], jetStreams: [])
            .cloudSurfaceHeight(sample: sample, lateral: 0)
        let islandTopY = max(sample.position.y + 14.0, cloudY + 12.0)

        let blockingIsland = SkyIsland(
            id: 0,
            courseDistance: Float(targetDist),
            lateralOffset: 0.0,
            worldPosition: SIMD3<Float>(sample.position.x, islandTopY, sample.position.z),
            topRadius: 14.0,
            depth: 20.0,
            heroTreeScale: 1.75,
            canopyHeight: 26.0,
            hasWaterfall: true,
            waterfallAngle: 0,
            waterfallWidth: 4.0,
            waterfallDrop: 24.0,
            isOuterVista: false,
            seed: 1234
        )
        let field = SkyIslandsField(course: course, seed: 7, islands: [blockingIsland], thermals: [], jetStreams: [])

        var ctrl = SkyFlightController()
        ctrl.reset(toCourseDistance: targetDist - 40.0, field: field)

        var peakShear: Float = 0
        var minClearanceMargin: Float = .greatestFiniteMagnitude

        // Fly straight head-on toward the island center and verify shear forces smoothly deflect around it!
        for _ in 0..<180 {
            ctrl.step(dt: 0.05, baseForwardSpeedMS: 11.0, steerInput: 0.0, isPaused: false, field: field)
            peakShear = max(peakShear, ctrl.shearIntensity)

            let sNow = course.sampleForRide(atDistance: ctrl.visualDistance)
            let hRight = SkyIslandsField.horizontalRight(from: sNow)
            let pos = SIMD3<Float>(
                sNow.position.x + hRight.x * ctrl.lateralOffset,
                ctrl.lastWorldY,
                sNow.position.z + hRight.z * ctrl.lateralOffset
            )
            let hullR = blockingIsland.hullRadius(atLocalY: pos.y - blockingIsland.worldPosition.y)
            if hullR > 0.1 {
                let dXZ = hypot(pos.x - blockingIsland.worldPosition.x, pos.z - blockingIsland.worldPosition.z)
                minClearanceMargin = min(minClearanceMargin, dXZ - hullR)
                XCTAssertGreaterThanOrEqual(dXZ, hullR + 2.0,
                                            "Aerodynamic shear must prevent the winged bike from touching or clipping a sky island")
            }
        }

        XCTAssertGreaterThan(peakShear, 0.4, "Approaching an island should engage aerodynamic shear deflection")
        XCTAssertGreaterThan(abs(ctrl.lateralOffset), 12.0, "Rider should slide laterally around the blocking sky island")
        XCTAssertGreaterThanOrEqual(minClearanceMargin, 2.0)

        // Edge-corridor test: island near +86m while holding right toward +98m must force inward escape (never pin inside hull!)
        let edgeSample = course.sample(atDistance: 200.0)
        let edgeRight = SkyIslandsField.horizontalRight(from: edgeSample)
        let edgeCloudY = SkyIslandsField(course: course, seed: 9, islands: [], thermals: [], jetStreams: [])
            .cloudSurfaceHeight(sample: edgeSample, lateral: 86.0)
        let edgeIsland = SkyIsland(
            id: 1,
            courseDistance: 200.0,
            lateralOffset: 86.0,
            worldPosition: SIMD3<Float>(
                edgeSample.position.x + edgeRight.x * 86.0,
                max(edgeSample.position.y + 14.0, edgeCloudY + 12.0),
                edgeSample.position.z + edgeRight.z * 86.0
            ),
            topRadius: 15.0,
            depth: 20.0,
            heroTreeScale: 1.85,
            canopyHeight: 28.0,
            hasWaterfall: false,
            waterfallAngle: 0,
            waterfallWidth: 3.0,
            waterfallDrop: 20.0,
            isOuterVista: false,
            seed: 999
        )
        let edgeField = SkyIslandsField(course: course, seed: 9, islands: [edgeIsland], thermals: [], jetStreams: [])
        var edgeCtrl = SkyFlightController()
        edgeCtrl.reset(toCourseDistance: 40.0, field: edgeField)
        var maxLatStep: Float = 0
        for _ in 0..<420 {
            let prevLat = edgeCtrl.lateralOffset
            edgeCtrl.step(dt: 0.05, baseForwardSpeedMS: 10.5, steerInput: 1.0, isPaused: false, field: edgeField)
            maxLatStep = max(maxLatStep, abs(edgeCtrl.lateralOffset - prevLat))
            XCTAssertLessThanOrEqual(abs(edgeCtrl.lateralOffset), SkyIslandsField.maxSteerLateralMeters + 0.001)
            let sNow = course.sampleForRide(atDistance: edgeCtrl.visualDistance)
            let hr = SkyIslandsField.horizontalRight(from: sNow)
            let pos = SIMD3<Float>(sNow.position.x + hr.x * edgeCtrl.lateralOffset, edgeCtrl.lastWorldY, sNow.position.z + hr.z * edgeCtrl.lateralOffset)
            let hullR = edgeIsland.hullRadius(atLocalY: pos.y - edgeIsland.worldPosition.y)
            if hullR > 0.1 {
                let dXZ = hypot(pos.x - edgeIsland.worldPosition.x, pos.z - edgeIsland.worldPosition.z)
                XCTAssertGreaterThanOrEqual(dXZ, hullR + 2.4, "Corridor-edge island must deflect rider inward without penetration")
            }
        }
        XCTAssertLessThan(maxLatStep, 3.5, "Lookahead shear peel must avoid instantaneous cross-island lateral teleports")
    }

    func testIslandMeshNormalsFaceUpwardAndVerticesStayInsideHullEnvelope() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let built = SkyIslandsMeshBuilder.build(for: course)
        let archetypes = NatureMeshBuilder.buildArchetypes()
        XCTAssertEqual(built.field.islands.count, built.islandChunks.count)

        var grassTopVertexCount = 0
        for (island, chunk) in zip(built.field.islands, built.islandChunks) {
            let start = chunk.vertexStart
            let end = start + chunk.vertexCount
            for idx in start..<end {
                let v = built.islandVertices[idx]
                if v.extra.w < 0.5 {
                    grassTopVertexCount += 1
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
        }
        XCTAssertGreaterThan(grassTopVertexCount, 1000)

        // Verify every transformed broadleaf tree (all variants) & shrub vertex on playable islands stays inside the hull!
        let playableIslands = built.field.islands.filter { !$0.isOuterVista }
        func findOwningIsland(for inst: NatureInstance) -> SkyIsland? {
            let pos = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
            return playableIslands.min { a, b in
                simd_distance_squared(pos, a.worldPosition) < simd_distance_squared(pos, b.worldPosition)
            }.flatMap { nearest in
                simd_distance(pos, nearest.worldPosition) < nearest.topRadius * 1.4 ? nearest : nil
            }
        }

        let maxBroadleafVerts = archetypes.broadleafVariants.flatMap { $0 }
        var checkedTreeInstances = 0
        for inst in built.data.broadleafInstances {
            guard let isl = findOwningIsland(for: inst) else { continue }
            checkedTreeInstances += 1
            let ip = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
            let sc = inst.positionAndScale.w
            let c = cos(inst.params.x), s = sin(inst.params.x)
            for v in maxBroadleafVerts {
                let p = v.position * sc
                let wp = ip + SIMD3<Float>(p.x * c - p.z * s, p.y, p.x * s + p.z * c)
                let localY = wp.y - isl.worldPosition.y
                let dXZ = hypot(wp.x - isl.worldPosition.x, wp.z - isl.worldPosition.z)
                let hullR = isl.hullRadius(atLocalY: localY)
                XCTAssertLessThanOrEqual(
                    dXZ, hullR + 0.25,
                    "Island \(isl.id) broadleaf vertex at localY=\(localY) (dXZ=\(dXZ)) exceeded hullRadius=\(hullR)"
                )
            }
        }
        XCTAssertGreaterThan(checkedTreeInstances, 15)

        var checkedShrubInstances = 0
        for inst in built.data.shrubInstances {
            guard let isl = findOwningIsland(for: inst) else { continue }
            checkedShrubInstances += 1
            let ip = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
            let sc = inst.positionAndScale.w
            let c = cos(inst.params.x), s = sin(inst.params.x)
            for v in archetypes.shrubVertices {
                let p = v.position * sc
                let wp = ip + SIMD3<Float>(p.x * c - p.z * s, p.y, p.x * s + p.z * c)
                let localY = wp.y - isl.worldPosition.y
                let dXZ = hypot(wp.x - isl.worldPosition.x, wp.z - isl.worldPosition.z)
                let hullR = isl.hullRadius(atLocalY: localY)
                XCTAssertLessThanOrEqual(
                    dXZ, hullR + 0.25,
                    "Island \(isl.id) shrub vertex at localY=\(localY) (dXZ=\(dXZ)) exceeded hullRadius=\(hullR)"
                )
            }
        }
        XCTAssertGreaterThan(checkedShrubInstances, 20)
    }

    @MainActor
    func testRenderedCloudMeshClearanceAndGapContinuityAcrossBuiltInWorkouts() {
        // Verify secondaryCloudGapLateral has zero step jumps across a full course
        let showcaseCourse = CourseGenerator.generate(from: .arcadeShowcase)
        let showcaseField = SkyIslandsField.generate(for: showcaseCourse)
        var prevGap = showcaseField.secondaryCloudGapLateral(atDistance: 0)
        for s in stride(from: Float(1.0), through: min(Float(showcaseCourse.totalDistance), 4000.0), by: 1.0) {
            let curGap = showcaseField.secondaryCloudGapLateral(atDistance: s)
            XCTAssertLessThan(abs(curGap - prevGap), 2.0, "Secondary cloud gap must vary continuously without jumps")
            prevGap = curGap
        }

        // Exact world-space barycentric clearance check against rendered cloud mesh triangles on built-in workouts
        func checkWorkoutClearance(workoutName: String, seekSec: TimeInterval, steer: Float) {
            guard let workout = Workout.sampleLibrary.first(where: { $0.name.localizedCaseInsensitiveContains(workoutName) }) else {
                return
            }
            let (engine, cleanup) = makeIsolatedEngine(workout: workout)
            defer { cleanup() }
            engine.visualStyle = .skyIslands
            engine.seek(to: seekSec)
            if steer > 0 { engine.setLookRightHeld(true) } else if steer < 0 { engine.setLookLeftHeld(true) }

            let built = SkyIslandsMeshBuilder.build(for: engine.course)
            let mesh = built.data.terrainMesh

            for _ in 0..<260 {
                engine.advanceClock(dt: 0.05)
                let state = engine.skyFlightState
                let sNow = engine.course.sampleForRide(atDistance: state.visualDistance)
                let hr = SkyIslandsField.horizontalRight(from: sNow)
                let wx = sNow.position.x + hr.x * state.lateralOffset
                let wz = sNow.position.z + hr.z * state.lateralOffset
                if let hit = mesh.sampleSurface(at: SIMD2<Float>(wx, wz), nearCourseDist: Float(sNow.distance), searchMargin: 42.0) {
                    XCTAssertGreaterThanOrEqual(
                        state.worldY, hit.y + 2.5,
                        "Rider must remain strictly above rendered cloud mesh triangles on \(workout.name) at t=\(engine.elapsed)"
                    )
                }
                // Also verify strict island non-penetration against all real generated islands on this built-in workout
                for isl in built.field.islands where abs(isl.courseDistance - Float(sNow.distance)) < isl.topRadius * 1.8 + 30.0 {
                    let hullR = isl.hullRadius(atLocalY: state.worldY - isl.worldPosition.y)
                    if hullR > 0.1 {
                        let dXZ = hypot(wx - isl.worldPosition.x, wz - isl.worldPosition.z)
                        XCTAssertGreaterThanOrEqual(
                            dXZ, hullR + 2.2,
                            "Rider clipped real island \(isl.id) on \(workout.name) at t=\(engine.elapsed) (lat=\(state.lateralOffset))"
                        )
                    }
                }
            }
        }

        checkWorkoutClearance(workoutName: "Baird", seekSec: 107.4, steer: 1.0)
        checkWorkoutClearance(workoutName: "Baird", seekSec: 1070.0, steer: 1.0)
        checkWorkoutClearance(workoutName: "Summit", seekSec: 500.0, steer: -1.0)

        // Generated-workout corridor-edge smoothness check (Pettit Pass ~1384.85s holding left past island 339)
        if let pettit = Workout.sampleLibrary.first(where: { $0.name.localizedCaseInsensitiveContains("Pettit") }) {
            let (engine, cleanup) = makeIsolatedEngine(workout: pettit)
            defer { cleanup() }
            engine.visualStyle = .skyIslands
            engine.seek(to: 1360.0)
            engine.setLookLeftHeld(true)
            var maxStep: Float = 0
            for _ in 0..<700 { // 1360s -> 1395s at 20 Hz
                let prevLat = engine.skyFlightState.lateralOffset
                engine.advanceClock(dt: 0.05)
                maxStep = max(maxStep, abs(engine.skyFlightState.lateralOffset - prevLat))
            }
            XCTAssertLessThan(maxStep, 3.5, "Pettit Pass corridor-edge shear must peel smoothly without lateral teleports")
        }

        // Verify seeking/resetting onto previously colliding timestamps spawns strictly outside island hulls (even while paused!)
        for (name, sec) in [("Palisade", 184.0), ("Summit", 152.0), ("Pettit", 253.0)] {
            guard let workout = Workout.sampleLibrary.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) else {
                continue
            }
            let (engine, cleanup) = makeIsolatedEngine(workout: workout)
            defer { cleanup() }
            engine.pause()
            engine.visualStyle = .skyIslands
            engine.seek(to: sec)
            let state = engine.skyFlightState
            let field = engine.ensureSkyIslandsField()
            let sNow = engine.course.sampleForRide(atDistance: state.visualDistance)
            let hr = SkyIslandsField.horizontalRight(from: sNow)
            let wx = sNow.position.x + hr.x * state.lateralOffset
            let wz = sNow.position.z + hr.z * state.lateralOffset
            for isl in field.islands where abs(isl.courseDistance - Float(sNow.distance)) < isl.topRadius * 1.8 + 30.0 {
                let hullR = isl.hullRadius(atLocalY: state.worldY - isl.worldPosition.y)
                if hullR > 0.1 {
                    let dXZ = hypot(wx - isl.worldPosition.x, wz - isl.worldPosition.z)
                    XCTAssertGreaterThanOrEqual(dXZ, hullR + 2.4,
                                                "Seeking to \(sec)s in \(workout.name) must not spawn inside island \(isl.id)")
                }
            }
        }
    }

    @MainActor
    func testAcceleratedPlaybackAndBoundedJetLead() {
        let (engine, cleanup) = makeIsolatedEngine()
        defer { cleanup() }

        engine.ergControlMode = .strictERG
        engine.visualStyle = .skyIslands
        engine.playbackSpeed = 12.0

        // Simulate 10 stalled 0.25s ticks at 12x playback (= 3.0s scaled dt per tick -> 30s workout time)
        for _ in 0..<10 {
            engine.advanceClock(dt: 0.25)
        }
        let workoutDist12x = engine.currentDistanceMeters
        let visualDist12x = engine.skyFlightState.visualDistance
        XCTAssertGreaterThanOrEqual(visualDist12x, workoutDist12x - 0.05,
                                    "12x playback with 0.25s stalls must not lose visual flight distance")
        XCTAssertLessThanOrEqual(visualDist12x - workoutDist12x, SkyFlightController.maxJetVisualLeadMeters + 0.05)

        // Final workout tick when continueAfterWorkout == false must still advance flight to the exact finish distance
        engine.continueAfterWorkout = false
        let nearEnd = max(0, engine.currentWorkout.totalDuration - 3.0)
        engine.seek(to: nearEnd)
        engine.advanceClock(dt: 0.25) // 12x * 0.25s = 3.0s -> crosses finish and stops playback
        XCTAssertFalse(engine.isPlaying)
        XCTAssertGreaterThanOrEqual(engine.skyFlightState.visualDistance, engine.currentDistanceMeters - 0.1,
                                    "Final workout-finishing tick must advance visualDistance to the finish line before pausing")

        // Verify actual visualDistance - baselineDistance stays strictly <= 120m across jet + decay tail and reconciles to ~0!
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let longJet = SkyJetStream(
            id: 77,
            startDistance: 50.0,
            endDistance: 2400.0,
            baseLateral: 0.0,
            lateralSwayAmp: 0.0,
            lateralSwayPhase: 0.0,
            altitudeAboveCourse: 14.0,
            tubeRadius: 22.0,
            speedBoost: 0.90
        )
        let longJetField = SkyIslandsField(course: course, seed: 5, islands: [], thermals: [], jetStreams: [longJet])
        var ctrl = SkyFlightController()
        var baselineDist: Double = 60.0
        ctrl.reset(toCourseDistance: baselineDist, field: longJetField)
        for _ in 0..<600 { // 30s inside continuous jet
            baselineDist += 12.0 * 0.05
            ctrl.step(dt: 0.05, baseForwardSpeedMS: 12.0, steerInput: 0.0, isPaused: false, field: longJetField)
            XCTAssertLessThanOrEqual(
                ctrl.visualDistance - baselineDist,
                SkyFlightController.maxJetVisualLeadMeters + 0.05,
                "Actual visualDistance - baselineDistance must never exceed maxJetVisualLeadMeters"
            )
        }
        let peakActualLead = ctrl.visualDistance - baselineDist
        XCTAssertGreaterThan(peakActualLead, 100.0)
        XCTAssertLessThanOrEqual(peakActualLead, SkyFlightController.maxJetVisualLeadMeters + 0.05)

        // Cruise outside jet long enough for decay tail AND lead reconciliation to settle cleanly back to 0!
        let emptyField = SkyIslandsField(course: course, seed: 5, islands: [], thermals: [], jetStreams: [])
        for _ in 0..<2400 { // 120s outside jet
            baselineDist += 12.0 * 0.05
            ctrl.step(dt: 0.05, baseForwardSpeedMS: 12.0, steerInput: 0.0, isPaused: false, field: emptyField)
            XCTAssertLessThanOrEqual(
                ctrl.visualDistance - baselineDist,
                SkyFlightController.maxJetVisualLeadMeters + 0.05,
                "Jet decay tail must never push actual visual lead above the cap"
            )
        }
        XCTAssertEqual(ctrl.visualDistance - baselineDist, 0.0, accuracy: 0.5,
                       "Actual visualDistance must reconcile cleanly back to baseline progress after exiting a jet stream")
    }

    @MainActor
    func testWingedSkyBicycleAndSkyIslandsSnapshotRenderCleanly() throws {
        // 1. Verify winged sky-bicycle geometry & translucent wing sails
        let pose = RiderAnimator.snapPose(
            cadenceRPM: 88, speedMS: 10.5, curvature: 0.0, powerFraction: 0.85,
            crankAngle: 0.8, isPaused: false, visualTime: 4.0
        )
        var baseVerts: [RideVertex] = []
        var wingedVerts: [RideVertex] = []
        var wingSails: [RideVertex] = []
        RiderMeshBuilder.build(pose: pose, gliderWings: false, into: &baseVerts)
        RiderMeshBuilder.build(pose: pose, gliderWings: true, wingFlex: 0.35, into: &wingedVerts)
        RiderMeshBuilder.buildGliderWingSails(wingFlex: 0.35, into: &wingSails)

        XCTAssertGreaterThan(wingedVerts.count, baseVerts.count + 500, "Glider wing carbon frame should add frame geometry")
        XCTAssertGreaterThan(wingSails.count, 100, "Translucent glider wing & V-tail sails should emit triangles")
        XCTAssertEqual(wingSails.count % 3, 0)

        // 2. Verify Metal shader compilation and HDR snapshot render of Sky Islands (both low & panoramic high views)
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = SkyIslandsField.generate(for: course)
        var ctrl = SkyFlightController()
        ctrl.reset(toCourseDistance: 65.0, field: field)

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
            skyFlight: ctrl.makeRenderState(steerInput: 0.4)
        )
        let img = renderer.renderSnapshot(course: course, snapshot: lowSnap, width: 640, height: 380)
        XCTAssertNotNil(img, "Sky Islands low-altitude snapshot should render cleanly")
        if let stats = renderer.inspectLastCompositeMasks() {
            XCTAssertEqual(stats.nanOrInfCount, 0, "Sky Islands HDR composite must contain zero NaN/Inf pixels")
            XCTAssertGreaterThan(stats.riderCorePixels, 40, "Winged sky-bicycle should be clearly visible in frame")
        }

        // 3. Also verify genuine high-altitude panoramic snapshot render (altitudeAboveClouds = 68m)
        var highFlight = ctrl.makeRenderState(steerInput: -0.35)
        highFlight.altitudeAboveClouds = 68.0
        highFlight.worldY += 56.0
        highFlight.bankAngle = -0.18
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
        XCTAssertNotNil(highImg, "Sky Islands panoramic high-altitude snapshot should render cleanly")
        if let stats = renderer.inspectLastCompositeMasks() {
            XCTAssertEqual(stats.nanOrInfCount, 0, "Panoramic Sky Islands HDR composite must contain zero NaN/Inf pixels")
            XCTAssertGreaterThan(stats.riderCorePixels, 30, "Winged sky-bicycle should remain framed cleanly in panoramic view")
        }
    }
}
