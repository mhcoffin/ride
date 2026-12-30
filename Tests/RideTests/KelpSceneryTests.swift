import XCTest
import AppKit
import simd
@testable import Ride
@testable import RideWorld
@testable import RideKelpWorld

@MainActor
final class KelpSceneryTests: XCTestCase {
    func testRichSceneryArchetypesMidBasinCoverageAndAbundantWildlife() throws {
        let field = KelpOceanField(seed: 0xCAFE_BABE)
        let flora = KelpFloraMeshBuilder.build(for: field)

        // All 11 underwater flora & reef archetypes must have populated canonical geometry
        for arch in KelpFloraArchetype.allCases {
            let range = try XCTUnwrap(flora.archetypeRanges[arch], "Missing geometry range for \(arch)")
            XCTAssertGreaterThan(range.vertexCount, 120, "Archetype \(arch) should have rich sculpted geometry")
        }

        // Lush kelp columns, coral bommies, seagrass meadows & anemones must densely populate mid-basin chunks
        var counts: [KelpFloraArchetype: Int] = [:]
        var populatedChunks = 0
        for slices in flora.chunkSlices {
            var chunkTotal = 0
            for slice in slices {
                counts[slice.archetype, default: 0] += slice.instanceCount
                chunkTotal += slice.instanceCount
            }
            if chunkTotal >= 20 { populatedChunks += 1 }
        }
        XCTAssertGreaterThan(flora.instances.count, 10_000, "Basin-wide reef & kelp flora should richly dress the ocean floor")
        XCTAssertGreaterThan(populatedChunks, 160, "Majority of 256 ocean chunks should contain rich diving scenery")
        XCTAssertGreaterThan(counts[.reefBommie] ?? 0, 700)
        XCTAssertGreaterThan(counts[.seagrassMeadow] ?? 0, 1800)
        XCTAssertGreaterThan(counts[.anemoneCluster] ?? 0, 800)
        XCTAssertGreaterThan(counts[.tableCoral] ?? 0, 800)
        XCTAssertGreaterThan(counts[.staghornCoral] ?? 0, 800)

        // Abundant wildlife distributed across the 3200x3200 m basin even at default 0.60 Balanced density
        let pop = KelpFaunaSimulator.generatePopulation(for: field)
        XCTAssertGreaterThanOrEqual(pop.fishSchools.count, 1450, "Ocean should host abundant vibrant reef & kelp fish schools")
        XCTAssertGreaterThanOrEqual(pop.sharks.count, 100)
        XCTAssertGreaterThanOrEqual(pop.whales.count, 20)
        XCTAssertGreaterThanOrEqual(pop.octopuses.count, 90)
        XCTAssertGreaterThanOrEqual(pop.squidShoals.count, 60)

        // Verify coprime-interleaved fish school prefix covers all 4 quadrants richly at default 60% density!
        let activeSchools = Int((Double(pop.fishSchools.count) * 0.60).rounded())
        var quadCounts = [0, 0, 0, 0]
        for idx in 0..<min(activeSchools, pop.fishSchools.count) {
            let c = pop.fishSchools[idx].centerXZ
            let q = (c.x >= 0 ? 1 : 0) + (c.y >= 0 ? 2 : 0)
            quadCounts[q] += 1
        }
        for q in 0..<4 {
            XCTAssertGreaterThanOrEqual(quadCounts[q], 180, "Quadrant \(q) must stay densely populated with fish schools at default 60% density")
        }

        // Verify cruising random mid-basin positions at default 60% density consistently sees abundant nearby schools!
        var fishScratch: [KelpFaunaInstance] = []
        let probeSpots: [SIMD3<Float>] = [
            SIMD3<Float>(0, -22, -60),
            SIMD3<Float>(480, -20, -420),
            SIMD3<Float>(-620, -24, 510),
            SIMD3<Float>(740, -22, 680)
        ]
        var totalNearbyFish = 0
        for spot in probeSpots {
            let slices = KelpFaunaSimulator.evaluate(
                field: field, population: pop, densities: .default,
                visualTime: 8.5, camPos: spot, mantaPos: spot, into: &fishScratch
            )
            let fishCount = slices.first(where: { $0.species == .fishSchool })?.instanceCount ?? 0
            XCTAssertGreaterThanOrEqual(fishCount, 240, "Cruising at \(spot) must see rich nearby schooling fish at default 60% density (got \(fishCount))")
            totalNearbyFish += fishCount
        }
        XCTAssertGreaterThan(totalNearbyFish / probeSpots.count, 400, "Average nearby fish count while cruising should be genuinely abundant")
    }

