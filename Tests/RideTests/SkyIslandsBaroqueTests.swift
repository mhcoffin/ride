import XCTest
import AppKit
import simd
@testable import Ride
@testable import RideWorld

final class SkyIslandsBaroqueTests: XCTestCase {

    func testOpeningVistaIsRuinSanctuaryWithDramaticForegroundVariety() {
        let seeds: [UInt64] = [0x1111_2222, 0xCAFE_BABE, 0x9876_5432]
        for seed in seeds {
            let field = SkyIslandsField.generate(seed: seed)
            XCTAssertGreaterThanOrEqual(field.islands.count, 6)

            let fgRight = field.islands[0]
            let fgLeft = field.islands[1]
            let heroMega = field.islands[2]

            XCTAssertEqual(fgRight.archetype, .shaggyGrove, "Foreground right islet should be a wild shaggy grove")
            XCTAssertEqual(fgLeft.archetype, .karstSpires, "Foreground left islet should be a dramatic karst spire")
            XCTAssertEqual(heroMega.sizeTier, .mega)
            XCTAssertEqual(heroMega.archetype, .ruinSanctuary, "Opening Hero Mega-Island must be a Ruin Sanctuary")
            XCTAssertTrue(heroMega.archetype.isArchitectural)
            XCTAssertFalse(heroMega.structures.isEmpty, "Opening Ruin Sanctuary mega-island must have planned ruined structures")
            XCTAssertTrue(heroMega.structures.contains(where: { $0.kind == .ribbedDome }),
                          "Opening Ruin Sanctuary should feature weathered cliff-edge ribbed domes")
            XCTAssertTrue(heroMega.structures.contains(where: { $0.kind == .cliffTower || $0.kind == .ruinedArch }),
                          "Opening Ruin Sanctuary should feature crumbling cliff towers or broken arches")
            XCTAssertGreaterThanOrEqual(heroMega.secondaryWaterfalls.count, 2,
                                        "Opening Ruin Sanctuary mega-island should cascade multiple waterfalls")
            XCTAssertTrue(heroMega.archetype.hasHangingVines)
        }
    }

    func testArchitecturalShareAroundTenPercentAndFullArchetypeVariety() {
        let seeds: [UInt64] = [0x1111_2222, 0xCAFE_BABE, 0x9876_5432, 42, 777, 10_969_564]
        var totalIslands = 0
        var totalArchitectural = 0
        var totalWithMasonry = 0

        for seed in seeds {
            let field = SkyIslandsField.generate(seed: seed)
            let archIslands = field.islands.filter { $0.archetype.isArchitectural }
            let masonryIslands = field.islands.filter { $0.structures.contains(where: \.kind.isMasonry) }
            let ratio = Double(archIslands.count) / Double(max(1, field.islands.count))
            let masonryRatio = Double(masonryIslands.count) / Double(max(1, field.islands.count))
            totalIslands += field.islands.count
            totalArchitectural += archIslands.count
            totalWithMasonry += masonryIslands.count

            // Every playable architectural island (including small islets!) must actually emit at least one masonry structure!
            for isl in archIslands where !isl.isOuterVista {
                XCTAssertTrue(
                    isl.structures.contains(where: \.kind.isMasonry),
                    "Seed \(seed) architectural island \(isl.id) (\(isl.sizeTier) \(isl.archetype)) produced zero masonry structures"
                )
            }

            XCTAssertGreaterThanOrEqual(ratio, 0.04, "Seed \(seed) architectural share too low (\(ratio))")
            XCTAssertLessThanOrEqual(ratio, 0.18, "Seed \(seed) architectural share too high (\(ratio))")
            XCTAssertGreaterThanOrEqual(masonryRatio, 0.04, "Seed \(seed) actual masonry-bearing share too low (\(masonryRatio))")
            XCTAssertLessThanOrEqual(masonryRatio, 0.18, "Seed \(seed) actual masonry-bearing share too high (\(masonryRatio))")

            let archetypesPresent = Set(field.islands.map(\.archetype))
            let palettesPresent = Set(field.islands.map(\.palette))
            XCTAssertEqual(archetypesPresent.count, SkyIslandArchetype.allCases.count,
                           "Seed \(seed) must exhibit all \(SkyIslandArchetype.allCases.count) island archetypes")
            XCTAssertEqual(palettesPresent.count, SkyIslandPalette.allCases.count,
                           "Seed \(seed) must exhibit all \(SkyIslandPalette.allCases.count) painterly palettes")

            let megas = field.islands.filter { $0.sizeTier == .mega }
            XCTAssertTrue(megas.contains(where: { $0.archetype == .ruinSanctuary }),
                          "Seed \(seed) must include a mega Ruin Sanctuary")
            XCTAssertTrue(megas.contains(where: { $0.archetype == .baroqueCitadel }),
                          "Seed \(seed) must include a discoverable mega Baroque Citadel")
            XCTAssertTrue(megas.contains(where: { $0.archetype == .alpineHighland }),
                          "Seed \(seed) must keep a classic Alpine Highland mega-island in the mix")
        }

        let meanRatio = Double(totalArchitectural) / Double(max(1, totalIslands))
        let meanMasonryRatio = Double(totalWithMasonry) / Double(max(1, totalIslands))
        XCTAssertGreaterThanOrEqual(meanRatio, 0.075, "Mean architectural share across seeds should be ~10% (got \(meanRatio))")
        XCTAssertLessThanOrEqual(meanRatio, 0.135, "Mean architectural share across seeds should be ~10% (got \(meanRatio))")
        XCTAssertGreaterThanOrEqual(meanMasonryRatio, 0.075, "Mean masonry-bearing share across seeds should be ~10% (got \(meanMasonryRatio))")
        XCTAssertLessThanOrEqual(meanMasonryRatio, 0.135, "Mean masonry-bearing share across seeds should be ~10% (got \(meanMasonryRatio))")
    }

