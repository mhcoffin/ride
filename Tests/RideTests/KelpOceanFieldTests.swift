import XCTest
import simd
@testable import Ride
@testable import RideWorld
@testable import RideKelpWorld

final class KelpOceanFieldTests: XCTestCase {
    func testKelpWorldStyleMetadataAndClickAction() {
        XCTAssertTrue(VisualStyle.allCases.contains(.kelpWorld))
        XCTAssertEqual(VisualStyle.kelpWorld.rawValue, 4)
        XCTAssertEqual(VisualStyle.kelpWorld.title, "Kelp World")
        XCTAssertEqual(VisualStyle.kelpWorld.shortcutKey, "5")
        XCTAssertTrue(VisualStyle.kelpWorld.usesFree3DNavigation)
        XCTAssertTrue(VisualStyle.skyIslands.usesFree3DNavigation)
        XCTAssertFalse(VisualStyle.forestValley.usesFree3DNavigation)
        XCTAssertFalse(VisualStyle.alpineHigh.usesFree3DNavigation)
        XCTAssertFalse(VisualStyle.riverValley.usesFree3DNavigation)

        let action = ClickAction.worldKelpWorld
        XCTAssertEqual(action.category, .world)
        XCTAssertEqual(action.title, "World: Kelp World")
        XCTAssertEqual(action.shortLabel, "Kelp")
        XCTAssertTrue(ClickAction.actions(in: .world).contains(.worldKelpWorld))
    }

    func testToroidalPeriodicityAcrossAllSeamsAndCorners() {
        let field = KelpOceanField(seed: 0x1234_5678_9ABC_DEF0)
        let extent = KelpOceanField.worldExtent

        // Verify exact C-infinity periodicity across X, Z, and diagonal corner wraps
        let probeCoords: [SIMD2<Float>] = [
            SIMD2<Float>(-1600.0, -1600.0),
            SIMD2<Float>(-1600.0, 0.0),
            SIMD2<Float>(-1600.0, 742.5),
            SIMD2<Float>(0.0, -1600.0),
            SIMD2<Float>(123.4, -567.8),
            SIMD2<Float>(-1599.25, 1599.75)
        ]
        for p in probeCoords {
            let base = field.seabedSample(atWorldXZ: p)
            let shiftX = field.seabedSample(atWorldXZ: p + SIMD2<Float>(extent, 0.0))
            let shiftZ = field.seabedSample(atWorldXZ: p + SIMD2<Float>(0.0, extent))
            let shiftXZ = field.seabedSample(atWorldXZ: p + SIMD2<Float>(extent, extent))
            XCTAssertEqual(base.y, shiftX.y, accuracy: 2e-3, "Seabed height must wrap seamlessly in X")
            XCTAssertEqual(base.y, shiftZ.y, accuracy: 2e-3, "Seabed height must wrap seamlessly in Z")
            XCTAssertEqual(base.y, shiftXZ.y, accuracy: 2e-3, "Seabed height must wrap seamlessly at corners")
            XCTAssertEqual(base.weights.kelp + base.weights.coral + base.weights.vent + base.weights.pelagic, 1.0, accuracy: 1e-4)
            XCTAssertLessThanOrEqual(base.y, -12.0, "Seabed must remain strictly below navigable shallow ceiling")
            XCTAssertGreaterThanOrEqual(base.y, KelpOceanField.abyssFloorY + 4.0)
        }
        // Exact float32 boundary seam check at ±1600.0 (zero float rounding loss)
        for z in stride(from: Float(-1600.0), through: 1600.0, by: 200.0) {
            let west = field.seabedHeight(atWorldXZ: SIMD2<Float>(-1600.0, z))
            let east = field.seabedHeight(atWorldXZ: SIMD2<Float>(1600.0, z))
            XCTAssertEqual(west, east, accuracy: 1e-5, "Exact ±1600 m X seam must match to 1e-5 m")
        }
        for x in stride(from: Float(-1600.0), through: 1600.0, by: 200.0) {
            let north = field.seabedHeight(atWorldXZ: SIMD2<Float>(x, -1600.0))
            let south = field.seabedHeight(atWorldXZ: SIMD2<Float>(x, 1600.0))
            XCTAssertEqual(north, south, accuracy: 1e-5, "Exact ±1600 m Z seam must match to 1e-5 m")
        }
    }

    func testAllFourBiomesAndOpeningVistaRepresented() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = KelpOceanField.generate(for: course)

        // Seed invariance to FTP / rider weight changes
        let altCourse = CourseGenerator.generate(from: .arcadeShowcase, ftp: 340, riderWeightKg: 82)
        XCTAssertEqual(KelpOceanField.seed(for: course), KelpOceanField.seed(for: altCourse))

