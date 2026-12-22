import Foundation
import simd

/// 3D bounding-sphere vertex slice for frustum & toroidal distance culling of sky islands and atmospheric effects.
public struct SkyMeshChunk: Sendable {
    public let center: SIMD3<Float>
    public let boundingRadius: Float
    public let vertexStart: Int
    public let vertexCount: Int
}

/// Contiguous instance slice inside a shared foliage or wildlife buffer.
public struct SkyInstanceSlice: Sendable {
    public let start: Int
    public let count: Int
}

/// Per-island instance slices into the shared Sky Islands foliage & soaring bird buffers so each island
/// and all of its flora/wildlife share a single toroidal `(shiftX, 0, shiftZ)` translation.
public struct SkyIslandFloraSlices: Sendable {
    public let center: SIMD3<Float>
    public let boundingRadius: Float
    /// Conservative 3D bounding radius around `center` enclosing all soaring bird orbit anchors, radii, vertical bob & wingspan.
    public let birdBoundingRadius: Float
    public let conifer: [SkyInstanceSlice]
    public let broadleaf: [SkyInstanceSlice]
    public let birch: [SkyInstanceSlice]
    public let boulder: SkyInstanceSlice
    public let shrub: SkyInstanceSlice
    public let groundCover: SkyInstanceSlice
    public let fern: SkyInstanceSlice
    public let grass: SkyInstanceSlice
    public let lupine: SkyInstanceSlice
    public let wildflower: SkyInstanceSlice
    public let eagle: SkyInstanceSlice
    public let vulture: SkyInstanceSlice
}

/// Complete Sky Islands world build output (3D toroidal field + near/far LOD island geometry + per-island flora/bird slices + effects).
public struct SkyIslandsCourseBuild {
    public let field: SkyIslandsField
    public let data: NatureCourseData
    public let islandVertices: [RideVertex]
    public let islandChunks: [SkyMeshChunk]
    /// Lightweight distant-silhouette LOD geometry (switched automatically beyond ~2.15–2.25 km surface distance for 3–4 km vistas!).
    public let islandFarLODVertices: [RideVertex]
    public let islandFarLODChunks: [SkyMeshChunk]
    public let effectsVertices: [RideVertex]
    /// Slices inside `effectsVertices` for island alpine tarns, spring ponds & meandering streams (`kind == 6`, rendered before 3D clouds).
    public let islandWaterChunks: [SkyMeshChunk]
    /// Slices inside `effectsVertices` for waterfalls, thermals, and jet streams (`kind == 0..3`, depth-composited with 3D clouds).
    public let effectsChunks: [SkyMeshChunk]
    public let coniferVariantInstances: [[NatureInstance]]
    public let broadleafVariantInstances: [[NatureInstance]]
    public let birchVariantInstances: [[NatureInstance]]
    public let islandFloraSlices: [SkyIslandFloraSlices]
}

/// Builds the open-3D toroidal Sky Islands archipelago: colossal Alpine/Forest mega-islands, medium highland islands,
/// and small satellite islets with multi-peak ridges, carved wooded valleys, multi-keel craggy undersides,
/// alpine tarns/streams, treeline-grounded flora, towering waterfalls, and diegetic atmospheric currents.
public enum SkyIslandsMeshBuilder {

    public static func build(
        for course: Course,
        coniferVariantCount: Int = 3,
        broadleafVariantCount: Int = 2,
        birchVariantCount: Int = 2
    ) -> SkyIslandsCourseBuild {
        let field = SkyIslandsField.generate(for: course)
        return build(
            for: field,
            coniferVariantCount: coniferVariantCount,
            broadleafVariantCount: broadleafVariantCount,
            birchVariantCount: birchVariantCount
        )
    }

    public static func build(
        for field: SkyIslandsField,
        coniferVariantCount: Int = 3,
        broadleafVariantCount: Int = 2,
        birchVariantCount: Int = 2
    ) -> SkyIslandsCourseBuild {
        let cVarCount = max(1, coniferVariantCount)
        let bVarCount = max(1, broadleafVariantCount)
        let biVarCount = max(1, birchVariantCount)

        var islandVerts: [RideVertex] = []
        var islandChunks: [SkyMeshChunk] = []
        var farLODVerts: [RideVertex] = []
        var farLODChunks: [SkyMeshChunk] = []
        var effectsVerts: [RideVertex] = []
        var islandWaterChunks: [SkyMeshChunk] = []
        var effectsChunks: [SkyMeshChunk] = []

        islandChunks.reserveCapacity(field.islands.count)
        farLODChunks.reserveCapacity(field.islands.count)

        var coniferVariants = [[NatureInstance]](repeating: [], count: cVarCount)
        var broadleafVariants = [[NatureInstance]](repeating: [], count: bVarCount)
        var birchVariants = [[NatureInstance]](repeating: [], count: biVarCount)
        var ferns: [NatureInstance] = []
        var shrubs: [NatureInstance] = []
        var grass: [NatureInstance] = []
        var lupines: [NatureInstance] = []
        var wildflowers: [NatureInstance] = []
        var groundCover: [NatureInstance] = []
        var boulders: [NatureInstance] = []
        var eagles: [WildlifeInstance] = []
        var vultures: [WildlifeInstance] = []
        var islandFloraSlices: [SkyIslandFloraSlices] = []
        islandFloraSlices.reserveCapacity(field.islands.count)

        var birdRng = SkyMeshRNG(seed: field.seed ^ 0xB14D_5C1E)

        // 1. Floating Sky Islands (Near LOD + lightweight Far LOD + tarns/streams + treeline flora + waterfalls + soaring birds)
        for (idx, island) in field.islands.enumerated() {
            let bounds = island.boundingSphere

            let islStart = islandVerts.count
            let topGrid = appendSkyIslandGeometry(island, isFarLOD: false, summitGuides: [], into: &islandVerts)
            let islCount = islandVerts.count - islStart
            islandChunks.append(SkyMeshChunk(
                center: bounds.center,
                boundingRadius: bounds.radius,
                vertexStart: islStart,
                vertexCount: islCount
            ))

            let summitGuides = topGrid.extractSummitGuides(maxCount: island.sizeTier == .mega ? 6 : 3)
            let farStart = farLODVerts.count
            _ = appendSkyIslandGeometry(island, isFarLOD: true, summitGuides: summitGuides, into: &farLODVerts)
            let farCount = farLODVerts.count - farStart
            farLODChunks.append(SkyMeshChunk(
                center: bounds.center,
                boundingRadius: bounds.radius,
                vertexStart: farStart,
                vertexCount: farCount
            ))

            let conStarts = coniferVariants.map(\.count)
            let broadStarts = broadleafVariants.map(\.count)
            let birchStarts = birchVariants.map(\.count)
            let boulderStart = boulders.count
            let shrubStart = shrubs.count
            let coverStart = groundCover.count
            let fernStart = ferns.count
            let grassStart = grass.count
            let lupineStart = lupines.count
            let flowerStart = wildflowers.count
            let eagleStart = eagles.count
            let vultureStart = vultures.count

            var islConifers: [NatureInstance] = []
            var islBroadleaves: [NatureInstance] = []
            var islBirches: [NatureInstance] = []

            populateIslandFlora(
                island,
                topGrid: topGrid,
                conifers: &islConifers,
                broadleaves: &islBroadleaves,
                birches: &islBirches,
                ferns: &ferns,
                shrubs: &shrubs,
                grass: &grass,
                lupines: &lupines,
                wildflowers: &wildflowers,
                groundCover: &groundCover,
                boulders: &boulders
            )

            for inst in islConifers {
                coniferVariants[variantBucketIndex(for: inst, count: cVarCount)].append(inst)
            }
            for inst in islBroadleaves {
                broadleafVariants[variantBucketIndex(for: inst, count: bVarCount)].append(inst)
            }
            for inst in islBirches {
                birchVariants[variantBucketIndex(for: inst, count: biVarCount)].append(inst)
            }

            // Soaring daylight birds circling around mega-islands, medium islands & every second small islet
            // (every circular orbit is sampled against both `localSolidTopY` and the emitted mesh so birds NEVER clip mountain summits!)
            var birdBoundRadius = bounds.radius
            let spawnBirds = (island.sizeTier != .small) || (idx % 2 == 0)
            if spawnBirds {
                let birdCount = (island.sizeTier == .mega) ? 3 : 1
                for bIdx in 0..<birdCount {
                    let spreadR = min(island.topRadius * 0.72, 220.0)
                    let baseAltAbove = (island.sizeTier == .mega)
                        ? (island.peakReliefHeight * birdRng.nextRange(0.45, 0.95) + birdRng.nextRange(14.0, 34.0))
                        : (island.canopyHeight + birdRng.nextRange(4.0, 14.0))
                    let offX = birdRng.nextRange(-spreadR, spreadR)
                    let offZ = birdRng.nextRange(-spreadR, spreadR)
                    let isEagle = (idx + bIdx) % 2 == 0
                    let birdScale: Float = isEagle ? birdRng.nextRange(1.0, 1.40) : birdRng.nextRange(0.95, 1.30)
                    let orbitR: Float = isEagle
                        ? min(220.0, max(35.0, island.topRadius * birdRng.nextRange(0.45, 0.90)))
                        : min(210.0, max(32.0, island.topRadius * birdRng.nextRange(0.42, 0.85)))
                    let verticalBob: Float = isEagle ? 1.4 : 2.2

                    // Sample densely by arc length (<= 5 m step + radial wingspan ring) along the exact circular orbit
                    // so narrow alpine horns & peaks NEVER fall between sample angles!
                    let orbitSteps = max(48, Int(ceil((2.0 * .pi * orbitR) / 5.0)))
                    var maxOrbitTopLocalY: Float = -.greatestFiniteMagnitude
                    for step in 0..<orbitSteps {
                        let a = (Float(step) / Float(orbitSteps)) * .pi * 2.0
                        let ca = cos(a), sa = sin(a)
                        for rOff: Float in [-2.5, 0.0, 2.5] {
                            let effR = max(1.0, orbitR + rOff)
                            let lx = offX + ca * effR
                            let lz = offZ + sa * effR
                            let r = hypot(lx, lz)
                            if r <= island.rimEnvelopeRadius(atAngle: atan2(lz, lx)) + 4.0 {
                                var localCeil = island.localSolidTopY(localX: lx, localZ: lz)
                                if let hit = topGrid.sampleEmittedSurface(localX: lx, localZ: lz, fallbackY: localCeil) {
                                    localCeil = max(localCeil, hit.localY)
                                }
                                maxOrbitTopLocalY = max(maxOrbitTopLocalY, localCeil)
                            }
                        }
                    }
                    let minSafeLocalY: Float = (maxOrbitTopLocalY > -1e4)
                        ? (maxOrbitTopLocalY + verticalBob + 8.0 * birdScale)
                        : baseAltAbove
                    let safeAltAbove = max(baseAltAbove, minSafeLocalY)
                    let finalWorldY = min(SkyIslandsField.skyCeilingY - 8.0, island.worldPosition.y + safeAltAbove)
                    let birdPos = SIMD3<Float>(island.worldPosition.x + offX, finalWorldY, island.worldPosition.z + offZ)

                    if isEagle {
                        eagles.append(WildlifeInstance(
                            position: birdPos,
                            scale: birdScale,
                            yaw: birdRng.nextRange(0, .pi * 2.0),
                            orbitOrWalk: orbitR,
                            phase: birdRng.nextRange(0, .pi * 2.0),
                            courseDistance: 0,
                            densityThreshold: birdRng.nextRange(0.12, 0.92),
                            hueShift: birdRng.nextRange(-0.2, 0.25),
                            animSpeed: birdRng.nextRange(0.22, 0.36),
                            isPrehistoric: false
                        ))
                    } else {
                        vultures.append(WildlifeInstance(
                            position: birdPos,
                            scale: birdScale,
                            yaw: birdRng.nextRange(0, .pi * 2.0),
                            orbitOrWalk: orbitR,
                            phase: birdRng.nextRange(0, .pi * 2.0),
                            courseDistance: 0,
                            densityThreshold: birdRng.nextRange(0.15, 0.92),
                            hueShift: birdRng.nextRange(-0.2, 0.25),
                            animSpeed: birdRng.nextRange(0.18, 0.32),
                            isPrehistoric: false
                        ))
                    }
                    let birdDelta = birdPos - bounds.center
                    let effectiveOrbitR = max(20.0, orbitR)
                    let maxHoriz = hypot(birdDelta.x, birdDelta.z) + effectiveOrbitR + 3.5 * birdScale
                    let maxVert = abs(birdDelta.y) + verticalBob + 2.5 * birdScale
                    birdBoundRadius = max(birdBoundRadius, hypot(maxHoriz, maxVert) + 4.0)
                }
            }

            islandFloraSlices.append(SkyIslandFloraSlices(
                center: bounds.center,
                boundingRadius: bounds.radius,
                birdBoundingRadius: birdBoundRadius,
                conifer: (0..<cVarCount).map { SkyInstanceSlice(start: conStarts[$0], count: coniferVariants[$0].count - conStarts[$0]) },
                broadleaf: (0..<bVarCount).map { SkyInstanceSlice(start: broadStarts[$0], count: broadleafVariants[$0].count - broadStarts[$0]) },
                birch: (0..<biVarCount).map { SkyInstanceSlice(start: birchStarts[$0], count: birchVariants[$0].count - birchStarts[$0]) },
                boulder: SkyInstanceSlice(start: boulderStart, count: boulders.count - boulderStart),
                shrub: SkyInstanceSlice(start: shrubStart, count: shrubs.count - shrubStart),
                groundCover: SkyInstanceSlice(start: coverStart, count: groundCover.count - coverStart),
                fern: SkyInstanceSlice(start: fernStart, count: ferns.count - fernStart),
                grass: SkyInstanceSlice(start: grassStart, count: grass.count - grassStart),
                lupine: SkyInstanceSlice(start: lupineStart, count: lupines.count - lupineStart),
                wildflower: SkyInstanceSlice(start: flowerStart, count: wildflowers.count - flowerStart),
                eagle: SkyInstanceSlice(start: eagleStart, count: eagles.count - eagleStart),
                vulture: SkyInstanceSlice(start: vultureStart, count: vultures.count - vultureStart)
            ))

            // Shimmering island alpine tarn / spring pond & meandering mountain stream (rendered before 3D clouds)
            var streamTerminalCrest: (left: SIMD3<Float>, center: SIMD3<Float>, right: SIMD3<Float>)? = nil
            if !island.isOuterVista || island.hasWaterfall {
                let waterStart = effectsVerts.count
                streamTerminalCrest = appendIslandWaterFeatures(island, topGrid: topGrid, into: &effectsVerts)
                let waterCount = effectsVerts.count - waterStart
                if waterCount > 0 {
                    let pond = island.pondSpec
                    let waterMidY = island.worldPosition.y + pond.waterY * 0.5
                    let waterRad = hypot(island.topRadius * 1.35 + 14.0, max(12.0, pond.waterY + 12.0))
                    islandWaterChunks.append(SkyMeshChunk(
                        center: SIMD3<Float>(island.worldPosition.x, waterMidY, island.worldPosition.z),
                        boundingRadius: waterRad,
                        vertexStart: waterStart,
                        vertexCount: waterCount
                    ))
                }
            }
            // Plunging waterfall mist curtain (depth-composited with foreground & background 3D volumetric clouds)
            if island.hasWaterfall {
                let fxStart = effectsVerts.count
                appendIslandWaterfall(
                    island,
                    terminalCrest: streamTerminalCrest,
                    islandTriangles: islandVerts[islStart..<(islStart + islCount)],
                    into: &effectsVerts
                )
                let fxCount = effectsVerts.count - fxStart
                if fxCount > 0 {
                    let drop = max(24.0, island.waterfallDrop)
                    let fxMidY = island.worldPosition.y - drop * 0.45
                    let fxRad = hypot(island.topRadius * 1.42 + 24.0, drop * 0.58 + 12.0)
                    effectsChunks.append(SkyMeshChunk(
                        center: SIMD3<Float>(island.worldPosition.x, fxMidY, island.worldPosition.z),
                        boundingRadius: fxRad,
                        vertexStart: fxStart,
                        vertexCount: fxCount
                    ))
                }
            }
        }

        // 2. Updraft & Downdraft Thermal Columns (3D toroidal helical rising gold ribbons vs deep royal-indigo curtains)
        for thermal in field.thermals {
            let start = effectsVerts.count
            appendThermalVisuals(thermal, into: &effectsVerts)
            let count = effectsVerts.count - start
            if count > 0 {
                let halfH = max(12.0, (thermal.topY - thermal.baseY) * 0.5)
                let midPos = SIMD3<Float>(thermal.basePosition.x, thermal.baseY + halfH, thermal.basePosition.z)
                effectsChunks.append(SkyMeshChunk(
                    center: midPos,
                    boundingRadius: hypot(thermal.radius * 1.35, halfH) + 10.0,
                    vertexStart: start,
                    vertexCount: count
                ))
            }
        }

        // 3. Sweeping 3D Jet Streams (multi-strand horizontal luminous wind-shear streamline ribbons)
        for jet in field.jetStreams {
            let start = effectsVerts.count
            appendJetStreamVisuals(jet, field: field, into: &effectsVerts)
            let count = effectsVerts.count - start
            if count > 0 {
                let midPos = jet.continuousMidpoint(in: field)
                let rad = hypot(jet.length * 0.5 + jet.lateralSwayAmp + jet.tubeRadius + 10.0, 28.0)
                effectsChunks.append(SkyMeshChunk(
                    center: midPos,
                    boundingRadius: rad,
                    vertexStart: start,
                    vertexCount: count
                ))
            }
        }

        var wildlifeInstances: [WildlifeSpecies: [WildlifeInstance]] = [:]
        if !eagles.isEmpty { wildlifeInstances[.eagle] = eagles }
        if !vultures.isEmpty { wildlifeInstances[.vulture] = vultures }
        let wildlife = WildlifeCourseData(instances: wildlifeInstances, flockPlans: [:], walkerPlans: [:], terrainQuery: nil)

        let data = NatureCourseData(
            worldVertices: [],
            terrainMesh: .empty,
            roadMesh: .empty,
            waterMesh: .empty,
            coniferInstances: coniferVariants.flatMap { $0 },
            broadleafInstances: broadleafVariants.flatMap { $0 },
            birchInstances: birchVariants.flatMap { $0 },
            fernInstances: ferns,
            grassInstances: grass,
            lupineInstances: lupines,
            wildflowerInstances: wildflowers,
            shrubInstances: shrubs,
            groundCoverInstances: groundCover,
            boulderInstances: boulders,
            wildlife: wildlife
        )

        return SkyIslandsCourseBuild(
            field: field,
            data: data,
            islandVertices: islandVerts,
            islandChunks: islandChunks,
            islandFarLODVertices: farLODVerts,
            islandFarLODChunks: farLODChunks,
            effectsVertices: effectsVerts,
            islandWaterChunks: islandWaterChunks,
            effectsChunks: effectsChunks,
            coniferVariantInstances: coniferVariants,
            broadleafVariantInstances: broadleafVariants,
            birchVariantInstances: birchVariants,
            islandFloraSlices: islandFloraSlices
        )
    }