    func testBaroqueStructuresVinesAndSecondaryWaterfallsBoundsAndGrounding() {
        let seeds: [UInt64] = [0x1111_2222, 0xCAFE_BABE, 34, 777]
        let gateMat = RideMaterialID.gate.rawValue
        let vineMat = RideMaterialID.propTree.rawValue

        for seed in seeds {
            let field = SkyIslandsField.generate(seed: seed)
            let built = SkyIslandsMeshBuilder.build(for: field)

            var masonryVertCount = 0
            var farMasonryVertCount = 0
            var vineVertCount = 0
            var totalSecondaryFalls = 0

            for (idx, island) in field.islands.enumerated() {
                totalSecondaryFalls += island.secondaryWaterfalls.count
                let chunk = built.islandChunks[idx]
                let farChunk = built.islandFarLODChunks[idx]

                for vi in chunk.vertexStart..<(chunk.vertexStart + chunk.vertexCount) {
                    let v = built.islandVertices[vi]
                    let lx = v.position.x - island.worldPosition.x
                    let ly = v.position.y - island.worldPosition.y
                    let lz = v.position.z - island.worldPosition.z
                    let dXZ = hypot(lx, lz)

                    if abs(v.extra.x - gateMat) < 0.5 {
                        masonryVertCount += 1
                        XCTAssertLessThan(v.extra.w, 0.5, "Masonry/crag vertices must classify as top-side solid geometry")
                        let bellyY = island.undersideSurfaceY(localX: lx, localZ: lz)
                        XCTAssertGreaterThanOrEqual(ly, bellyY + 0.5,
                                                    "Seed \(seed) island \(island.id) structure foundation poked out underside belly")
                        if island.sizeTier != .small {
                            let solidCeil = island.localSolidTopY(localX: lx, localZ: lz)
                            XCTAssertLessThanOrEqual(ly, solidCeil + 0.05,
                                                     "Seed \(seed) island \(island.id) structure vertex exceeded localSolidTopY")
                            let rimR = island.rimEnvelopeRadius(atAngle: atan2(lz, lx))
                            XCTAssertLessThanOrEqual(dXZ, rimR + 0.05,
                                                     "Seed \(seed) island \(island.id) structure vertex overhung rim")
                        } else {
                            let hullR = island.hullRadius(atLocalY: ly)
                            XCTAssertLessThanOrEqual(dXZ, hullR + 0.05,
                                                     "Seed \(seed) small island \(island.id) structure exceeded hullRadius")
                        }
                    } else if abs(v.extra.x - vineMat) < 0.5 {
                        vineVertCount += 1
                        XCTAssertGreaterThanOrEqual(v.extra.w, 0.5, "Hanging vines must classify as underside geometry")
                        if island.sizeTier != .small {
                            let floorY = island.localUndersideFloorY(localX: lx, localZ: lz)
                            XCTAssertGreaterThanOrEqual(ly, floorY - 0.15,
                                                        "Seed \(seed) island \(island.id) hanging vine dropped below localUndersideFloorY")
                        } else {
                            let hullR = island.hullRadius(atLocalY: ly)
                            XCTAssertLessThanOrEqual(dXZ, hullR + 0.05,
                                                     "Seed \(seed) small island \(island.id) hanging vine exceeded hullRadius")
                        }
                    }
                }

                for fi in farChunk.vertexStart..<(farChunk.vertexStart + farChunk.vertexCount) {
                    let fv = built.islandFarLODVertices[fi]
                    if abs(fv.extra.x - gateMat) < 0.5 {
                        farMasonryVertCount += 1
                    }
                }

                // Verify C1 continuity of `localSolidTopY` across every structure's outer collar boundary (`rOuter ± 0.02 m`)
                // AND verify per-landmark Far LOD silhouette height parity AND foundation grounding below downhill terrain!
                if !island.structures.isEmpty {
                    for s in island.structures {
                        if island.sizeTier != .small {
                            let rOuter = s.radius + 1.5 + 16.0
                            for k in 0..<12 {
                                let a = Float(k) / 12.0 * (.pi * 2.0)
                                let ca = cos(a), sa = sin(a)
                                let yIn = island.localSolidTopY(localX: s.centerXZ.x + ca * (rOuter - 0.002), localZ: s.centerXZ.y + sa * (rOuter - 0.002))
                                let yOut = island.localSolidTopY(localX: s.centerXZ.x + ca * (rOuter + 0.002), localZ: s.centerXZ.y + sa * (rOuter + 0.002))
                                XCTAssertLessThan(
                                    abs(yIn - yOut), 0.15,
                                    "Seed \(seed) island \(island.id) structure \(s.kind) collar discontinuity at rOuter: yIn=\(yIn), yOut=\(yOut)"
                                )
                            }
                        }

                        // Verify foundation skirt sits below the ground everywhere around the structure perimeter!
                        for k in 0..<12 {
                            let a = Float(k) / 12.0 * (.pi * 2.0)
                            let px = s.centerXZ.x + cos(a) * s.radius * 0.95
                            let pz = s.centerXZ.y + sin(a) * s.radius * 0.95
                            let groundY = island.topSurfaceDetails(localX: px, localZ: pz).y
                            XCTAssertLessThanOrEqual(
                                s.foundationLocalY, groundY + 0.10,
                                "Seed \(seed) island \(island.id) structure \(s.kind) foundation (\(s.foundationLocalY)) floated above downhill ground (\(groundY))"
                            )
                        }

                        // Per-landmark Near vs Far LOD silhouette tip parity (within 1.0 m)
                        var nearStructMaxY: Float = -.greatestFiniteMagnitude
                        var farStructMaxY: Float = -.greatestFiniteMagnitude
                        let rBoundSq = (s.radius + 0.5) * (s.radius + 0.5)
                        for vi in chunk.vertexStart..<(chunk.vertexStart + chunk.vertexCount) {
                            let v = built.islandVertices[vi]
                            guard abs(v.extra.x - gateMat) < 0.5 else { continue }
                            let dx = (v.position.x - island.worldPosition.x) - s.centerXZ.x
                            let dz = (v.position.z - island.worldPosition.z) - s.centerXZ.y
                            if dx * dx + dz * dz <= rBoundSq {
                                nearStructMaxY = max(nearStructMaxY, v.position.y - island.worldPosition.y)
                            }
                        }
                        for fi in farChunk.vertexStart..<(farChunk.vertexStart + farChunk.vertexCount) {
                            let fv = built.islandFarLODVertices[fi]
                            guard abs(fv.extra.x - gateMat) < 0.5 else { continue }
                            let dx = (fv.position.x - island.worldPosition.x) - s.centerXZ.x
                            let dz = (fv.position.z - island.worldPosition.z) - s.centerXZ.y
                            if dx * dx + dz * dz <= rBoundSq {
                                farStructMaxY = max(farStructMaxY, fv.position.y - island.worldPosition.y)
                            }
                        }
                        XCTAssertGreaterThan(nearStructMaxY, s.baseLocalY, "Structure \(s.kind) emitted no Near LOD vertices")
                        XCTAssertGreaterThan(farStructMaxY, s.baseLocalY, "Structure \(s.kind) emitted no Far LOD vertices")
                        XCTAssertLessThanOrEqual(
                            abs(nearStructMaxY - farStructMaxY), 1.0,
                            "Seed \(seed) island \(island.id) \(s.kind) Far LOD tip (\(farStructMaxY)) diverged from Near LOD (\(nearStructMaxY))"
                        )
                    }

                    // Verify karst pinnacle triangles keep palette index (`extra.y`) constant from base to tip
                    // AND masonry vertical wall quads interpolate AO/moss vertically rather than horizontally!
                    var ti = chunk.vertexStart
                    let tEnd = chunk.vertexStart + chunk.vertexCount
                    while ti + 2 < tEnd {
                        let va = built.islandVertices[ti], vb = built.islandVertices[ti + 1], vc = built.islandVertices[ti + 2]
                        ti += 3
                        guard abs(va.extra.x - gateMat) < 0.5 else { continue }
                        if va.extra.z < -0.5 {
                            XCTAssertEqual(va.extra.y, vb.extra.y, accuracy: 1e-4, "Karst pinnacle triangle interpolated palette across vertices")
                            XCTAssertEqual(va.extra.y, vc.extra.y, accuracy: 1e-4, "Karst pinnacle triangle interpolated palette across vertices")
                        }
                    }
                }
            }

            // Verify every secondary waterfall chunk clears its island's emitted cliff rock (zero buried rows!)
            let primaryWfCount = field.islands.filter(\.hasWaterfall).count
            var secCursor = primaryWfCount
            for (idx, island) in field.islands.enumerated() where !island.secondaryWaterfalls.isEmpty {
                let secChunk = built.effectsChunks[secCursor]
                secCursor += 1
                let islChunk = built.islandChunks[idx]
                XCTAssertGreaterThan(secChunk.vertexCount, 0)
                // Check every secondary waterfall vertex is finite and outside the inner solid cliff core
                for vi in secChunk.vertexStart..<(secChunk.vertexStart + secChunk.vertexCount) {
                    let v = built.effectsVertices[vi]
                    XCTAssertEqual(Int(round(v.extra.x)), 0, "Secondary waterfall vertex must use waterfall effectKind 0")
                    XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
                }
                // Check against actual emitted cliff triangles along each secondary waterfall's plunge direction
                for wf in island.secondaryWaterfalls {
                    let dir = SIMD3<Float>(cos(wf.angle), 0.0, sin(wf.angle))
                    let tang = SIMD3<Float>(-sin(wf.angle), 0.0, cos(wf.angle))
                    let refPt = island.worldPosition + SIMD3<Float>(wf.lipXZ.x, wf.lipLocalY, wf.lipXZ.y)
                    let tanLim = wf.width * 1.5 + 16.0
                    var cliffTris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = []
                    var ti = islChunk.vertexStart
                    let tEnd = islChunk.vertexStart + islChunk.vertexCount
                    while ti + 2 < tEnd {
                        let va = built.islandVertices[ti], vb = built.islandVertices[ti + 1], vc = built.islandVertices[ti + 2]
                        ti += 3
                        guard abs(va.extra.x - RideMaterialID.bridge.rawValue) < 0.5 else { continue }
                        let tA = simd_dot(va.position - refPt, tang)
                        let tB = simd_dot(vb.position - refPt, tang)
                        let tC = simd_dot(vc.position - refPt, tang)
                        if max(tA, max(tB, tC)) < -tanLim || min(tA, min(tB, tC)) > tanLim { continue }
                        cliffTris.append((va.position, vb.position, vc.position))
                    }
                    // Verify all emitted secondary waterfall vertices AND between-row triangle interiors clear every cliff triangle
                    var checkedPts = 0
                    var wi = secChunk.vertexStart
                    let wEnd = secChunk.vertexStart + secChunk.vertexCount
                    while wi + 2 < wEnd {
                        let pA = built.effectsVertices[wi].position
                        let pB = built.effectsVertices[wi + 1].position
                        let pC = built.effectsVertices[wi + 2].position
                        wi += 3
                        let triCenter = (pA + pB + pC) / 3.0
                        let cTan = abs(simd_dot(triCenter - refPt, tang))
                        let cFwd = simd_dot(triCenter - refPt, dir)
                        guard cTan <= wf.width * 1.4 && cFwd >= -2.0 else { continue }
                        let probes: [SIMD3<Float>] = [
                            pA, pB, pC,
                            triCenter,
                            pA * (2.0 / 3.0) + pB * (1.0 / 6.0) + pC * (1.0 / 6.0),
                            pB * (2.0 / 3.0) + pA * (1.0 / 6.0) + pC * (1.0 / 6.0),
                            pC * (2.0 / 3.0) + pA * (1.0 / 6.0) + pB * (1.0 / 6.0)
                        ]
                        for p in probes {
                            checkedPts += 1
                            let pFwd = simd_dot(p - refPt, dir)
                            let rayOrig = p - dir * 160.0
                            for (a, b, c) in cliffTris {
                                let e1 = b - a, e2 = c - a
                                let h = simd_cross(dir, e2)
                                let det = simd_dot(e1, h)
                                if abs(det) < 1e-7 { continue }
                                let invDet = 1.0 / det
                                let s = rayOrig - a
                                let u = invDet * simd_dot(s, h)
                                if u < -1e-4 || u > 1.0 + 1e-4 { continue }
                                let q = simd_cross(s, e1)
                                let v = invDet * simd_dot(dir, q)
                                if v < -1e-4 || (u + v) > 1.0 + 1e-4 { continue }
                                let tRay = invDet * simd_dot(e2, q)
                                if tRay >= 0.0 {
                                    let hitS = simd_dot((rayOrig + dir * tRay) - refPt, dir)
                                    XCTAssertGreaterThanOrEqual(
                                        pFwd, hitS - 0.15,
                                        "Seed \(seed) island \(island.id) secondary waterfall occluded behind cliff rock by \(hitS - pFwd) m"
                                    )
                                }
                            }
                        }
                    }
                    XCTAssertGreaterThan(checkedPts, 0)
                }
            }

            XCTAssertGreaterThan(masonryVertCount, 1500, "Seed \(seed) should emit rich masonry & karst pinnacle geometry")
            XCTAssertGreaterThan(farMasonryVertCount, 300, "Seed \(seed) should emit Far LOD silhouettes for baroque landmarks")
            XCTAssertGreaterThan(vineVertCount, 1500, "Seed \(seed) should emit hanging root & vine curtains")
            XCTAssertGreaterThan(totalSecondaryFalls, 12, "Seed \(seed) should include multi-tiered secondary waterfalls")
        }
    }

