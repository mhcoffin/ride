import XCTest
import AppKit
import simd
@testable import Ride
@testable import RideWorld
@testable import RideKelpWorld

@MainActor
final class KelpFaunaTests: XCTestCase {
    func testMultiSeedFaunaSpawnValidationFullBodyClearanceAndOctopusGrounding() throws {
        XCTAssertLessThan(
            KelpFaunaSimulator.octopusCullDist,
            KelpOceanField.nearLODEnterDist,
            "Perched octopuses must cull strictly before Near->Far seabed LOD transition"
        )

        let meshLib = KelpFaunaMeshLibrary.build()
        for sp in KelpFaunaSpecies.allCases {
            let range = try XCTUnwrap(meshLib.speciesRanges[sp])
            XCTAssertGreaterThan(range.vertexCount, 60, "Species \(sp) mesh must be populated")
            var maxVertR: Float = 0.0
            for vi in range.vertexStart..<(range.vertexStart + range.vertexCount) {
                let v = meshLib.vertices[vi]
                XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
                let nLen = simd_length(v.normal)
                XCTAssertEqual(nLen, 1.0, accuracy: 0.02, "Species \(sp) vertex normal must be unit length")
                maxVertR = max(maxVertR, simd_length(v.position))
            }
            if sp == .whale {
                XCTAssertLessThanOrEqual(maxVertR * 1.16 + 0.92, KelpFaunaSimulator.whaleBodyRadius + 0.5)
            } else if sp == .shark {
                XCTAssertLessThanOrEqual(maxVertR * 1.25 + 0.55, KelpFaunaSimulator.sharkBodyRadius)
            }
        }

        for seed: UInt64 in [0xCAFE_BABE, 0x1111_2222, 0x9876_5432, 0x5150_ABCD, 0x7777_4321] {
            let field = KelpOceanField(seed: seed)
            let pop = KelpFaunaSimulator.generatePopulation(for: field)

            XCTAssertGreaterThanOrEqual(pop.whales.count, 4, "Seed \(seed) must populate whales")
            XCTAssertGreaterThanOrEqual(pop.sharks.count, 10, "Seed \(seed) must populate sharks")
            XCTAssertGreaterThanOrEqual(pop.fishSchools.count, 14, "Seed \(seed) must populate fish schools")
            XCTAssertGreaterThanOrEqual(pop.octopuses.count, 10, "Seed \(seed) must populate octopuses")
            XCTAssertGreaterThanOrEqual(pop.squidShoals.count, 6, "Seed \(seed) must populate squid shoals")

            // Dense 360-sample full-body trajectory clearance against seabed, surface, arches (including lintels) & chimneys!
            for w in pop.whales {
                XCTAssertTrue(
                    KelpFaunaSimulator.isLoopClear(w, in: field, bodyRadius: KelpFaunaSimulator.whaleBodyRadius, maxSurfaceY: -12.0, samples: 360),
                    "Whale \(w.id) loop violated dense 360-sample full-body clearance on seed \(seed)"
                )
            }
            for sh in pop.sharks {
                XCTAssertTrue(
                    KelpFaunaSimulator.isLoopClear(sh, in: field, bodyRadius: KelpFaunaSimulator.sharkBodyRadius, maxSurfaceY: -6.5, samples: 360),
                    "Shark \(sh.id) loop violated dense 360-sample full-body clearance on seed \(seed)"
                )
            }
            for fs in pop.fishSchools {
                XCTAssertTrue(
                    KelpFaunaSimulator.isLoopClear(fs, in: field, bodyRadius: KelpFaunaSimulator.fishSchoolClearRadius, maxSurfaceY: -6.0, samples: 240),
                    "Fish school \(fs.id) loop violated dense clearance on seed \(seed)"
                )
            }
            for sq in pop.squidShoals {
                XCTAssertTrue(
                    KelpFaunaSimulator.isLoopClear(sq, in: field, bodyRadius: KelpFaunaSimulator.squidShoalClearRadius, maxSurfaceY: -12.0, samples: 240),
                    "Squid shoal \(sq.id) loop violated dense clearance on seed \(seed)"
                )
                XCTAssertLessThan(
                    sq.surgeAmp * sq.surgeFreq,
                    abs(sq.angularSpeed) * 0.85,
                    "Squid shoal \(sq.id) jet surge must stay strictly below nominal angular speed (no backward travel!)"
                )
            }

            // Octopus sites: verify transformed resting arm vertices stay strictly >= rendered Near-LOD seabed AND don't hover!
            let octRange = try XCTUnwrap(meshLib.speciesRanges[.octopus])
            for oct in pop.octopuses {
                let xz = SIMD2<Float>(oct.position.x, oct.position.z)
                XCTAssertGreaterThan(field.seabedSample(atWorldXZ: xz).normalY, 0.85)
                let cY = cos(oct.yaw), sY = sin(oct.yaw)
                for vi in octRange.vertexStart..<(octRange.vertexStart + octRange.vertexCount) {
                    let v = meshLib.vertices[vi]
                    if v.extra.w < 0.5 { continue } // check all 8 arms
                    let p = v.position * oct.scale
                    let wx = oct.position.x + p.x * cY - p.z * sY
                    let wz = oct.position.z + p.x * sY + p.z * cY
                    let wy = oct.position.y + p.y
                    let localNearY = field.renderedNearSeabedHeight(atWorldXZ: KelpOceanField.wrapXZ(SIMD2<Float>(wx, wz)))
                    XCTAssertGreaterThanOrEqual(
                        wy,
                        localNearY - 0.03,
                        "Perched octopus \(oct.id) arm vertex buried below Near-LOD seabed (\(wy) < \(localNearY)) on seed \(seed)"
                    )
                }
                let hopTop = SIMD3<Float>(oct.position.x, oct.position.y + oct.maxHopHeight + 0.8, oct.position.z)
                let obs = field.evaluateSolidObstacleClearance(at: hopTop, queryRadius: 1.5 * oct.scale)
                XCTAssertGreaterThan(obs.signedClearance, 0.5, "Octopus \(oct.id) hop must clear arches/chimneys")
            }
        }
    }