    @inline(__always)
    private static func variantBucketIndex(for inst: NatureInstance, count: Int) -> Int {
        guard count > 1 else { return 0 }
        let xq = Int((inst.positionAndScale.x * 13.7).rounded(.towardZero))
        let zq = Int((inst.positionAndScale.z * 29.3).rounded(.towardZero))
        let raw = xq &* 73856093 ^ zq &* 19349663
        return Int(UInt(bitPattern: raw) % UInt(count))
    }

    // MARK: - Floating Sky Island 3D Geometry (Alpine/Forest Top Landscape + Watertight Multi-Keel Underside + 2-Level LOD)

    /// Fast O(1) barycentric lookup over the exact emitted polar plateau triangles so flora roots never float and slopes are exact!
    private struct IslandTopSurfaceGrid {
        let center: SIMD3<Float>
        let topRings: [Float]
        let segs: Int
        let ringPositions: [[SIMD3<Float>]]
        let topRadius: Float
        let seed: UInt64

        func sampleEmittedSurface(
            localX: Float,
            localZ: Float,
            fallbackY: Float,
            strictInterior: Bool = false
        ) -> (localY: Float, triNormalY: Float)? {
            let worldXZ = SIMD2<Float>(center.x + localX, center.z + localZ)
            var ang = atan2(localZ, localX)
            if ang < 0 { ang += .pi * 2.0 }
            let rimN = max(0.70, SkyIsland.radialNoise(angle: ang, ringFrac: 0.0, seed: seed))
            let rFrac = hypot(localX, localZ) / max(1.0, topRadius * rimN)

            var riCenter = 0
            for ri in 0..<(topRings.count - 1) {
                if rFrac <= topRings[ri + 1] {
                    riCenter = ri
                    break
                }
                riCenter = ri
            }
            let sCenter = Int(floor(ang / (.pi * 2.0) * Float(segs))) % segs
            let baryTol: Float = strictInterior ? 0.0002 : 0.004

            @inline(__always)
            func triEval(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, maxUVSum: Float) -> (Float, Float)? {
                let v0x = b.x - a.x, v0z = b.z - a.z
                let v1x = c.x - a.x, v1z = c.z - a.z
                let v2x = worldXZ.x - a.x, v2z = worldXZ.y - a.z
                let denom = v0x * v1z - v1x * v0z
                guard abs(denom) > 1e-6 else { return nil }
                let inv = 1.0 / denom
                let u = (v2x * v1z - v1x * v2z) * inv
                let v = (v0x * v2z - v2x * v0z) * inv
                if u >= -baryTol && v >= -baryTol && (u + v) <= maxUVSum {
                    let y = (a.y + (b.y - a.y) * u + (c.y - a.y) * v) - center.y
                    let n = simd_cross(b - a, c - a)
                    let len = simd_length(n)
                    let ny = len > 1e-6 ? abs(n.y) / len : 1.0
                    return (y, ny)
                }
                return nil
            }

            let riMin = max(0, riCenter - 1)
            let riMax = min(topRings.count - 2, riCenter + 1)
            let outerRi = topRings.count - 2
            for ri in riMin...riMax {
                // On the outermost rim triangle `(p10, p01, p11)`, the cliff edge is `u + v == 1.0`.
                // Keeping `strictInterior` <= 0.994 ensures zero centimeter-level rim overhang anywhere!
                let outerMaxSum: Float = (strictInterior && ri == outerRi) ? 0.994 : (1.0 + baryTol)
                for ds in -1...1 {
                    let s = (sCenter + ds + segs) % segs
                    let sNext = (s + 1) % segs
                    let p00 = ringPositions[ri][s]
                    let p10 = ringPositions[ri][sNext]
                    let p01 = ringPositions[ri + 1][s]
                    let p11 = ringPositions[ri + 1][sNext]
                    if ri == 0 {
                        if let res = triEval(p00, p11, p01, maxUVSum: 1.0 + baryTol) { return res }
                    } else {
                        if let res = triEval(p00, p01, p10, maxUVSum: 1.0 + baryTol) { return res }
                        if let res = triEval(p10, p01, p11, maxUVSum: outerMaxSum) { return res }
                    }
                }
            }
            return nil
        }

        func isStrictlyInsideEmittedTop(localX: Float, localZ: Float) -> Bool {
            sampleEmittedSurface(localX: localX, localZ: localZ, fallbackY: 0.0, strictInterior: true) != nil
        }

        func sampleEmittedLocalY(localX: Float, localZ: Float, fallbackY: Float) -> Float {
            sampleEmittedSurface(localX: localX, localZ: localZ, fallbackY: fallbackY)?.localY ?? fallbackY
        }

        /// Extracts well-separated Near LOD local summit maxima (`(localXZ, localY)`) so the Far LOD grid preserves peak silhouettes!
        func extractSummitGuides(maxCount: Int) -> [(localXZ: SIMD2<Float>, localY: Float)] {
            guard maxCount > 0, ringPositions.count > 2 else { return [] }
            var candidates: [(localXZ: SIMD2<Float>, localY: Float)] = []
            for ri in 1..<(ringPositions.count - 1) {
                for s in 0..<segs {
                    let p = ringPositions[ri][s]
                    let ly = p.y - center.y
                    guard ly > 18.0 else { continue }
                    let sPrev = (s + segs - 1) % segs
                    let sNext = (s + 1) % segs
                    if p.y >= ringPositions[ri - 1][s].y
                        && p.y >= ringPositions[ri + 1][s].y
                        && p.y >= ringPositions[ri][sPrev].y
                        && p.y >= ringPositions[ri][sNext].y {
                        candidates.append((SIMD2<Float>(p.x - center.x, p.z - center.z), ly))
                    }
                }
            }
            candidates.sort { $0.localY > $1.localY }
            let minSepSq = max(25.0, topRadius * 0.14) * max(25.0, topRadius * 0.14)
            var chosen: [(localXZ: SIMD2<Float>, localY: Float)] = []
            for c in candidates {
                if !chosen.contains(where: { simd_length_squared($0.localXZ - c.localXZ) < minSepSq }) {
                    chosen.append(c)
                    if chosen.count >= maxCount { break }
                }
            }
            return chosen
        }
    }

    private static func makeUniformRings(count: Int, maxFrac: Float = 1.04) -> [Float] {
        guard count >= 2 else { return [0.0, maxFrac] }
        return (0..<count).map { Float($0) / Float(count - 1) * maxFrac }
    }