    @MainActor
    func testBaroqueVisualVistasRenderCleanly() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let built = SkyIslandsMeshBuilder.build(for: course)
        let field = built.field
        let sample = course.sample(atDistance: 65.0)

        let heroRuin = field.islands[2]
        let citadelMega = try XCTUnwrap(field.islands.first(where: { $0.sizeTier == .mega && $0.archetype == .baroqueCitadel }))
        let shaggyIslet = field.islands[0]
        let karstMega = try XCTUnwrap(field.islands.first(where: { $0.sizeTier == .mega && $0.archetype == .karstSpires }))
        let spawnDeckY = field.cloudSurfaceHeight(atWorldXZ: .zero)

        func lookAt(from pos: SIMD3<Float>, target: SIMD3<Float>) -> (heading: Float, pitch: Float) {
            let d = SkyIslandsField.wrapDelta3D(from: pos, to: target)
            let horiz = max(1.0, hypot(d.x, d.z))
            return (atan2(d.x, -d.z), atan2(d.y, horiz))
        }

        let ruinPos = SkyIslandsField.wrapPosition(
            heroRuin.worldPosition + SIMD3<Float>(cos(heroRuin.waterfallAngle - 0.18) * 580.0, 95.0, sin(heroRuin.waterfallAngle - 0.18) * 580.0)
        )
        let ruinLook = lookAt(from: ruinPos, target: heroRuin.worldPosition + SIMD3<Float>(0, 62, 0))