    func testBenthicBaseGroundingKelpObstacleClearanceAndAnemoneFlexContinuity() throws {
        let field = KelpOceanField(seed: 0xCAFE_BABE)
        let flora = KelpFloraMeshBuilder.build(for: field)

        // 1. Every canonical benthic archetype must extend cleanly below local y = -0.10 (zero open floating bases!)
        let benthicArchetypes: [KelpFloraArchetype] = [
            .tableCoral, .staghornCoral, .brainCoralAndSponge, .seaFan, .tubeWorms, .reefBommie, .seagrassMeadow, .anemoneCluster
        ]
        var localBottomSamples: [KelpFloraArchetype: [SIMD3<Float>]] = [:]
        var localMaxRadius: [KelpFloraArchetype: Float] = [:]
        for arch in KelpFloraArchetype.allCases {
            let range = try XCTUnwrap(flora.archetypeRanges[arch])
            var minY: Float = 1e6
            var maxR: Float = 0.0
            for vi in range.vertexStart..<(range.vertexStart + range.vertexCount) {
                let p = flora.vertices[vi].position
                minY = min(minY, p.y)
                maxR = max(maxR, hypot(p.x, p.z))
            }
            localMaxRadius[arch] = maxR
            if benthicArchetypes.contains(arch) {
                XCTAssertLessThanOrEqual(minY, -0.10, "Canonical \(arch) base must extend below y = -0.10 (got \(minY))")
                // Collect representative bottom-ring vertices (`y <= minY + 0.06`) for world-space seabed grounding checks
                var bottomPts: [SIMD3<Float>] = []
                for vi in range.vertexStart..<(range.vertexStart + range.vertexCount) {
                    let p = flora.vertices[vi].position
                    if p.y <= minY + 0.06 {
                        bottomPts.append(p)
                    }
                }
                localBottomSamples[arch] = bottomPts
            }
        }

        // 2. Anemone pedal-column vertices (`kind == 6, extra.z == 0, y <= 0.65`) must share flex = 0.0 with tentacle roots
        let anemRange = try XCTUnwrap(flora.archetypeRanges[.anemoneCluster])
        for vi in anemRange.vertexStart..<(anemRange.vertexStart + anemRange.vertexCount) {
            let v = flora.vertices[vi]
            if Int(round(v.extra.x)) == 6 && v.extra.z < 0.01 {
                XCTAssertEqual(v.extra.y, 0.0, accuracy: 1e-4, "Anemone pedal column must remain anchored (`extra.y == 0`) to tentacle roots")
            }
        }

        // 3. Verify world-space bottom grounding across ALL benthic instances AND deformed kelp vertex clearance vs arches/chimneys!
        let k0: Float = (.pi * 2.0) / 3200.0
        for slices in flora.chunkSlices {
            for slice in slices {
                let arch = slice.archetype
                let isKelp = (arch == .giantKelpTall || arch == .giantKelpMedium || arch == .bullKelp)
                let kelpRange = try XCTUnwrap(flora.archetypeRanges[arch])
                let bottomPts = localBottomSamples[arch] ?? []

                for idx in slice.instanceStart..<(slice.instanceStart + slice.instanceCount) {
                    let inst = flora.instances[idx]
                    let baseXZ = SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z)
                    let baseY = inst.positionAndScale.y
                    let scale = inst.positionAndScale.w
                    let yaw = inst.params.x
                    let phase = inst.params.z
                    let yScale = inst.params.w > 0.01 ? inst.params.w : scale
                    let cY = cos(yaw), sY = sin(yaw)

                    if !bottomPts.isEmpty {
                        // Sample bottom vertices across the transformed base; every bottom root must sit below or flush with Near-LOD seabed!
                        let step = max(1, bottomPts.count / 12)
                        var i = 0
                        while i < bottomPts.count {
                            let lp = bottomPts[i] * scale
                            let wx = baseXZ.x + lp.x * cY + lp.z * sY
                            let wz = baseXZ.y - lp.x * sY + lp.z * cY
                            let wy = baseY + lp.y
                            let localFloor = field.renderedNearSeabedHeight(atWorldXZ: KelpOceanField.wrapXZ(SIMD2<Float>(wx, wz)))
                            XCTAssertLessThanOrEqual(
                                wy,
                                localFloor + 0.05,
                                "Transformed \(arch) instance \(idx) bottom vertex (\(wy)) floated above Near-LOD seabed (\(localFloor))"
                            )
                            i += step
                        }
                    }

                    if isKelp {
                        // Check transformed + swell-deformed kelp vertices against any nearby arch or chimney!
                        let maxR = (localMaxRadius[arch] ?? 5.5) * scale + 2.2
                        var nearArch: KelpReefArch?
                        for a in field.arches {
                            let rel = KelpOceanField.wrapDeltaXZ(from: a.centerXZ, to: baseXZ)
                            let broad = a.footprintRadius + maxR + 4.0
                            if simd_length_squared(rel) <= broad * broad {
                                nearArch = a
                                break
                            }
                        }
                        if let a = nearArch {
                            let ax = baseXZ.x * k0
                            let az = baseXZ.y * k0
                            for vi in stride(from: kelpRange.vertexStart, to: kelpRange.vertexStart + kelpRange.vertexCount, by: 3) {
                                let v = flora.vertices[vi]
                                let sc = SIMD3<Float>(v.position.x * scale, v.position.y * yScale, v.position.z * scale)
                                let rp = SIMD3<Float>(sc.x * cY + sc.z * sY, sc.y, -sc.x * sY + sc.z * cY)
                                let flex = max(0.0, min(1.0, v.uv.y))
                                let bend = flex * flex
                                let swellX = (sin(ax * 28.0 + az * 19.0 + phase + flex * 2.2) * 1.15
                                    + sin(-ax * 46.0 + az * 31.0 + flex * 4.4) * 0.34) * bend
                                let swellZ = (cos(-ax * 22.0 + az * 34.0 + phase + flex * 1.9) * 0.95
                                    + cos(ax * 38.0 - az * 41.0 + flex * 3.8) * 0.28) * bend
                                let wp = SIMD3<Float>(baseXZ.x + rp.x + swellX, min(-1.2, baseY + rp.y), baseXZ.y + rp.z + swellZ)
                                let clr = a.signedClearanceAndNormal(at: wp)
                                XCTAssertGreaterThanOrEqual(
                                    clr.signedDist,
                                    -0.05,
                                    "Deformed kelp instance \(idx) penetrated arch \(a.id) collision volume by \(-clr.signedDist) m at \(wp)"
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    func testKelpSceneryPreviewVistas() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = KelpOceanField.generate(for: course)
        let sample = course.sample(atDistance: 40.0)
        let cue = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 110.0, distance: sample.distance,
            ergControlMode: .strictERG, effectiveSpeedMS: 9.5, ftp: 260,
            intensityBias: 1.0, isExtendedRide: false
        )

        let dumpDir = ProcessInfo.processInfo.environment["RIDE_DUMP_KELP_PREVIEWS"]
        let renderW = dumpDir != nil ? 1280 : 480
        let renderH = dumpDir != nil ? 720 : 270
        if let dir = dumpDir {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }

        // Find a strong mid-basin coral reef spot and kelp forest spot outside the spawn corridor
        var bestCoralXZ = SIMD2<Float>(0, -190)
        var bestCoralW: Float = 0
        var bestKelpXZ = SIMD2<Float>(400, 400)
        var bestKelpW: Float = 0
        for gz in stride(from: Float(-1200), through: 1200, by: 80) {
            for gx in stride(from: Float(-1200), through: 1200, by: 80) {
                if hypot(gx, gz) < 280 { continue }
                let pt = SIMD2<Float>(gx, gz)
                let w = field.biomeWeights(atWorldXZ: pt)
                if w.coral > bestCoralW {
                    bestCoralW = w.coral
                    bestCoralXZ = pt
                }
                if w.kelp > bestKelpW {
                    bestKelpW = w.kelp
                    bestKelpXZ = pt
                }
            }
        }

        let heroArch = field.arches[0]
        let coralFloorY = field.renderedNearSeabedHeight(atWorldXZ: bestCoralXZ)
        let kelpFloorY = field.renderedNearSeabedHeight(atWorldXZ: bestKelpXZ)

        let shots: [(name: String, xz: SIMD2<Float>, y: Float, heading: Float, pitch: Float)] = [
            ("01_opening_kelp_cathedral.png", SIMD2<Float>(0.0, -24.0), -24.0, 0.0, -0.05),
            ("02_coral_arch_garden.png", SIMD2<Float>(heroArch.centerXZ.x, heroArch.centerXZ.y + 38.0), heroArch.channelFloorY + 8.0, 0.0, -0.06),
            ("03_midbasin_coral_reef_low.png", bestCoralXZ, min(-10.0, coralFloorY + 7.5), 0.3, -0.14),
            ("04_midbasin_kelp_forest.png", bestKelpXZ, min(-14.0, kelpFloorY + 12.0), -0.4, -0.06),
            ("05_seabed_reef_closeup.png", SIMD2<Float>(14.0, -76.0), min(-16.0, field.renderedNearSeabedHeight(atWorldXZ: SIMD2<Float>(14.0, -76.0)) + 6.0), 0.25, -0.18),
        ]

        for shot in shots {
            var ctrl = KelpSwimController()
            ctrl.reset(field: field, startXZ: shot.xz, headingRadians: shot.heading, initialY: shot.y)
            var state = ctrl.makeRenderState()
            state = KelpSwimRenderState(
                isInitialized: state.isInitialized, worldPosition: state.worldPosition,
                headingRadians: state.headingRadians, bankTrimNotch: state.bankTrimNotch,
                swimDistanceMeters: state.swimDistanceMeters, depthMeters: state.depthMeters,
                worldY: state.worldY, verticalSpeedMS: state.verticalSpeedMS,
                currentSpeedMultiplier: state.currentSpeedMultiplier, currentIntensity: state.currentIntensity,
                activeVerticalCurrent: state.activeVerticalCurrent, bankAngle: state.bankAngle,
                pitchAngle: shot.pitch, shearIntensity: state.shearIntensity,
                shearDirection: state.shearDirection, seabedClearanceMeters: state.seabedClearanceMeters
            )
            let snap = RideRenderSnapshot(
                elapsed: 110.0, distance: sample.distance, physicalElevation: sample.physicalElevation,
                grade: sample.grade, speedMS: 9.5, targetWatts: 220, actualWatts: 220, ftp: 260, cadenceRPM: 88,
                zone: .tempo, style: .kelpWorld, isPaused: false, visualTime: 8.5,
                renderPerformance: .high, kelpSwim: state,
                kelpWorkoutCue: cue, kelpFaunaDensities: .default
            )
            let img = try XCTUnwrap(
                renderer.renderSnapshot(course: course, snapshot: snap, width: renderW, height: renderH, enableTAA: true),
                "Shot \(shot.name) must render"
            )
            let masks = try XCTUnwrap(renderer.inspectLastCompositeMasks())
            XCTAssertEqual(masks.nanOrInfCount, 0, "\(shot.name) must have zero NaNs")
            XCTAssertEqual(masks.waterPixels, 0, "\(shot.name) must keep waterPixels == 0 (flora mask < 0.25)")
            XCTAssertGreaterThan(masks.riderCorePixels, 40, "\(shot.name) must preserve manta TAA core mask")
            if let dir = dumpDir,
               let tiff = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(shot.name))
            }
        }

        // Verify anemone tentacle animation continuity across the `2π / 2.3 ≈ 2.7318 s` oscillator wrap!
        let wrapT = (Double.pi * 2.0) / 2.3
        let flora = KelpFloraMeshBuilder.build(for: field)
        if let anemInst = flora.chunkSlices.flatMap({ $0 })
            .first(where: { $0.archetype == .anemoneCluster })
            .map({ flora.instances[$0.instanceStart] }) {
            let anemXZ = SIMD2<Float>(anemInst.positionAndScale.x, anemInst.positionAndScale.z)
            let camXZ = KelpOceanField.wrapXZ(anemXZ + SIMD2<Float>(0.0, 5.5))
            let camY = min(-6.0, anemInst.positionAndScale.y + 3.0)
            func renderAnem(at t: Double) throws -> NSImage {
                var c = KelpSwimController()
                c.reset(field: field, startXZ: camXZ, headingRadians: 0.0, initialY: camY)
                let snap = RideRenderSnapshot(
                    elapsed: 110.0, distance: sample.distance, physicalElevation: sample.physicalElevation,
                    grade: sample.grade, speedMS: 0.0, targetWatts: 220, actualWatts: 220, ftp: 260, cadenceRPM: 88,
                    zone: .tempo, style: .kelpWorld, isPaused: true, visualTime: t,
                    renderPerformance: .high, kelpSwim: c.makeRenderState(),
                    kelpWorkoutCue: cue, kelpFaunaDensities: .uniform(0.0)
                )
                return try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180, enableTAA: false))
            }
            let a0 = try renderAnem(at: wrapT - 0.003)
            let a1 = try renderAnem(at: wrapT - 0.001)
            let a2 = try renderAnem(at: wrapT + 0.001)
            let baseDiff = try XCTUnwrap(meanAbsDiff(a0, a1))
            let crossDiff = try XCTUnwrap(meanAbsDiff(a1, a2))
            XCTAssertLessThan(crossDiff, max(0.08, baseDiff * 3.5), "Anemone sway must stay continuous across t = 2π/2.3 (base=\(baseDiff), cross=\(crossDiff))")
        }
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
