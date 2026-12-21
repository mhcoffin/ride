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
        let lateralProbes: [Float] = stride(from: -140.0, through: 140.0, by: 20.0).map { Float($0) }
        let lowRidgeLift = lateralProbes.map { field.cloudSurfaceHeight(sample: lowSample, lateral: $0) - lowSample.position.y }.max() ?? 0
        let highRidgeLift = lateralProbes.map { field.cloudSurfaceHeight(sample: highSample, lateral: $0) - highSample.position.y }.max() ?? 0
        XCTAssertGreaterThan(highRidgeLift, lowRidgeLift + 8.0,
                             "Higher power intervals should swell higher cloud mountains relative to baseline")

        // Verify carved cloud gap is meaningfully lower than flanking ridges on the high-power mountain
        let gapLat = field.primaryCloudGapLateral(atDistance: Float(highSample.distance))
        let inGapY = field.cloudSurfaceHeight(sample: highSample, lateral: gapLat)
        let flankLeftY = field.cloudSurfaceHeight(sample: highSample, lateral: gapLat - 62.0)
        let flankRightY = field.cloudSurfaceHeight(sample: highSample, lateral: gapLat + 62.0)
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
        let field = SkyIslandsField(course: course, seed: 7, islands: [blockingIsland], thermals: [], jetStreams: [])

        var ctrl = SkyFlightController()
        ctrl.reset(toCourseDistance: targetDist - 85.0, field: field)

        var peakShear: Float = 0
        var minClearanceMargin: Float = .greatestFiniteMagnitude

        // Fly straight head-on toward the grand island center and verify shear forces smoothly deflect the 10m wingspan around it!
        for _ in 0..<320 {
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
                XCTAssertGreaterThanOrEqual(dXZ, hullR + 5.0,
                                            "Aerodynamic shear must protect the full 10m Gossamer wingspan from touching a sky island")
            }
        }

        XCTAssertGreaterThan(peakShear, 0.4, "Approaching an island should engage aerodynamic shear deflection")
        XCTAssertGreaterThan(abs(ctrl.lateralOffset), 35.0, "Pilot should slide laterally around the blocking sky island")
        XCTAssertGreaterThanOrEqual(minClearanceMargin, 5.0)

        // Edge-corridor test: grand island near +155m while holding right toward +185m must force inward escape (never pin inside hull!)
        let edgeSample = course.sample(atDistance: 260.0)
        let edgeRight = SkyIslandsField.horizontalRight(from: edgeSample)
        let edgeCloudY = SkyIslandsField(course: course, seed: 9, islands: [], thermals: [], jetStreams: [])
            .cloudSurfaceHeight(sample: edgeSample, lateral: 155.0)
        let edgeIsland = SkyIsland(
            id: 1,
            courseDistance: 260.0,
            lateralOffset: 155.0,
            worldPosition: SIMD3<Float>(
                edgeSample.position.x + edgeRight.x * 155.0,
                max(edgeSample.position.y + 14.0, edgeCloudY + 12.0),
                edgeSample.position.z + edgeRight.z * 155.0
            ),
            topRadius: 34.0,
            depth: 34.0,
            heroTreeScale: 2.2,
            canopyHeight: 42.0,
            hasWaterfall: false,
            waterfallAngle: 0,
            waterfallWidth: 6.0,
            waterfallDrop: 32.0,
            isOuterVista: false,
            seed: 999
        )
        let edgeField = SkyIslandsField(course: course, seed: 9, islands: [edgeIsland], thermals: [], jetStreams: [])
        var edgeCtrl = SkyFlightController()
        edgeCtrl.reset(toCourseDistance: 40.0, field: edgeField)
        var maxLatStep: Float = 0
        for _ in 0..<540 {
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
                XCTAssertGreaterThanOrEqual(dXZ, hullR + 5.2, "Corridor-edge island must deflect pilot inward without penetration")
            }
        }
        XCTAssertLessThan(maxLatStep, 4.0, "Lookahead shear peel must avoid instantaneous cross-island lateral teleports")
    }

    func testIslandMeshNormalsFaceUpwardAndVerticesStayInsideHullEnvelope() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let built = SkyIslandsMeshBuilder.build(for: course)
        let archetypes = NatureMeshBuilder.buildArchetypes()
        XCTAssertEqual(built.field.islands.count, built.islandChunks.count)

        // Verify island scale is 5x-10x the Gossamer airplane wingspan!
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

        // Verify every transformed tree (broadleaf, birch, conifer), shrub & boulder vertex on playable islands stays inside the hull!
        func findOwningIsland(for inst: NatureInstance) -> SkyIsland? {
            let pos = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
            return playableIslands.min { a, b in
                simd_distance_squared(pos, a.worldPosition) < simd_distance_squared(pos, b.worldPosition)
            }.flatMap { nearest in
                simd_distance(pos, nearest.worldPosition) < nearest.topRadius * 1.4 ? nearest : nil
            }
        }

        func verifyInstances(_ instances: [NatureInstance], verts: [RideVertex], label: String, minCount: Int) {
            var checked = 0
            for inst in instances {
                guard let isl = findOwningIsland(for: inst) else { continue }
                checked += 1
                let ip = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                let sc = inst.positionAndScale.w
                let c = cos(inst.params.x), s = sin(inst.params.x)
                for v in verts {
                    let p = v.position * sc
                    let wp = ip + SIMD3<Float>(p.x * c - p.z * s, p.y, p.x * s + p.z * c)
                    let localY = wp.y - isl.worldPosition.y
                    let dXZ = hypot(wp.x - isl.worldPosition.x, wp.z - isl.worldPosition.z)
                    let hullR = isl.hullRadius(atLocalY: localY)
                    XCTAssertLessThanOrEqual(
                        dXZ, hullR + 0.25,
                        "Island \(isl.id) \(label) vertex at localY=\(localY) (dXZ=\(dXZ)) exceeded hullRadius=\(hullR)"
                    )
                }
            }
            XCTAssertGreaterThanOrEqual(checked, minCount, "Expected rich \(label) flora across playable islands")
        }

        verifyInstances(built.data.broadleafInstances, verts: archetypes.broadleafVariants.flatMap { $0 }, label: "broadleaf", minCount: 20)
        verifyInstances(built.data.birchInstances, verts: archetypes.birchVariants.flatMap { $0 }, label: "birch", minCount: 5)
        verifyInstances(built.data.coniferInstances, verts: archetypes.coniferVariants.flatMap { $0 }, label: "conifer", minCount: 5)
        verifyInstances(built.data.shrubInstances, verts: archetypes.shrubVertices, label: "shrub", minCount: 50)
        verifyInstances(built.data.boulderInstances, verts: archetypes.boulderVertices, label: "boulder", minCount: 20)
        XCTAssertGreaterThan(built.data.fernInstances.count, 30)
        XCTAssertGreaterThan(built.data.grassInstances.count, 80)
        XCTAssertGreaterThan(built.data.wildflowerInstances.count, 40)
    }

    func testIslandWaterFeaturesDryFloraAndEmittedTerrainAlignment() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let built = SkyIslandsMeshBuilder.build(for: course)
        let playableIslands = built.field.islands.filter { !$0.isOuterVista }
        XCTAssertFalse(playableIslands.isEmpty)

        // Helper: barycentric sample of emitted island grassy-top triangles at world XZ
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
            // 1. Verify maxHullRadius strictly bounds hullRadius across the entire vertical span
            for stepY in stride(from: -island.depth - 2.0, through: island.canopyHeight + 4.0, by: 1.5) {
                XCTAssertLessThanOrEqual(island.hullRadius(atLocalY: stepY), island.maxHullRadius + 0.001,
                                         "maxHullRadius must strictly bound hullRadius at all localY on island \(island.id)")
            }

            // 2. Pond center must report substantial positive water depth, and shoreline banks must cradle water without floating!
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
                // Outside the brook outlet, the pond shore embankment must sit at or above pond.waterY!
                if shoreSample.waterDepth < 0.05 {
                    XCTAssertGreaterThanOrEqual(shoreSample.y, pond.waterY - 0.12,
                                                "Island \(island.id) pond shoreline must not float above meadow")
                }
            }

            // 3. Emitted terrain mesh triangles along the brook centerline must stay below the brook water surface,
            //    and the brook outlet must connect seamlessly inside the actual lobed pond shoreline!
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
                            "Island \(island.id) emitted terrain bridged above brook centerline at u=\(u) (terrain=\(emittedY), water=\(waterWorldY))"
                        )
                    }
                }
            }
        }
        XCTAssertGreaterThan(checkedBrooks, 5)

        // 4. Verify zero plants or boulders spawn underwater AND every plant root stays anchored to the emitted triangle!
        let playablePairs = zip(built.field.islands, built.islandChunks).filter { !$0.0.isOuterVista }
        func checkDryAndGrounded(_ instances: [NatureInstance], label: String) {
            for inst in instances {
                let pos = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                guard let pair = playablePairs.min(by: {
                    simd_distance_squared(pos, $0.0.worldPosition) < simd_distance_squared(pos, $1.0.worldPosition)
                }), simd_distance(pos, pair.0.worldPosition) < pair.0.topRadius * 1.4 else { continue }
                let isl = pair.0
                let s = isl.topSurfaceSample(localX: pos.x - isl.worldPosition.x, localZ: pos.z - isl.worldPosition.z)
                XCTAssertLessThan(s.waterDepth, 0.08,
                                  "\(label) on island \(isl.id) must not be planted underwater (depth=\(s.waterDepth))")
                if let emittedY = sampleEmittedTopY(chunk: pair.1, worldXZ: SIMD2<Float>(pos.x, pos.z)) {
                    XCTAssertLessThanOrEqual(
                        pos.y, emittedY + 0.05,
                        "\(label) on island \(isl.id) floated above emitted terrain triangle (instY=\(pos.y), triY=\(emittedY))"
                    )
                    // Also verify emitted terrain height is strictly above pond water wherever covered by the pond polygon
                    let dp = SIMD2<Float>((pos.x - isl.worldPosition.x) - isl.pondSpec.center.x,
                                          (pos.z - isl.worldPosition.z) - isl.pondSpec.center.y)
                    if hypot(dp.x, dp.y) <= isl.pondBoundaryRadius(atAngle: atan2(dp.y, dp.x)) * 1.02 {
                        XCTAssertGreaterThan(
                            emittedY, isl.worldPosition.y + isl.pondSpec.waterY,
                            "\(label) on island \(isl.id) planted on emitted terrain below pond water surface"
                        )
                    }
                }
            }
        }
        checkDryAndGrounded(built.data.broadleafInstances, label: "broadleaf")
        checkDryAndGrounded(built.data.birchInstances, label: "birch")
        checkDryAndGrounded(built.data.coniferInstances, label: "conifer")
        checkDryAndGrounded(built.data.shrubInstances, label: "shrub")
        checkDryAndGrounded(built.data.boulderInstances, label: "boulder")
        checkDryAndGrounded(built.data.fernInstances, label: "fern")
        checkDryAndGrounded(built.data.wildflowerInstances, label: "wildflower")
    }

    func testBuiltInCourseEdgeTeleportsBankedWingtipsAndResetCoupling() {
        // 1. Exact built-in seek & tangent-entry smooth-shear regressions (Mount Goode, Palisade, Summit)
        let seekRegressions: [(name: String, dist: Double, steer: Float)] = [
            ("Goode",    9_309.037109375,  1.0),
            ("Goode",   10_457.498046875, -1.0),
            ("Palisade", 11_148.283203125, 1.0),
            ("Summit",   4_756.6005859375, -1.0)
        ]
        for reg in seekRegressions {
            guard let workout = Workout.sampleLibrary.first(where: { $0.name.localizedCaseInsensitiveContains(reg.name) }) else {
                continue
            }
            let course = CourseGenerator.generate(from: workout)
            let field = SkyIslandsField.generate(for: course)
            var ctrl = SkyFlightController()
            ctrl.reset(toCourseDistance: reg.dist, field: field)
            var maxStep: Float = 0
            for _ in 0..<260 {
                let prev = ctrl.lateralOffset
                ctrl.step(dt: 0.05, baseForwardSpeedMS: 11.0, steerInput: reg.steer, isPaused: false, field: field)
                maxStep = max(maxStep, abs(ctrl.lateralOffset - prev))
            }
            XCTAssertLessThan(maxStep, 4.0,
                              "\(workout.name) seek at \(reg.dist)m steer=\(reg.steer) must peel smoothly without lateral teleports")
        }

        // 2. Deterministic coupled cloud+island reset fixture (verified precondition: cloud lift raises spawnY after first exit!)
        do {
            let course = CourseGenerator.generate(from: .arcadeShowcase)
            let dist: Double = 1740.0
            let sample = course.sample(atDistance: dist)
            let hr = SkyIslandsField.horizontalRight(from: sample)
            let emptyField = SkyIslandsField(course: course, seed: 1000, islands: [], thermals: [], jetStreams: [])
            let cloudY = emptyField.renderedCloudSurfaceHeight(
                atDistance: Float(dist), lateral: 0,
                worldXZ: SIMD2<Float>(sample.position.x, sample.position.z)
            )
            let initialSpawnY = max(sample.position.y + 14.0, cloudY + 12.0)
            let coupledIsland = SkyIsland(
                id: 700,
                courseDistance: Float(dist),
                lateralOffset: 0.0,
                worldPosition: SIMD3<Float>(sample.position.x, cloudY + 34.0, sample.position.z),
                topRadius: 34.0,
                depth: 30.0,
                heroTreeScale: 2.2,
                canopyHeight: 42.0,
                hasWaterfall: false,
                waterfallAngle: 0,
                waterfallWidth: 6.0,
                waterfallDrop: 30.0,
                isOuterVista: false,
                seed: 700
            )
            let field = SkyIslandsField(course: course, seed: 1000, islands: [coupledIsland], thermals: [], jetStreams: [])
            var ctrl = SkyFlightController()
            ctrl.reset(toCourseDistance: dist, field: field)
            XCTAssertGreaterThan(ctrl.lastWorldY, initialSpawnY + 0.5,
                                 "Coupled fixture precondition: lateral exit onto rising cloud wall must lift spawnY and trigger coupled re-check")
            let wx = sample.position.x + hr.x * ctrl.lateralOffset
            let wz = sample.position.z + hr.z * ctrl.lateralOffset
            let finalCloudY = field.renderedCloudSurfaceHeight(atDistance: Float(dist), lateral: ctrl.lateralOffset, worldXZ: SIMD2(wx, wz))
            XCTAssertGreaterThanOrEqual(ctrl.lastWorldY, finalCloudY + SkyIslandsField.minCloudClearanceMeters - 0.05)
            let localY = ctrl.lastWorldY - coupledIsland.worldPosition.y
            let hullR = coupledIsland.maxHullRadius(inLocalYRange: localY - 1.5, localY + 5.2)
            if hullR > 0.1 {
                let dXZ = hypot(wx - coupledIsland.worldPosition.x, wz - coupledIsland.worldPosition.z)
                XCTAssertGreaterThanOrEqual(dXZ, hullR + 5.2,
                                            "Coupled reset must satisfy both cloud clearance and full 10m wingspan island margin")
            }
        }

        // 3. Full-length sweep across ALL built-in workouts holding full left (-1) and full right (+1)!
        //    Verifies zero lateral teleports AND strict banked-wingtip clearance from start to finish.
        for workout in Workout.sampleLibrary {
            let course = CourseGenerator.generate(from: workout)
            let field = SkyIslandsField.generate(for: course)
            let totalSteps = Int(ceil(course.totalDistance / (11.0 * 0.05)))
            for steer: Float in [-1.0, 1.0] {
                var ctrl = SkyFlightController()
                ctrl.reset(toCourseDistance: 30.0, field: field)
                for _ in 0..<totalSteps {
                    let prevLat = ctrl.lateralOffset
                    ctrl.step(dt: 0.05, baseForwardSpeedMS: 11.0, steerInput: steer, isPaused: false, field: field)
                    XCTAssertLessThan(abs(ctrl.lateralOffset - prevLat), 4.0,
                                      "Teleport detected on \(workout.name) steer=\(steer) at dist=\(ctrl.visualDistance)")
                    let sNow = course.sampleForRide(atDistance: ctrl.visualDistance)
                    let hr = SkyIslandsField.horizontalRight(from: sNow)
                    let wx = sNow.position.x + hr.x * ctrl.lateralOffset
                    let wz = sNow.position.z + hr.z * ctrl.lateralOffset
                    for isl in field.islands where abs(isl.courseDistance - Float(sNow.distance)) < isl.topRadius * 1.8 + 40.0 {
                        let localY = ctrl.lastWorldY - isl.worldPosition.y
                        let hullR = isl.maxHullRadius(inLocalYRange: localY - 1.5, localY + 5.2)
                        if hullR > 0.1 {
                            let dXZ = hypot(wx - isl.worldPosition.x, wz - isl.worldPosition.z)
                            XCTAssertGreaterThanOrEqual(dXZ, hullR + 5.0,
                                                        "Wingtip clearance violated on \(workout.name) island \(isl.id) at dist=\(ctrl.visualDistance)")
                        }
                    }
                }
            }
        }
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
                for isl in built.field.islands where abs(isl.courseDistance - Float(sNow.distance)) < isl.topRadius * 1.8 + 50.0 {
                    let hullR = isl.hullRadius(atLocalY: state.worldY - isl.worldPosition.y)
                    if hullR > 0.1 {
                        let dXZ = hypot(wx - isl.worldPosition.x, wz - isl.worldPosition.z)
                        XCTAssertGreaterThanOrEqual(
                            dXZ, hullR + 5.0,
                            "Gossamer airplane clipped real island \(isl.id) on \(workout.name) at t=\(engine.elapsed) (lat=\(state.lateralOffset))"
                        )
                    }
                }
            }
        }

        checkWorkoutClearance(workoutName: "Baird", seekSec: 107.4, steer: 1.0)
        checkWorkoutClearance(workoutName: "Baird", seekSec: 1070.0, steer: 1.0)
        checkWorkoutClearance(workoutName: "Summit", seekSec: 500.0, steer: -1.0)

        // Generated-workout corridor-edge smoothness check (Pettit Pass holding left along edge)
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
            XCTAssertLessThan(maxStep, 4.0, "Pettit Pass corridor-edge shear must peel smoothly without lateral teleports")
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
            for isl in field.islands where abs(isl.courseDistance - Float(sNow.distance)) < isl.topRadius * 1.8 + 50.0 {
                let hullR = isl.hullRadius(atLocalY: state.worldY - isl.worldPosition.y)
                if hullR > 0.1 {
                    let dXZ = hypot(wx - isl.worldPosition.x, wz - isl.worldPosition.z)
                    XCTAssertGreaterThanOrEqual(dXZ, hullR + 5.2,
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
        // Verify subtle pedal-driven propeller blur disc (`effectKind == 5`) appears while pedaling & vanishes when paused
        let propBlurActiveVerts = planeSails.filter { Int(round($0.extra.x)) == 5 }
        let propBlurPausedVerts = pausedSails.filter { Int(round($0.extra.x)) == 5 }
        XCTAssertGreaterThan(propBlurActiveVerts.count, 30, "Active pedaling should drive the subtle propeller motion disc")
        XCTAssertTrue(propBlurPausedVerts.isEmpty, "Paused state should hide propeller motion blur disc")
        if let firstProp = propBlurActiveVerts.first {
            XCTAssertEqual(firstProp.extra.z, pose.crankAngle * 3.0, accuracy: 0.001,
                           "Propeller rotation angle must stay locked to pedal crankAngle at 3:1 integer ratio")
        }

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
            XCTAssertEqual(stats.waterPixels, 0, "Sky Islands cloud-sea GTAO exemption tag must stay strictly below water-mask threshold")
            XCTAssertEqual(stats.riderWaterOverlapPixels, 0, "Sky Islands rider pixels must never overlap water SSR mask")
        }
        if let cloudMask = renderer.inspectLastSkyCloudMaskStats() {
            XCTAssertGreaterThan(cloudMask.skyCloudTagPixels, 20_000,
                                 "Sky Islands cloud-sea fragments must write the 0.06 GTAO exemption tag across the cloud deck")
            XCTAssertLessThan(cloudMask.maxMaskValue, 0.08,
                              "Sky Islands cloud-sea tag must remain strictly below the 0.08 water-SSR threshold")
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
            XCTAssertEqual(stats.waterPixels, 0, "Panoramic Sky Islands cloud-sea tag must stay strictly below water-mask threshold")
            XCTAssertEqual(stats.riderWaterOverlapPixels, 0)
        }
        if let cloudMask = renderer.inspectLastSkyCloudMaskStats() {
            XCTAssertGreaterThan(cloudMask.skyCloudTagPixels, 20_000)
            XCTAssertLessThan(cloudMask.maxMaskValue, 0.08)
        }

        // 4. Verify rendered volumetric cumulus deck preserves rich golden-hour warmth & strong sunlit-crown vs shadow-cavity contrast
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

            // Sample lower-half cloud deck (excluding center rider silhouette columns 35%..65%)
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
                    if luma > 0.70 {
                        brightWarmSum += (r - b)
                        brightCount += 1
                    }
                    if luma < 0.68 && b > r + 0.012 {
                        coolShadowCount += 1
                    }
                }
            }
            lumas.sort()
            XCTAssertFalse(lumas.isEmpty)
            let p10 = lumas[lumas.count / 10]
            let p90 = lumas[(lumas.count * 9) / 10]
            XCTAssertGreaterThan(p90 - p10, 0.16,
                                 "Volumetric cumulus deck should exhibit strong sunlit-crown vs shadow-cavity luminance contrast")
            XCTAssertGreaterThan(brightCount, lumas.count / 8,
                                 "Sky Islands cumulus deck should have prominent sunlit crowns")
            let meanCrownWarmth = brightCount > 0 ? (brightWarmSum / Double(brightCount)) : 0
            XCTAssertGreaterThan(meanCrownWarmth, 0.080,
                                 "Sky Islands cumulus crowns must preserve golden-hour sunset warmth (r - b > 0.08) rather than bleaching white")
            XCTAssertGreaterThan(coolShadowCount, lumas.count / 25,
                                 "Sky Islands cumulus cavities should preserve cool twilight blue-lavender shadows")
        }

        // 5. Verify warmed GPU frame time at 1440x860 and full Retina 2880x1720 stays within 60 FPS (16.67 ms)
        func measureBestMS(_ snap: RideRenderSnapshot, width: Int, height: Int, runs: Int = 4) -> Double? {
            var best: Double?
            for r in 0..<runs {
                var s = snap
                s.visualTime += Double(r) * 0.05
                renderer.lastSnapshotGPUTimeMS = 0
                let rendered = renderer.renderSnapshot(course: course, snapshot: s, width: width, height: height)
                XCTAssertNotNil(rendered, "Benchmark snapshot at \(width)x\(height) must render cleanly")
                let gpuMS = renderer.lastSnapshotGPUTimeMS
                if gpuMS > 0 {
                    best = best.map { min($0, gpuMS) } ?? gpuMS
                }
            }
            return best
        }
        if let sky1440MS = measureBestMS(lowSnap, width: 1440, height: 860),
           let skyRetinaMS = measureBestMS(lowSnap, width: 2880, height: 1720) {
            var forestSnap = lowSnap
            forestSnap.style = .forestValley
            let forestRetinaMS = measureBestMS(forestSnap, width: 2880, height: 1720)
            let forestStr = forestRetinaMS.map { String(format: "%.2f ms", $0) } ?? "n/a"
            print(String(format: "[Sky Islands GPU Benchmark] 1440x860: %.2f ms | 2880x1720: %.2f ms (Forest 2880x1720: %@)",
                         sky1440MS, skyRetinaMS, forestStr))
            XCTAssertLessThan(sky1440MS, 10.0, "Sky Islands 1440x860 GPU time must stay well within 60 FPS budget")
            XCTAssertLessThan(skyRetinaMS, 16.0, "Sky Islands Retina 2880x1720 GPU time must stay strictly within 60 FPS (16.67 ms)")
            if let forestRetinaMS {
                XCTAssertLessThan(skyRetinaMS, forestRetinaMS * 1.45,
                                  "Sky Islands Retina 2880x1720 GPU time must stay competitive with Forest Valley")
            }
        }
    }

    func testBankAndYawOnsetEasingExitPauseAndReset() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let emptyField = SkyIslandsField(course: course, seed: 42, islands: [], thermals: [], jetStreams: [])

        var ctrl = SkyFlightController()
        ctrl.reset(toCourseDistance: 60.0, field: emptyField)

        // 1. Zero single-frame yaw or bank snap when steer input transitions 0 -> +1 before physics advances
        let preStepState = ctrl.makeRenderState(steerInput: 1.0)
        XCTAssertEqual(preStepState.steerInput, 1.0, accuracy: 1e-6, "Raw steerInput stays immediate for HUD indicators")
        XCTAssertEqual(preStepState.smoothedSteer, 0.0, accuracy: 1e-6)
        XCTAssertEqual(preStepState.bankAngle, 0.0, accuracy: 1e-6)
        XCTAssertEqual(MetalRideRenderer.skyAircraftYawAngle(bankAngle: preStepState.bankAngle), 0.0, accuracy: 1e-6,
                       "Aircraft yaw must not snap sideways on initial button press")

        // 2. Gradual S-curve onset at 60 Hz: early rate is tiny vs mid-ramp peak, monotonic, zero overshoot
        let dt: Float = 1.0 / 60.0
        var prevBank: Float = 0.0
        var firstFrameBank: Float = 0.0
        var firstFrameRate: Float = 0.0
        var rateAt50ms: Float = 0.0
        var peakRate: Float = 0.0
        var peakRateTime: Float = 0.0

        for frame in 1...120 { // 2.0 s full right steer
            ctrl.step(dt: dt, baseForwardSpeedMS: 10.5, steerInput: 1.0, isPaused: false, field: emptyField)
            let bank = ctrl.bankAngle
            let rate = (bank - prevBank) / dt
            XCTAssertGreaterThanOrEqual(bank, prevBank - 1e-5, "Onset bank angle must increase monotonically")
            XCTAssertLessThanOrEqual(bank, 0.44 + 1e-5, "Onset bank angle must never overshoot max bank")
            if frame == 1 {
                firstFrameBank = bank
                firstFrameRate = rate
            }
            if frame == 3 { // 50 ms
                rateAt50ms = rate
            }
            if rate > peakRate {
                peakRate = rate
                peakRateTime = Float(frame) * dt
            }
            prevBank = bank
        }

        let firstFrameYaw = MetalRideRenderer.skyAircraftYawAngle(bankAngle: firstFrameBank)
        XCTAssertLessThan(firstFrameBank, 0.002, "First-frame bank increment must be very gentle")
        XCTAssertLessThan(firstFrameYaw, 0.001, "First-frame yaw increment must have zero abrupt snap")
        XCTAssertGreaterThan(peakRate, 0.4, "Mid-ramp roll rate should build cleanly into the turn")
        XCTAssertLessThan(firstFrameRate, peakRate * 0.05,
                          "First-frame bank rate (\(firstFrameRate)) should be tiny relative to mid-ramp peak (\(peakRate))")
        XCTAssertLessThan(rateAt50ms, peakRate * 0.15,
                          "Early 50ms bank rate (\(rateAt50ms)) should ramp gradually compared to peak (\(peakRate))")
        XCTAssertGreaterThanOrEqual(peakRateTime, 0.25, "Peak bank rate should occur mid-ramp, not at t=0")
        XCTAssertLessThanOrEqual(peakRateTime, 0.70, "Bank should accelerate cleanly without sluggish delay")
        XCTAssertGreaterThan(ctrl.bankAngle, 0.42, "Sustained steering should reach full sweeping bank")
        XCTAssertGreaterThan(MetalRideRenderer.skyAircraftYawAngle(bankAngle: ctrl.bankAngle), 0.13,
                             "Full bank should reach full coordinated turn yaw")

        // 3. Smooth exit back to level flight with zero overshoot or oscillation
        var exitPrevBank = ctrl.bankAngle
        for _ in 0..<180 { // 3.0 s neutral
            ctrl.step(dt: dt, baseForwardSpeedMS: 10.5, steerInput: 0.0, isPaused: false, field: emptyField)
            XCTAssertGreaterThanOrEqual(ctrl.bankAngle, -1e-5, "Exit must never overshoot into opposite bank")
            XCTAssertLessThanOrEqual(ctrl.bankAngle, exitPrevBank + 1e-5, "Steady exit must return monotonically to level")
            exitPrevBank = ctrl.bankAngle
        }
        XCTAssertLessThan(abs(ctrl.bankAngle), 0.005, "Airplane should settle back to level flight after release")
        XCTAssertLessThan(abs(ctrl.smoothedSteer), 0.005)

        // 4. Mid-ramp release (while bankVelocity > 0) must still level cleanly without negative overshoot
        //    and round off quickly without prolonged post-release climb
        var midCtrl = SkyFlightController()
        midCtrl.reset(toCourseDistance: 60.0, field: emptyField)
        for _ in 0..<24 { // 0.40 s hold (peak roll velocity)
            midCtrl.step(dt: dt, baseForwardSpeedMS: 10.5, steerInput: 1.0, isPaused: false, field: emptyField)
        }
        XCTAssertGreaterThan(midCtrl.bankVelocity, 0.3, "Mid-ramp should carry positive roll velocity")
        let bankAtRelease = midCtrl.bankAngle
        var postReleasePeak = bankAtRelease
        var postReleasePeakDelay: Float = 0.0
        for step in 1...180 {
            midCtrl.step(dt: dt, baseForwardSpeedMS: 10.5, steerInput: 0.0, isPaused: false, field: emptyField)
            XCTAssertGreaterThanOrEqual(midCtrl.bankAngle, -1e-5,
                                        "Mid-ramp release must coast smoothly to zero without negative overshoot")
            if midCtrl.bankAngle > postReleasePeak {
                postReleasePeak = midCtrl.bankAngle
                postReleasePeakDelay = Float(step) * dt
            }
        }
        XCTAssertLessThanOrEqual(postReleasePeakDelay, 0.25,
                                 "Mid-ramp release should round off promptly rather than climbing for too long")
        XCTAssertLessThan(abs(midCtrl.bankAngle), 0.005)

        // 4b. 20 Hz tick-rate onset check (matching RideEngine's 20 Hz clock tick cadence)
        var ctrl20 = SkyFlightController()
        ctrl20.reset(toCourseDistance: 60.0, field: emptyField)
        let dt20: Float = 0.05
        var prev20: Float = 0.0
        var firstRate20: Float = 0.0
        var peakRate20: Float = 0.0
        for tick in 1...40 {
            ctrl20.step(dt: dt20, baseForwardSpeedMS: 10.5, steerInput: 1.0, isPaused: false, field: emptyField)
            let rate = (ctrl20.bankAngle - prev20) / dt20
            if tick == 1 { firstRate20 = rate }
            peakRate20 = max(peakRate20, rate)
            prev20 = ctrl20.bankAngle
        }
        XCTAssertGreaterThan(peakRate20, 0.4)
        XCTAssertLessThan(firstRate20, peakRate20 * 0.10,
                          "First 50ms tick bank rate (\(firstRate20)) should be small relative to 20 Hz peak (\(peakRate20))")

        // 5. Left steering mirrors right steering symmetrically
        var leftCtrl = SkyFlightController()
        leftCtrl.reset(toCourseDistance: 60.0, field: emptyField)
        for _ in 0..<45 {
            leftCtrl.step(dt: dt, baseForwardSpeedMS: 10.5, steerInput: -1.0, isPaused: false, field: emptyField)
        }
        XCTAssertLessThan(leftCtrl.bankAngle, -0.15)
        XCTAssertLessThan(MetalRideRenderer.skyAircraftYawAngle(bankAngle: leftCtrl.bankAngle), -0.04)

        // 6. Pause freezes all bank/steer dynamics; reset zeroes roll velocity & smoothed steer cleanly
        let frozenBank = leftCtrl.bankAngle
        let frozenBankVel = leftCtrl.bankVelocity
        let frozenSteer = leftCtrl.smoothedSteer
        let frozenLatVel = leftCtrl.lateralVelocity
        for _ in 0..<10 {
            leftCtrl.step(dt: dt, baseForwardSpeedMS: 10.5, steerInput: 1.0, isPaused: true, field: emptyField)
        }
        XCTAssertEqual(leftCtrl.bankAngle, frozenBank, accuracy: 1e-6)
        XCTAssertEqual(leftCtrl.bankVelocity, frozenBankVel, accuracy: 1e-6)
        XCTAssertEqual(leftCtrl.smoothedSteer, frozenSteer, accuracy: 1e-6)
        XCTAssertEqual(leftCtrl.lateralVelocity, frozenLatVel, accuracy: 1e-6)

        leftCtrl.reset(toCourseDistance: 60.0, field: emptyField)
        XCTAssertEqual(leftCtrl.bankAngle, 0.0, accuracy: 1e-6)
        XCTAssertEqual(leftCtrl.bankVelocity, 0.0, accuracy: 1e-6)
        XCTAssertEqual(leftCtrl.smoothedSteer, 0.0, accuracy: 1e-6)
        XCTAssertEqual(leftCtrl.lateralVelocity, 0.0, accuracy: 1e-6)

        // After reset, first step right must match fresh onset (no stale roll momentum)
        leftCtrl.step(dt: dt, baseForwardSpeedMS: 10.5, steerInput: 1.0, isPaused: false, field: emptyField)
        XCTAssertEqual(leftCtrl.bankAngle, firstFrameBank, accuracy: 1e-5)
    }

    @MainActor
    func testAcceleratedPlaybackLateTickSteeringHasNoSingleFrameJump() {
        let (engine, cleanup) = makeIsolatedEngine()
        defer { cleanup() }

        engine.ergControlMode = .strictERG
        engine.visualStyle = .skyIslands
        engine.playbackSpeed = 12.0

        // Establish a clean tick anchor at t0 (using an explicit deterministic clock).
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000.0)
        engine.advanceClock(dt: 0.05, now: t0)

        // 1. Late-tick press: frame just before press (33.33ms), press right at 40ms, next 120 Hz frame at 41.67ms.
        //    Only the 1.67ms (20ms scaled at 12x) since press should apply right steer, NOT the full 500ms since t0!
        let snapBeforePress = engine.makeRenderSnapshot(
            frameDelta: 1.0 / 120.0,
            now: t0.addingTimeInterval(0.03333)
        )
        engine.setLookRightHeld(true, at: t0.addingTimeInterval(0.040))
        let snapAfterPress = engine.makeRenderSnapshot(
            frameDelta: 1.0 / 120.0,
            now: t0.addingTimeInterval(0.04167)
        )

        let pressBankDelta = abs(snapAfterPress.skyFlight.bankAngle - snapBeforePress.skyFlight.bankAngle)
        let pressYawDelta = abs(
            MetalRideRenderer.skyAircraftYawAngle(bankAngle: snapAfterPress.skyFlight.bankAngle)
                - MetalRideRenderer.skyAircraftYawAngle(bankAngle: snapBeforePress.skyFlight.bankAngle)
        )
        let pressLatDelta = abs(snapAfterPress.skyFlight.lateralOffset - snapBeforePress.skyFlight.lateralOffset)
        XCTAssertEqual(snapAfterPress.skyFlight.steerInput, 1.0, accuracy: 1e-6)
        XCTAssertLessThan(pressBankDelta, 0.015,
                          "Late-tick press at 12x must not snap bank angle in one frame (delta=\(pressBankDelta) rad)")
        XCTAssertLessThan(pressYawDelta, 0.005,
                          "Late-tick press at 12x must not snap aircraft yaw in one frame (delta=\(pressYawDelta) rad)")
        XCTAssertLessThan(pressLatDelta, 0.15,
                          "Late-tick press at 12x must not retroactively displace laterally (delta=\(pressLatDelta) m)")

        // Preview right at the 50ms tick boundary must match the committed 20 Hz tick state with no seam.
        let snapAtTickEnd = engine.makeRenderSnapshot(
            frameDelta: 1.0 / 120.0,
            now: t0.addingTimeInterval(0.050)
        )
        engine.advanceClock(dt: 0.05, now: t0.addingTimeInterval(0.050))
        XCTAssertEqual(engine.skyFlightState.bankAngle, snapAtTickEnd.skyFlight.bankAngle, accuracy: 1e-3,
                       "Committed tick bankAngle must stay seamless with end-of-tick render preview")
        XCTAssertEqual(engine.skyFlightState.lateralOffset, snapAtTickEnd.skyFlight.lateralOffset, accuracy: 0.05,
                       "Committed tick lateralOffset must stay seamless with end-of-tick render preview")

        // 2. Late-tick reversal from sustained right steer -> left steer at 12x playback.
        //    Two 50ms ticks at 12x = 1.2s scaled steering -> full right bank (~0.43 rad) in clear air.
        var tCur = t0.addingTimeInterval(0.050)
        for _ in 0..<2 {
            tCur = tCur.addingTimeInterval(0.050)
            engine.advanceClock(dt: 0.05, now: tCur)
        }
        XCTAssertGreaterThan(engine.skyFlightState.bankAngle, 0.35, "Sustained right steer should establish strong bank")

        let snapBeforeRev = engine.makeRenderSnapshot(
            frameDelta: 1.0 / 120.0,
            now: tCur.addingTimeInterval(0.03333)
        )
        engine.setLookRightHeld(false, at: tCur.addingTimeInterval(0.040))
        engine.setLookLeftHeld(true, at: tCur.addingTimeInterval(0.040))
        let snapAfterRev = engine.makeRenderSnapshot(
            frameDelta: 1.0 / 120.0,
            now: tCur.addingTimeInterval(0.04167)
        )

        let revBankDelta = abs(snapAfterRev.skyFlight.bankAngle - snapBeforeRev.skyFlight.bankAngle)
        let revYawDelta = abs(
            MetalRideRenderer.skyAircraftYawAngle(bankAngle: snapAfterRev.skyFlight.bankAngle)
                - MetalRideRenderer.skyAircraftYawAngle(bankAngle: snapBeforeRev.skyFlight.bankAngle)
        )
        XCTAssertLessThan(revBankDelta, 0.03,
                          "Late-tick reversal at 12x must not snap bank angle in one frame (delta=\(revBankDelta) rad)")
        XCTAssertLessThan(revYawDelta, 0.01,
                          "Late-tick reversal at 12x must not snap aircraft yaw in one frame (delta=\(revYawDelta) rad)")
        engine.setLookLeftHeld(false, at: tCur.addingTimeInterval(0.045))

        // 3. Delayed-tick tap regression (250ms tick hitch at 4x playback):
        //    Right tap [+10ms, +100ms] must remain included in previews at +150ms and +250ms
        //    (monotonic lateral progress, no rewind!) and agree seamlessly with the committed 250ms tick.
        let (delayEngine, delayCleanup) = makeIsolatedEngine()
        defer { delayCleanup() }
        delayEngine.ergControlMode = .strictERG
        delayEngine.visualStyle = .skyIslands
        delayEngine.playbackSpeed = 4.0

        let td0 = Date(timeIntervalSinceReferenceDate: 2_000_000.0)
        delayEngine.advanceClock(dt: 0.05, now: td0)
        delayEngine.setLookRightHeld(true, at: td0.addingTimeInterval(0.010))
        delayEngine.setLookRightHeld(false, at: td0.addingTimeInterval(0.100))

        let snapAt150 = delayEngine.makeRenderSnapshot(
            frameDelta: 1.0 / 60.0,
            now: td0.addingTimeInterval(0.150)
        )
        let snapAt250 = delayEngine.makeRenderSnapshot(
            frameDelta: 1.0 / 60.0,
            now: td0.addingTimeInterval(0.250)
        )
        XCTAssertGreaterThan(snapAt150.skyFlight.lateralOffset, 1.0,
                             "150ms preview should include the [+10ms, +100ms] right tap")
        XCTAssertGreaterThanOrEqual(snapAt250.skyFlight.lateralOffset, snapAt150.skyFlight.lateralOffset - 1e-3,
                                    "Delayed-tick 250ms preview must not rewind past the earlier tap")

        delayEngine.advanceClock(dt: 0.25, now: td0.addingTimeInterval(0.250))
        XCTAssertEqual(delayEngine.skyFlightState.lateralOffset, snapAt250.skyFlight.lateralOffset, accuracy: 0.05,
                       "Committed 250ms tick lateralOffset must match the 250ms preview with no snap")
        XCTAssertEqual(delayEngine.skyFlightState.bankAngle, snapAt250.skyFlight.bankAngle, accuracy: 1e-3,
                       "Committed 250ms tick bankAngle must match the 250ms preview with no snap")
    }

    @MainActor
    func testSkyCurrentsProminenceClampingPersistenceAndSnapshot() {
        // 1. Direct clamping, 5% quantization, and non-finite guards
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

        // 2. Hermetic UserDefaults persistence, clamping on assignment & reload, and snapshot forwarding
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

        // NaN/Inf/out-of-range live assignments clamp cleanly and persist valid values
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

        // Out-of-range and corrupt persisted UserDefaults values recover cleanly on init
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

        // Uniform layout parity preserved (exact 608B stride, shadowCascadeParams at 448B)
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

        // Part A: Full MetalRideRenderer pipeline verification on real Sky Islands updraft, downdraft, and jet stream
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = SkyIslandsField.generate(for: course)
        let updraft = try XCTUnwrap(field.thermals.first(where: { $0.kind == .updraft && $0.courseDistance > 70 }))
        let downdraft = try XCTUnwrap(field.thermals.first(where: { $0.kind == .downdraft && $0.courseDistance > 70 }))
        let jetStream = try XCTUnwrap(field.jetStreams.first(where: { $0.startDistance > 70 }))

        func makeCurrentSnapshot(
            approachDistance: Double,
            lateralOffset: Float,
            worldY: Float,
            prominence: Double
        ) -> RideRenderSnapshot {
            let sample = course.sample(atDistance: approachDistance)
            let cloudY = field.cloudSurfaceHeight(sample: sample, lateral: lateralOffset)
            let flight = SkyFlightRenderState(
                isInitialized: true,
                visualDistance: approachDistance,
                lateralOffset: lateralOffset,
                altitudeAboveClouds: max(8.0, worldY - cloudY),
                worldY: worldY,
                verticalSpeedMS: 0,
                jetStreamMultiplier: 1.0,
                jetStreamIntensity: 0,
                activeThermal: nil,
                bankAngle: 0,
                pitchAngle: 0,
                shearIntensity: 0,
                shearDirection: 0,
                steerInput: 0,
                smoothedSteer: 0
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
            approachDistance: Double,
            lateralOffset: Float,
            worldY: Float,
            chromaMetric: (_ r: Double, _ g: Double, _ b: Double) -> Double,
            minBoostDelta: Double,
            minSubtleDelta: Double,
            verifyNaNFallback: Bool = false
        ) throws {
            let snapLow = makeCurrentSnapshot(approachDistance: approachDistance, lateralOffset: lateralOffset, worldY: worldY, prominence: 0.5)
            let snapMid = makeCurrentSnapshot(approachDistance: approachDistance, lateralOffset: lateralOffset, worldY: worldY, prominence: 1.0)
            let snapHigh = makeCurrentSnapshot(approachDistance: approachDistance, lateralOffset: lateralOffset, worldY: worldY, prominence: 2.5)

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
                let snapNaN = makeCurrentSnapshot(approachDistance: approachDistance, lateralOffset: lateralOffset, worldY: worldY, prominence: .nan)
                let imgNaN = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapNaN, width: w, height: h, enableTAA: false))
                XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0)
                let pxNaN = try rgbaPixels(from: imgNaN, width: w, height: h)
                XCTAssertEqual(pxNaN, pxMid, "Non-finite snapshot prominence must safely fall back to 100% baseline")
            }
        }

        // 1. Updraft (kind == 1): warm amber-gold contrast (R - B)
        try verifyCurrentSignal(
            label: "Updraft",
            approachDistance: Double(updraft.courseDistance) - 55.0,
            lateralOffset: updraft.lateralOffset,
            worldY: updraft.baseY + (updraft.topY - updraft.baseY) * 0.42,
            chromaMetric: { r, _, b in r - b },
            minBoostDelta: 10.0,
            minSubtleDelta: 1.0,
            verifyNaNFallback: true
        )

        // 2. Downdraft (kind == 2): cool sapphire contrast (B - R)
        try verifyCurrentSignal(
            label: "Downdraft",
            approachDistance: Double(downdraft.courseDistance) - 55.0,
            lateralOffset: downdraft.lateralOffset,
            worldY: downdraft.baseY + (downdraft.topY - downdraft.baseY) * 0.42,
            chromaMetric: { r, _, b in b - r },
            minBoostDelta: 10.0,
            minSubtleDelta: 2.0
        )

        // 3. Jet Stream (kind == 3): luminous cyan contrast ((G + B) * 0.5 - R)
        let jetMidDist = jetStream.startDistance + min(jetStream.length * 0.35, 60.0)
        let jetMidPos = jetStream.centerPosition(in: field, atDistance: jetMidDist)
        let jetLat = jetStream.lateralCenter(atDistance: jetMidDist)
        try verifyCurrentSignal(
            label: "JetStream",
            approachDistance: Double(jetStream.startDistance) - 24.0,
            lateralOffset: jetLat,
            worldY: jetMidPos.y,
            chromaMetric: { r, g, b in (g + b) * 0.5 - r },
            minBoostDelta: 6.0,
            minSubtleDelta: 1.0
        )

        // Part B: Direct `skyEffectsFragment` GPU pass verifying exact bit-for-bit invariance of waterfalls (kind == 0)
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
            let z: Float = -60.0 // comfortably inside near/far fades (viewDist = 60m)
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
            // Orthographic-like clip mapping so x,y in [-1,1] fill the 64x64 viewport while worldPos stays at z = -60m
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
                sunDir: SIMD4<Float>(simd_normalize(SIMD3<Float>(0.5, 0.4, -0.7)), 0),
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

        // Waterfall (kind == 0) and Gossamer Mylar Wings (kind == 4) must be bit-for-bit unchanged across 0.5, 1.0, and 2.5
        for (kind, name) in [(Float(0.0), "Waterfall"), (Float(4.0), "GossamerWing")] {
            let pLow = try renderEffectQuad(kind: kind, prominenceUniform: 0.5)
            let pMid = try renderEffectQuad(kind: kind, prominenceUniform: 1.0)
            let pHigh = try renderEffectQuad(kind: kind, prominenceUniform: 2.5)
            let nonZeroAlpha = pMid.filter { $0.w > 0.05 }.count
            XCTAssertGreaterThan(nonZeroAlpha, qw * qh / 2, "\(name) quad must render visible pixels")
            XCTAssertEqual(pLow, pMid, "\(name) (kind == \(Int(kind))) must be completely unaltered at 50% prominence")
            XCTAssertEqual(pHigh, pMid, "\(name) (kind == \(Int(kind))) must be completely unaltered at 250% prominence")
        }

        // Air currents (kind == 1, 2, 3): 0.0 fallback == 1.0 baseline, alpha reduces at 0.5, lifts smoothly up to ~0.86-0.88 at 2.5
        for (kind, baseCap, boostCap, name) in [
            (Float(1.0), Float(0.54), Float(0.88), "Updraft"),
            (Float(2.0), Float(0.50), Float(0.86), "Downdraft"),
            (Float(3.0), Float(0.54), Float(0.88), "JetStream")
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
            XCTAssertGreaterThan(meanAlphaHigh, meanAlphaMid * 1.8, "\(name): 250% prominence should substantially boost alpha")
            XCTAssertLessThanOrEqual(maxAlphaMid, baseCap + 0.002, "\(name): 100% alpha must respect baseline cap \(baseCap)")
            XCTAssertGreaterThan(maxAlphaHigh, baseCap + 0.12, "\(name): 250% alpha should lift cleanly above baseline cap")
            XCTAssertLessThanOrEqual(maxAlphaHigh, boostCap + 0.002, "\(name): 250% alpha must respect boosted cap \(boostCap)")
        }
    }
}