    func testFaunaDeterminismMantaPartingAcrossSeamStreamingFadeAndSquidSurge() {
        let field = KelpOceanField(seed: 0xCAFE_BABE)
        let pop = KelpFaunaSimulator.generatePopulation(for: field)
        let fullDens = KelpFaunaDensitySettings.uniform(1.0)
        let zeroDens = KelpFaunaDensitySettings.uniform(0.0)

        var scratchA: [KelpFaunaInstance] = []
        var scratchB: [KelpFaunaInstance] = []

        // 1. Zero density produces zero instances
        let zeroSlices = KelpFaunaSimulator.evaluate(
            field: field, population: pop, densities: zeroDens,
            visualTime: 12.0, camPos: SIMD3<Float>(0, -24, 0), mantaPos: SIMD3<Float>(0, -24, 0), into: &scratchA
        )
        XCTAssertTrue(zeroSlices.isEmpty)
        XCTAssertTrue(scratchA.isEmpty)

        // 2. Stateless determinism (identical re-entry after visiting another region!)
        let testCam = SIMD3<Float>(0, -24, -85)
        let slices1 = KelpFaunaSimulator.evaluate(
            field: field, population: pop, densities: fullDens,
            visualTime: 17.5, camPos: testCam, mantaPos: testCam, into: &scratchA
        )
        _ = KelpFaunaSimulator.evaluate(
            field: field, population: pop, densities: fullDens,
            visualTime: 99.0, camPos: SIMD3<Float>(1200, -40, 1200), mantaPos: SIMD3<Float>(1200, -40, 1200), into: &scratchB
        )
        let slices2 = KelpFaunaSimulator.evaluate(
            field: field, population: pop, densities: fullDens,
            visualTime: 17.5, camPos: testCam, mantaPos: testCam, into: &scratchB
        )
        XCTAssertEqual(slices1, slices2)
        XCTAssertEqual(scratchA, scratchB)
        XCTAssertGreaterThan(scratchA.count, 50)

        // 3. Streaming cull & smooth distance fade invariants (`340..420 m` large swimmers, `165..215 m` fish schools, `208..246 m` octopuses)
        for inst in scratchA {
            let sp = KelpFaunaSpecies(rawValue: Int(round(inst.speciesAndParams.x)))!
            let d = simd_length(SIMD3<Float>(inst.posAndScale.x, inst.posAndScale.y, inst.posAndScale.z) - testCam)
            let alpha = inst.speciesAndParams.w
            if sp == .octopus {
                XCTAssertLessThanOrEqual(d, KelpFaunaSimulator.octopusCullDist + 0.5)
                if d > KelpFaunaSimulator.octopusFadeStart + 2.0 { XCTAssertLessThan(alpha, 1.0) }
            } else if sp == .fishSchool {
                XCTAssertLessThanOrEqual(d, KelpFaunaSimulator.fishSchoolCullDist + 0.5)
                if d > KelpFaunaSimulator.fishSchoolFadeStart + 2.0 { XCTAssertLessThan(alpha, 1.0) }
            } else {
                XCTAssertLessThanOrEqual(d, KelpFaunaSimulator.swimmerCullDist + 0.5)
                if d > KelpFaunaSimulator.swimmerFadeStart + 2.0 { XCTAssertLessThan(alpha, 1.0) }
            }
        }

        // 4. Dynamic radial manta-parting of schooling fish directly across a ±1600 m toroidal seam!
        let seamSchool = KelpFaunaLoopPath(
            id: 999,
            centerXZ: SIMD2<Float>(1599.5, -50.0),
            radiusX: 1.0,
            radiusZ: 1.0,
            yawTilt: 0.0,
            baseY: -22.0,
            verticalAmp: 0.0,
            angularSpeed: 0.0,
            phaseOffset: 0.0,
            scale: 1.0,
            hueShift: 0.0,
            surgeAmp: 0.0,
            surgeFreq: 0.0,
            memberCount: 64,
            memberSeed: 0xBEEF
        )
        let seamPop = KelpFaunaPopulation(whales: [], sharks: [], fishSchools: [seamSchool], octopuses: [], squidShoals: [])
        let camSeam = SIMD3<Float>(-1599.5, -22.0, -50.0)
        // Far manta (no parting) vs manta right across the ±1600 m wrap seam from the school center!
        _ = KelpFaunaSimulator.evaluate(
            field: field, population: seamPop, densities: fullDens,
            visualTime: 3.0, camPos: camSeam, mantaPos: SIMD3<Float>(0, -22, 0), into: &scratchA
        )
        _ = KelpFaunaSimulator.evaluate(
            field: field, population: seamPop, densities: fullDens,
            visualTime: 3.0, camPos: camSeam, mantaPos: camSeam, into: &scratchB
        )
        XCTAssertEqual(scratchA.count, 64)
        XCTAssertEqual(scratchB.count, 64)
        var meanOutwardShift: Float = 0.0
        for i in 0..<64 {
            let pFar = SIMD3<Float>(scratchA[i].posAndScale.x, scratchA[i].posAndScale.y, scratchA[i].posAndScale.z)
            let pNear = SIMD3<Float>(scratchB[i].posAndScale.x, scratchB[i].posAndScale.y, scratchB[i].posAndScale.z)
            let dFar = simd_length(pFar - camSeam)
            let dNear = simd_length(pNear - camSeam)
            meanOutwardShift += (dNear - dFar)
        }
        meanOutwardShift /= 64.0
        XCTAssertGreaterThan(meanOutwardShift, 1.0, "Schooling fish must radially part away from the manta across the ±1600 m seam")

        // 5. Analytic squid jet-propulsion continuity & strictly forward monotonic progress (never reversing!)
        if let firstSquid = pop.squidShoals.first {
            let sqPop = KelpFaunaPopulation(whales: [], sharks: [], fishSchools: [], octopuses: [], squidShoals: [firstSquid])
            var prevCanon: SIMD3<Float>?
            for step in 0..<150 {
                let t = Float(step) * 0.1
                let probeCam = SIMD3<Float>(firstSquid.centerXZ.x, firstSquid.baseY, firstSquid.centerXZ.y)
                _ = KelpFaunaSimulator.evaluate(
                    field: field, population: sqPop, densities: fullDens,
                    visualTime: t, camPos: probeCam, mantaPos: SIMD3<Float>(0, -24, 0), into: &scratchA
                )
                if let first = scratchA.first {
                    let cur = SIMD3<Float>(first.extraAndCanonXZ.z, first.posAndScale.y, first.extraAndCanonXZ.w)
                    let yaw = first.orientAndPhase.x
                    let fwdXZ = SIMD2<Float>(sin(yaw), -cos(yaw))
                    if let prev = prevCanon {
                        let delta = KelpOceanField.wrapDelta3D(from: prev, to: cur)
                        let ds = simd_length(delta)
                        XCTAssertLessThan(ds, 1.8, "Squid analytic jet surge must remain continuous without velocity snaps (ds=\(ds))")
                        let forwardStep = simd_dot(SIMD2<Float>(delta.x, delta.z), fwdXZ)
                        XCTAssertGreaterThan(forwardStep, 0.01, "Squid jet surge must always advance forward (got \(forwardStep))")
                    }
                    prevCanon = cur
                }
            }
        }

        // 6. Pelagic loop turn-roll sign must bank INTO the turn (`sign(roll) == sign(dyaw)`)!
        if let whale = pop.whales.first {
            let wPop = KelpFaunaPopulation(whales: [whale], sharks: [], fishSchools: [], octopuses: [], squidShoals: [])
            let wCam = SIMD3<Float>(whale.centerXZ.x, whale.baseY, whale.centerXZ.y)
            _ = KelpFaunaSimulator.evaluate(field: field, population: wPop, densities: fullDens, visualTime: 4.0, camPos: wCam, mantaPos: SIMD3<Float>(1200, -24, 1200), into: &scratchA)
            _ = KelpFaunaSimulator.evaluate(field: field, population: wPop, densities: fullDens, visualTime: 5.0, camPos: wCam, mantaPos: SIMD3<Float>(1200, -24, 1200), into: &scratchB)
            if let a = scratchA.first, let b = scratchB.first {
                var dyaw = (b.orientAndPhase.x - a.orientAndPhase.x).truncatingRemainder(dividingBy: .pi * 2.0)
                if dyaw > .pi { dyaw -= .pi * 2.0 }
                if dyaw < -.pi { dyaw += .pi * 2.0 }
                XCTAssertGreaterThan(dyaw * a.orientAndPhase.z, 0.0, "Pelagic loop roll must bank into the turn (dyaw=\(dyaw), roll=\(a.orientAndPhase.z))")
            }
        }

        // 7. Shark avoidance yaw & roll continuity across longitudinal axis (dy = 0 AND dy = ±pi)!
        if let shark = pop.sharks.first {
            let sPop = KelpFaunaPopulation(whales: [], sharks: [shark], fishSchools: [], octopuses: [], squidShoals: [])
            let farCam = SIMD3<Float>(shark.centerXZ.x, shark.baseY, shark.centerXZ.y)
            _ = KelpFaunaSimulator.evaluate(field: field, population: sPop, densities: fullDens, visualTime: 1.0, camPos: farCam, mantaPos: SIMD3<Float>(1200, -24, 1200), into: &scratchA)
            if let baseShark = scratchA.first {
                let sPos = SIMD3<Float>(baseShark.extraAndCanonXZ.z, baseShark.posAndScale.y, baseShark.extraAndCanonXZ.w)
                let sYaw = baseShark.orientAndPhase.x
                let sFwd = SIMD3<Float>(sin(sYaw), 0, -cos(sYaw))
                let sRight = SIMD3<Float>(cos(sYaw), 0, sin(sYaw))
                for alongSign: Float in [-1.0, 1.0] {
                    let mL = KelpOceanField.wrapPosition(sPos + sFwd * (alongSign * 4.0) - sRight * 0.01)
                    let mR = KelpOceanField.wrapPosition(sPos + sFwd * (alongSign * 4.0) + sRight * 0.01)
                    _ = KelpFaunaSimulator.evaluate(field: field, population: sPop, densities: fullDens, visualTime: 1.0, camPos: sPos, mantaPos: mL, into: &scratchA)
                    _ = KelpFaunaSimulator.evaluate(field: field, population: sPop, densities: fullDens, visualTime: 1.0, camPos: sPos, mantaPos: mR, into: &scratchB)
                    if let a = scratchA.first, let b = scratchB.first {
                        var dYaw = abs(b.orientAndPhase.x - a.orientAndPhase.x)
                        if dYaw > .pi { dYaw = .pi * 2.0 - dYaw }
                        let dRoll = abs(b.orientAndPhase.z - a.orientAndPhase.z)
                        XCTAssertLessThan(dYaw, 0.05, "Shark avoidance yaw must stay continuous across longitudinal axis (dYaw=\(dYaw))")
                        XCTAssertLessThan(dRoll, 0.05, "Shark avoidance roll must stay continuous across longitudinal axis (dRoll=\(dRoll))")
                    }
                }
            }
        }
    }