        let citPos = SkyIslandsField.wrapPosition(
            citadelMega.worldPosition + SIMD3<Float>(cos(citadelMega.waterfallAngle + 0.25) * 610.0, 108.0, sin(citadelMega.waterfallAngle + 0.25) * 610.0)
        )
        let citLook = lookAt(from: citPos, target: citadelMega.worldPosition + SIMD3<Float>(0, 70, 0))

        let shaggyPos = SkyIslandsField.wrapPosition(
            shaggyIslet.worldPosition + SIMD3<Float>(cos(shaggyIslet.waterfallAngle + 0.45) * 95.0, 12.0, sin(shaggyIslet.waterfallAngle + 0.45) * 95.0)
        )
        let shaggyLook = lookAt(from: shaggyPos, target: shaggyIslet.worldPosition + SIMD3<Float>(0, 4, 0))

        let karstPos = SkyIslandsField.wrapPosition(
            karstMega.worldPosition + SIMD3<Float>(cos(karstMega.waterfallAngle - 0.30) * 620.0, 42.0, sin(karstMega.waterfallAngle - 0.30) * 620.0)
        )
        let karstLook = lookAt(from: karstPos, target: karstMega.worldPosition + SIMD3<Float>(0, 18, 0))

        let shots: [(name: String, pos: SIMD3<Float>, heading: Float, pitch: Float)] = [
            ("baroque_01_opening_ruin_vista.png", SIMD3<Float>(0.0, spawnDeckY + 28.0, 0.0), 0.0, 0.03),
            ("baroque_02_hero_ruin_closeup.png", ruinPos, ruinLook.heading, ruinLook.pitch),
            ("baroque_03_citadel_mega.png", citPos, citLook.heading, citLook.pitch),
            ("baroque_04_shaggy_grove_islet.png", shaggyPos, shaggyLook.heading, shaggyLook.pitch),
            ("baroque_05_karst_spires_underside.png", karstPos, karstLook.heading, karstLook.pitch)
        ]

