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

        // Verify exact cloudSurfaceHeight & renderedCloudSurfaceHeight periodicity across ±worldExtent
        for sampleX in stride(from: -half, through: half, by: 400.0) {
            for sampleZ in stride(from: -half, through: half, by: 400.0) {
                let baseXZ = SIMD2<Float>(Float(sampleX), Float(sampleZ))
                let h0 = fieldShort.cloudSurfaceHeight(atWorldXZ: baseXZ)
                let hx = fieldShort.cloudSurfaceHeight(atWorldXZ: baseXZ + SIMD2<Float>(extent, 0))
                let hz = fieldShort.cloudSurfaceHeight(atWorldXZ: baseXZ + SIMD2<Float>(0, -extent))
                let hxz = fieldShort.cloudSurfaceHeight(atWorldXZ: baseXZ + SIMD2<Float>(-extent, extent))
                XCTAssertEqual(h0, hx, accuracy: 1e-3, "Cloud heightfield must wrap seamlessly in X")
                XCTAssertEqual(h0, hz, accuracy: 1e-3, "Cloud heightfield must wrap seamlessly in Z")
                XCTAssertEqual(h0, hxz, accuracy: 1e-3, "Cloud heightfield must wrap seamlessly diagonally")

                let r0 = fieldShort.renderedCloudSurfaceHeight(atWorldXZ: baseXZ)
                let rx = fieldShort.renderedCloudSurfaceHeight(atWorldXZ: baseXZ + SIMD2<Float>(extent, 0))
                let rz = fieldShort.renderedCloudSurfaceHeight(atWorldXZ: baseXZ + SIMD2<Float>(0, extent))
                XCTAssertEqual(r0, rx, accuracy: 1e-3)
                XCTAssertEqual(r0, rz, accuracy: 1e-3)
            }
        }

        // Verify world-snapped cloud-sea clipmap Ring 0 matches renderedCloudSurfaceHeight and stitches T-junctions cleanly
        let clip = SkyIslandsMeshBuilder.buildCloudSeaClipmapMesh(field: fieldShort, snappedOriginXZ: SIMD2<Float>(256.0, -512.0))
        XCTAssertGreaterThan(clip.vertices.count, 5_000)
        XCTAssertGreaterThan(clip.indices.count, 30_000)
        XCTAssertEqual(clip.indices.count % 3, 0)
        // Check a grid of points inside Ring 0 (within ±512 m of origin (256, -512)) against emitted Ring 0 triangles
        func sampleClipmapY(at xz: SIMD2<Float>) -> Float? {
            var i = 0
            while i + 2 < clip.indices.count {
                let a = clip.vertices[Int(clip.indices[i])].position
                let b = clip.vertices[Int(clip.indices[i + 1])].position
                let c = clip.vertices[Int(clip.indices[i + 2])].position
                i += 3
                let minX = min(a.x, min(b.x, c.x))
                let maxX = max(a.x, max(b.x, c.x))
                let minZ = min(a.z, min(b.z, c.z))
                let maxZ = max(a.z, max(b.z, c.z))
                guard xz.x >= minX - 1e-3 && xz.x <= maxX + 1e-3 && xz.y >= minZ - 1e-3 && xz.y <= maxZ + 1e-3 else { continue }
                let v0x = b.x - a.x, v0z = b.z - a.z
                let v1x = c.x - a.x, v1z = c.z - a.z
                let v2x = xz.x - a.x, v2z = xz.y - a.z
                let denom = v0x * v1z - v1x * v0z
                guard abs(denom) > 1e-5 else { continue }
                let inv = 1.0 / denom
                let u = (v2x * v1z - v1x * v2z) * inv
                let v = (v0x * v2z - v2x * v0z) * inv
                if u >= -0.002 && v >= -0.002 && (u + v) <= 1.002 {
                    let dyB = (b.y - a.y) * u
                    let dyC = (c.y - a.y) * v
                    return a.y + dyB + dyC
                }
            }
            return nil
        }

        for dx in [-117.3, -12.4, 3.7, 94.8] as [Float] {
            for dz in [-88.2, 5.1, 141.6] as [Float] {
                let pt = SIMD2<Float>(256.0 + dx, -512.0 + dz)
                if let triY = sampleClipmapY(at: pt) {
                    let queryY = fieldShort.renderedCloudSurfaceHeight(atWorldXZ: pt)
                    XCTAssertGreaterThanOrEqual(queryY + 1e-3, triY,
                                                "renderedCloudSurfaceHeight must bound emitted Ring 0 clipmap triangle at \(pt)")
                } else {
                    XCTFail("Expected Ring 0 clipmap triangle covering \(pt)")
                }
            }
        }

        // Verify 100% upward (+Y) triangle winding AND zero topological T-junctions across all 5 clipmap rings!
        struct GridKey: Hashable { let x: Int; let z: Int }
        struct DirEdge: Hashable { let a: GridKey; let b: GridKey }
        func keyFor(_ p: SIMD3<Float>) -> GridKey { GridKey(x: Int(p.x.rounded()), z: Int(p.z.rounded())) }
        var edgeCounts: [DirEdge: Int] = [:]
        edgeCounts.reserveCapacity(clip.indices.count)
        for ti in stride(from: 0, to: clip.indices.count, by: 3) {
            let a = clip.vertices[Int(clip.indices[ti])].position
            let b = clip.vertices[Int(clip.indices[ti + 1])].position
            let c = clip.vertices[Int(clip.indices[ti + 2])].position
            let ny = (b.z - a.z) * (c.x - a.x) - (b.x - a.x) * (c.z - a.z)
            XCTAssertGreaterThan(ny, 0.0, "Every cloud clipmap triangle must wind upward (+Y)")
            let ka = keyFor(a), kb = keyFor(b), kc = keyFor(c)
            edgeCounts[DirEdge(a: ka, b: kb), default: 0] += 1
            edgeCounts[DirEdge(a: kb, b: kc), default: 0] += 1
            edgeCounts[DirEdge(a: kc, b: ka), default: 0] += 1
        }
        let outerMinX = 256 - 4096, outerMaxX = 256 + 4096
        let outerMinZ = -512 - 4096, outerMaxZ = -512 + 4096
        var unmatchedInternalEdges = 0
        for (edge, count) in edgeCounts {
            XCTAssertEqual(count, 1, "No duplicate overlapping directed edges allowed in clipmap")
            let opp = DirEdge(a: edge.b, b: edge.a)
            if edgeCounts[opp] == nil {
                let onOuterBorder =
                    (edge.a.x == outerMinX && edge.b.x == outerMinX) ||
                    (edge.a.x == outerMaxX && edge.b.x == outerMaxX) ||
                    (edge.a.z == outerMinZ && edge.b.z == outerMinZ) ||
                    (edge.a.z == outerMaxZ && edge.b.z == outerMaxZ)
                if !onOuterBorder {
                    unmatchedInternalEdges += 1
                }
            }
        }
        XCTAssertEqual(unmatchedInternalEdges, 0,
                       "All interior and inter-ring clipmap edges must share compatible endpoints with zero T-junctions")

        // Verify continuous Losasso-Hoppe geomorphing achieves 0.000 m height & 0.000° normal continuity across 256 m snaps
        // (including interior transition strips, L-corners, disappearing fine vertices, and both X & Z snap axes)!
        let snapField = SkyIslandsField(seed: 7, islands: [], thermals: [], jetStreams: [])
        let clipOrigin0 = SkyIslandsMeshBuilder.buildCloudSeaClipmapMesh(field: snapField, snappedOriginXZ: SIMD2<Float>(0.0, 0.0))
        let clipOrigin256X = SkyIslandsMeshBuilder.buildCloudSeaClipmapMesh(field: snapField, snappedOriginXZ: SIMD2<Float>(256.0, 0.0))
        let clipOrigin256Z = SkyIslandsMeshBuilder.buildCloudSeaClipmapMesh(field: snapField, snappedOriginXZ: SIMD2<Float>(0.0, 256.0))
        func sampleMorphedClipmap(
            _ mesh: (vertices: [RideVertex], indices: [UInt32]),
            at xz: SIMD2<Float>,
            cameraXZ: SIMD2<Float>
        ) -> (y: Float, normal: SIMD3<Float>)? {
            var i = 0
            while i + 2 < mesh.indices.count {
                let va = mesh.vertices[Int(mesh.indices[i])]
                let vb = mesh.vertices[Int(mesh.indices[i + 1])]
                let vc = mesh.vertices[Int(mesh.indices[i + 2])]
                i += 3
                let a = va.position, b = vb.position, c = vc.position
                let minX = min(a.x, min(b.x, c.x)), maxX = max(a.x, max(b.x, c.x))
                let minZ = min(a.z, min(b.z, c.z)), maxZ = max(a.z, max(b.z, c.z))
                guard xz.x >= minX - 1e-3 && xz.x <= maxX + 1e-3 && xz.y >= minZ - 1e-3 && xz.y <= maxZ + 1e-3 else { continue }
                let v0x = b.x - a.x, v0z = b.z - a.z
                let v1x = c.x - a.x, v1z = c.z - a.z
                let v2x = xz.x - a.x, v2z = xz.y - a.z
                let denom = v0x * v1z - v1x * v0z
                guard abs(denom) > 1e-5 else { continue }
                let inv = 1.0 / denom
                let u = (v2x * v1z - v1x * v2z) * inv
                let v = (v0x * v2z - v2x * v0z) * inv
                if u >= -0.002 && v >= -0.002 && (u + v) <= 1.002 {
                    let ya = SkyIslandsMeshBuilder.morphedCloudVertexY(va, cameraXZ: cameraXZ)
                    let yb = SkyIslandsMeshBuilder.morphedCloudVertexY(vb, cameraXZ: cameraXZ)
                    let yc = SkyIslandsMeshBuilder.morphedCloudVertexY(vc, cameraXZ: cameraXZ)
                    let na = SkyIslandsMeshBuilder.morphedCloudVertexNormal(va, cameraXZ: cameraXZ)
                    let nb = SkyIslandsMeshBuilder.morphedCloudVertexNormal(vb, cameraXZ: cameraXZ)
                    let nc = SkyIslandsMeshBuilder.morphedCloudVertexNormal(vc, cameraXZ: cameraXZ)
                    let interpY = ya + (yb - ya) * u + (yc - ya) * v
                    let interpN = simd_normalize(na + (nb - na) * u + (nc - na) * v)
                    return (interpY, interpN)
                }
            }
            return nil
        }
        let snapCamX = SIMD2<Float>(128.0, 0.0)
        let xSnapProbes: [SIMD2<Float>] = [
            SIMD2<Float>(376.0, -136.0),  // Ring 0 transition strip interior
            SIMD2<Float>(376.0,  376.0),  // Ring 0 L-corner
            SIMD2<Float>(464.0,    0.0),  // Ring 0/1 handoff
            SIMD2<Float>(752.0,  112.0),  // Ring 1 transition strip interior
            SIMD2<Float>(928.0,    0.0),  // Ring 1/2 handoff
            SIMD2<Float>(928.0,  312.0),  // Ring 1/2 off-axis
            SIMD2<Float>(1504.0, -160.0), // Ring 2 transition strip interior
            SIMD2<Float>(1600.0,   0.0),  // Disappearing fine vertex normal probe
            SIMD2<Float>(1728.0,   0.0)   // Ring 2/3 handoff
        ]
        for probeXZ in xSnapProbes {
            let before = sampleMorphedClipmap(clipOrigin0, at: probeXZ, cameraXZ: snapCamX)
            let after  = sampleMorphedClipmap(clipOrigin256X, at: probeXZ, cameraXZ: snapCamX)
            XCTAssertNotNil(before)
            XCTAssertNotNil(after)
            if let before, let after {
                XCTAssertEqual(before.y, after.y, accuracy: 1e-3,
                               "Clipmap surface height at \(probeXZ) must stay continuous across X 256 m origin snap")
                let cosAng = max(-1.0, min(1.0, simd_dot(before.normal, after.normal)))
                let degDiff = acos(cosAng) * (180.0 / .pi)
                XCTAssertLessThan(degDiff, 0.05,
                                  "Clipmap surface normal at \(probeXZ) must stay continuous across X snap (diff=\(degDiff)°)")
            }
        }
        let snapCamZ = SIMD2<Float>(0.0, 128.0)
        for probeXZ in [SIMD2<Float>(-136.0, 376.0), SIMD2<Float>(112.0, 752.0), SIMD2<Float>(0.0, 1600.0)] {
            let before = sampleMorphedClipmap(clipOrigin0, at: probeXZ, cameraXZ: snapCamZ)
            let after  = sampleMorphedClipmap(clipOrigin256Z, at: probeXZ, cameraXZ: snapCamZ)
            XCTAssertNotNil(before)
            XCTAssertNotNil(after)
            if let before, let after {
                XCTAssertEqual(before.y, after.y, accuracy: 1e-3,
                               "Clipmap surface height at \(probeXZ) must stay continuous across Z 256 m origin snap")
                let cosAng = max(-1.0, min(1.0, simd_dot(before.normal, after.normal)))
                let degDiff = acos(cosAng) * (180.0 / .pi)
                XCTAssertLessThan(degDiff, 0.05,
                                  "Clipmap surface normal at \(probeXZ) must stay continuous across Z snap (diff=\(degDiff)°)")
            }
        }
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

        // 3. Coupled reset safety: resetting directly on top of an island pushes cleanly outside its hull & above clouds
        var resetCtrl = SkyFlightController()
        resetCtrl.reset(field: field, startXZ: islandXZ, headingRadians: 0.0, altitudeAboveClouds: 16.0)
        let resetXZ = SIMD2<Float>(resetCtrl.worldPosition.x, resetCtrl.worldPosition.z)
        let resetCloudY = field.renderedCloudSurfaceHeight(atWorldXZ: resetXZ)
        XCTAssertGreaterThanOrEqual(resetCtrl.worldPosition.y, resetCloudY + SkyIslandsField.minCloudClearanceMeters - 0.05)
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
        let entryCloudY = field.renderedCloudSurfaceHeight(atWorldXZ: entryXZ)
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

        // 6. Coupled rising cloud floor + low-hanging spire tip regression (seed 2255, island 4):
        //    both direct reset near spire AND cloud-skimming approach must stay strictly below 2.0 m/step!
        let spireField = SkyIslandsField.generate(seed: 2255)
        if spireField.islands.count > 4 {
            let spireIsl = spireField.islands[4]
            var spireResetCtrl = SkyFlightController()
            spireResetCtrl.reset(
                field: spireField,
                startXZ: SIMD2<Float>(spireIsl.worldPosition.x, spireIsl.worldPosition.z - 0.4),
                headingRadians: .pi,
                altitudeAboveClouds: SkyIslandsField.minCloudClearanceMeters
            )
            for _ in 0..<40 {
                let prevXZ = SIMD2<Float>(spireResetCtrl.worldPosition.x, spireResetCtrl.worldPosition.z)
                spireResetCtrl.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: spireField)
                let curXZ = SIMD2<Float>(spireResetCtrl.worldPosition.x, spireResetCtrl.worldPosition.z)
                let stepXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: prevXZ, to: curXZ))
                XCTAssertLessThan(stepXZ, 2.0, "Spire reset + forward step must not trigger a 6+ m horizontal teleport")
            }

            // Cloud-skimming approach from 45 m away straight toward island 4's low spire
            var spireApproachCtrl = SkyFlightController()
            spireApproachCtrl.reset(
                field: spireField,
                startXZ: SIMD2<Float>(spireIsl.worldPosition.x, spireIsl.worldPosition.z - 45.0),
                headingRadians: .pi,
                altitudeAboveClouds: SkyIslandsField.minCloudClearanceMeters
            )
            for _ in 0..<180 {
                let prevXZ = SIMD2<Float>(spireApproachCtrl.worldPosition.x, spireApproachCtrl.worldPosition.z)
                spireApproachCtrl.step(dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: spireField)
                let curXZ = SIMD2<Float>(spireApproachCtrl.worldPosition.x, spireApproachCtrl.worldPosition.z)
                let stepXZ = simd_length(SkyIslandsField.wrapDeltaXZ(from: prevXZ, to: curXZ))
                XCTAssertLessThan(stepXZ, 2.0, "Approaching low-hanging spire over rising clouds must deflect smoothly")
            }
        }

        // 7. Dropping cloud ceiling over tall sanctuaries (verified reproducers exercising post-shear ceiling clamp & release):
        //    asserts smooth XZ (< 2.5 m), smooth Y (< 1.1 m), active shear engagement, and strict 10 m wingspan clearance!
        func verifyCeilingSanctuaryCase(
            label: String,
            seed: UInt64,
            startXZ: SIMD2<Float>,
            heading: Float,
            cadence: Double,
            steps: Int,
            requireShear: Bool
        ) {
            let f = SkyIslandsField.generate(seed: seed)
            var c = SkyFlightController()
            c.reset(field: f, startXZ: startXZ, headingRadians: heading, altitudeAboveClouds: 154.9)
            var maxStepXZ: Float = 0.0
            var maxStepY: Float = 0.0
            var peakShear: Float = 0.0
            var peakAltAboveClouds: Float = 0.0
            for stepIdx in 0..<steps {
                let prevPos = c.worldPosition
                c.step(
                    dt: 0.05, baseForwardSpeedMS: 10.5, bankTrimNotch: 0, isPaused: false, field: f,
                    cadenceRPM: cadence, powerWatts: 220.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
                )
                let curPos = c.worldPosition
                let stepXZ = simd_length(SkyIslandsField.wrapDeltaXZ(
                    from: SIMD2<Float>(prevPos.x, prevPos.z),
                    to: SIMD2<Float>(curPos.x, curPos.z)
                ))
                let stepY = abs(curPos.y - prevPos.y)
                maxStepXZ = max(maxStepXZ, stepXZ)
                maxStepY = max(maxStepY, stepY)
                peakShear = max(peakShear, c.shearIntensity)
                peakAltAboveClouds = max(peakAltAboveClouds, c.lastAltitudeAboveClouds)

                XCTAssertLessThan(stepXZ, 2.5, "\(label) step \(stepIdx): horizontal jump \(stepXZ) m")
                XCTAssertLessThan(stepY, 1.1, "\(label) step \(stepIdx): vertical drop/jump \(stepY) m")
                for isl in f.islands {
                    let islXZ = SIMD2<Float>(isl.worldPosition.x, isl.worldPosition.z)
                    let rel = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: SIMD2<Float>(curPos.x, curPos.z))
                    guard simd_length_squared(rel) < (isl.maxHullRadius + 30.0) * (isl.maxHullRadius + 30.0) else { continue }
                    let localY = curPos.y - isl.worldPosition.y
                    let hullR = isl.maxHullRadius(inLocalYRange: localY - 1.5, localY + 5.2)
                    if hullR > 0.1 {
                        XCTAssertGreaterThanOrEqual(
                            simd_length(rel), hullR + 5.5,
                            "\(label) step \(stepIdx): wingtip clearance violated on island \(isl.id)"
                        )
                    }
                }
            }
            if requireShear {
                XCTAssertGreaterThan(peakShear, 0.15, "\(label) must actually exercise the ceiling/island interaction")
            }
            if label == "SanctuaryReleaseC" {
                XCTAssertGreaterThan(peakAltAboveClouds, SkyIslandsField.maxAltitudeAboveCloudMeters + 0.05,
                                     "SanctuaryReleaseC must verify the ceiling hold actually engaged above 155 m")
                XCTAssertLessThanOrEqual(c.lastAltitudeAboveClouds, SkyIslandsField.maxAltitudeAboveCloudMeters + 0.05,
                                         "SanctuaryReleaseC must verify altitude returns smoothly to <= 155 m after clearing the sanctuary")
            }
        }

        // Case A: seed 75 * 7919, island 4, heading 11π/8, 12 m behind island center
        let fieldA = SkyIslandsField.generate(seed: 75 * 7919)
        if fieldA.islands.count > 4 {
            let isl = fieldA.islands[4]
            let hA: Float = 11.0 * .pi / 8.0
            let fwdA = SkyFlightController.forwardVector(forHeading: hA)
            let startA = SkyIslandsField.wrapXZ(SIMD2<Float>(isl.worldPosition.x - fwdA.x * 12.0, isl.worldPosition.z - fwdA.z * 12.0))
            verifyCeilingSanctuaryCase(label: "SanctuaryPostShearA", seed: 75 * 7919, startXZ: startA, heading: hA, cadence: 105.0, steps: 140, requireShear: true)
        }
        // Case B: seed 2225239, island 9, level flight at 154.9 m ceiling
        verifyCeilingSanctuaryCase(
            label: "SanctuaryLevelCeilingB", seed: 2225239,
            startXZ: SIMD2<Float>(-1242.4113, -2926.603), heading: .pi / 6.0, cadence: 88.0, steps: 240, requireShear: true
        )
        // Case C: seed 1251202, island 7, canopy-hold release smoothness
        let fieldC = SkyIslandsField.generate(seed: 1251202)
        if fieldC.islands.count > 7 {
            let isl = fieldC.islands[7]
            let hC: Float = .pi / 3.0
            let fwdC = SkyFlightController.forwardVector(forHeading: hC)
            let startC = SkyIslandsField.wrapXZ(SIMD2<Float>(isl.worldPosition.x - fwdC.x * 110.0, isl.worldPosition.z - fwdC.z * 110.0))
            verifyCeilingSanctuaryCase(label: "SanctuaryReleaseC", seed: 1251202, startXZ: startC, heading: hC, cadence: 105.0, steps: 260, requireShear: true)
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

                    let cloudY = field.renderedCloudSurfaceHeight(atWorldXZ: curXZ)
                    XCTAssertGreaterThanOrEqual(ctrl.worldPosition.y, cloudY + SkyIslandsField.minCloudClearanceMeters - 0.05)
                    XCTAssertLessThanOrEqual(ctrl.lastAltitudeAboveClouds, SkyIslandsField.maxAltitudeAboveCloudMeters + 0.05)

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
        if let cloudMask = renderer.inspectLastSkyCloudMaskStats() {
            XCTAssertGreaterThan(cloudMask.skyCloudTagPixels, 20_000,
                                 "Sky Islands cloud-sea fragments must write the 0.06 GTAO exemption tag across the cloud deck")
            XCTAssertLessThan(cloudMask.maxMaskValue, 0.08,
                              "Sky Islands cloud-sea tag must remain strictly below the 0.08 water-SSR threshold")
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
        if let cloudMask = renderer.inspectLastSkyCloudMaskStats() {
            XCTAssertGreaterThan(cloudMask.skyCloudTagPixels, 20_000)
            XCTAssertLessThan(cloudMask.maxMaskValue, 0.08)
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

        // 6. Verify warmed GPU frame time at 1440x860 and full Retina 2880x1720 stays within 60 FPS (16.67 ms)
        func measureBestMS(_ snap: RideRenderSnapshot, width: Int, height: Int, runs: Int = 6) -> Double? {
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
        // Measure full Retina 2880x1720 first so GPU clocks boost to full frequency before timing 1440x860!
        if let skyRetinaMS = measureBestMS(lowSnap, width: 2880, height: 1720),
           let sky1440MS = measureBestMS(lowSnap, width: 1440, height: 860) {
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

        // 4. Strict adherence to minCloudClearanceMeters & maxAltitudeAboveCloudMeters
        var ceilingCtrl = SkyFlightController()
        ceilingCtrl.reset(field: emptyField)
        for _ in 0..<600 {
            ceilingCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                cadenceRPM: 52.0, powerWatts: 250.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
            XCTAssertLessThanOrEqual(ceilingCtrl.lastAltitudeAboveClouds, SkyIslandsField.maxAltitudeAboveCloudMeters + 0.05)
        }
        XCTAssertGreaterThan(ceilingCtrl.lastAltitudeAboveClouds, SkyIslandsField.maxAltitudeAboveCloudMeters - 1.0)
        XCTAssertLessThanOrEqual(ceilingCtrl.verticalVelocity, 0.05)

        var floorCtrl = SkyFlightController()
        floorCtrl.reset(field: emptyField)
        for _ in 0..<400 {
            floorCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 10.0, bankTrimNotch: 0, isPaused: false, field: emptyField,
                cadenceRPM: 73.0, powerWatts: 180.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
            XCTAssertGreaterThanOrEqual(floorCtrl.lastAltitudeAboveClouds, SkyIslandsField.minCloudClearanceMeters - 0.05)
        }
        XCTAssertLessThan(floorCtrl.lastAltitudeAboveClouds, SkyIslandsField.minCloudClearanceMeters + 1.0)

        let downdraftZone = SkyThermalZone(
            id: 2, kind: .downdraft,
            basePosition: SIMD3<Float>(0.0, baseCloudY, -120.0),
            baseY: baseCloudY - 10.0, topY: baseCloudY + 180.0, radius: 40.0, peakVerticalSpeedMS: -10.0
        )
        let downField = SkyIslandsField(seed: 42, islands: [], thermals: [downdraftZone], jetStreams: [])
        var downFloorCtrl = SkyFlightController()
        downFloorCtrl.reset(field: downField, startXZ: SIMD2<Float>(0.0, -120.0))
        for _ in 0..<120 {
            downFloorCtrl.step(
                dt: 0.05, baseForwardSpeedMS: 0.05, bankTrimNotch: 0, isPaused: false, field: downField,
                cadenceRPM: 73.0, powerWatts: 180.0, ftpWatts: 260.0, preferredCadenceRPM: 88.0, standingThresholdRPM: 60.0
            )
        }
        XCTAssertEqual(downFloorCtrl.activeThermal, .downdraft)
        XCTAssertLessThan(downFloorCtrl.lastAltitudeAboveClouds, SkyIslandsField.minCloudClearanceMeters + 0.5)
        XCTAssertLessThan(downFloorCtrl.verticalVelocity, 0.55)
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
}