    func testKelpFaunaDensityPersistenceHermetic() throws {
        let suiteName = "com.ride.tests.kelpFauna.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-fauna-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let engineA = RideEngine(
            loadPersistedCustomJersey: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir,
            audioCueHandler: { _ in }
        )
        defer { engineA.freeze() }

        // Default Balanced = 0.60 for all 5 marine species
        for sp in KelpFaunaSpecies.allCases {
            XCTAssertEqual(engineA.kelpFaunaDensities[sp], 0.60, accuracy: 1e-6)
        }

        // Mutate marine densities without affecting land wildlife densities!
        let landBefore = engineA.wildlifeDensities
        engineA.kelpFaunaDensities[.whale] = 1.0
        engineA.kelpFaunaDensities[.shark] = 0.25
        engineA.kelpFaunaDensities[.octopus] = 0.0
        XCTAssertEqual(engineA.wildlifeDensities, landBefore)

        // Reload in a fresh RideEngine instance and verify exact persistence
        let engineB = RideEngine(
            loadPersistedCustomJersey: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir,
            audioCueHandler: { _ in }
        )
        defer { engineB.freeze() }
        XCTAssertEqual(engineB.kelpFaunaDensities[.whale], 1.0, accuracy: 1e-6)
        XCTAssertEqual(engineB.kelpFaunaDensities[.shark], 0.25, accuracy: 1e-6)
        XCTAssertEqual(engineB.kelpFaunaDensities[.octopus], 0.0, accuracy: 1e-6)
        XCTAssertEqual(engineB.kelpFaunaDensities[.fishSchool], 0.60, accuracy: 1e-6)
        XCTAssertEqual(engineB.kelpFaunaDensities[.squid], 0.60, accuracy: 1e-6)
    }

    func testMarineFaunaMetalRenderSnapshotsAndMaskIntegrity() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = KelpOceanField.generate(for: course)
        let sample = course.sample(atDistance: 40.0)

        var ctrl = KelpSwimController()
        ctrl.reset(field: field, startXZ: SIMD2<Float>(0, -48.0), headingRadians: 0.0, initialY: -20.0)

        func render(densities: KelpFaunaDensitySettings, enableTAA: Bool) throws -> NSImage {
            let snap = RideRenderSnapshot(
                elapsed: 60.0, distance: sample.distance, physicalElevation: sample.physicalElevation,
                grade: sample.grade, speedMS: 9.5, targetWatts: 220, actualWatts: 220, ftp: 260, cadenceRPM: 88,
                zone: sample.zone, style: .kelpWorld, isPaused: false, visualTime: 6.0,
                renderPerformance: .high, kelpSwim: ctrl.makeRenderState(), kelpFaunaDensities: densities
            )
            return try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 480, height: 270, enableTAA: enableTAA))
        }

        let imgOff = try render(densities: .uniform(0.0), enableTAA: false)
        let imgOn = try render(densities: .uniform(1.0), enableTAA: false)
        let masks = try XCTUnwrap(renderer.inspectLastCompositeMasks())
        XCTAssertEqual(masks.nanOrInfCount, 0)
        XCTAssertGreaterThan(masks.riderCorePixels, 40)
        XCTAssertEqual(masks.waterPixels, 0)

        // Active marine fauna must visibly render in the opening vista (hero fish schools / whale / octopus)
        let diff = try XCTUnwrap(meanAbsDiff(imgOff, imgOn))
        XCTAssertGreaterThan(diff, 0.02, "Enabling marine fauna must visibly populate the Kelp World frame (diff=\(diff))")

        // TAA multi-frame pass with active fauna stays NaN-free
        _ = try render(densities: .uniform(1.0), enableTAA: true)
        XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0)
    }

    private func meanAbsDiff(_ a: NSImage, _ b: NSImage) -> Double? {
        guard let tA = a.tiffRepresentation, let rA = NSBitmapImageRep(data: tA),
              let tB = b.tiffRepresentation, let rB = NSBitmapImageRep(data: tB),
              rA.pixelsWide == rB.pixelsWide, rA.pixelsHigh == rB.pixelsHigh else { return nil }
        var sum = 0.0, n = 0.0
        for y in 0..<rA.pixelsHigh {
            for x in 0..<rA.pixelsWide {
                guard let cA = rA.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      let cB = rB.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                sum += (abs(Double(cA.redComponent - cB.redComponent))
                      + abs(Double(cA.greenComponent - cB.greenComponent))
                      + abs(Double(cA.blueComponent - cB.blueComponent))) * 255.0 / 3.0
                n += 1.0
            }
        }
        return n > 0 ? sum / n : nil
    }
}