    private static func appendSkyIslandGeometry(
        _ island: SkyIsland,
        isFarLOD: Bool,
        summitGuides: [(localXZ: SIMD2<Float>, localY: Float)],
        into out: inout [RideVertex]
    ) -> IslandTopSurfaceGrid {
        let segs: Int
        let topRings: [Float]
        let bellyFracs: [Float]
        if isFarLOD {
            switch island.sizeTier {
            case .small:
                segs = 16
                topRings = makeUniformRings(count: 5)
                bellyFracs = [0.74, 0.42, 0.0]
            case .medium:
                segs = 32
                topRings = makeUniformRings(count: 11)
                bellyFracs = [0.74, 0.48, 0.22, 0.0]
            case .mega:
                segs = 56
                topRings = makeUniformRings(count: 18)
                bellyFracs = [0.76, 0.56, 0.36, 0.16, 0.0]
            }
        } else {
            switch island.sizeTier {
            case .small:
                segs = island.isOuterVista ? 28 : 44
                topRings = island.isOuterVista ? makeUniformRings(count: 6) : makeUniformRings(count: 13)
                bellyFracs = [0.72, 0.54, 0.36, 0.18, 0.0]
            case .medium:
                segs = 64
                topRings = makeUniformRings(count: 20)
                bellyFracs = [0.75, 0.62, 0.48, 0.34, 0.20, 0.08, 0.0]
            case .mega:
                segs = 112
                topRings = makeUniformRings(count: 36)
                bellyFracs = [0.76, 0.66, 0.56, 0.46, 0.36, 0.26, 0.16, 0.07, 0.0]
            }
        }

        let center = island.worldPosition
        let R = island.topRadius
        let D = island.depth
        let seed = island.seed
        let eps = max(0.35, min(3.2, R * 0.011))

        struct TopGridVertex {
            let pos: SIMD3<Float>
            let norm: SIMD3<Float>
            let color: SIMD4<Float>
            let extra: SIMD4<Float>
            let uv: SIMD2<Float>
        }

        // Align Far LOD sector 0 directly to `waterfallAngle` so simplified rim chords never pull inward away from
        // the waterfall spillway crest at 2.2–3.8 km viewing distances!
        let angOffset: Float = (isFarLOD && island.hasWaterfall) ? island.waterfallAngle : 0.0
        let angCache: [Float] = (0..<segs).map { angOffset + (Float($0) / Float(segs)) * .pi * 2.0 }
        let rimNoiseCache: [Float] = angCache.map { max(0.70, SkyIsland.radialNoise(angle: $0, ringFrac: 0.0, seed: seed)) }
        let cosCache: [Float] = angCache.map { cos($0) }
        let sinCache: [Float] = angCache.map { sin($0) }

        func makeTopVertex(rf: Float, s: Int) -> TopGridVertex {
            let rad = (rf < 1e-4) ? 0.0 : (R * rf * rimNoiseCache[s])
            let lx = cosCache[s] * rad
            let lz = sinCache[s] * rad
            let samp = island.topSurfaceDetails(localX: lx, localZ: lz)

            let hx0 = island.topSurfaceDetails(localX: lx - eps, localZ: lz).y
            let hx1 = island.topSurfaceDetails(localX: lx + eps, localZ: lz).y
            let hz0 = island.topSurfaceDetails(localX: lx, localZ: lz - eps).y
            let hz1 = island.topSurfaceDetails(localX: lx, localZ: lz + eps).y
            var n = simd_normalize(SIMD3<Float>((hx0 - hx1) / (2.0 * eps), 1.0, (hz0 - hz1) / (2.0 * eps)))
            if n.y < 0.30 {
                n = simd_normalize(SIMD3<Float>(n.x, max(0.32, abs(n.y)), n.z))
            }

            let bedMask = max(0.0, min(1.0, samp.waterDepth * 1.4))
            let wetness = max(samp.moisture, bedMask)
            // Encode geomorphological biome channels cleanly for RideShaders (style == 3 && matID == 7 && extra.w < 0.5):
            //   color = (wetness, gully, talus, ridge)
            //   extra = (matID=7, localY, snowlineLocalY, 0.0)
            let geomColor = SIMD4<Float>(wetness, samp.gully, samp.talus, samp.ridge)
            let extraTop = SIMD4<Float>(RideMaterialID.bridge.rawValue, samp.y, island.snowlineLocalY, 0.0)
            return TopGridVertex(
                pos: center + SIMD3<Float>(lx, samp.y, lz),
                norm: n,
                color: geomColor,
                extra: extraTop,
                uv: SIMD2<Float>(lx / max(1.0, R), lz / max(1.0, R))
            )
        }

        let centerVert = makeTopVertex(rf: 0.0, s: 0)
        var ringVerts: [[TopGridVertex]] = []
        ringVerts.reserveCapacity(topRings.count)
        for (ri, rf) in topRings.enumerated() {
            var ring: [TopGridVertex] = []
            ring.reserveCapacity(segs)
            if ri == 0 {
                for _ in 0..<segs { ring.append(centerVert) }
            } else {
                for s in 0..<segs {
                    ring.append(makeTopVertex(rf: rf, s: s))
                }
            }
            ringVerts.append(ring)
        }

        // Preserve alpine mountain skyline silhouettes on Far LOD in BOTH directions:
        // cap stray grid samples to the Near LOD maximum summit AND snap the nearest vertex to each Near LOD peak!
        if isFarLOD && !summitGuides.isEmpty && topRings.count > 2 {
            let nearPeakCapY = summitGuides[0].localY
            for ri in 1..<(topRings.count - 1) {
                for s in 0..<segs {
                    let oldV = ringVerts[ri][s]
                    let curLocalY = oldV.pos.y - center.y
                    if curLocalY > nearPeakCapY {
                        let newPos = SIMD3<Float>(oldV.pos.x, center.y + nearPeakCapY, oldV.pos.z)
                        let newExtra = SIMD4<Float>(oldV.extra.x, nearPeakCapY, oldV.extra.z, oldV.extra.w)
                        ringVerts[ri][s] = TopGridVertex(
                            pos: newPos, norm: oldV.norm, color: oldV.color, extra: newExtra, uv: oldV.uv
                        )
                    }
                }
            }
            for guide in summitGuides {
                var bestRi = -1
                var bestS = -1
                var bestDistSq: Float = .greatestFiniteMagnitude
                for ri in 1..<(topRings.count - 1) {
                    for s in 0..<segs {
                        let p = ringVerts[ri][s].pos
                        let dSq = simd_length_squared(SIMD2<Float>(p.x - center.x, p.z - center.z) - guide.localXZ)
                        if dSq < bestDistSq {
                            bestDistSq = dSq
                            bestRi = ri
                            bestS = s
                        }
                    }
                }
                if bestRi >= 1 && bestS >= 0 {
                    let oldV = ringVerts[bestRi][bestS]
                    let curLocalY = oldV.pos.y - center.y
                    if guide.localY > curLocalY {
                        let newPos = SIMD3<Float>(oldV.pos.x, center.y + guide.localY, oldV.pos.z)
                        let newExtra = SIMD4<Float>(oldV.extra.x, guide.localY, oldV.extra.z, oldV.extra.w)
                        ringVerts[bestRi][bestS] = TopGridVertex(
                            pos: newPos, norm: oldV.norm, color: oldV.color, extra: newExtra, uv: oldV.uv
                        )
                    }
                }
            }
        }

        // Emit top terrain triangles (`matID = 7.0`, `extra.w = 0.0`)
        for ri in 0..<(topRings.count - 1) {
            for s in 0..<segs {
                let sNext = (s + 1) % segs
                let v00 = ringVerts[ri][s]
                let v10 = ringVerts[ri][sNext]
                let v01 = ringVerts[ri + 1][s]
                let v11 = ringVerts[ri + 1][sNext]

                if ri == 0 {
                    out.append(RideVertex(position: v00.pos, normal: v00.norm, color: v00.color, uv: v00.uv, extra: v00.extra))
                    out.append(RideVertex(position: v11.pos, normal: v11.norm, color: v11.color, uv: v11.uv, extra: v11.extra))
                    out.append(RideVertex(position: v01.pos, normal: v01.norm, color: v01.color, uv: v01.uv, extra: v01.extra))
                } else {
                    out.append(RideVertex(position: v00.pos, normal: v00.norm, color: v00.color, uv: v00.uv, extra: v00.extra))
                    out.append(RideVertex(position: v01.pos, normal: v01.norm, color: v01.color, uv: v01.uv, extra: v01.extra))
                    out.append(RideVertex(position: v10.pos, normal: v10.norm, color: v10.color, uv: v10.uv, extra: v10.extra))

                    out.append(RideVertex(position: v10.pos, normal: v10.norm, color: v10.color, uv: v10.uv, extra: v10.extra))
                    out.append(RideVertex(position: v01.pos, normal: v01.norm, color: v01.color, uv: v01.uv, extra: v01.extra))
                    out.append(RideVertex(position: v11.pos, normal: v11.norm, color: v11.color, uv: v11.uv, extra: v11.extra))
                }
            }
        }

        // 2. Watertight Stepped Overhang Cliff Rim + Asymmetric Multi-Keel Sculpted Granite Underside!
        //    Skirt rings 0..4 form a natural rugged cliff brow flowing smoothly into the multi-keel underside belly
        //    with unified area-weighted smooth normals (ZERO flat-bottom pan or skirt-to-belly shading crease!).
        let isMonumental = (island.sizeTier != .small)
        let skirtSpecs: [(rf: Float, df: Float, moss: Float, cragAmp: Float)] = isFarLOD
            ? [
                (1.040, 0.000, 1.00, 0.000),
                (1.030, isMonumental ? 0.060 : 0.055, isMonumental ? 0.52 : 0.84, 0.024),
                (0.945, isMonumental ? 0.220 : 0.185, isMonumental ? 0.05 : 0.16, 0.044),
                (0.845, isMonumental ? 0.365 : 0.295, 0.00, 0.038)
            ]
            : [
                (1.040, 0.000, 1.00, 0.000), // exact watertight rim seam matching ringVerts.last!
                (1.032, isMonumental ? 0.045 : 0.040, isMonumental ? 0.68 : 0.90, 0.024), // crisp mossy turf brow
                (0.992, isMonumental ? 0.130 : 0.105, isMonumental ? 0.16 : 0.48, 0.046), // sheer fractured granite cliff brow
                (0.930, isMonumental ? 0.245 : 0.195, isMonumental ? 0.02 : 0.14, 0.058), // stepped monumental granite cliff buttress
                (0.846, isMonumental ? 0.370 : 0.300, 0.00, 0.048)  // deep cliff root blending smoothly into multi-keel belly
            ]
        let skirtCount = skirtSpecs.count
        let totalCliffRings = skirtCount + bellyFracs.count

        var cliffRings: [[SIMD3<Float>]] = []
        var cliffMoss: [Float] = []
        cliffRings.reserveCapacity(totalCliffRings)
        cliffMoss.reserveCapacity(totalCliffRings)

        let seedF1 = Float(seed & 0x7F)
        let seedF2 = Float((seed >> 8) & 0x3F)
        let centerBellyY = island.undersideSurfaceY(localX: 0.0, localZ: 0.0)
        let centerBellyPos = center + SIMD3<Float>(0.0, centerBellyY, 0.0)

        for ci in 0..<totalCliffRings {
            var ring: [SIMD3<Float>] = []
            ring.reserveCapacity(segs)
            if ci == 0 {
                // Exact shared rim vertex positions -> mathematically 100% watertight rim seam!
                for s in 0..<segs {
                    ring.append(ringVerts.last![s].pos)
                }
                cliffMoss.append(1.0)
            } else if ci < skirtCount {
                let sp = skirtSpecs[ci]
                cliffMoss.append(sp.moss)
                for s in 0..<segs {
                    let ang = angCache[s]
                    let rimPos = ringVerts.last![s].pos
                    let facet = 1.0 + sin(ang * 9.0 + sp.df * 7.5 + seedF1) * sp.cragAmp
                    let rad = R * rimNoiseCache[s] * sp.rf * facet
                    let lx = cosCache[s] * rad
                    let lz = sinCache[s] * rad
                    let ledgeJit = sin(ang * 4.0 + sp.df * 6.0 + seedF2) * D * 0.024
                    let skirtY = (rimPos.y - center.y) - D * sp.df + ledgeJit
                    let bellyY = island.undersideSurfaceY(localX: lx, localZ: lz)
                    // Keep every skirt vertex strictly at or above `undersideSurfaceY` and blend smoothly into belly!
                    let yLocal: Float
                    if ci == skirtCount - 1 {
                        yLocal = max(bellyY, bellyY + max(0.0, skirtY - bellyY) * 0.25)
                    } else if ci == skirtCount - 2 {
                        yLocal = max(bellyY, bellyY + max(0.0, skirtY - bellyY) * 0.65)
                    } else {
                        yLocal = max(bellyY, skirtY)
                    }
                    ring.append(center + SIMD3<Float>(lx, yLocal, lz))
                }
            } else {
                let bIdx = ci - skirtCount
                let rf = bellyFracs[bIdx]
                cliffMoss.append(0.0)
                if rf <= 1e-4 {
                    for _ in 0..<segs { ring.append(centerBellyPos) }
                } else {
                    for s in 0..<segs {
                        let rad = R * rimNoiseCache[s] * rf
                        let lx = cosCache[s] * rad
                        let lz = sinCache[s] * rad
                        let yLocal = island.undersideSurfaceY(localX: lx, localZ: lz)
                        ring.append(center + SIMD3<Float>(lx, yLocal, lz))
                    }
                }
            }
            cliffRings.append(ring)
        }

        // Compute unified area-weighted smooth outward-downward vertex normals across ALL cliff & multi-keel belly rings!
        var cliffNormAccum = Array(repeating: Array(repeating: SIMD3<Float>.zero, count: segs), count: totalCliffRings)
        for ci in 0..<(totalCliffRings - 1) {
            for s in 0..<segs {
                let sNext = (s + 1) % segs
                let p00 = cliffRings[ci][s]
                let p10 = cliffRings[ci][sNext]
                let p01 = cliffRings[ci + 1][s]
                let p11 = cliffRings[ci + 1][sNext]
                let fn0 = simd_cross(p10 - p00, p01 - p00)
                cliffNormAccum[ci][s] += fn0
                cliffNormAccum[ci + 1][s] += fn0
                cliffNormAccum[ci][sNext] += fn0
                if ci < totalCliffRings - 2 {
                    let fn1 = simd_cross(p11 - p10, p01 - p10)
                    cliffNormAccum[ci][sNext] += fn1
                    cliffNormAccum[ci + 1][s] += fn1
                    cliffNormAccum[ci + 1][sNext] += fn1
                }
            }
        }
        var centerNormSum = SIMD3<Float>.zero
        for s in 0..<segs { centerNormSum += cliffNormAccum[totalCliffRings - 1][s] }
        let centerNorm = simd_length_squared(centerNormSum) > 1e-8 ? simd_normalize(centerNormSum) : SIMD3<Float>(0, -1, 0)

        var cliffNorms: [[SIMD3<Float>]] = []
        cliffNorms.reserveCapacity(totalCliffRings)
        for ci in 0..<totalCliffRings {
            var nRing: [SIMD3<Float>] = []
            nRing.reserveCapacity(segs)
            for s in 0..<segs {
                if ci == totalCliffRings - 1 {
                    nRing.append(centerNorm)
                } else {
                    let acc = cliffNormAccum[ci][s]
                    if simd_length_squared(acc) > 1e-8 {
                        nRing.append(simd_normalize(acc))
                    } else {
                        let p = cliffRings[ci][s]
                        nRing.append(simd_normalize(SIMD3<Float>(p.x - center.x, -0.35 * R, p.z - center.z)))
                    }
                }
            }
            cliffNorms.append(nRing)
        }

        // Emit cliff wall & multi-keel underside triangles (`matID = 7.0`, `extra.w = 1.0`)
        for ci in 0..<(totalCliffRings - 1) {
            let moss0 = cliffMoss[ci]
            let moss1 = cliffMoss[ci + 1]
            for s in 0..<segs {
                let sNext = (s + 1) % segs
                let p00 = cliffRings[ci][s],         n00 = cliffNorms[ci][s]
                let p10 = cliffRings[ci][sNext],     n10 = cliffNorms[ci][sNext]
                let p01 = cliffRings[ci + 1][s],     n01 = cliffNorms[ci + 1][s]
                let p11 = cliffRings[ci + 1][sNext], n11 = cliffNorms[ci + 1][sNext]
                let u0 = Float(s) / Float(segs)
                let u1 = Float(s + 1) / Float(segs)

                let df00 = max(0.0, min(1.0, -(p00.y - center.y) / max(1.0, D)))
                let df10 = max(0.0, min(1.0, -(p10.y - center.y) / max(1.0, D)))
                let df01 = max(0.0, min(1.0, -(p01.y - center.y) / max(1.0, D)))
                let df11 = max(0.0, min(1.0, -(p11.y - center.y) / max(1.0, D)))

                let c00 = SIMD4<Float>(0.24 - df00 * 0.08, 0.25 - df00 * 0.09, 0.22 - df00 * 0.05, 1.0)
                let c10 = SIMD4<Float>(0.24 - df10 * 0.08, 0.25 - df10 * 0.09, 0.22 - df10 * 0.05, 1.0)
                let c01 = SIMD4<Float>(0.24 - df01 * 0.08, 0.25 - df01 * 0.09, 0.22 - df01 * 0.05, 1.0)
                let c11 = SIMD4<Float>(0.24 - df11 * 0.08, 0.25 - df11 * 0.09, 0.22 - df11 * 0.05, 1.0)

                let ex00 = SIMD4<Float>(RideMaterialID.bridge.rawValue, moss0, df00, 1.0)
                let ex10 = SIMD4<Float>(RideMaterialID.bridge.rawValue, moss0, df10, 1.0)
                let ex01 = SIMD4<Float>(RideMaterialID.bridge.rawValue, moss1, df01, 1.0)
                let ex11 = SIMD4<Float>(RideMaterialID.bridge.rawValue, moss1, df11, 1.0)

                if ci == totalCliffRings - 2 {
                    out.append(RideVertex(position: p00, normal: n00, color: c00, uv: SIMD2(u0, df00), extra: ex00))
                    out.append(RideVertex(position: p01, normal: n01, color: c01, uv: SIMD2(u0, df01), extra: ex01))
                    out.append(RideVertex(position: p10, normal: n10, color: c10, uv: SIMD2(u1, df10), extra: ex10))
                } else {
                    out.append(RideVertex(position: p00, normal: n00, color: c00, uv: SIMD2(u0, df00), extra: ex00))
                    out.append(RideVertex(position: p01, normal: n01, color: c01, uv: SIMD2(u0, df01), extra: ex01))
                    out.append(RideVertex(position: p10, normal: n10, color: c10, uv: SIMD2(u1, df10), extra: ex10))

                    out.append(RideVertex(position: p10, normal: n10, color: c10, uv: SIMD2(u1, df10), extra: ex10))
                    out.append(RideVertex(position: p01, normal: n01, color: c01, uv: SIMD2(u0, df01), extra: ex01))
                    out.append(RideVertex(position: p11, normal: n11, color: c11, uv: SIMD2(u1, df11), extra: ex11))
                }
            }
        }

        // 3. Secondary hanging fractured granite crag spires tucked cleanly inside the EMITTED multi-keel belly mesh (Near LOD only!)
        //    Grounding every spire corner & upper edge interior directly against the emitted `cliffRings` triangles guarantees
        //    ZERO exposed upper attachment edges during beneath-island flight and ZERO top-surface poke-through!
        if !isFarLOD {
            let topGridForSpires = IslandTopSurfaceGrid(
                center: center,
                topRings: topRings,
                segs: segs,
                ringPositions: ringVerts.map { $0.map(\.pos) },
                topRadius: R,
                seed: seed
            )
            // Fast local barycentric lookup against the actual emitted `cliffRings` underside triangles!
            // Returns the highest emitted belly local Y at `(localX, localZ)` so spires tuck completely inside solid rock.
            func sampleEmittedBellyMaxLocalY(localX: Float, localZ: Float) -> Float? {
                let wx = center.x + localX
                let wz = center.z + localZ
                var ang = atan2(localZ, localX)
                if ang < 0 { ang += .pi * 2.0 }
                let sCenter = Int(floor(ang / (.pi * 2.0) * Float(segs))) % segs
                var bestLocalY: Float? = nil

                @inline(__always)
                func evalBellyTri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
                    let v0x = b.x - a.x, v0z = b.z - a.z
                    let v1x = c.x - a.x, v1z = c.z - a.z
                    let v2x = wx - a.x, v2z = wz - a.z
                    let denom = v0x * v1z - v1x * v0z
                    guard abs(denom) > 1e-6 else { return }
                    let inv = 1.0 / denom
                    let u = (v2x * v1z - v1x * v2z) * inv
                    let v = (v0x * v2z - v2x * v0z) * inv
                    if u >= -0.004 && v >= -0.004 && (u + v) <= 1.004 {
                        let ly = (a.y + (b.y - a.y) * u + (c.y - a.y) * v) - center.y
                        bestLocalY = bestLocalY.map { max($0, ly) } ?? ly
                    }
                }

                for ci in 0..<(totalCliffRings - 1) {
                    let isBottomFan = (ci == totalCliffRings - 2)
                    for ds in -3...3 {
                        let s = (sCenter + ds + segs) % segs
                        let sNext = (s + 1) % segs
                        let p00 = cliffRings[ci][s]
                        let p10 = cliffRings[ci][sNext]
                        let p01 = cliffRings[ci + 1][s]
                        let p11 = cliffRings[ci + 1][sNext]
                        if isBottomFan {
                            evalBellyTri(p00, p01, p10)
                        } else {
                            evalBellyTri(p00, p01, p10)
                            evalBellyTri(p10, p01, p11)
                        }
                    }
                }
                return bestLocalY
            }

            var rng = SkyMeshRNG(seed: seed ^ 0x55AA_33CC)
            let spireCount: Int = switch island.sizeTier {
            case .small: island.isOuterVista ? 2 : 4
            case .medium: 7
            case .mega: 12
            }
            for _ in 0..<spireCount {
                let ang = rng.nextRange(0, .pi * 2.0)
                let radFrac = rng.nextRange(0.24, 0.56)
                let rimN = max(0.70, SkyIsland.radialNoise(angle: ang, ringFrac: 0.0, seed: seed))
                let baseRad = R * rimN * radFrac
                let bx = cos(ang) * baseRad
                let bz = sin(ang) * baseRad
                guard let emittedBellyCenterY = sampleEmittedBellyMaxLocalY(localX: bx, localZ: bz) else { continue }
                let floorLocalY = island.localUndersideFloorY(localX: bx, localZ: bz)
                let availDrop = (emittedBellyCenterY - floorLocalY) - 0.8
                let spireLen = min(availDrop, D * rng.nextRange(0.06, 0.14))
                guard spireLen >= 2.2 else { continue }
                let spireR = min(R * rng.nextRange(0.045, 0.085), 26.0)
                let tipOffX = rng.nextRange(-0.55, 0.55)
                let tipOffZ = rng.nextRange(-0.55, 0.55)
                // Clamp tip strictly above `localUndersideFloorY` and below the emitted belly center!
                let tipLocalY = max(island.localUndersideFloorY(localX: bx + tipOffX, localZ: bz + tipOffZ) + 0.6, emittedBellyCenterY - spireLen)
                guard tipLocalY <= emittedBellyCenterY - 2.0 else { continue }
                let spireTip = center + SIMD3<Float>(bx + tipOffX, tipLocalY, bz + tipOffZ)

                let sides = 5
                var baseXZ: [SIMD2<Float>] = []
                var baseY: [Float] = []
                baseXZ.reserveCapacity(sides)
                baseY.reserveCapacity(sides)
                var validSpire = true
                for k in 0..<sides {
                    let a0 = Float(k) / Float(sides) * .pi * 2.0
                    let px = bx + cos(a0) * spireR
                    let pz = bz + sin(a0) * spireR
                    guard let bellyY = sampleEmittedBellyMaxLocalY(localX: px, localZ: pz) else {
                        validSpire = false
                        break
                    }
                    baseXZ.append(SIMD2<Float>(px, pz))
                    baseY.append(bellyY + 1.8)
                }
                guard validSpire else { continue }

                // Raise any base edge at EVERY exact 2D projected belly-triangle edge intersection (+ 0.1 interior checks)
                // so piecewise-linear belly ridges between samples can NEVER expose any part of a spire attachment edge!
                @inline(__always)
                func segCrossParam(_ a0: SIMD2<Float>, _ a1: SIMD2<Float>, _ b0: SIMD2<Float>, _ b1: SIMD2<Float>) -> (t: Float, u: Float)? {
                    let r = a1 - a0
                    let s = b1 - b0
                    let denom = r.x * s.y - r.y * s.x
                    if abs(denom) < 1e-7 { return nil }
                    let qp = b0 - a0
                    let t = (qp.x * s.y - qp.y * s.x) / denom
                    let u = (qp.x * r.y - qp.y * r.x) / denom
                    if t > 1e-4 && t < 1.0 - 1e-4 && u >= -1e-4 && u <= 1.0 + 1e-4 {
                        return (t, max(0.0, min(1.0, u)))
                    }
                    return nil
                }

                var spireAng = atan2(bz, bx)
                if spireAng < 0 { spireAng += .pi * 2.0 }
                let sSpire = Int(floor(spireAng / (.pi * 2.0) * Float(segs))) % segs
                let sectorPad = max(4, Int(ceil((spireR / max(1.0, baseRad)) / (.pi * 2.0) * Float(segs))) + 2)

                for k in 0..<sides {
                    let kNext = (k + 1) % sides
                    let pA = baseXZ[k], pB = baseXZ[kNext]
                    // 1. Exact intersections with every local projected belly-triangle edge
                    for ci in 0..<(totalCliffRings - 1) {
                        let isBottomFan = (ci == totalCliffRings - 2)
                        for ds in -sectorPad...sectorPad {
                            let s = (sSpire + ds + segs * 4) % segs
                            let sNext = (s + 1) % segs
                            let v00 = cliffRings[ci][s] - center
                            let v10 = cliffRings[ci][sNext] - center
                            let v01 = cliffRings[ci + 1][s] - center
                            let v11 = cliffRings[ci + 1][sNext] - center
                            let bellyEdges: [(SIMD3<Float>, SIMD3<Float>)] = isBottomFan
                                ? [(v00, v01), (v00, v10), (v01, v10)]
                                : [(v00, v01), (v00, v10), (v01, v10), (v10, v11), (v01, v11)]
                            for (e0, e1) in bellyEdges {
                                if let hit = segCrossParam(pA, pB, SIMD2<Float>(e0.x, e0.z), SIMD2<Float>(e1.x, e1.z)) {
                                    let edgeY = e0.y * (1.0 - hit.u) + e1.y * hit.u
                                    let m = pA * (1.0 - hit.t) + pB * hit.t
                                    let maxBellyY = max(edgeY, sampleEmittedBellyMaxLocalY(localX: m.x, localZ: m.y) ?? edgeY)
                                    let interpY = baseY[k] * (1.0 - hit.t) + baseY[kNext] * hit.t
                                    let needed = (maxBellyY + 1.0) - interpY
                                    if needed > 0.0 {
                                        baseY[k] += needed
                                        baseY[kNext] += needed
                                    }
                                }
                            }
                        }
                    }
                    // 2. Interior coverage check verifying continuous belly support along the edge
                    for sub in 1...9 {
                        let t = Float(sub) * 0.1
                        let m = pA * (1.0 - t) + pB * t
                        guard let hitBellyY = sampleEmittedBellyMaxLocalY(localX: m.x, localZ: m.y) else {
                            validSpire = false
                            break
                        }
                        let interpY = baseY[k] * (1.0 - t) + baseY[kNext] * t
                        let needed = (hitBellyY + 1.0) - interpY
                        if needed > 0.0 {
                            baseY[k] += needed
                            baseY[kNext] += needed
                        }
                    }
                    if !validSpire { break }
                }
                guard validSpire else { continue }

                // Verify no tucked base corner or edge interior pokes out through the emitted top terrain surface!
                for k in 0..<sides {
                    let kNext = (k + 1) % sides
                    for sub in 0...4 {
                        let t = Float(sub) * 0.25
                        let m = baseXZ[k] * (1.0 - t) + baseXZ[kNext] * t
                        let yCheck = baseY[k] * (1.0 - t) + baseY[kNext] * t
                        guard let topHit = topGridForSpires.sampleEmittedSurface(localX: m.x, localZ: m.y, fallbackY: 0.0) else {
                            validSpire = false
                            break
                        }
                        if yCheck > topHit.localY - 1.2 {
                            validSpire = false
                            break
                        }
                    }
                    if !validSpire { break }
                }
                guard validSpire else { continue }

                let spireBase = center + SIMD3<Float>(bx, baseY.reduce(0, +) / Float(sides), bz)
                let dfTip = max(0.0, min(1.0, -tipLocalY / max(1.0, D)))
                let extraSpire = SIMD4<Float>(RideMaterialID.bridge.rawValue, 0.02, dfTip, 1.0)
                let rockCol = SIMD4<Float>(0.18, 0.20, 0.21, 1.0)
                for k in 0..<sides {
                    let kNext = (k + 1) % sides
                    let a0 = Float(k) / Float(sides) * .pi * 2.0
                    let b0 = center + SIMD3<Float>(baseXZ[k].x, baseY[k], baseXZ[k].y)
                    let b1 = center + SIMD3<Float>(baseXZ[kNext].x, baseY[kNext], baseXZ[kNext].y)
                    var n = triNormal(b0, spireTip, b1, fallback: SIMD3<Float>(cos(a0), -0.3, sin(a0)))
                    let mid = (b0 + b1) * 0.5 - spireBase
                    if simd_dot(n, SIMD3<Float>(mid.x, -0.15, mid.z)) < 0 { n = -n }
                    appendTri(b0, spireTip, b1, n: n, c0: rockCol, c1: rockCol * 0.85, c2: rockCol, uv0: SIMD2(0, 0), uv1: SIMD2(0.5, 1), uv2: SIMD2(1, 0), extra: extraSpire, into: &out)
                }
            }
            return topGridForSpires
        }