        // Opening vista checks: kelp alley ahead, coral shelf beyond, vent trench right, pelagic left
        let kelpVista = field.biomeWeights(atWorldXZ: SIMD2<Float>(0.0, -70.0))
        let coralVista = field.biomeWeights(atWorldXZ: SIMD2<Float>(0.0, -190.0))
        let ventVista = field.biomeWeights(atWorldXZ: SIMD2<Float>(170.0, -175.0))
        let pelagicVista = field.biomeWeights(atWorldXZ: SIMD2<Float>(-170.0, -150.0))
        XCTAssertGreaterThan(kelpVista.kelp, 0.45, "Opening vista ahead should feature sunlit Kelp Forest")
        XCTAssertGreaterThan(coralVista.coral, 0.45, "Opening vista mid-distance should feature Coral Reef")
        XCTAssertGreaterThan(ventVista.vent, 0.45, "Opening vista right-forward should feature Volcanic Trench")
        XCTAssertGreaterThan(pelagicVista.pelagic, 0.45, "Opening vista left-forward should feature Pelagic drop-off")

        // Spawn water column must be deep enough for safe swimming
        let spawnFloor = field.seabedHeight(atWorldXZ: .zero)
        XCTAssertLessThan(spawnFloor, KelpOceanField.defaultSpawnY - 10.0)
    }

    func testChunkMeshWatertightBordersRenderedTriangleParityAndErrorBoundedSkirts() {
        let field = KelpOceanField(seed: 0xCAFE_BABE)
        let built = KelpTerrainMeshBuilder.build(for: field)

        XCTAssertEqual(built.nearChunks.count, 256)
        XCTAssertEqual(built.farChunks.count, 256)
        XCTAssertFalse(built.nearVertices.isEmpty)
        XCTAssertFalse(built.farVertices.isEmpty)

        // 1. Both Near-LOD and Far-LOD skirts must cover BOTH convex (fine > coarse) and concave (coarse > fine) border gaps!
        var maxConvexGap: Float = 0.0
        var maxConcaveGap: Float = 0.0
        let nearVertsPerAxis = KelpOceanField.nearLODSubdivisions + 1
        let farVertsPerAxis = KelpOceanField.farLODSubdivisions + 1
        let ratio = KelpOceanField.nearLODSubdivisions / KelpOceanField.farLODSubdivisions
        func nearVert(cx: Int, cz: Int, ix: Int, iz: Int) -> RideVertex {
            let chunk = built.nearChunks[cz * KelpOceanField.chunkGridCount + cx]
            return built.nearVertices[chunk.surfaceVertexStart + iz * nearVertsPerAxis + ix]
        }
        func farVert(cx: Int, cz: Int, fx: Int, fz: Int) -> RideVertex {
            let chunk = built.farChunks[cz * KelpOceanField.chunkGridCount + cx]
            return built.farVertices[chunk.surfaceVertexStart + fz * farVertsPerAxis + fx]
        }

        for idx in 0..<built.nearChunks.count {
            let nearChunk = built.nearChunks[idx]
            let farChunk = built.farChunks[idx]
            XCTAssertGreaterThanOrEqual(
                nearChunk.skirtDropDepth,
                nearChunk.maxBorderDiscrepancy + 0.80,
                "Near-LOD downward skirt must cover convex fine > coarse ridges"
            )
            XCTAssertGreaterThanOrEqual(
                farChunk.skirtDropDepth,
                farChunk.maxBorderDiscrepancy + 0.80,
                "Far-LOD downward skirt must cover concave coarse > fine valleys"
            )
            let cx = nearChunk.chunkX
            let cz = nearChunk.chunkZ
            for edgeIZ in [0, KelpOceanField.nearLODSubdivisions] {
                let fz = edgeIZ / ratio
                for fi in 0..<KelpOceanField.farLODSubdivisions {
                    let hA = farVert(cx: cx, cz: cz, fx: fi, fz: fz).position.y
                    let hB = farVert(cx: cx, cz: cz, fx: fi + 1, fz: fz).position.y
                    for k in 1..<ratio {
                        let t = Float(k) / Float(ratio)
                        let coarseH = hA + (hB - hA) * t
                        let fineH = nearVert(cx: cx, cz: cz, ix: fi * ratio + k, iz: edgeIZ).position.y
                        let diff = fineH - coarseH
                        if diff > 0 {
                            maxConvexGap = max(maxConvexGap, diff)
                            XCTAssertLessThanOrEqual(fineH - nearChunk.skirtDropDepth, coarseH - 0.5, "Near skirt must reach below coarse chord")
                        } else if diff < 0 {
                            maxConcaveGap = max(maxConcaveGap, -diff)
                            XCTAssertLessThanOrEqual(coarseH - farChunk.skirtDropDepth, fineH - 0.5, "Far skirt must reach below fine edge")
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(maxConvexGap, 1.0, "Seabed should contain genuine convex border relief covered by Near skirts")
        XCTAssertGreaterThan(maxConcaveGap, 1.0, "Seabed should contain genuine concave border relief covered by Far skirts")

        // Verify deep volcanic trench fissures actually emit non-zero glow!
        let glowingVerts = built.nearVertices.filter { $0.extra.w < 0.5 && $0.extra.z > 0.25 }
        XCTAssertGreaterThan(glowingVerts.count, 50, "Deep volcanic trenches must produce glowing magma fissure vertices")
        for v in glowingVerts.prefix(16) {
            XCTAssertLessThan(v.position.y, -76.0, "Magma fissure glow must stay confined to deep volcanic trenches")
        }

        // 2. Verify shared border vertices match exactly between adjacent chunks AND across ±1600 m wrap!

        // Check east-west seam including wrap (cx = 15 -> cx = 0)
        for cz in [0, 7, 15] {
            for iz in 0..<nearVertsPerAxis {
                let east = nearVert(cx: 15, cz: cz, ix: KelpOceanField.nearLODSubdivisions, iz: iz)
                let west = nearVert(cx: 0, cz: cz, ix: 0, iz: iz)
                XCTAssertEqual(east.position.y, west.position.y, accuracy: 1e-4, "Wrapped E-W chunk seam heights must match")
                XCTAssertEqual(east.normal.y, west.normal.y, accuracy: 1e-3, "Wrapped E-W chunk seam normals must match")
                XCTAssertEqual(east.extra.z, west.extra.z, accuracy: 1e-4, "Wrapped E-W fissure glow must match")
            }
        }
        // Check north-south seam including wrap (cz = 15 -> cz = 0)
        for cx in [0, 8, 15] {
            for ix in 0..<nearVertsPerAxis {
                let south = nearVert(cx: cx, cz: 15, ix: ix, iz: KelpOceanField.nearLODSubdivisions)
                let north = nearVert(cx: cx, cz: 0, ix: ix, iz: 0)
                XCTAssertEqual(south.position.y, north.position.y, accuracy: 1e-4, "Wrapped N-S chunk seam heights must match")
                XCTAssertEqual(south.normal.y, north.normal.y, accuracy: 1e-3, "Wrapped N-S chunk seam normals must match")
                XCTAssertEqual(south.extra.z, north.extra.z, accuracy: 1e-4, "Wrapped N-S fissure glow must match")
            }
        }

        // 3. Verify `renderedNearSeabedHeight` agrees exactly with emitted Near-LOD mesh triangle interpolation
        let step = KelpOceanField.chunkSize / Float(KelpOceanField.nearLODSubdivisions)
        for samplePt in [
            SIMD2<Float>(12.3, -45.6),
            SIMD2<Float>(-1598.1, 1597.4),
            SIMD2<Float>(402.7, 811.2),
            SIMD2<Float>(-730.5, -210.9)
        ] {
            let hQuery = field.renderedNearSeabedHeight(atWorldXZ: samplePt)
            let wx = KelpOceanField.wrapCoord(samplePt.x) + KelpOceanField.halfWorldExtent
            let wz = KelpOceanField.wrapCoord(samplePt.y) + KelpOceanField.halfWorldExtent
            let cx = Int(wx / KelpOceanField.chunkSize) % KelpOceanField.chunkGridCount
            let cz = Int(wz / KelpOceanField.chunkSize) % KelpOceanField.chunkGridCount
            let lx = wx - Float(cx) * KelpOceanField.chunkSize
            let lz = wz - Float(cz) * KelpOceanField.chunkSize
            let ix = min(KelpOceanField.nearLODSubdivisions - 1, Int(lx / step))
            let iz = min(KelpOceanField.nearLODSubdivisions - 1, Int(lz / step))
            let fx = (lx - Float(ix) * step) / step
            let fz = (lz - Float(iz) * step) / step
            let v00 = nearVert(cx: cx, cz: cz, ix: ix, iz: iz).position.y
            let v10 = nearVert(cx: cx, cz: cz, ix: ix + 1, iz: iz).position.y
            let v01 = nearVert(cx: cx, cz: cz, ix: ix, iz: iz + 1).position.y
            let v11 = nearVert(cx: cx, cz: cz, ix: ix + 1, iz: iz + 1).position.y
            let triY: Float = fx >= fz
                ? (v00 + fx * (v10 - v00) + fz * (v11 - v10))
                : (v00 + fx * (v11 - v01) + fz * (v01 - v00))
            XCTAssertEqual(hQuery, triY, accuracy: 1e-4, "renderedNearSeabedHeight must match emitted Near-LOD triangle exactly")
        }
    }

    func testKelpSwimControllerCadenceScalingBoundsAndToroidalWrap() {
        let field = KelpOceanField(seed: 0x4242_4242)
        var ctrl = KelpSwimController()
        ctrl.reset(field: field, startXZ: SIMD2<Float>(1590.0, 0.0), headingRadians: .pi * 0.5)

        // Verify hydrodynamic 0.45x cadence scaling matches Sky Islands deadband & standing parity
        let skyStanding = SkyFlightController.cadenceClimbRateMS(
            cadenceRPM: 50, powerWatts: 220, ftpWatts: 260, preferredCadenceRPM: 88, standingThresholdRPM: 60
        )
        let kelpStanding = KelpSwimController.cadenceClimbRateMS(
            cadenceRPM: 50, powerWatts: 220, ftpWatts: 260, preferredCadenceRPM: 88, standingThresholdRPM: 60
        )
        XCTAssertEqual(kelpStanding, skyStanding * KelpSwimController.hydrodynamicVerticalScale, accuracy: 1e-4)

        // Verify deadband returns exact zero
        let deadbandRate = KelpSwimController.cadenceClimbRateMS(
            cadenceRPM: 89.5, powerWatts: 200, ftpWatts: 260, preferredCadenceRPM: 88, standingThresholdRPM: 60
        )
        XCTAssertEqual(deadbandRate, 0.0, accuracy: 1e-5)

        // Drive hard upward toward surface with 30 deg bank — dorsal wingtip must stay strictly <= -0.5 m!
        ctrl.setBankTrimNotch(3)
        for _ in 0..<240 {
            ctrl.step(
                dt: 0.05,
                baseForwardSpeedMS: 11.5,
                isPaused: false,
                field: field,
                cadenceRPM: 112.0,
                powerWatts: 280.0,
                ftpWatts: 260.0,
                preferredCadenceRPM: 88.0,
                standingThresholdRPM: 60.0
            )
            let vHalf = KelpSwimController.verticalHalfExtent(bankAngle: ctrl.bankAngle, pitchAngle: ctrl.pitchAngle)
            XCTAssertLessThanOrEqual(
                ctrl.worldPosition.y + vHalf,
                KelpOceanField.surfaceWaveMinY + 1e-3,
                "Banked & pitching manta dorsal wingtip must stay strictly below surface wave trough"
            )
            XCTAssertGreaterThanOrEqual(ctrl.worldPosition.x, -KelpOceanField.halfWorldExtent)
            XCTAssertLessThan(ctrl.worldPosition.x, KelpOceanField.halfWorldExtent)
            XCTAssertGreaterThanOrEqual(ctrl.worldPosition.z, -KelpOceanField.halfWorldExtent)
            XCTAssertLessThan(ctrl.worldPosition.z, KelpOceanField.halfWorldExtent)
        }

        // Drive hard downward toward seabed — manta must never penetrate rendered floor + vertical envelope!
        ctrl.setBankTrimNotch(-2)
        for _ in 0..<260 {
            ctrl.step(
                dt: 0.05,
                baseForwardSpeedMS: 11.5,
                isPaused: false,
                field: field,
                cadenceRPM: 68.0,
                powerWatts: 180.0,
                ftpWatts: 260.0,
                preferredCadenceRPM: 88.0,
                standingThresholdRPM: 60.0
            )
            let fwd3 = KelpSwimController.forwardVector(forHeading: ctrl.headingRadians)
            let right3 = KelpSwimController.rightVector(forHeading: ctrl.headingRadians)
            let floorY = field.conservativeFloorY(
                atWorldXZ: SIMD2<Float>(ctrl.worldPosition.x, ctrl.worldPosition.z),
                wingRadius: KelpSwimController.mantaClearanceWingRadius,
                forwardXZ: SIMD2<Float>(fwd3.x, fwd3.z),
                rightXZ: SIMD2<Float>(right3.x, right3.z)
            )
            let vHalf = KelpSwimController.verticalHalfExtent(bankAngle: ctrl.bankAngle, pitchAngle: ctrl.pitchAngle)
            XCTAssertGreaterThanOrEqual(
                ctrl.worldPosition.y - vHalf,
                floorY + 0.30,
                "Diving banked manta must stay strictly above conservative rendered seabed"
            )
        }
    }
}