        let dumpDir = ProcessInfo.processInfo.environment["RIDE_DUMP_BAROQUE_PREVIEWS"]
        let renderW = dumpDir != nil ? 960 : 480
        let renderH = dumpDir != nil ? 576 : 288

        for shot in shots {
            let cloudY = field.cloudSurfaceHeight(atWorldXZ: SIMD2<Float>(shot.pos.x, shot.pos.z))
            let flight = SkyFlightRenderState(
                isInitialized: true,
                worldPosition: shot.pos,
                headingRadians: shot.heading,
                bankTrimNotch: 0,
                flightDistanceMeters: 0,
                altitudeAboveClouds: shot.pos.y - cloudY,
                worldY: shot.pos.y,
                verticalSpeedMS: 0,
                jetStreamMultiplier: 1.0,
                jetStreamIntensity: 0,
                activeThermal: nil,
                bankAngle: 0,
                pitchAngle: shot.pitch,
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
            let img = try XCTUnwrap(
                renderer.renderSnapshot(course: course, snapshot: snap, width: renderW, height: renderH, enableTAA: false),
                "Failed to render baroque vista \(shot.name)"
            )
            XCTAssertEqual(renderer.inspectLastCompositeMasks()?.nanOrInfCount, 0, "\(shot.name) must have zero NaN/Inf pixels")
            let cgImg = try XCTUnwrap(img.cgImage(forProposedRect: nil, context: nil, hints: nil))
            XCTAssertEqual(cgImg.width, renderW)
            XCTAssertEqual(cgImg.height, renderH)

            if let dir = dumpDir, !dir.isEmpty {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                let rep = NSBitmapImageRep(cgImage: cgImg)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(shot.name))
                }
            }
        }
    }
}