        return IslandTopSurfaceGrid(
            center: center,
            topRings: topRings,
            segs: segs,
            ringPositions: ringVerts.map { $0.map(\.pos) },
            topRadius: R,
            seed: seed
        )
    }

    // MARK: - Biome-Aware Treeline & Slope-Grounded Island Flora

    private static func populateIslandFlora(
        _ island: SkyIsland,
        topGrid: IslandTopSurfaceGrid,
        conifers: inout [NatureInstance],
        broadleaves: inout [NatureInstance],
        birches: inout [NatureInstance],
        ferns: inout [NatureInstance],
        shrubs: inout [NatureInstance],
        grass: inout [NatureInstance],
        lupines: inout [NatureInstance],
        wildflowers: inout [NatureInstance],
        groundCover: inout [NatureInstance],
        boulders: inout [NatureInstance]
    ) {
        var rng = SkyMeshRNG(seed: island.seed ^ 0x91E1_0DA5)
        let center = island.worldPosition
        let R = island.topRadius
        let pond = island.pondSpec
        let tier = island.sizeTier

        func isDryOnEmittedMesh(lx: Float, lz: Float, meshY: Float) -> Bool {
            let dp = SIMD2<Float>(lx - pond.center.x, lz - pond.center.y)
            let dPond = hypot(dp.x, dp.y)
            let pondEdgeR = island.pondBoundaryRadius(atAngle: atan2(dp.y, dp.x)) * 1.05
            if dPond <= pondEdgeR && meshY <= pond.waterY + 0.12 {
                return false
            }
            if island.hasWaterfall {
                let spec = island.brookPathSpec()
                let u = simd_dot(SIMD2<Float>(lx, lz) - spec.origin, spec.dir) / spec.length
                if u >= island.brookOutletU() - 0.04 && u <= 1.04 {
                    let bs = island.brookSample(atU: max(0.0, min(1.0, u)))
                    let across = abs(simd_dot(SIMD2<Float>(lx, lz) - bs.centerXZ, bs.perp))
                    if across <= bs.halfWidth * 1.12 && meshY <= bs.waterY + 0.12 {
                        return false
                    }
                }
            }
            return true
        }

        /// Verifies that an instanced tree, shrub, or boulder stays strictly inside the island's analytical 3D clearance envelope!
        func fitsClearanceEnvelope(lx: Float, lz: Float, baseLocalY: Float, unitH: Float, unitR: Float, scale: Float) -> Bool {
            let topY = baseLocalY + unitH * scale
            let crownR = unitR * scale
            let probes: [SIMD2<Float>] = [
                SIMD2<Float>(lx, lz),
                SIMD2<Float>(lx + crownR, lz),
                SIMD2<Float>(lx - crownR, lz),
                SIMD2<Float>(lx, lz + crownR),
                SIMD2<Float>(lx, lz - crownR)
            ]
            if tier == .small {
                for p in probes {
                    let d = hypot(p.x, p.y)
                    let hullTop = island.hullRadius(atLocalY: topY)
                    let hullMid = island.hullRadius(atLocalY: baseLocalY + unitH * scale * 0.5)
                    if d > hullTop - 0.15 || d > hullMid - 0.15 { return false }
                }
                return true
            }
            for p in probes {
                let pR = hypot(p.x, p.y)
                let rimR = island.rimEnvelopeRadius(atAngle: atan2(p.y, p.x))
                if pR > rimR - 2.0 { return false }
                let ceilY = island.localSolidTopY(localX: p.x, localZ: p.y)
                if topY > ceilY - 0.25 { return false }
            }
            return true
        }

        struct GroundedPoint {
            let lx: Float
            let lz: Float
            let meshY: Float
            let triNormalY: Float
            let moisture: Float
        }

        func tryGroundCandidate(
            lx: Float,
            lz: Float,
            minTriNormalY: Float,
            maxLocalY: Float
        ) -> GroundedPoint? {
            let s = island.topSurfaceDetails(localX: lx, localZ: lz)
            guard s.waterDepth < 0.04 else { return nil }
            guard s.normalY >= minTriNormalY - 0.06 else { return nil }
            // Check exact local analytical surface normal so trees never perch right on the brink of a steep cliff edge!
            let sEps = max(0.5, min(3.0, R * 0.012))
            let hx0 = island.topSurfaceDetails(localX: lx - sEps, localZ: lz).y
            let hx1 = island.topSurfaceDetails(localX: lx + sEps, localZ: lz).y
            let hz0 = island.topSurfaceDetails(localX: lx, localZ: lz - sEps).y
            let hz1 = island.topSurfaceDetails(localX: lx, localZ: lz + sEps).y
            let exactN = simd_normalize(SIMD3<Float>((hx0 - hx1) / (2.0 * sEps), 1.0, (hz0 - hz1) / (2.0 * sEps)))
            guard exactN.y >= minTriNormalY else { return nil }
            guard let hit = topGrid.sampleEmittedSurface(localX: lx, localZ: lz, fallbackY: s.y) else { return nil }
            guard hit.triNormalY >= minTriNormalY else { return nil }
            guard hit.localY <= maxLocalY else { return nil }
            guard isDryOnEmittedMesh(lx: lx, lz: lz, meshY: hit.localY) else { return nil }
            return GroundedPoint(lx: lx, lz: lz, meshY: hit.localY, triNormalY: min(hit.triNormalY, exactN.y), moisture: s.moisture)
        }

        func sampleDryPoint(
            minFrac: Float,
            maxFrac: Float,
            minTriNormalY: Float = 0.72,
            maxLocalY: Float = 999.0,
            preferValley: Bool = false,
            attempts: Int = 12
        ) -> GroundedPoint? {
            for _ in 0..<attempts {
                let lx: Float
                let lz: Float
                if preferValley && tier != .small {
                    let frac = rng.nextRange(-0.82, 0.84)
                    let val = island.valleyPassCenter(atNormalizedAlong: frac)
                    let vDir = SIMD2<Float>(cos(island.waterfallAngle), sin(island.waterfallAngle))
                    let vPerp = SIMD2<Float>(-vDir.y, vDir.x)
                    let latSign: Float = (rng.nextUnit() < 0.5) ? -1.0 : 1.0
                    let latMag = R * rng.nextRange(0.06, 0.34)
                    let p = val.localXZ + vPerp * (latSign * latMag)
                    let ang = atan2(p.y, p.x)
                    let rimN = min(1.0, SkyIsland.radialNoise(angle: ang, ringFrac: 0.0, seed: island.seed))
                    guard hypot(p.x, p.y) < R * maxFrac * rimN else { continue }
                    lx = p.x; lz = p.y
                } else {
                    let ang = rng.nextRange(0, .pi * 2.0)
                    let frac = sqrt(rng.nextRange(minFrac * minFrac, maxFrac * maxFrac))
                    let rimN = min(1.0, SkyIsland.radialNoise(angle: ang, ringFrac: 0.0, seed: island.seed))
                    let rad = R * frac * rimN
                    lx = cos(ang) * rad
                    lz = sin(ang) * rad
                }
                if let gp = tryGroundCandidate(lx: lx, lz: lz, minTriNormalY: minTriNormalY, maxLocalY: maxLocalY) {
                    return gp
                }
            }
            return nil
        }

        let treeMaxY: Float = (tier == .small) ? 999.0 : (island.treelineLocalY - 1.5)
        let meadowMaxY: Float = (tier == .small) ? 999.0 : (island.treelineLocalY + 4.0)
        let boulderMaxY: Float = (tier == .small) ? 999.0 : (island.snowlineLocalY + 26.0)
        let heroScale = island.heroTreeScale

        // 1. Crowning hero tree on small islets (and valley-bench hero oaks on medium/mega islands!)
        if tier == .small {
            if let heroPt = sampleDryPoint(minFrac: 0.04, maxFrac: SkyIsland.maxHeroOffsetFrac, minTriNormalY: 0.72, maxLocalY: treeMaxY, attempts: 14) {
                let sink: Float = 0.24 + (1.0 - heroPt.triNormalY) * 1.4 * heroScale
                let baseLocalY = heroPt.meshY - sink
                if fitsClearanceEnvelope(lx: heroPt.lx, lz: heroPt.lz, baseLocalY: baseLocalY, unitH: SkyIsland.broadleafUnitHeight, unitR: SkyIsland.broadleafUnitCrownRadius, scale: heroScale) {
                    broadleaves.append(NatureInstance(
                        position: center + SIMD3<Float>(heroPt.lx, baseLocalY, heroPt.lz),
                        scale: heroScale,
                        yaw: rng.nextRange(0, .pi * 2.0),
                        hueShift: rng.nextRange(-0.14, 0.32),
                        swayPhase: rng.nextRange(0, .pi * 2.0),
                        courseDistance: 0
                    ))
                }
            }
        }

        // 2. Lush biome-stratified clustered woodland groves (budgeted smartly per tier so Retina 2880x1720 stays well < 12 ms!)
        let groveCount: Int = switch tier {
        case .small: island.isOuterVista ? max(4, Int(R * 0.12)) : max(7, min(14, Int(R * 0.24)))
        case .medium: max(42, min(68, Int(R * 0.34)))
        case .mega: max(140, min(195, Int(R * 0.36)))
        }
        let treeMaxFrac: Float = (tier == .small) ? SkyIsland.maxCompanionRadialFrac : 0.89

        // Pre-select organic woodland grove anchor centers on medium/mega islands (valley flanks + scenic outer foothills!)
        var groveAnchors: [SIMD2<Float>] = []
        if tier != .small {
            let anchorTarget = (tier == .mega) ? 30 : 14
            for ai in 0..<anchorTarget {
                let outerFoothill = (ai % 4 == 3)
                if let anc = sampleDryPoint(
                    minFrac: outerFoothill ? 0.56 : 0.08,
                    maxFrac: outerFoothill ? 0.86 : 0.82,
                    minTriNormalY: 0.80,
                    maxLocalY: treeMaxY,
                    preferValley: !outerFoothill && ai < (anchorTarget * 60) / 100,
                    attempts: 14
                ) {
                    groveAnchors.append(SIMD2<Float>(anc.lx, anc.lz))
                }
            }
        }

        for gi in 0..<groveCount {
            var candidatePt: GroundedPoint? = nil
            if tier != .small && !groveAnchors.isEmpty && (gi % 5 != 4) {
                let anc = groveAnchors[gi % groveAnchors.count]
                let spread = (tier == .mega) ? rng.nextRange(8.0, 48.0) : rng.nextRange(6.0, 26.0)
                let a = rng.nextRange(0, .pi * 2.0)
                let lx = anc.x + cos(a) * spread
                let lz = anc.y + sin(a) * spread
                let rimN = min(1.0, SkyIsland.radialNoise(angle: atan2(lz, lx), ringFrac: 0.0, seed: island.seed))
                if hypot(lx, lz) < R * treeMaxFrac * rimN {
                    candidatePt = tryGroundCandidate(lx: lx, lz: lz, minTriNormalY: 0.78, maxLocalY: treeMaxY)
                }
            }
            if candidatePt == nil {
                let preferValley = (tier != .small) && (gi < (groveCount * 60) / 100)
                candidatePt = sampleDryPoint(
                    minFrac: tier == .small ? 0.20 : 0.06,
                    maxFrac: treeMaxFrac,
                    minTriNormalY: 0.78,
                    maxLocalY: treeMaxY,
                    preferValley: preferValley,
                    attempts: 16
                )
            }
            guard let pt = candidatePt else {
                continue
            }

            // On medium/mega islands, trees scale down gently approaching alpine treeline (realistic subalpine krummholz taper!)
            let elevFrac = (tier == .small) ? 0.0 : max(0.0, min(1.0, pt.meshY / max(1.0, island.treelineLocalY)))
            let treelineScaleMod: Float = (tier == .small) ? 1.0 : (1.0 - 0.32 * elevFrac)
            let rawScale = (tier == .small)
                ? heroScale * rng.nextRange(0.38, SkyIsland.maxCompanionScaleRatio)
                : heroScale * rng.nextRange(0.48, 0.96) * treelineScaleMod

            // Pick elevation-appropriate species: valley broadleaves & silver birches low, dense alpine conifers higher up!
            let kindRoll = rng.nextUnit()
            let isBroadleaf: Bool
            let isBirch: Bool
            if tier == .small {
                isBroadleaf = kindRoll < 0.54
                isBirch = !isBroadleaf && kindRoll < 0.82
            } else if elevFrac < 0.45 {
                isBroadleaf = kindRoll < 0.42
                isBirch = !isBroadleaf && kindRoll < 0.70
            } else {
                isBroadleaf = kindRoll < 0.08
                isBirch = !isBroadleaf && kindRoll < 0.24
            }

            let treeSc = isBroadleaf || isBirch ? rawScale : (rawScale * 0.94)
            let sink: Float = 0.26 + (1.0 - pt.triNormalY) * 1.45 * treeSc
            let baseLocalY = pt.meshY - sink
            guard fitsClearanceEnvelope(
                lx: pt.lx, lz: pt.lz, baseLocalY: baseLocalY,
                unitH: SkyIsland.broadleafUnitHeight, unitR: SkyIsland.broadleafUnitCrownRadius, scale: treeSc
            ) else { continue }

            let pos = center + SIMD3<Float>(pt.lx, baseLocalY, pt.lz)
            if isBroadleaf {
                broadleaves.append(NatureInstance(
                    position: pos, scale: treeSc, yaw: rng.nextRange(0, .pi * 2.0),
                    hueShift: rng.nextRange(-0.22, 0.38), swayPhase: rng.nextRange(0, .pi * 2.0), courseDistance: 0
                ))
            } else if isBirch {
                birches.append(NatureInstance(
                    position: pos, scale: treeSc, yaw: rng.nextRange(0, .pi * 2.0),
                    hueShift: rng.nextRange(-0.18, 0.35), swayPhase: rng.nextRange(0, .pi * 2.0), courseDistance: 0
                ))
            } else {
                conifers.append(NatureInstance(
                    position: pos, scale: treeSc, yaw: rng.nextRange(0, .pi * 2.0),
                    hueShift: rng.nextRange(-0.15, 0.20), swayPhase: rng.nextRange(0, .pi * 2.0), courseDistance: 0
                ))
            }
        }

        // 3. Woodland shrubs framing alpine tarn shores, stream banks & valley clearings
        let shrubCount: Int = switch tier {
        case .small: island.isOuterVista ? 6 : max(14, min(26, Int(R * 0.48)))
        case .medium: max(28, min(46, Int(R * 0.24)))
        case .mega: max(52, min(78, Int(R * 0.16)))
        }
        for si in 0..<shrubCount {
            var candidate: GroundedPoint? = nil
            if si < shrubCount / 3 && !island.isOuterVista {
                let a = rng.nextRange(0, .pi * 2.0)
                let shoreR = island.pondBoundaryRadius(atAngle: a) * rng.nextRange(1.08, 1.48)
                let lx = pond.center.x + cos(a) * shoreR
                let lz = pond.center.y + sin(a) * shoreR
                if hypot(lx, lz) < R * 0.86 {
                    candidate = tryGroundCandidate(lx: lx, lz: lz, minTriNormalY: 0.76, maxLocalY: meadowMaxY)
                }
            }
            if candidate == nil {
                candidate = sampleDryPoint(minFrac: 0.10, maxFrac: 0.84, minTriNormalY: 0.76, maxLocalY: meadowMaxY, preferValley: tier != .small)
            }
            guard let p = candidate else { continue }
            let sc = rng.nextRange(0.75, tier == .mega ? 1.55 : 1.28)
            let baseLocalY = p.meshY - (0.16 + (1.0 - p.triNormalY) * 0.65 * sc)
            guard fitsClearanceEnvelope(lx: p.lx, lz: p.lz, baseLocalY: baseLocalY, unitH: 2.6, unitR: 1.8, scale: sc) else { continue }
            shrubs.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, baseLocalY, p.lz),
                scale: sc, yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.22, 0.36), swayPhase: rng.nextRange(0, .pi * 2.0), courseDistance: 0
            ))
        }

        guard !island.isOuterVista else { return }

        // 4. Mossy granite boulders framing waterfall lips, alpine tarn shores & mountain talus aprons
        let boulderCount: Int = switch tier {
        case .small: max(5, min(10, Int(R * 0.18)))
        case .medium: max(18, min(30, Int(R * 0.16)))
        case .mega: max(48, min(72, Int(R * 0.14)))
        }
        for bi in 0..<boulderCount {
            var candidate: GroundedPoint? = nil
            if bi < 2 && island.hasWaterfall {
                let sideSign: Float = (bi == 0) ? -1.0 : 1.0
                let ang = island.waterfallAngle + sideSign * max(0.10, island.waterfallWidth * 0.68 / max(5.0, R))
                let rimN = SkyIsland.radialNoise(angle: ang, ringFrac: 0.0, seed: island.seed)
                let rad = R * rimN * rng.nextRange(0.84, 0.92)
                candidate = tryGroundCandidate(lx: cos(ang) * rad, lz: sin(ang) * rad, minTriNormalY: 0.62, maxLocalY: boulderMaxY)
            } else if bi < boulderCount / 2 + 2 {
                let a = rng.nextRange(0, .pi * 2.0)
                let dist = island.pondBoundaryRadius(atAngle: a) * rng.nextRange(1.06, 1.38)
                let lx = pond.center.x + cos(a) * dist
                let lz = pond.center.y + sin(a) * dist
                if hypot(lx, lz) < R * 0.86 {
                    candidate = tryGroundCandidate(lx: lx, lz: lz, minTriNormalY: 0.62, maxLocalY: boulderMaxY)
                }
            }
            if candidate == nil {
                candidate = sampleDryPoint(minFrac: 0.12, maxFrac: 0.84, minTriNormalY: 0.62, maxLocalY: boulderMaxY, preferValley: false)
            }
            guard let p = candidate else { continue }
            let sc = rng.nextRange(0.60, tier == .mega ? 2.15 : 1.38)
            let baseLocalY = p.meshY - (0.34 * sc + (1.0 - p.triNormalY) * 0.90 * sc)
            guard fitsClearanceEnvelope(lx: p.lx, lz: p.lz, baseLocalY: baseLocalY, unitH: 2.2, unitR: 1.9, scale: sc) else { continue }
            boulders.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, baseLocalY, p.lz),
                scale: sc, yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.22, 0.24), swayPhase: 0, courseDistance: 0
            ))
        }

        // 5. Woodland ferns along damp tarn/stream banks & valley shade
        let fernCount: Int = switch tier {
        case .small: max(8, min(16, Int(R * 0.30)))
        case .medium: max(16, min(26, Int(R * 0.15)))
        case .mega: max(26, min(40, Int(R * 0.08)))
        }
        for fi in 0..<fernCount {
            var candidate: GroundedPoint? = nil
            if fi < fernCount / 2 {
                let a = rng.nextRange(0, .pi * 2.0)
                let dist = island.pondBoundaryRadius(atAngle: a) * rng.nextRange(1.04, 1.48)
                let lx = pond.center.x + cos(a) * dist
                let lz = pond.center.y + sin(a) * dist
                if hypot(lx, lz) < R * 0.86 {
                    candidate = tryGroundCandidate(lx: lx, lz: lz, minTriNormalY: 0.78, maxLocalY: meadowMaxY)
                }
            }
            if candidate == nil {
                candidate = sampleDryPoint(minFrac: 0.10, maxFrac: 0.84, minTriNormalY: 0.78, maxLocalY: meadowMaxY, preferValley: true)
            }
            guard let p = candidate else { continue }
            ferns.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, p.meshY - 0.10, p.lz),
                scale: rng.nextRange(0.85, 1.65), yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.18, 0.30), swayPhase: rng.nextRange(0, .pi * 2.0), courseDistance: 0
            ))
        }

        // 6. Meadow ground cover, swaying grass tufts, wildflowers & alpine lupines (strictly below alpine snowline & on gentle terrain!)
        let coverCount: Int = tier == .mega ? 28 : (tier == .medium ? 16 : max(6, min(12, Int(R * 0.22))))
        for _ in 0..<coverCount {
            guard let p = sampleDryPoint(minFrac: 0.10, maxFrac: 0.86, minTriNormalY: 0.78, maxLocalY: meadowMaxY, preferValley: true) else { continue }
            groundCover.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, p.meshY - 0.08, p.lz),
                scale: rng.nextRange(0.95, 1.75), yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.20, 0.35), swayPhase: rng.nextRange(0, .pi * 2.0), courseDistance: 0
            ))
        }

        let grassCount: Int = tier == .mega ? 76 : (tier == .medium ? 44 : max(16, min(32, Int(R * 0.65))))
        for _ in 0..<grassCount {
            guard let p = sampleDryPoint(minFrac: 0.06, maxFrac: 0.88, minTriNormalY: 0.78, maxLocalY: meadowMaxY, preferValley: true) else { continue }
            grass.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, p.meshY - 0.10, p.lz),
                scale: rng.nextRange(1.0, 1.75), yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.15, 0.45), swayPhase: rng.nextRange(0, .pi * 2.0), courseDistance: 0
            ))
        }

        let flowerCount: Int = tier == .mega ? 38 : (tier == .medium ? 22 : max(8, min(16, Int(R * 0.34))))
        for _ in 0..<flowerCount {
            guard let p = sampleDryPoint(minFrac: 0.10, maxFrac: 0.86, minTriNormalY: 0.80, maxLocalY: meadowMaxY, preferValley: true) else { continue }
            wildflowers.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, p.meshY - 0.06, p.lz),
                scale: rng.nextRange(0.95, 1.65), yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.35, 0.25), swayPhase: rng.nextRange(0, .pi * 2.0), courseDistance: 0
            ))
        }

        let lupineCount: Int = tier == .mega ? 24 : (tier == .medium ? 14 : max(4, min(10, Int(R * 0.20))))
        for _ in 0..<lupineCount {
            guard let p = sampleDryPoint(minFrac: 0.12, maxFrac: 0.84, minTriNormalY: 0.80, maxLocalY: meadowMaxY, preferValley: true) else { continue }
            lupines.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, p.meshY - 0.06, p.lz),
                scale: rng.nextRange(0.95, 1.60), yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.25, 0.25), swayPhase: rng.nextRange(0, .pi * 2.0), courseDistance: 0
            ))
        }
    }

    // MARK: - Island Alpine Tarn / Spring Pond & Meandering Stream Water Features (Translucent Pass, effectKind = 6)

    @discardableResult
    private static func appendIslandWaterFeatures(
        _ island: SkyIsland,
        topGrid: IslandTopSurfaceGrid,
        into out: inout [RideVertex]
    ) -> (left: SIMD3<Float>, center: SIMD3<Float>, right: SIMD3<Float>)? {
        let center = island.worldPosition
        let pond = island.pondSpec
        let seed = island.seed
        let phase = Float(seed & 0xFF) * 0.11
        let waterCol = SIMD4<Float>(0.32, 0.78, 0.88, 1.0)
        let upN = SIMD3<Float>(0, 1, 0)

        let pondSegs = (island.sizeTier == .mega) ? 36 : (island.isOuterVista ? 14 : 24)
        let pondCenter3 = center + SIMD3<Float>(pond.center.x, pond.waterY, pond.center.y)
        let pondExtra = SIMD4<Float>(6.0, 0.0, phase, pond.radius)

        // Conforms a candidate water point strictly inside emitted Near LOD top triangles along `anchor -> rawPt`
        // so irregular lobed rims never leave water edges overhanging empty air!
        func conformInsideTop(anchor: SIMD2<Float>, rawPt: SIMD2<Float>, spanSamples: Int) -> SIMD2<Float> {
            func spanSupported(_ candidate: SIMD2<Float>) -> Bool {
                if spanSamples <= 1 {
                    return topGrid.isStrictlyInsideEmittedTop(localX: candidate.x, localZ: candidate.y)
                }
                let inv = 1.0 / Float(spanSamples)
                for k in 1...spanSamples {
                    let q = anchor + (candidate - anchor) * (Float(k) * inv)
                    if !topGrid.isStrictlyInsideEmittedTop(localX: q.x, localZ: q.y) { return false }
                }
                return true
            }
            if spanSupported(rawPt) { return rawPt }
            var lo: Float = 0.0
            var hi: Float = 1.0
            for _ in 0..<14 {
                let mid = (lo + hi) * 0.5
                if spanSupported(anchor + (rawPt - anchor) * mid) {
                    lo = mid
                } else {
                    hi = mid
                }
            }
            return anchor + (rawPt - anchor) * (lo * 0.96)
        }

        // 1. Precompute & conform stream rows FIRST (if this island has a waterfall) so the alpine tarn
        //    shares exact 3D vertices `(sL0, sC0, sR0)` across its outlet opening with 0.000 m step/gap!
        var rowL2: [SIMD2<Float>] = []
        var rowC2: [SIMD2<Float>] = []
        var rowR2: [SIMD2<Float>] = []
        var rowWaterY: [Float] = []
        var rowYL: [Float] = []
        var rowYR: [Float] = []
        var streamSteps = 0
        var streamExtra = SIMD4<Float>(6.0, 1.0, phase, 1.0)

        if island.hasWaterfall {
            let spec = island.brookPathSpec()
            let uStart = island.brookOutletU()
            let steps = (island.sizeTier == .mega) ? 64 : (island.isOuterVista ? 12 : 40)
            streamSteps = steps
            streamExtra = SIMD4<Float>(6.0, 1.0, phase, spec.length * (1.0 - uStart))
            rowL2.reserveCapacity(steps + 1)
            rowC2.reserveCapacity(steps + 1)
            rowR2.reserveCapacity(steps + 1)
            rowWaterY.reserveCapacity(steps + 1)
            rowYL.reserveCapacity(steps + 1)
            rowYR.reserveCapacity(steps + 1)

            // Determine the furthest valid downstream `uMax <= 1.0` strictly inside emitted Near LOD terrain
            // and distribute all `steps` rows monotonically across `uStart...uMax` so the terminal row NEVER folds backward!
            var uMax: Float = 1.0
            let endPt = island.brookSample(atU: 1.0).centerXZ
            if !topGrid.isStrictlyInsideEmittedTop(localX: endPt.x, localZ: endPt.y) {
                var loU = uStart
                var hiU: Float = 1.0
                for _ in 0..<14 {
                    let midU = (loU + hiU) * 0.5
                    let ptU = island.brookSample(atU: midU).centerXZ
                    if topGrid.isStrictlyInsideEmittedTop(localX: ptU.x, localZ: ptU.y) {
                        loU = midU
                    } else {
                        hiU = midU
                    }
                }
                uMax = uStart + (loU - uStart) * 0.996
            }

            for i in 0...steps {
                let vFrac = Float(i) / Float(steps)
                let u = uStart + (uMax - uStart) * vFrac
                let bs = island.brookSample(atU: u)
                let nearRimSamples = (i >= max(0, steps - 6)) ? 24 : 4
                let prevAnchor = (i > 0) ? rowC2[i - 1] : pond.center
                let c2: SIMD2<Float>
                if topGrid.isStrictlyInsideEmittedTop(localX: bs.centerXZ.x, localZ: bs.centerXZ.y) {
                    c2 = bs.centerXZ
                } else {
                    // Fallback anchored to `prevAnchor` (never `pond.center`) so centerline stays strictly forward!
                    var lo: Float = 0.0, hi: Float = 1.0
                    for _ in 0..<12 {
                        let mid = (lo + hi) * 0.5
                        let q = prevAnchor + (bs.centerXZ - prevAnchor) * mid
                        if topGrid.isStrictlyInsideEmittedTop(localX: q.x, localZ: q.y) { lo = mid } else { hi = mid }
                    }
                    c2 = prevAnchor + (bs.centerXZ - prevAnchor) * max(0.05, lo * 0.99)
                }
                let pL2 = conformInsideTop(anchor: c2, rawPt: c2 - bs.perp * bs.halfWidth, spanSamples: nearRimSamples)
                let pR2 = conformInsideTop(anchor: c2, rawPt: c2 + bs.perp * bs.halfWidth, spanSamples: nearRimSamples)
                rowL2.append(pL2)
                rowC2.append(c2)
                rowR2.append(pR2)
                rowWaterY.append(bs.waterY)
            }

            // Ensure every longitudinal bank edge segment `1...steps` stays strictly inside emitted Near LOD terrain
            // even where a concave bay curves inward between adjacent rows (denser near the outer rim)!
            for i in 1...steps {
                let segSamples = (i >= max(1, steps - 5)) ? 39 : 19
                let invSeg = 1.0 / Float(segSamples + 1)
                for _ in 0..<8 {
                    var leftMiss = false
                    var rightMiss = false
                    for sub in 1...segSamples {
                        let tMid = Float(sub) * invSeg
                        let mL = rowL2[i - 1] * (1.0 - tMid) + rowL2[i] * tMid
                        if !topGrid.isStrictlyInsideEmittedTop(localX: mL.x, localZ: mL.y) { leftMiss = true }
                        let mR = rowR2[i - 1] * (1.0 - tMid) + rowR2[i] * tMid
                        if !topGrid.isStrictlyInsideEmittedTop(localX: mR.x, localZ: mR.y) { rightMiss = true }
                        if leftMiss && rightMiss { break }
                    }
                    if !leftMiss && !rightMiss { break }
                    if leftMiss {
                        rowL2[i - 1] = rowC2[i - 1] + (rowL2[i - 1] - rowC2[i - 1]) * 0.85
                        rowL2[i] = rowC2[i] + (rowL2[i] - rowC2[i]) * 0.85
                    }
                    if rightMiss {
                        rowR2[i - 1] = rowC2[i - 1] + (rowR2[i - 1] - rowC2[i - 1]) * 0.85
                        rowR2[i] = rowC2[i] + (rowR2[i] - rowC2[i]) * 0.85
                    }
                }
            }

            // Initialize bank elevations tucked beneath emitted Near LOD terrain, then apply 19-point concavity pass
            for i in 0...steps {
                let emitL = topGrid.sampleEmittedLocalY(localX: rowL2[i].x, localZ: rowL2[i].y, fallbackY: rowWaterY[i])
                let emitR = topGrid.sampleEmittedLocalY(localX: rowR2[i].x, localZ: rowR2[i].y, fallbackY: rowWaterY[i])
                rowYL.append(min(rowWaterY[i], max(rowWaterY[i] - 8.0, emitL - 0.12)))
                rowYR.append(min(rowWaterY[i], max(rowWaterY[i] - 8.0, emitR - 0.12)))
            }
            for i in 1...steps {
                for sub in 1...19 {
                    let tMid = Float(sub) * 0.05
                    let mL = rowL2[i - 1] * (1.0 - tMid) + rowL2[i] * tMid
                    let interpYL = rowYL[i - 1] * (1.0 - tMid) + rowYL[i] * tMid
                    if let hitML = topGrid.sampleEmittedSurface(localX: mL.x, localZ: mL.y, fallbackY: interpYL) {
                        let excessL = interpYL - (hitML.localY - 0.10)
                        if excessL > 0.0 {
                            rowYL[i - 1] -= excessL
                            rowYL[i] -= excessL
                        }
                    }
                    let mR = rowR2[i - 1] * (1.0 - tMid) + rowR2[i] * tMid
                    let interpYR = rowYR[i - 1] * (1.0 - tMid) + rowYR[i] * tMid
                    if let hitMR = topGrid.sampleEmittedSurface(localX: mR.x, localZ: mR.y, fallbackY: interpYR) {
                        let excessR = interpYR - (hitMR.localY - 0.10)
                        if excessR > 0.0 {
                            rowYR[i - 1] -= excessR
                            rowYR[i] -= excessR
                        }
                    }
                }
            }
        }

        // 2. Build the alpine tarn / spring pond closed perimeter ring:
        //    - When feeding a stream, share exact outlet vertices `(sL0, sC0, sR0)` with stream row 0 so the tarn surface
        //      stays level at `pond.waterY` across the outlet opening (`0.000 m` vertical step AND seamless alpha!).
        //    - Run the 19-point concavity tuck loop across ALL dry shoreline edges so zero pond rim segments float!
        var pondPts2: [SIMD2<Float>] = []
        var pondY: [Float] = []
        var pondRimU: [Float] = []
        let hasSharedOutlet: Bool
        if island.hasWaterfall, rowL2.count > 0 {
            let sL0 = rowL2[0], sC0 = rowC2[0], sR0 = rowR2[0]
            @inline(__always)
            func wrapPos(_ a: Float) -> Float {
                var r = a.truncatingRemainder(dividingBy: .pi * 2.0)
                if r < 0 { r += .pi * 2.0 }
                return r
            }
            let angL = atan2(sL0.y - pond.center.y, sL0.x - pond.center.x)
            let angC = atan2(sC0.y - pond.center.y, sC0.x - pond.center.x)
            let angR = atan2(sR0.y - pond.center.y, sR0.x - pond.center.x)
            let outletSpan = wrapPos(angC - angL) + wrapPos(angR - angC)
            if outletSpan > 0.02 && outletSpan < .pi * 1.65 {
                hasSharedOutlet = true
                let drySpan = (.pi * 2.0) - outletSpan
                let drySegs = max(12, pondSegs - 2)
                pondPts2.reserveCapacity(drySegs + 2)
                pondY.reserveCapacity(drySegs + 2)
                pondRimU.reserveCapacity(drySegs + 2)
                // Indices 0, 1, 2 match stream row 0 `(left, center, right)` verbatim!
                pondPts2.append(sL0); pondY.append(rowYL[0]); pondRimU.append(1.0)
                pondPts2.append(sC0); pondY.append(pond.waterY); pondRimU.append(0.45) // open outlet water (full opacity!)
                pondPts2.append(sR0); pondY.append(rowYR[0]); pondRimU.append(1.0)
                for k in 1..<drySegs {
                    let a = angR + drySpan * (Float(k) / Float(drySegs))
                    let r = island.pondBoundaryRadius(atAngle: a) * 1.02
                    let rawPt = SIMD2<Float>(pond.center.x + cos(a) * r, pond.center.y + sin(a) * r)
                    let pt = conformInsideTop(anchor: pond.center, rawPt: rawPt, spanSamples: 1)
                    let emit = topGrid.sampleEmittedLocalY(localX: pt.x, localZ: pt.y, fallbackY: pond.waterY)
                    pondPts2.append(pt)
                    pondY.append(min(pond.waterY, max(pond.waterY - 6.0, emit - 0.08)))
                    pondRimU.append(1.0)
                }
            } else {
                hasSharedOutlet = false
            }
        } else {
            hasSharedOutlet = false
        }

        if !hasSharedOutlet {
            pondPts2.reserveCapacity(pondSegs)
            pondY.reserveCapacity(pondSegs)
            pondRimU.reserveCapacity(pondSegs)
            for i in 0..<pondSegs {
                let a = Float(i) / Float(pondSegs) * (.pi * 2.0)
                let r = island.pondBoundaryRadius(atAngle: a) * 1.02
                let rawPt = SIMD2<Float>(pond.center.x + cos(a) * r, pond.center.y + sin(a) * r)
                let pt = conformInsideTop(anchor: pond.center, rawPt: rawPt, spanSamples: 1)
                let emit = topGrid.sampleEmittedLocalY(localX: pt.x, localZ: pt.y, fallbackY: pond.waterY)
                pondPts2.append(pt)
                pondY.append(min(pond.waterY, max(pond.waterY - 6.0, emit - 0.08)))
                pondRimU.append(1.0)
            }
        }

        // 19-point concavity tuck across EVERY dry pond shoreline edge (skipping open outlet edges 0->1 and 1->2!)
        let pondCount = pondPts2.count
        let dryStartIdx = hasSharedOutlet ? 2 : 0
        for i in dryStartIdx..<pondCount {
            let j = (i + 1) % pondCount
            for sub in 1...19 {
                let tMid = Float(sub) * 0.05
                let m = pondPts2[i] * (1.0 - tMid) + pondPts2[j] * tMid
                let interpY = pondY[i] * (1.0 - tMid) + pondY[j] * tMid
                if let hit = topGrid.sampleEmittedSurface(localX: m.x, localZ: m.y, fallbackY: interpY) {
                    let excess = interpY - (hit.localY - 0.08)
                    if excess > 0.0 {
                        pondY[i] -= excess
                        pondY[j] -= excess
                    }
                }
            }
        }
        // Keep shared outlet corners synchronized if adjacent dry shoreline edges lowered vertex 0 or 2 (monotone lower only!)
        if hasSharedOutlet {
            rowYL[0] = min(rowYL[0], pondY[0])
            rowYR[0] = min(rowYR[0], pondY[2])
            pondY[0] = rowYL[0]
            pondY[2] = rowYR[0]
        }

        // Emit alpine tarn / spring pond fan triangles
        for i in 0..<pondCount {
            let j = (i + 1) % pondCount
            let p0 = center + SIMD3<Float>(pondPts2[i].x, pondY[i], pondPts2[i].y)
            let p1 = center + SIMD3<Float>(pondPts2[j].x, pondY[j], pondPts2[j].y)
            let v0 = Float(i) / Float(pondCount)
            let v1 = Float(i + 1) / Float(pondCount)
            out.append(RideVertex(position: pondCenter3, normal: upN, color: waterCol, uv: SIMD2(0.0, v0),         extra: pondExtra))
            out.append(RideVertex(position: p0,          normal: upN, color: waterCol, uv: SIMD2(pondRimU[i], v0), extra: pondExtra))
            out.append(RideVertex(position: p1,          normal: upN, color: waterCol, uv: SIMD2(pondRimU[j], v1), extra: pondExtra))
        }

        guard island.hasWaterfall else { return nil }

        // 3. Emit 3-column stream strip (leftBank, center, rightBank) sharing row 0 with tarn & row `steps` with waterfall!
        var prevL = SIMD3<Float>.zero
        var prevC = SIMD3<Float>.zero
        var prevR = SIMD3<Float>.zero
        var prevV: Float = 0
        for i in 0...streamSteps {
            let vFrac = Float(i) / Float(streamSteps)
            let pL = center + SIMD3<Float>(rowL2[i].x, rowYL[i], rowL2[i].y)
            let pC = center + SIMD3<Float>(rowC2[i].x, rowWaterY[i], rowC2[i].y)
            let pR = center + SIMD3<Float>(rowR2[i].x, rowYR[i], rowR2[i].y)

            if i > 0 {
                // Left half quad
                out.append(RideVertex(position: prevL, normal: upN, color: waterCol, uv: SIMD2(0.0, prevV), extra: streamExtra))
                out.append(RideVertex(position: pL,    normal: upN, color: waterCol, uv: SIMD2(0.0, vFrac), extra: streamExtra))
                out.append(RideVertex(position: prevC, normal: upN, color: waterCol, uv: SIMD2(0.5, prevV), extra: streamExtra))
                out.append(RideVertex(position: prevC, normal: upN, color: waterCol, uv: SIMD2(0.5, prevV), extra: streamExtra))
                out.append(RideVertex(position: pL,    normal: upN, color: waterCol, uv: SIMD2(0.0, vFrac), extra: streamExtra))
                out.append(RideVertex(position: pC,    normal: upN, color: waterCol, uv: SIMD2(0.5, vFrac), extra: streamExtra))
                // Right half quad
                out.append(RideVertex(position: prevC, normal: upN, color: waterCol, uv: SIMD2(0.5, prevV), extra: streamExtra))
                out.append(RideVertex(position: pC,    normal: upN, color: waterCol, uv: SIMD2(0.5, vFrac), extra: streamExtra))
                out.append(RideVertex(position: prevR, normal: upN, color: waterCol, uv: SIMD2(1.0, prevV), extra: streamExtra))
                out.append(RideVertex(position: prevR, normal: upN, color: waterCol, uv: SIMD2(1.0, prevV), extra: streamExtra))
                out.append(RideVertex(position: pC,    normal: upN, color: waterCol, uv: SIMD2(0.5, vFrac), extra: streamExtra))
                out.append(RideVertex(position: pR,    normal: upN, color: waterCol, uv: SIMD2(1.0, vFrac), extra: streamExtra))
            }
            prevL = pL
            prevC = pC
            prevR = pR
            prevV = vFrac
        }
        return (left: prevL, center: prevC, right: prevR)
    }

    // MARK: - Plunging Island Waterfall Mist Curtain (Translucent Pass, effectKind = 0)

    private static func appendIslandWaterfall(
        _ island: SkyIsland,
        terminalCrest: (left: SIMD3<Float>, center: SIMD3<Float>, right: SIMD3<Float>)?,
        islandTriangles: ArraySlice<RideVertex>,
        into out: inout [RideVertex]
    ) {
        let ang = island.waterfallAngle
        let dir = SIMD3<Float>(cos(ang), 0, sin(ang))
        let tangent = SIMD3<Float>(-sin(ang), 0, cos(ang))
        // Construct row 0 directly from the meandering stream's exact 3-vertex terminal crest (left, center, right)
        // so BOTH outer rock-tucked corners AND the spillway center connect with 0.000 m seam gap!
        let brookEnd = island.brookSample(atU: 1.0)
        let defaultCenter = island.worldPosition + SIMD3<Float>(brookEnd.centerXZ.x, brookEnd.waterY, brookEnd.centerXZ.y)
        let rawBrookPerp = SIMD3<Float>(brookEnd.perp.x, 0, brookEnd.perp.y)
        let flipPerp = simd_dot(rawBrookPerp, tangent) < 0
        let alignedPerp = flipPerp ? -rawBrookPerp : rawBrookPerp
        let startCenter = terminalCrest?.center ?? defaultCenter
        let startLeft: SIMD3<Float>
        let startRight: SIMD3<Float>
        if let crest = terminalCrest {
            startLeft = flipPerp ? crest.right : crest.left
            startRight = flipPerp ? crest.left : crest.right
        } else {
            startLeft = startCenter - alignedPerp * brookEnd.halfWidth
            startRight = startCenter + alignedPerp * brookEnd.halfWidth
        }
        let startLeftHoriz = SIMD3<Float>(startLeft.x - startCenter.x, 0, startLeft.z - startCenter.z)
        let startRightHoriz = SIMD3<Float>(startRight.x - startCenter.x, 0, startRight.z - startCenter.z)
        let leftYOff = startLeft.y - startCenter.y
        let rightYOff = startRight.y - startCenter.y

        let startMaxHalfW = max(simd_length(startLeftHoriz), simd_length(startRightHoriz))
        let targetHalfW = max(startMaxHalfW, max(1.8, island.waterfallWidth * 0.56))
        let drop = max(24.0, island.waterfallDrop)
        let outReach = max(5.5, min(18.0, island.topRadius * 0.036))

        // Prefilter this island's emitted Near LOD triangles to the waterfall sector for fast exact cliff-clearance raycasts
        struct LocalTri {
            let a, b, c: SIMD3<Float>
            let minY, maxY: Float
            let minTan, maxTan: Float
            let isTop: Bool
        }
        let tanLimit = targetHalfW * 1.95 + 38.0
        let minYLimit = startCenter.y - drop - 16.0
        var localTris: [LocalTri] = []
        localTris.reserveCapacity(256)
        var ti = islandTriangles.startIndex
        let tEnd = islandTriangles.endIndex
        while ti + 2 < tEnd {
            let va = islandTriangles[ti], vb = islandTriangles[ti + 1], vc = islandTriangles[ti + 2]
            ti += 3
            let a = va.position, b = vb.position, c = vc.position
            let maxY = max(a.y, max(b.y, c.y))
            if maxY < minYLimit { continue }
            let dA = simd_dot(a - startCenter, dir)
            let dB = simd_dot(b - startCenter, dir)
            let dC = simd_dot(c - startCenter, dir)
            if max(dA, max(dB, dC)) < -48.0 { continue }
            let tA = simd_dot(a - startCenter, tangent)
            let tB = simd_dot(b - startCenter, tangent)
            let tC = simd_dot(c - startCenter, tangent)
            let minTan = min(tA, min(tB, tC))
            let maxTan = max(tA, max(tB, tC))
            if maxTan < -tanLimit || minTan > tanLimit { continue }
            localTris.append(LocalTri(
                a: a, b: b, c: c,
                minY: min(a.y, min(b.y, c.y)), maxY: maxY,
                minTan: minTan, maxTan: maxTan,
                isTop: va.extra.w < 0.5 && vb.extra.w < 0.5 && vc.extra.w < 0.5
            ))
        }

        // Exact Möller-Trumbore horizontal raycast from deep inside the island outward along `+dir`:
        // returns the furthest rock reach `s` (relative to `startCenter` along `dir`) at `(point.y, pointTan)`.
        func maxIslandReachAlongDir(at point: SIMD3<Float>) -> Float? {
            let rayOrig = point - dir * 160.0
            let py = point.y
            let pTan = simd_dot(point - startCenter, tangent)
            var bestHitS: Float? = nil
            for tri in localTris {
                if py < tri.minY - 0.05 || py > tri.maxY + 0.05 { continue }
                if pTan < tri.minTan - 0.05 || pTan > tri.maxTan + 0.05 { continue }
                let e1 = tri.b - tri.a
                let e2 = tri.c - tri.a
                let h = simd_cross(dir, e2)
                let det = simd_dot(e1, h)
                if abs(det) < 1e-7 { continue }
                let invDet = 1.0 / det
                let s = rayOrig - tri.a
                let u = invDet * simd_dot(s, h)
                if u < -1e-4 || u > 1.0 + 1e-4 { continue }
                let q = simd_cross(s, e1)
                let v = invDet * simd_dot(dir, q)
                if v < -1e-4 || (u + v) > 1.0 + 1e-4 { continue }
                let tRay = invDet * simd_dot(e2, q)
                if tRay >= 0.0 {
                    let hitPt = rayOrig + dir * tRay
                    let hitS = simd_dot(hitPt - startCenter, dir)
                    bestHitS = bestHitS.map { max($0, hitS) } ?? hitS
                }
            }
            return bestHitS
        }

        func maxTopSurfaceY(atXZ xz: SIMD2<Float>) -> Float? {
            var bestY: Float? = nil
            for tri in localTris where tri.isTop {
                let a = tri.a, b = tri.b, c = tri.c
                let v0x = b.x - a.x, v0z = b.z - a.z
                let v1x = c.x - a.x, v1z = c.z - a.z
                let v2x = xz.x - a.x, v2z = xz.y - a.z
                let denom = v0x * v1z - v1x * v0z
                if abs(denom) < 1e-6 { continue }
                let inv = 1.0 / denom
                let u = (v2x * v1z - v1x * v2z) * inv
                let v = (v0x * v2z - v2x * v0z) * inv
                if u >= -0.002 && v >= -0.002 && (u + v) <= 1.002 {
                    let y = a.y + (b.y - a.y) * u + (c.y - a.y) * v
                    bestY = bestY.map { max($0, y) } ?? y
                }
            }
            return bestY
        }

        // Dense top-brow row schedule so the spillway lip glides smoothly over the rim and arcs tightly past any cliff overhang!
        let vs: [Float] = (island.sizeTier == .mega)
            ? [0.0, 0.004, 0.010, 0.018, 0.028, 0.042, 0.060, 0.082, 0.11, 0.145, 0.185, 0.23, 0.28, 0.34, 0.40, 0.47, 0.54, 0.62, 0.70, 0.78, 0.86, 0.93, 1.0]
            : [0.0, 0.005, 0.014, 0.028, 0.048, 0.075, 0.11, 0.155, 0.21, 0.28, 0.36, 0.45, 0.55, 0.66, 0.77, 0.88, 1.0]
        let rowCount = vs.count

        var leftPts: [SIMD3<Float>] = []
        var centerPts: [SIMD3<Float>] = []
        var rightPts: [SIMD3<Float>] = []
        leftPts.reserveCapacity(rowCount)
        centerPts.reserveCapacity(rowCount)
        rightPts.reserveCapacity(rowCount)

        for i in 0..<rowCount {
            let t = vs[i]
            if i == 0 {
                leftPts.append(startLeft)
                centerPts.append(startCenter)
                rightPts.append(startRight)
            } else {
                let blend = min(1.0, t / 0.16)
                let smoothBlend = blend * blend * (3.0 - 2.0 * blend)
                let horizOut: Float = pow(t, 0.45) * outReach
                let yDrop: Float = -pow(t, 1.35) * drop
                let widthFlare: Float = 1.0 + t * 0.68
                let curLeftVec = (startLeftHoriz * (1.0 - smoothBlend) + (-tangent * targetHalfW) * smoothBlend) * widthFlare
                let curRightVec = (startRightHoriz * (1.0 - smoothBlend) + (tangent * targetHalfW) * smoothBlend) * widthFlare
                let mid = startCenter + dir * horizOut + SIMD3<Float>(0, yDrop, 0)
                // Rapidly level out bank tuck right past row 0 so the spillway lip clears the overhanging rim cleanly
                let edgeFade = max(0.0, 1.0 - t / 0.03)
                centerPts.append(mid)
                leftPts.append(mid + curLeftVec + SIMD3<Float>(0, leftYOff * edgeFade, 0))
                rightPts.append(mid + curRightVec + SIMD3<Float>(0, rightYOff * edgeFade, 0))
            }
        }

        // Helper: clear a row's 3 columns independently first, then clear 1/8 interior stations using minimum-norm
        // weighted pushes so diagonal banks NEVER drag the center column out into a floating mid-air water shelf!
        func clearRowOutward(_ rowIdx: Int, margin: Float) {
            if let hitL = maxIslandReachAlongDir(at: leftPts[rowIdx]) {
                let need = (hitL + margin) - simd_dot(leftPts[rowIdx] - startCenter, dir)
                if need > 0.0 { leftPts[rowIdx] += dir * need }
            }
            if let hitC = maxIslandReachAlongDir(at: centerPts[rowIdx]) {
                let need = (hitC + margin) - simd_dot(centerPts[rowIdx] - startCenter, dir)
                if need > 0.0 { centerPts[rowIdx] += dir * need }
            }
            if let hitR = maxIslandReachAlongDir(at: rightPts[rowIdx]) {
                let need = (hitR + margin) - simd_dot(rightPts[rowIdx] - startCenter, dir)
                if need > 0.0 { rightPts[rowIdx] += dir * need }
            }
            for k in 1...7 {
                let s = Float(k) * 0.125
                let w0 = 1.0 - s
                let w1 = s
                let invNorm = 1.0 / (w0 * w0 + w1 * w1)

                let pL = leftPts[rowIdx] * w0 + centerPts[rowIdx] * w1
                if let hitS = maxIslandReachAlongDir(at: pL) {
                    let needed = (hitS + margin) - simd_dot(pL - startCenter, dir)
                    if needed > 0.0 {
                        leftPts[rowIdx] += dir * (needed * w0 * invNorm)
                        centerPts[rowIdx] += dir * (needed * w1 * invNorm)
                    }
                }
                let pR = centerPts[rowIdx] * w0 + rightPts[rowIdx] * w1
                if let hitS = maxIslandReachAlongDir(at: pR) {
                    let needed = (hitS + margin) - simd_dot(pR - startCenter, dir)
                    if needed > 0.0 {
                        centerPts[rowIdx] += dir * (needed * w0 * invNorm)
                        rightPts[rowIdx] += dir * (needed * w1 * invNorm)
                    }
                }
            }
        }

        // Helper: enforce monotone non-receding curtain profile independently per column down the waterfall
        func enforceMonotoneOutward() {
            let minRow1Step: Float = 0.4
            let sL0 = simd_dot(leftPts[0] - startCenter, dir) + minRow1Step
            let sC0 = simd_dot(centerPts[0] - startCenter, dir) + minRow1Step
            let sR0 = simd_dot(rightPts[0] - startCenter, dir) + minRow1Step
            let curL1 = simd_dot(leftPts[1] - startCenter, dir)
            let curC1 = simd_dot(centerPts[1] - startCenter, dir)
            let curR1 = simd_dot(rightPts[1] - startCenter, dir)
            if curL1 < sL0 { leftPts[1] += dir * (sL0 - curL1) }
            if curC1 < sC0 { centerPts[1] += dir * (sC0 - curC1) }
            if curR1 < sR0 { rightPts[1] += dir * (sR0 - curR1) }

            for i in 2..<rowCount {
                let prevL = simd_dot(leftPts[i - 1] - startCenter, dir)
                let prevC = simd_dot(centerPts[i - 1] - startCenter, dir)
                let prevR = simd_dot(rightPts[i - 1] - startCenter, dir)
                let curL = simd_dot(leftPts[i] - startCenter, dir)
                let curC = simd_dot(centerPts[i] - startCenter, dir)
                let curR = simd_dot(rightPts[i] - startCenter, dir)
                if curL < prevL { leftPts[i] += dir * (prevL - curL) }
                if curC < prevC { centerPts[i] += dir * (prevC - curC) }
                if curR < prevR { rightPts[i] += dir * (prevR - curR) }
            }
        }

        // Helper: clear an ACTUAL emitted triangle `(a, b, c)` across a 1/8 barycentric interior grid PLUS 1/16 edge
        // stations (covering all 3 edges, shared diagonals `c0-l1`/`c1-r0`, and interior planes) using minimum-norm weights!
        func clearEmittedTriangle(_ a: inout SIMD3<Float>, _ b: inout SIMD3<Float>, _ c: inout SIMD3<Float>, margin: Float) -> Bool {
            var modified = false
            @inline(__always)
            func pushBary(_ u: Float, _ v: Float, _ w: Float) {
                let q = a * u + b * v + c * w
                if let hitS = maxIslandReachAlongDir(at: q) {
                    let needed = (hitS + margin) - simd_dot(q - startCenter, dir)
                    if needed > 0.0 {
                        let scale = needed / (u * u + v * v + w * w)
                        if u > 0.0 { a += dir * (u * scale) }
                        if v > 0.0 { b += dir * (v * scale) }
                        if w > 0.0 { c += dir * (w * scale) }
                        modified = true
                    }
                }
            }
            // Dense 1/16 stations along all 3 triangle edges (including shared diagonals & translucent outer borders)
            for k in 1...15 {
                let t = Float(k) * 0.0625
                let s = 1.0 - t
                pushBary(s, t, 0.0)
                pushBary(0.0, s, t)
                pushBary(t, 0.0, s)
            }
            // 1/8 interior barycentric stations
            let step: Float = 0.125
            for iu in 1...7 {
                let u = Float(iu) * step
                for iv in 1..<(8 - iu) {
                    let v = Float(iv) * step
                    let w = 1.0 - u - v
                    pushBary(u, v, w)
                }
            }
            return modified
        }

        // Pass 1: Clear row 1 past the rim and skim spillway brow cleanly without EVER climbing uphill above row 0!
        clearRowOutward(1, margin: 1.20)
        var centerLiftY = centerPts[1].y
        for frac: Float in [0.25, 0.50, 0.75, 1.0] {
            let sp = centerPts[0] * (1.0 - frac) + centerPts[1] * frac
            if let terY = maxTopSurfaceY(atXZ: SIMD2<Float>(sp.x, sp.z)) {
                let reqY1 = centerPts[0].y + ((terY + 0.25) - centerPts[0].y) / frac
                centerLiftY = max(centerLiftY, min(centerPts[0].y, max(terY + 0.25, reqY1)))
            }
        }
        centerLiftY = min(centerLiftY, centerPts[0].y) // waterfall centerline NEVER climbs uphill above crest row 0!
        var row1Lifted = false
        if centerLiftY > centerPts[1].y {
            centerPts[1].y = centerLiftY
            row1Lifted = true
        }
        // Resolve outer bank brow elevations independently (capped <= centerPts[0].y) so bank terrain never hoists center!
        for isLeft in [true, false] {
            let p0 = isLeft ? leftPts[0] : rightPts[0]
            let p1 = isLeft ? leftPts[1] : rightPts[1]
            var bankLiftY = p1.y
            for frac: Float in [0.25, 0.50, 0.75, 1.0] {
                let sp = p0 * (1.0 - frac) + p1 * frac
                if let terY = maxTopSurfaceY(atXZ: SIMD2<Float>(sp.x, sp.z)) {
                    bankLiftY = max(bankLiftY, min(centerPts[0].y, terY + 0.20))
                }
            }
            bankLiftY = min(bankLiftY, centerPts[0].y)
            if bankLiftY > p1.y {
                if isLeft { leftPts[1].y = bankLiftY } else { rightPts[1].y = bankLiftY }
                row1Lifted = true
            }
        }
        if row1Lifted {
            clearRowOutward(1, margin: 1.20)
        }
        for i in 2..<rowCount {
            clearRowOutward(i, margin: 1.20)
        }
        enforceMonotoneOutward()

        // Pass 2: Verify the 4 ACTUAL emitted triangles per strip (`(l0,l1,c0)`, `(c0,l1,c1)`, `(c0,c1,r0)`, `(r0,c1,r1)`)
        //         across 1/16 edges + 1/8 interiors so diagonal planes & twisted quads NEVER clip overhanging cliff rock!
        for _ in 0..<3 {
            var anyPushed = false
            for i in 2..<rowCount {
                var l0 = leftPts[i - 1],   c0 = centerPts[i - 1],   r0 = rightPts[i - 1]
                var l1 = leftPts[i],       c1 = centerPts[i],       r1 = rightPts[i]
                if clearEmittedTriangle(&l0, &l1, &c0, margin: 1.20) { anyPushed = true }
                if clearEmittedTriangle(&c0, &l1, &c1, margin: 1.20) { anyPushed = true }
                if clearEmittedTriangle(&c0, &c1, &r0, margin: 1.20) { anyPushed = true }
                if clearEmittedTriangle(&r0, &c1, &r1, margin: 1.20) { anyPushed = true }
                leftPts[i - 1] = l0;   centerPts[i - 1] = c0;   rightPts[i - 1] = r0
                leftPts[i] = l1;       centerPts[i] = c1;       rightPts[i] = r1
            }
            if !anyPushed { break }
            enforceMonotoneOutward()
        }

        let phase = Float(island.seed & 0xFF) * 0.07
        let col = SIMD4<Float>(0.90, 0.97, 1.0, 1.0)
        for i in 0..<(rowCount - 1) {
            let l0 = leftPts[i],   c0 = centerPts[i],   r0 = rightPts[i]
            let l1 = leftPts[i + 1], c1 = centerPts[i + 1], r1 = rightPts[i + 1]
            let v0 = vs[i], v1 = vs[i + 1]
            let n = dir
            let e0 = SIMD4<Float>(0.0, v0, phase, drop)
            let e1 = SIMD4<Float>(0.0, v1, phase, drop)
            // Left half
            out.append(RideVertex(position: l0, normal: n, color: col, uv: SIMD2(0.0, v0), extra: e0))
            out.append(RideVertex(position: l1, normal: n, color: col, uv: SIMD2(0.0, v1), extra: e1))
            out.append(RideVertex(position: c0, normal: n, color: col, uv: SIMD2(0.5, v0), extra: e0))
            out.append(RideVertex(position: c0, normal: n, color: col, uv: SIMD2(0.5, v0), extra: e0))
            out.append(RideVertex(position: l1, normal: n, color: col, uv: SIMD2(0.0, v1), extra: e1))
            out.append(RideVertex(position: c1, normal: n, color: col, uv: SIMD2(0.5, v1), extra: e1))
            // Right half
            out.append(RideVertex(position: c0, normal: n, color: col, uv: SIMD2(0.5, v0), extra: e0))
            out.append(RideVertex(position: c1, normal: n, color: col, uv: SIMD2(0.5, v1), extra: e1))
            out.append(RideVertex(position: r0, normal: n, color: col, uv: SIMD2(1.0, v0), extra: e0))
            out.append(RideVertex(position: r0, normal: n, color: col, uv: SIMD2(1.0, v0), extra: e0))
            out.append(RideVertex(position: c1, normal: n, color: col, uv: SIMD2(0.5, v1), extra: e1))
            out.append(RideVertex(position: r1, normal: n, color: col, uv: SIMD2(1.0, v1), extra: e1))
        }
    }

    // MARK: - Diegetic Updraft & Downdraft Helical Mist Ribbons (effectKind = 1 updraft, 2 downdraft)

    private static func appendThermalVisuals(_ thermal: SkyThermalZone, into out: inout [RideVertex]) {
        let isUpdraft = (thermal.kind == .updraft)
        let effectKind: Float = isUpdraft ? 1.0 : 2.0
        let height = max(24.0, thermal.topY - thermal.baseY)
        let centerXZ = SIMD3<Float>(thermal.basePosition.x, thermal.baseY, thermal.basePosition.z)

        let color = isUpdraft
            ? SIMD4<Float>(1.00, 0.72, 0.22, 1.0)
            : SIMD4<Float>(0.28, 0.36, 0.96, 1.0)

        let strandCount = 4
        let steps = 28
        let turns: Float = isUpdraft ? 2.65 : -2.15
        let ribbonHalfW: Float = isUpdraft ? 1.75 : 1.95

        for sIdx in 0..<strandCount {
            let baseAngle = Float(sIdx) / Float(strandCount) * .pi * 2.0
            let phase = Float(thermal.id) * 1.37 + Float(sIdx) * 1.618
            let radiusScale: Float = (sIdx % 2 == 0) ? 0.78 : 0.52

            var prevInner = SIMD3<Float>.zero
            var prevOuter = SIMD3<Float>.zero
            var prevV: Float = 0

            for i in 0...steps {
                let v = Float(i) / Float(steps)
                let y = v * height
                let flare: Float = isUpdraft ? (0.72 + 0.44 * v) : (1.16 - 0.36 * v)
                let r = thermal.radius * radiusScale * flare
                let theta = baseAngle + v * turns * .pi * 2.0
                let radial = SIMD3<Float>(cos(theta), 0, sin(theta))
                let centerPt = centerXZ + SIMD3<Float>(radial.x * r, y, radial.z * r)

                let upTilt = SIMD3<Float>(0, ribbonHalfW, 0)
                let radialTilt = radial * (ribbonHalfW * 0.48)
                let innerPt = centerPt - upTilt - radialTilt
                let outerPt = centerPt + upTilt + radialTilt

                if i > 0 {
                    let e0 = SIMD4<Float>(effectKind, prevV, phase, height)
                    let e1 = SIMD4<Float>(effectKind, v, phase, height)
                    out.append(RideVertex(position: prevInner, normal: radial, color: color, uv: SIMD2(0, prevV), extra: e0))
                    out.append(RideVertex(position: innerPt,   normal: radial, color: color, uv: SIMD2(0, v),     extra: e1))
                    out.append(RideVertex(position: prevOuter, normal: radial, color: color, uv: SIMD2(1, prevV), extra: e0))
                    out.append(RideVertex(position: prevOuter, normal: radial, color: color, uv: SIMD2(1, prevV), extra: e0))
                    out.append(RideVertex(position: innerPt,   normal: radial, color: color, uv: SIMD2(0, v),     extra: e1))
                    out.append(RideVertex(position: outerPt,   normal: radial, color: color, uv: SIMD2(1, v),     extra: e1))
                }
                prevInner = innerPt
                prevOuter = outerPt
                prevV = v
            }
        }
    }

    // MARK: - Diegetic Horizontal 3D Jet Stream Slipstream Ribbons (effectKind = 3)

    private static func appendJetStreamVisuals(_ jet: SkyJetStream, field: SkyIslandsField, into out: inout [RideVertex]) {
        let stepMeters: Float = 7.5
        let steps = max(8, Int(ceil(jet.length / stepMeters)))
        let strandCount = 5
        let ribbonHalfW: Float = 1.45
        let hRight = SIMD3<Float>(jet.perpXZ.x, 0, jet.perpXZ.y)
        let color = SIMD4<Float>(0.24, 0.94, 0.92, 1.0)

        for sIdx in 0..<strandCount {
            let strandAng = Float(sIdx) / Float(strandCount) * .pi * 2.0
            let phase = Float(jet.id) * 2.13 + Float(sIdx) * 1.25
            let ringR = jet.tubeRadius * ((sIdx % 2 == 0) ? 0.68 : 0.42)

            var prevA = SIMD3<Float>.zero
            var prevB = SIMD3<Float>.zero
            var prevU: Float = 0

            for i in 0...steps {
                let u = Float(i) / Float(steps)
                let centerPos = jet.continuousCenterPosition(in: field, atU: u)

                let twist = strandAng + u * 2.2
                let offset = hRight * (cos(twist) * ringR) + SIMD3<Float>(0, sin(twist) * ringR * 0.62, 0)
                let pt = centerPos + offset

                let sideVec = hRight * (-sin(twist) * ribbonHalfW) + SIMD3<Float>(0, cos(twist) * ribbonHalfW * 0.72, 0)
                let pA = pt - sideVec
                let pB = pt + sideVec
                let n = simd_normalize(offset + SIMD3<Float>(0, 0.1, 0))

                if i > 0 {
                    let e0 = SIMD4<Float>(3.0, prevU, phase, jet.length)
                    let e1 = SIMD4<Float>(3.0, u, phase, jet.length)
                    out.append(RideVertex(position: prevA, normal: n, color: color, uv: SIMD2(0, prevU), extra: e0))
                    out.append(RideVertex(position: pA,    normal: n, color: color, uv: SIMD2(0, u),     extra: e1))
                    out.append(RideVertex(position: prevB, normal: n, color: color, uv: SIMD2(1, prevU), extra: e0))
                    out.append(RideVertex(position: prevB, normal: n, color: color, uv: SIMD2(1, prevU), extra: e0))
                    out.append(RideVertex(position: pA,    normal: n, color: color, uv: SIMD2(0, u),     extra: e1))
                    out.append(RideVertex(position: pB,    normal: n, color: color, uv: SIMD2(1, u),     extra: e1))
                }
                prevA = pA
                prevB = pB
                prevU = u
            }
        }
    }

    // MARK: - Geometry Helpers

    @inline(__always)
    private static func triNormal(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, fallback: SIMD3<Float>) -> SIMD3<Float> {
        let n = simd_cross(b - a, c - a)
        let lenSq = simd_length_squared(n)
        return lenSq > 1e-8 ? (n / sqrt(lenSq)) : fallback
    }

    @inline(__always)
    private static func appendTri(
        _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>,
        n: SIMD3<Float>,
        c0: SIMD4<Float>, c1: SIMD4<Float>, c2: SIMD4<Float>,
        uv0: SIMD2<Float>, uv1: SIMD2<Float>, uv2: SIMD2<Float>,
        extra: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        out.append(RideVertex(position: a, normal: n, color: c0, uv: uv0, extra: extra))
        out.append(RideVertex(position: b, normal: n, color: c1, uv: uv1, extra: extra))
        out.append(RideVertex(position: c, normal: n, color: c2, uv: uv2, extra: extra))
    }
}

private struct SkyMeshRNG {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed == 0 ? 0xD1B54A32D192ED03 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func nextUnit() -> Float { Float(next() >> 40) / Float(1 << 24) }
    mutating func nextRange(_ lo: Float, _ hi: Float) -> Float { lo + (hi - lo) * nextUnit() }
}
