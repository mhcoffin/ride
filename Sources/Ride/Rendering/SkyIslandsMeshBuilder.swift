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
        var islandTerrainRanges: [Range<Int>] = []
        islandTerrainRanges.reserveCapacity(field.islands.count)

        var birdRng = SkyMeshRNG(seed: field.seed ^ 0xB14D_5C1E)

        // 1. Floating Sky Islands (Near LOD + lightweight Far LOD + tarns/streams + treeline flora + waterfalls + soaring birds)
        for (idx, island) in field.islands.enumerated() {
            let bounds = island.boundingSphere

            let islStart = islandVerts.count
            let topGrid = appendSkyIslandGeometry(island, isFarLOD: false, summitGuides: [], into: &islandVerts)
            let terrainEnd = islandVerts.count
            islandTerrainRanges.append(islStart..<terrainEnd)
            SkyIslandBaroqueBuilder.appendStructures(for: island, isFarLOD: false, into: &islandVerts)
            SkyIslandBaroqueBuilder.appendHangingRootsAndVines(for: island, into: &islandVerts)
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
            SkyIslandBaroqueBuilder.appendStructures(for: island, isFarLOD: true, into: &farLODVerts)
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
                    islandTriangles: islandVerts[islStart..<terrainEnd],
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

        // 1B. Secondary Multi-Tiered Waterfalls on Baroque, Ruined & Terraced Islands
        //     (appended after primary waterfall chunks so primary waterfall chunk indices stay 1:1 with `hasWaterfall`!)
        for (idx, island) in field.islands.enumerated() where !island.secondaryWaterfalls.isEmpty {
            let fxStart = effectsVerts.count
            SkyIslandBaroqueBuilder.appendSecondaryWaterfalls(
                for: island,
                islandTriangles: islandVerts[islandTerrainRanges[idx]],
                into: &effectsVerts
            )
            let fxCount = effectsVerts.count - fxStart
            if fxCount > 0 {
                let maxDrop = island.secondaryWaterfalls.map(\.drop).max() ?? island.waterfallDrop
                let fxMidY = island.worldPosition.y - maxDrop * 0.42
                let fxRad = hypot(island.topRadius * 1.48 + 26.0, maxDrop * 0.62 + 18.0)
                effectsChunks.append(SkyMeshChunk(
                    center: SIMD3<Float>(island.worldPosition.x, fxMidY, island.worldPosition.z),
                    boundingRadius: fxRad,
                    vertexStart: fxStart,
                    vertexCount: fxCount
                ))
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
            // Encode geomorphological biome channels & per-island palette cleanly for World.metal (style == 3 && matID == 7 && extra.w < 0.5):
            //   color = (wetness, gully, talus, ridge)
            //   extra = (matID=7, localY, shaderSnowlineY, palette.topExtraW)
            let shaderSnowlineY: Float = island.archetype.hasAlpineSnow ? island.snowlineLocalY : 999.0
            let geomColor = SIMD4<Float>(wetness, samp.gully, samp.talus, samp.ridge)
            let extraTop = SIMD4<Float>(RideMaterialID.bridge.rawValue, samp.y, shaderSnowlineY, island.palette.topExtraW)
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
        let isShaggy = (island.archetype == .shaggyGrove)
        let cragScale: Float = isMonumental ? ((island.archetype == .karstSpires || island.archetype == .ruinSanctuary || island.archetype == .baroqueCitadel) ? 1.45 : 1.15) : 1.0
        let skirtSpecs: [(rf: Float, df: Float, moss: Float, cragAmp: Float)] = isFarLOD
            ? [
                (1.040, 0.000, 1.00, 0.000),
                (1.030, isMonumental ? 0.060 : 0.055, isShaggy ? 0.96 : (isMonumental ? 0.56 : 0.86), 0.024 * cragScale),
                (0.945, isMonumental ? 0.220 : 0.185, isShaggy ? 0.42 : (isMonumental ? 0.08 : 0.18), 0.044 * cragScale),
                (0.845, isMonumental ? 0.365 : 0.295, 0.00, 0.038 * cragScale)
            ]
            : [
                (1.040, 0.000, 1.00, 0.000), // exact watertight rim seam matching ringVerts.last!
                (1.032, isMonumental ? 0.045 : 0.040, isShaggy ? 0.98 : (isMonumental ? 0.72 : 0.92), 0.024 * cragScale), // crisp mossy turf brow
                (0.992, isMonumental ? 0.130 : 0.105, isShaggy ? 0.74 : (isMonumental ? 0.22 : 0.52), 0.046 * cragScale), // sheer fractured cliff brow
                (0.930, isMonumental ? 0.245 : 0.195, isShaggy ? 0.34 : (isMonumental ? 0.05 : 0.16), 0.058 * cragScale), // stepped monumental cliff buttress
                (0.846, isMonumental ? 0.370 : 0.300, 0.00, 0.048 * cragScale)  // deep cliff root blending smoothly into multi-keel belly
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
                    // Multi-harmonic baroque cliff fluting & fractured vertical buttress ribs (breaks up smooth cylinder walls!)
                    let facetWave = sin(ang * 9.0 + sp.df * 7.5 + seedF1) * 0.65 + cos(ang * 15.0 - sp.df * 4.2 + seedF2) * 0.35
                    let facet = 1.0 + facetWave * sp.cragAmp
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

        // Emit cliff wall & multi-keel underside triangles (`matID = 7.0`, `extra.w = palette.cliffExtraW >= 1.0`)
        let spray = SkyIslandOutcrops.Spray(island)
        let cliffExtraW = island.palette.cliffExtraW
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

                let c00 = SIMD4<Float>(0.24 - df00 * 0.08, 0.25 - df00 * 0.09, 0.22 - df00 * 0.05, 1 - spray.wetness(at: p00 - center))
                let c10 = SIMD4<Float>(0.24 - df10 * 0.08, 0.25 - df10 * 0.09, 0.22 - df10 * 0.05, 1 - spray.wetness(at: p10 - center))
                let c01 = SIMD4<Float>(0.24 - df01 * 0.08, 0.25 - df01 * 0.09, 0.22 - df01 * 0.05, 1 - spray.wetness(at: p01 - center))
                let c11 = SIMD4<Float>(0.24 - df11 * 0.08, 0.25 - df11 * 0.09, 0.22 - df11 * 0.05, 1 - spray.wetness(at: p11 - center))

                let ex00 = SIMD4<Float>(RideMaterialID.bridge.rawValue, moss0, df00, cliffExtraW)
                let ex10 = SIMD4<Float>(RideMaterialID.bridge.rawValue, moss0, df10, cliffExtraW)
                let ex01 = SIMD4<Float>(RideMaterialID.bridge.rawValue, moss1, df01, cliffExtraW)
                let ex11 = SIMD4<Float>(RideMaterialID.bridge.rawValue, moss1, df11, cliffExtraW)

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
                let extraSpire = SIMD4<Float>(RideMaterialID.bridge.rawValue, 0.02, dfTip, cliffExtraW)
                let rockCol = SIMD4<Float>(0.18, 0.20, 0.21, 1.0)
                for k in 0..<sides {
                    let kNext = (k + 1) % sides
                    let a0 = Float(k) / Float(sides) * .pi * 2.0
                    let b0 = center + SIMD3<Float>(baseXZ[k].x, baseY[k], baseXZ[k].y)
                    let b1 = center + SIMD3<Float>(baseXZ[kNext].x, baseY[kNext], baseXZ[kNext].y)
                    var n = triNormal(b0, spireTip, b1, fallback: SIMD3<Float>(cos(a0), -0.3, sin(a0)))
                    let mid = (b0 + b1) * 0.5 - spireBase
                    if simd_dot(n, SIMD3<Float>(mid.x, -0.15, mid.z)) < 0 { n = -n }
                    appendTri(b0, spireTip, b1, n: n, c0: rockCol, c1: rockCol * SIMD4(0.85, 0.85, 0.85, 1), c2: rockCol, uv0: SIMD2(0, 0), uv1: SIMD2(0.5, 1), uv2: SIMD2(1, 0), extra: extraSpire, into: &out)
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
            if island.structureCeilingLocalY(localX: lx, localZ: lz, padRadius: -0.5) != nil {
                return nil
            }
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

        // 2. Lush biome-stratified clustered woodland groves (varied density & autumn/emerald hue character per archetype!)
        let baseGroveCount: Int = switch tier {
        case .small: island.isOuterVista ? max(4, Int(R * 0.12)) : max(9, min(18, Int(R * 0.32)))
        case .medium: max(48, min(78, Int(R * 0.40)))
        case .mega: max(165, min(230, Int(R * 0.44)))
        }
        let groveDensityScale: Float = switch island.archetype {
        case .karstSpires: 0.45
        case .shaggyGrove, .ruinSanctuary: 1.25
        case .baroqueCitadel, .terracedCascades: 1.05
        case .alpineHighland: 1.0
        }
        let groveCount = max(3, Int((Float(baseGroveCount) * groveDensityScale).rounded()))
        let foliageHueBias: Float = switch island.palette {
        case .baroqueOchre: 0.28 // warm golden-autumn foliage accents hugging citadel & terraced cliffs (Image 1!)
        case .overgrownEmerald: -0.18 // deep moody emerald jungle canopy (Image 3!)
        case .wildShaggyMeadow: 0.05
        case .mistyKarst, .obsidianBasalt: -0.12
        case .alpineSlate: -0.06
        }
        let treeMaxFrac: Float = (tier == .small) ? SkyIsland.maxCompanionRadialFrac : 0.89

        // Pre-select organic woodland grove anchor centers on medium/mega islands (valley flanks + scenic outer foothills!)
        var groveAnchors: [SIMD2<Float>] = []
        if tier != .small {
            let anchorTarget = (tier == .mega) ? 36 : 16
            for ai in 0..<anchorTarget {
                let outerFoothill = (ai % 2 == 1)
                if let anc = sampleDryPoint(
                    minFrac: outerFoothill ? 0.50 : 0.08,
                    maxFrac: outerFoothill ? 0.88 : 0.82,
                    minTriNormalY: 0.78,
                    maxLocalY: treeMaxY,
                    preferValley: !outerFoothill && ai < (anchorTarget * 55) / 100,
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
                    hueShift: rng.nextRange(-0.22, 0.38) + foliageHueBias, swayPhase: rng.nextRange(0, .pi * 2.0), courseDistance: 0
                ))
            } else if isBirch {
                birches.append(NatureInstance(
                    position: pos, scale: treeSc, yaw: rng.nextRange(0, .pi * 2.0),
                    hueShift: rng.nextRange(-0.18, 0.35) + foliageHueBias, swayPhase: rng.nextRange(0, .pi * 2.0), courseDistance: 0
                ))
            } else {
                conifers.append(NatureInstance(
                    position: pos, scale: treeSc, yaw: rng.nextRange(0, .pi * 2.0),
                    hueShift: rng.nextRange(-0.15, 0.20) + foliageHueBias * 0.5, swayPhase: rng.nextRange(0, .pi * 2.0), courseDistance: 0
                ))
            }
        }

        // 3. Dense wild woodland shrubs framing cliff rims, ruins, tarn shores & rocky meadows (breaks up smooth lawns!)
        let shrubBoost: Float = (island.archetype == .shaggyGrove || island.archetype == .ruinSanctuary) ? 1.45 : 1.0
        let baseShrubCount: Int = switch tier {
        case .small: island.isOuterVista ? 6 : max(18, min(34, Int(R * 0.65)))
        case .medium: max(36, min(58, Int(R * 0.30)))
        case .mega: max(72, min(110, Int(R * 0.22)))
        }
        let shrubCount = Int((Float(baseShrubCount) * shrubBoost).rounded())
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

    // MARK: - Dynamic Workout Forecast Wind-Stream (effectKind = 7) & Wingtip Slipstreams (effectKind = 8)

    /// Temporal low-pass filter for the uniform base-station terrain-clearance lift offsets and pitch slope of the
    /// ahead-of-nose forecast wind-stream so moving past island rims, thermals, or steep slopes glides smoothly without vertical frame twitching.
    public struct SkyForecastLiftFilter: Sendable {
        public static let baseStationCount: Int = 49
        public static let smoothingTauUpSeconds: Float = 0.20
        public static let smoothingTauDownSeconds: Float = 0.42
        public static let slopeSmoothingTauSeconds: Float = 0.28

        private var isInitialized: Bool = false
        private var smoothedLiftLeft: [Float] = [Float](repeating: 0.0, count: baseStationCount)
        private var smoothedLiftRight: [Float] = [Float](repeating: 0.0, count: baseStationCount)
        private var smoothedVertSlope: Float = 0.0
        private var lastWorldPosition: SIMD3<Float> = .zero
        private var lastHeading: Float = 0.0

        public init() {}

        public mutating func reset() {
            isInitialized = false
            smoothedVertSlope = 0.0
            for i in 0..<Self.baseStationCount {
                smoothedLiftLeft[i] = 0.0
                smoothedLiftRight[i] = 0.0
            }
        }

        fileprivate func shouldSnap(worldPosition: SIMD3<Float>, heading: Float, dt: Float?) -> (snap: Bool, safeDt: Float) {
            guard isInitialized, let dt, dt.isFinite, dt > 1e-6, dt <= 0.35 else {
                return (true, 0.0)
            }
            let dXZ = SkyIslandsField.wrapDeltaXZ(
                from: SIMD2<Float>(lastWorldPosition.x, lastWorldPosition.z),
                to: SIMD2<Float>(worldPosition.x, worldPosition.z)
            )
            let movedXZ = simd_length(dXZ)
            let movedY = abs(worldPosition.y - lastWorldPosition.y)
            let dHeading = abs(atan2(sin(heading - lastHeading), cos(heading - lastHeading)))
            if movedXZ > 45.0 || movedY > 25.0 || dHeading > 0.85 {
                return (true, 0.0)
            }
            return (false, dt)
        }

        fileprivate mutating func filterVerticalSlope(_ rawSlope: Float, snap: Bool, safeDt: Float) -> Float {
            if snap {
                smoothedVertSlope = rawSlope
            } else {
                let alpha = 1.0 - exp(-safeDt / Self.slopeSmoothingTauSeconds)
                smoothedVertSlope += (rawSlope - smoothedVertSlope) * alpha
            }
            return smoothedVertSlope
        }

        fileprivate mutating func filterFrame(
            targetLeft: [Float],
            targetRight: [Float],
            worldPosition: SIMD3<Float>,
            heading: Float,
            snap: Bool,
            safeDt: Float
        ) -> (left: [Float], right: [Float]) {
            guard targetLeft.count == Self.baseStationCount,
                  targetRight.count == Self.baseStationCount else {
                return (targetLeft, targetRight)
            }
            if snap {
                smoothedLiftLeft = targetLeft
                smoothedLiftRight = targetRight
                isInitialized = true
            } else {
                let alphaUp = 1.0 - exp(-safeDt / Self.smoothingTauUpSeconds)
                let alphaDown = 1.0 - exp(-safeDt / Self.smoothingTauDownSeconds)
                for i in 0..<Self.baseStationCount {
                    let aL = targetLeft[i] > smoothedLiftLeft[i] ? alphaUp : alphaDown
                    smoothedLiftLeft[i] += (targetLeft[i] - smoothedLiftLeft[i]) * aL
                    if targetLeft[i] < 1e-4 && smoothedLiftLeft[i] < 1e-4 { smoothedLiftLeft[i] = 0.0 }
                    let aR = targetRight[i] > smoothedLiftRight[i] ? alphaUp : alphaDown
                    smoothedLiftRight[i] += (targetRight[i] - smoothedLiftRight[i]) * aR
                    if targetRight[i] < 1e-4 && smoothedLiftRight[i] < 1e-4 { smoothedLiftRight[i] = 0.0 }
                }
            }
            lastWorldPosition = worldPosition
            lastHeading = heading
            return (smoothedLiftLeft, smoothedLiftRight)
        }

        fileprivate mutating func syncFinalLifts(left: [Float], right: [Float]) {
            guard left.count == Self.baseStationCount, right.count == Self.baseStationCount else { return }
            smoothedLiftLeft = left
            smoothedLiftRight = right
        }
    }

    /// Evaluates the exact predicted horizontal circular turning arc point & heading `arcDist` meters ahead of the aircraft.
    private static func predictedArcPoint(
        origin: SIMD3<Float>,
        heading0: Float,
        curvature kappa: Float,
        verticalSlope: Float,
        arcDist s: Float,
        clampAltitude: Bool = true
    ) -> (position: SIMD3<Float>, heading: Float) {
        let h = heading0 + kappa * s
        let dx: Float
        let dz: Float
        if abs(kappa) > 1e-5 {
            dx = (cos(heading0) - cos(h)) / kappa
            dz = (sin(heading0) - sin(h)) / kappa
        } else {
            dx = sin(heading0) * s
            dz = -cos(heading0) * s
        }
        // Symmetrically damped vertical pitch climb/dive so forward forecast & backward wake stay smoothly bounded
        let absS = abs(s)
        let dy = (s >= 0.0 ? 1.0 : -1.0) * verticalSlope * 160.0 * (1.0 - exp(-absS / 160.0))
        let rawY = origin.y + dy
        let y = clampAltitude
            ? max(SkyIslandsField.abyssFloorY + 6.0, min(SkyIslandsField.skyCeilingY - 6.0, rawY))
            : rawY
        return (SIMD3<Float>(origin.x + dx, y, origin.z + dz), h)
    }

    @inline(__always)
    private static func meshSmoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let denom = max(1e-6, edge1 - edge0)
        let t = max(0.0, min(1.0, (x - edge0) / denom))
        return t * t * (3.0 - 2.0 * t)
    }

    /// Builds a delicate, organic dual-strand atmospheric wind-stream (`effectKind = 7`) sweeping `24 m → 240 m`
    /// ahead of the Gossamer aircraft along its live predicted flight arc, time-mapped across the next `25 s` of the workout
    /// with terrain-clearance lifting over grazed valley passes & mega-island ridges (stateless snapped variant for offline snapshots & tests).
    public static func appendForecastWindStream(
        flight: SkyFlightRenderState,
        cue: SkyWorkoutCueState,
        field: SkyIslandsField?,
        baseSpeedMS: Float,
        cameraPos: SIMD3<Float>,
        isPaused: Bool,
        into out: inout [RideVertex]
    ) {
        var ephemeral = SkyForecastLiftFilter()
        appendForecastWindStream(
            flight: flight,
            cue: cue,
            field: field,
            baseSpeedMS: baseSpeedMS,
            cameraPos: cameraPos,
            isPaused: isPaused,
            frameDelta: nil,
            liftFilter: &ephemeral,
            into: &out
        )
    }

    /// Builds the dual-strand ahead-of-nose forecast wind-stream (`effectKind = 7`) with optional temporal terrain-lift
    /// smoothing across consecutive live frames (`frameDelta != nil`).
    public static func appendForecastWindStream(
        flight: SkyFlightRenderState,
        cue: SkyWorkoutCueState,
        field: SkyIslandsField?,
        baseSpeedMS: Float,
        cameraPos: SIMD3<Float>,
        isPaused: Bool,
        frameDelta: Float?,
        liftFilter: inout SkyForecastLiftFilter,
        into out: inout [RideVertex]
    ) {
        guard cue.isInitialized && !isPaused else { return }
        guard flight.worldPosition.x.isFinite,
              flight.worldPosition.y.isFinite,
              flight.worldPosition.z.isFinite,
              cameraPos.x.isFinite,
              cameraPos.y.isFinite,
              cameraPos.z.isFinite else { return }

        let startDist: Float = 24.0
        let endDist: Float = 240.0
        let arcSpan: Float = endDist - startDist
        let safeBaseSpeed = max(0.0, baseSpeedMS.isFinite ? baseSpeedMS : 10.0)
        let safeJetMult = max(1.0, flight.jetStreamMultiplier.isFinite ? flight.jetStreamMultiplier : 1.0)
        let effectiveSpeed = max(7.5, safeBaseSpeed * safeJetMult)
        let safeBank = flight.bankAngle.isFinite ? max(-0.60, min(0.60, flight.bankAngle)) : 0.0
        let safeHeading = flight.headingRadians.isFinite ? flight.headingRadians : 0.0
        let safeVertVel = flight.verticalSpeedMS.isFinite ? flight.verticalSpeedMS : 0.0

        let speedTurnScale = min(1.0, effectiveSpeed / 2.5)
        let yawRate = SkyFlightController.turnRateScale * tan(safeBank) * speedTurnScale
        let kappa = yawRate / max(1.0, effectiveSpeed)
        let rawVertSlope = max(-0.16, min(0.16, safeVertVel / max(4.0, effectiveSpeed)))
        let filterStep = liftFilter.shouldSnap(worldPosition: flight.worldPosition, heading: safeHeading, dt: frameDelta)
        let vertSlope = liftFilter.filterVerticalSlope(rawVertSlope, snap: filterStep.snap, safeDt: filterStep.safeDt)

        // Resolve active upcoming transitions inside [0...25 s] (falling back to single-transition fields if constructed manually)
        let activeTransitions: [SkyWorkoutTransition]
        if cue.isExtendedRide {
            activeTransitions = []
        } else if !cue.upcomingTransitions.isEmpty {
            activeTransitions = cue.upcomingTransitions
        } else if let tNext = cue.nextTransitionSeconds, tNext.isFinite {
            activeTransitions = [
                SkyWorkoutTransition(
                    seconds: tNext,
                    prePowerFraction: cue.rawPowerFraction,
                    postPowerFraction: cue.nextPowerFraction,
                    delta: cue.nextTransitionDelta
                )
            ]
        } else {
            activeTransitions = []
        }

        let extBlend = max(0.0, min(1.0, cue.extendedBlend))
        let transPromWeight = max(0.0, min(1.0, cue.transitionProminence)) * (1.0 - extBlend)

        // Uniform base grid (`baseSteps = 48`, 49 stations) for terrain queries, upward-envelope slope limiting & temporal smoothing
        let baseSteps = SkyForecastLiftFilter.baseStationCount - 1
        let baseCount = SkyForecastLiftFilter.baseStationCount
        var baseCenterPts = [SIMD3<Float>](repeating: .zero, count: baseCount)
        var baseHeadings = [Float](repeating: 0.0, count: baseCount)
        for k in 0..<baseCount {
            let u = Float(k) / Float(baseSteps)
            let s = startDist + u * arcSpan
            let sample = predictedArcPoint(
                origin: flight.worldPosition,
                heading0: safeHeading,
                curvature: kappa,
                verticalSlope: vertSlope,
                arcDist: s
            )
            baseCenterPts[k] = sample.position
            baseHeadings[k] = sample.heading
        }

        // Pre-filter nearby islands once per frame for fast valley-pass & ridge terrain-clearance lifting
        let midArc = baseCenterPts[baseSteps / 2]
        let midXZ = SIMD2<Float>(midArc.x, midArc.z)
        var nearbyIslands: [SkyIsland] = []
        if let field {
            let searchPad: Float = 165.0
            for isl in field.islands {
                let islXZ = SIMD2<Float>(isl.worldPosition.x, isl.worldPosition.z)
                let d = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: midXZ)
                let reach = isl.maxHullRadius + searchPad
                if simd_length_squared(d) <= reach * reach {
                    nearbyIslands.append(isl)
                }
            }
        }

        @inline(__always)
        func strandBasePoint(center: SIMD3<Float>, heading: Float, u: Float, side: Float) -> SIMD3<Float> {
            let right = SkyFlightController.rightVector(forHeading: heading)
            let flankOffset = (5.8 + 4.8 * pow(u, 0.85)) * side
            // Gently cradle with aircraft bank near the nose, relaxing smoothly toward horizon in the distance
            let bankTilt = safeBank * (0.50 * (1.0 - 0.70 * u))
            let latY = -sin(bankTilt) * flankOffset
            // Frame cleanly near the wingtip sightline (0.35 m -> 1.85 m) so ribbons sweep gracefully across the sky
            // vista rather than sinking flat into the bright cloud deck while leaving the cyclist & center peaks wide open!
            let cradleY = 0.35 + 1.50 * u
            return center + right * (cos(bankTilt) * flankOffset) + SIMD3<Float>(0, latY + cradleY, 0)
        }

        // Compute regularized spatial target lift AND minimum gentle-ridge clearance floor on the uniform base grid
        // for both strands before temporal filtering. Upward-only outward propagation preserves gentle terrain targets
        // as lower bounds while bounding vertical slope <= 0.40!
        let maxGlideSlope: Float = 0.40
        var baseStrandPtsBySide = [[SIMD3<Float>]](repeating: [SIMD3<Float>](repeating: .zero, count: baseCount), count: 2)
        var horizDsBySide = [[Float]](repeating: [Float](repeating: arcSpan / Float(baseSteps), count: baseSteps), count: 2)
        var targetLiftBySide = [[Float]](repeating: [Float](repeating: 0.0, count: baseCount), count: 2)
        var minSafeLiftBySide = [[Float]](repeating: [Float](repeating: 0.0, count: baseCount), count: 2)

        for sideIdx in 0..<2 {
            let side: Float = (sideIdx == 0) ? -1.0 : 1.0
            var basePts = [SIMD3<Float>](repeating: .zero, count: baseCount)
            var rawLifts = [Float](repeating: 0.0, count: baseCount)
            var minSafeLifts = [Float](repeating: 0.0, count: baseCount)
            var anyLift = false

            for k in 0..<baseCount {
                let u = Float(k) / Float(baseSteps)
                let basePt = strandBasePoint(center: baseCenterPts[k], heading: baseHeadings[k], u: u, side: side)
                basePts[k] = basePt

                if !nearbyIslands.isEmpty {
                    var bestLift: Float = 0.0
                    var bestMinSafeLift: Float = 0.0
                    let ptXZ = SIMD2<Float>(basePt.x, basePt.z)
                    for isl in nearbyIslands {
                        let islXZ = SIMD2<Float>(isl.worldPosition.x, isl.worldPosition.z)
                        let relXZ = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: ptXZ)
                        let r = simd_length(relXZ)
                        let rimR = isl.rimEnvelopeRadius(atAngle: atan2(relXZ.y, relXZ.x))
                        let inward = rimR - r
                        if inward > 0.0 {
                            let localY = basePt.y - isl.worldPosition.y
                            let aboveRimGate = meshSmoothstep(
                                SkyIsland.rimClearanceSplitLocalY - 3.0,
                                SkyIsland.rimClearanceSplitLocalY + 4.5,
                                localY
                            )
                            if aboveRimGate > 1e-4 {
                                let surf = isl.topSurfaceDetails(localX: relXZ.x, localZ: relXZ.y)
                                // Extra +1.0 m headroom over +6.5 m keeps gentle crests >= +6 m clear even after contour smoothing
                                let clearY = isl.worldPosition.y + surf.y + 7.5
                                let pen = clearY - basePt.y
                                if pen > 0.0 && pen <= 23.5 {
                                    // Compute true local finite-difference terrain slope so steep cliffs never falsely
                                    // trigger gentle-ridge lifting or floor jumps!
                                    let hEps: Float = 2.0
                                    let yPx = isl.topSurfaceSample(localX: relXZ.x + hEps, localZ: relXZ.y).y
                                    let yMx = isl.topSurfaceSample(localX: relXZ.x - hEps, localZ: relXZ.y).y
                                    let yPz = isl.topSurfaceSample(localX: relXZ.x, localZ: relXZ.y + hEps).y
                                    let yMz = isl.topSurfaceSample(localX: relXZ.x, localZ: relXZ.y - hEps).y
                                    let gx = (yPx - yMx) / (2.0 * hEps)
                                    let gz = (yPz - yMz) / (2.0 * hEps)
                                    let trueNormalY = 1.0 / sqrt(1.0 + gx * gx + gz * gz)
                                    // Feather over the outer rim margin and sheer cliff walls so moving flights never twitch vertically
                                    let rimBand = min(20.0, max(4.0, rimR * 0.25))
                                    let rimFeather = meshSmoothstep(0.0, rimBand, inward)
                                    let wallFade = (1.0 - meshSmoothstep(13.5, 23.5, pen))
                                        * meshSmoothstep(0.62, 0.82, trueNormalY)
                                        * rimFeather
                                        * aboveRimGate
                                    let maxAvail = max(0.0, (SkyIslandsField.skyCeilingY - 6.0) - basePt.y)
                                    let liftAmt = pen * wallFade
                                    if liftAmt > 0.05 {
                                        bestLift = max(bestLift, min(maxAvail, liftAmt))
                                    }
                                    // Minimum gentle-terrain rock clearance floor (+1.5 m above surface) enforced even under temporal filtering
                                    let rockPen = (isl.worldPosition.y + surf.y + 1.5) - basePt.y
                                    if rockPen > 0.0 {
                                        let minAmt = rockPen * wallFade
                                        if minAmt > 0.05 {
                                            bestMinSafeLift = max(bestMinSafeLift, min(maxAvail, minAmt))
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if bestLift > 0.0 {
                        rawLifts[k] = bestLift
                        anyLift = true
                    }
                    if bestMinSafeLift > 0.0 {
                        minSafeLifts[k] = bestMinSafeLift
                    }
                }
            }

            baseStrandPtsBySide[sideIdx] = basePts
            minSafeLiftBySide[sideIdx] = minSafeLifts
            var horizDs = [Float](repeating: arcSpan / Float(baseSteps), count: baseSteps)
            for k in 0..<baseSteps {
                let dx = basePts[k + 1].x - basePts[k].x
                let dz = basePts[k + 1].z - basePts[k].z
                horizDs[k] = max(0.5, sqrt(dx * dx + dz * dz))
            }
            horizDsBySide[sideIdx] = horizDs

            if anyLift {
                var liftedY = [Float](repeating: 0.0, count: baseCount)
                for k in 0..<baseCount {
                    liftedY[k] = basePts[k].y + rawLifts[k]
                }
                // Single forward + backward upward envelope: lifts neighbors up to meet ridge crests
                // so gentle terrain targets are preserved as lower bounds AND |dy| / horizDs <= maxGlideSlope everywhere!
                for k in 1..<baseCount {
                    let minFromPrev = liftedY[k - 1] - horizDs[k - 1] * maxGlideSlope
                    if liftedY[k] < minFromPrev { liftedY[k] = minFromPrev }
                }
                for k in stride(from: baseCount - 2, through: 0, by: -1) {
                    let minFromNext = liftedY[k + 1] - horizDs[k] * maxGlideSlope
                    if liftedY[k] < minFromNext { liftedY[k] = minFromNext }
                }
                for k in 0..<baseCount {
                    liftedY[k] = min(SkyIslandsField.skyCeilingY - 6.0, liftedY[k])
                }
                // Distance-weighted contour polish (convex combination preserves exact maxGlideSlope bound!)
                for _ in 0..<2 {
                    var smoothedY = liftedY
                    for k in 1..<(baseCount - 1) {
                        let dL = horizDs[k - 1]
                        let dR = horizDs[k]
                        let lin = (liftedY[k - 1] * dR + liftedY[k + 1] * dL) / max(1e-4, dL + dR)
                        smoothedY[k] = 0.50 * liftedY[k] + 0.50 * lin
                    }
                    liftedY = smoothedY
                }
                for k in 0..<baseCount {
                    targetLiftBySide[sideIdx][k] = max(0.0, liftedY[k] - basePts[k].y)
                }
            }
        }

        // Apply temporal low-pass smoothing on live frames (`frameDelta != nil`), or snap immediately on offline snapshots
        let filteredLifts = liftFilter.filterFrame(
            targetLeft: targetLiftBySide[0],
            targetRight: targetLiftBySide[1],
            worldPosition: flight.worldPosition,
            heading: safeHeading,
            snap: filterStep.snap,
            safeDt: filterStep.safeDt
        )
        var finalLiftsBySide = [filteredLifts.left, filteredLifts.right]

        // Enforce rate-limited gentle-terrain rock clearance AND unconditional glide-slope envelope AFTER temporal
        // filtering so live banking over mega-island valleys neither dips underground nor pops vertically or exceeds 0.40 slope!
        if !filterStep.snap {
            let maxFloorStep = 40.0 * filterStep.safeDt
            var anyAdjusted = false
            for sideIdx in 0..<2 {
                let minSafe = minSafeLiftBySide[sideIdx]
                var hasAnyLift = false
                for k in 0..<baseCount {
                    if minSafe[k] > finalLiftsBySide[sideIdx][k] {
                        finalLiftsBySide[sideIdx][k] = min(minSafe[k], finalLiftsBySide[sideIdx][k] + maxFloorStep)
                        anyAdjusted = true
                    }
                    if finalLiftsBySide[sideIdx][k] > 1e-4 {
                        hasAnyLift = true
                    }
                }
                if hasAnyLift {
                    let basePts = baseStrandPtsBySide[sideIdx]
                    let horizDs = horizDsBySide[sideIdx]
                    var liftedY = [Float](repeating: 0.0, count: baseCount)
                    for k in 0..<baseCount {
                        liftedY[k] = basePts[k].y + finalLiftsBySide[sideIdx][k]
                    }
                    var slopeAdjusted = false
                    for k in 1..<baseCount {
                        let minFromPrev = liftedY[k - 1] - horizDs[k - 1] * maxGlideSlope
                        if liftedY[k] < minFromPrev {
                            liftedY[k] = minFromPrev
                            slopeAdjusted = true
                        }
                    }
                    for k in stride(from: baseCount - 2, through: 0, by: -1) {
                        let minFromNext = liftedY[k + 1] - horizDs[k] * maxGlideSlope
                        if liftedY[k] < minFromNext {
                            liftedY[k] = minFromNext
                            slopeAdjusted = true
                        }
                    }
                    if slopeAdjusted {
                        anyAdjusted = true
                        for k in 0..<baseCount {
                            liftedY[k] = min(SkyIslandsField.skyCeilingY - 6.0, liftedY[k])
                            finalLiftsBySide[sideIdx][k] = max(0.0, liftedY[k] - basePts[k].y)
                        }
                    }
                }
            }
            if anyAdjusted {
                liftFilter.syncFinalLifts(left: finalLiftsBySide[0], right: finalLiftsBySide[1])
            }
        }

        // Build final arc stations `u in [0...1]`, inserting tight pairs around EVERY transition inside [0...25 s]
        // so all visible step-color boundaries glide smoothly at 60 FPS with zero 0.5-second quantization!
        var us: [Float] = []
        us.reserveCapacity(baseCount + activeTransitions.count * 2)
        for k in 0..<baseCount {
            us.append(Float(k) / Float(baseSteps))
        }
        if !activeTransitions.isEmpty {
            let epsU: Float = 0.004
            for tr in activeTransitions {
                let uT = max(0.0, min(1.0, tr.seconds / SkyWorkoutCueState.lookaheadHorizonSeconds))
                us.append(max(0.0, uT - epsU))
                us.append(min(1.0, uT + epsU))
            }
            us.sort()
            var dedup: [Float] = []
            dedup.reserveCapacity(us.count)
            for val in us {
                if let last = dedup.last, abs(val - last) < 1e-4 { continue }
                dedup.append(val)
            }
            us = dedup
        }
        guard us.count >= 2 else { return }

        // Precompute exact horizontal centerline positions & headings for final station list `us`
        var centerPts = [SIMD3<Float>](repeating: .zero, count: us.count)
        var headings = [Float](repeating: 0.0, count: us.count)
        for i in 0..<us.count {
            let s = startDist + us[i] * arcSpan
            let sample = predictedArcPoint(
                origin: flight.worldPosition,
                heading0: safeHeading,
                curvature: kappa,
                verticalSlope: vertSlope,
                arcDist: s
            )
            centerPts[i] = sample.position
            headings[i] = sample.heading
        }

        var strandPts = [SIMD3<Float>](repeating: .zero, count: us.count)

        for sideIdx in 0..<2 {
            let side: Float = (sideIdx == 0) ? -1.0 : 1.0
            let basePts = baseStrandPtsBySide[sideIdx]
            let lifts = finalLiftsBySide[sideIdx]
            var hasAnyFilteredLift = false
            var regularizedY = [Float](repeating: 0.0, count: baseCount)
            var regBasePts = [SIMD3<Float>](repeating: .zero, count: baseCount)
            for k in 0..<baseCount {
                if lifts[k] > 1e-4 { hasAnyFilteredLift = true }
                regularizedY[k] = basePts[k].y + lifts[k]
                regBasePts[k] = SIMD3<Float>(basePts[k].x, regularizedY[k], basePts[k].z)
            }

            // Compute continuous parallel-transported camera billboard frames on the FIXED 49-station uniform grid
            // (smooth under normal viewing; can still rotate faster when viewed nearly end-on) so inserting or
            // deduplicating moving transition stations can NEVER perturb downstream ribbon orientations for 1 frame!
            var baseSideDirs = [SIMD3<Float>](repeating: SIMD3<Float>(1, 0, 0), count: baseCount)
            var baseTangents = [SIMD3<Float>](repeating: SIMD3<Float>(0, 0, -1), count: baseCount)
            var prevBaseSide = SkyFlightController.rightVector(forHeading: baseHeadings[0])
            for k in 0..<baseCount {
                let pt = regBasePts[k]
                let tanRaw: SIMD3<Float>
                if k == 0 {
                    tanRaw = regBasePts[1] - regBasePts[0]
                } else if k == baseCount - 1 {
                    tanRaw = regBasePts[k] - regBasePts[k - 1]
                } else {
                    tanRaw = regBasePts[k + 1] - regBasePts[k - 1]
                }
                let tanLenSq = simd_length_squared(tanRaw)
                let tangent = tanLenSq > 1e-8 ? (tanRaw / sqrt(tanLenSq)) : SkyFlightController.forwardVector(forHeading: baseHeadings[k])
                baseTangents[k] = tangent

                let toCam = cameraPos - pt
                let toCamLenSq = simd_length_squared(toCam)
                let viewDir = toCamLenSq > 1e-8 ? (toCam / sqrt(toCamLenSq)) : SIMD3<Float>(0, 0.2, 1)
                let hRight = SkyFlightController.rightVector(forHeading: baseHeadings[k])
                let uRightRaw = hRight - tangent * simd_dot(hRight, tangent)
                let uRightLenSq = simd_length_squared(uRightRaw)
                let uRight = uRightLenSq > 1e-6 ? (uRightRaw / sqrt(uRightLenSq)) : hRight

                let prevProjRaw = prevBaseSide - tangent * simd_dot(prevBaseSide, tangent)
                let prevProjLenSq = simd_length_squared(prevProjRaw)
                let fallbackDir = (k > 0 && prevProjLenSq > 1e-6) ? (prevProjRaw / sqrt(prevProjLenSq)) : uRight
                let bbRaw = simd_cross(tangent, viewDir)
                let bbLen = sqrt(simd_length_squared(bbRaw))
                let rawSide = bbLen > 1e-5 ? (bbRaw / bbLen) : fallbackDir
                let alignDot: Float = (k > 0) ? simd_dot(rawSide, fallbackDir) : 1.0
                let bbWeight = meshSmoothstep(0.02, 0.14, bbLen)
                let blendedSide = rawSide * (bbWeight * alignDot) + fallbackDir * (1.0 - bbWeight * abs(alignDot))
                let sideLenSq = simd_length_squared(blendedSide)
                let sideDir = sideLenSq > 1e-8 ? (blendedSide / sqrt(sideLenSq)) : fallbackDir
                baseSideDirs[k] = sideDir
                prevBaseSide = sideDir
            }

            // Interpolate every station's vertical elevation from the regularized uniform grid so closely-spaced
            // inserted transition stations can never kink or violate the aerodynamic glide-slope bound!
            for i in 0..<us.count {
                let u = us[i]
                var pt = strandBasePoint(center: centerPts[i], heading: headings[i], u: u, side: side)
                if hasAnyFilteredLift {
                    let posF = max(0.0, min(Float(baseSteps), u * Float(baseSteps)))
                    let k0 = min(baseSteps - 1, Int(floor(posF)))
                    let k1 = k0 + 1
                    let frac = posF - Float(k0)
                    pt.y = regularizedY[k0] + (regularizedY[k1] - regularizedY[k0]) * frac
                }
                strandPts[i] = pt
            }

            var prevA = SIMD3<Float>.zero
            var prevB = SIMD3<Float>.zero
            var prevN = SIMD3<Float>(0, 1, 0)
            var prevCol = SIMD4<Float>.zero
            var prevExtra = SIMD4<Float>.zero
            var prevU: Float = 0.0

            for i in 0..<us.count {
                let u = us[i]
                let pt = strandPts[i]
                let posF = max(0.0, min(Float(baseSteps), u * Float(baseSteps)))
                let k0 = min(baseSteps - 1, Int(floor(posF)))
                let k1 = k0 + 1
                let frac = posF - Float(k0)

                let interpTanRaw = baseTangents[k0] + (baseTangents[k1] - baseTangents[k0]) * frac
                let tanLenSq = simd_length_squared(interpTanRaw)
                let tangent = tanLenSq > 1e-8 ? (interpTanRaw / sqrt(tanLenSq)) : baseTangents[k0]

                let interpSideRaw = baseSideDirs[k0] + (baseSideDirs[k1] - baseSideDirs[k0]) * frac
                let orthoSideRaw = interpSideRaw - tangent * simd_dot(interpSideRaw, tangent)
                let sideLenSq = simd_length_squared(orthoSideRaw)
                let sideDir = sideLenSq > 1e-8 ? (orthoSideRaw / sqrt(sideLenSq)) : baseSideDirs[k0]

                let normRaw = simd_cross(sideDir, tangent)
                let normLenSq = simd_length_squared(normRaw)
                let n = normLenSq > 1e-8 ? (normRaw / sqrt(normLenSq)) : SIMD3<Float>(0, 1, 0)

                let lookSec = u * SkyWorkoutCueState.lookaheadHorizonSeconds
                let localPower = cue.powerFraction(atLookaheadSeconds: lookSec)
                let localEffort = SkyWorkoutCueState.normalizedEffort(forPowerFraction: localPower)
                let rgb = SkyWorkoutCueState.windStreamColor(forPowerFraction: localPower)

                // Smoothly blend steady visibility, transition prominence, and calm extended-ride easing (zero finish pop!)
                let steadyProm = 0.26 + 0.44 * localEffort
                let activeProm = steadyProm + (1.02 - steadyProm) * transPromWeight
                let prominence = activeProm + (0.16 - activeProm) * extBlend

                // Multi-transition wavefront crest with C1 entry (uT: 1.0 -> 0.82) & exit (uT: 0.09 -> 0.0) envelopes
                var waveSum: Float = 0.0
                for tr in activeTransitions {
                    let uT = max(0.0, min(1.0, tr.seconds / SkyWorkoutCueState.lookaheadHorizonSeconds))
                    let jMag = meshSmoothstep(SkyWorkoutCueState.transitionStepThreshold, 0.35, abs(tr.delta))
                    let enterFade = 1.0 - meshSmoothstep(0.82, 1.0, uT)
                    let exitFade = meshSmoothstep(0.0, 0.09, uT)
                    let amp = jMag * enterFade * exitFade
                    if amp <= 1e-4 { continue }
                    let du = u - uT
                    let asymW: Float = (du < 0.0) ? 0.046 : 0.076
                    let g = exp(-(du * du) / (asymW * asymW))
                    let dir: Float = tr.delta > 0.0 ? 1.0 : -1.0
                    waveSum += dir * amp * g
                }
                let waveSigned = max(-1.0, min(1.0, waveSum))

                let halfW = (0.48 + 0.96 * pow(u, 0.78)) * (0.86 + 0.24 * max(localEffort, transPromWeight))
                let pA = pt - sideDir * halfW
                let pB = pt + sideDir * halfW
                let col = SIMD4<Float>(rgb.x, rgb.y, rgb.z, localEffort)
                let extra = SIMD4<Float>(7.0, prominence, transPromWeight, waveSigned)

                if i > 0 {
                    out.append(RideVertex(position: prevA, normal: prevN, color: prevCol, uv: SIMD2(0.0, prevU), extra: prevExtra))
                    out.append(RideVertex(position: pA,    normal: n,     color: col,     uv: SIMD2(0.0, u),     extra: extra))
                    out.append(RideVertex(position: prevB, normal: prevN, color: prevCol, uv: SIMD2(1.0, prevU), extra: prevExtra))
                    out.append(RideVertex(position: prevB, normal: prevN, color: prevCol, uv: SIMD2(1.0, prevU), extra: prevExtra))
                    out.append(RideVertex(position: pA,    normal: n,     color: col,     uv: SIMD2(0.0, u),     extra: extra))
                    out.append(RideVertex(position: pB,    normal: n,     color: col,     uv: SIMD2(1.0, u),     extra: extra))
                }
                prevA = pA
                prevB = pB
                prevN = n
                prevCol = col
                prevExtra = extra
                prevU = u
            }
        }
    }

    /// Builds graceful translucent aerodynamic wingtip slipstream ribbons (`effectKind = 8`) trailing behind both
    /// outer Gossamer wingtips along the aircraft's curving reverse wake: strictly zero (`0` verts) at or below 65% FTP,
    /// building into delicate sunlit aerodynamic trails during Endurance / Tempo / Threshold / VO2 / Anaerobic efforts.
    public static func appendWingtipSlipstreams(
        aircraftModelMatrix: simd_float4x4,
        flight: SkyFlightRenderState,
        cue: SkyWorkoutCueState,
        baseSpeedMS: Float,
        wingFlex: Float,
        cameraPos: SIMD3<Float>,
        isPaused: Bool,
        into out: inout [RideVertex]
    ) {
        guard cue.isInitialized && !isPaused else { return }
        guard cameraPos.x.isFinite, cameraPos.y.isFinite, cameraPos.z.isFinite else { return }

        // Gate strictly on current effective power fraction (> 65% FTP) before applying any anticipation boost
        let effortTrail = meshSmoothstep(0.65, 1.12, cue.currentPowerFraction)
        guard effortTrail > 0.005 else { return }
        let swellBoost = cue.transitionSwell * 0.16 * meshSmoothstep(0.85, 1.10, cue.nextPowerFraction) * meshSmoothstep(0.65, 0.80, cue.currentPowerFraction)
        let trailStrength = min(1.0, effortTrail + swellBoost)

        let safeBaseSpeed = max(0.0, baseSpeedMS.isFinite ? baseSpeedMS : 10.0)
        let safeJetMult = max(1.0, flight.jetStreamMultiplier.isFinite ? flight.jetStreamMultiplier : 1.0)
        let effectiveSpeed = max(6.5, safeBaseSpeed * safeJetMult)
        let safeBank = flight.bankAngle.isFinite ? max(-0.60, min(0.60, flight.bankAngle)) : 0.0
        let safeHeading = flight.headingRadians.isFinite ? flight.headingRadians : 0.0
        let safeVertVel = flight.verticalSpeedMS.isFinite ? flight.verticalSpeedMS : 0.0

        let speedTurnScale = min(1.0, effectiveSpeed / 2.5)
        let yawRate = SkyFlightController.turnRateScale * tan(safeBank) * speedTurnScale
        let kappa = yawRate / max(1.0, effectiveSpeed)
        let vertSlope = max(-0.32, min(0.32, safeVertVel / max(4.0, effectiveSpeed)))

        let trailLength: Float = 15.0 + 16.0 * trailStrength
        let steps = 18
        var wakePts = [SIMD3<Float>](repeating: .zero, count: steps + 1)

        for side: Float in [-1.0, 1.0] {
            let tipLocal = RiderMeshBuilder.gossamerWingtipLocalPosition(side: side, wingFlex: wingFlex)
            let tipWorld4 = aircraftModelMatrix * SIMD4<Float>(tipLocal, 1.0)
            let tipWorld = SIMD3<Float>(tipWorld4.x, tipWorld4.y, tipWorld4.z)
            guard tipWorld.x.isFinite, tipWorld.y.isFinite, tipWorld.z.isFinite else { continue }

            for i in 0...steps {
                let u = Float(i) / Float(steps)
                let backDist = u * trailLength
                // Exact analytical reverse turning arc (`s = -backDist`), preserving exact transformed wingtip attachment at u = 0!
                let arc = predictedArcPoint(
                    origin: tipWorld,
                    heading0: safeHeading,
                    curvature: kappa,
                    verticalSlope: vertSlope,
                    arcDist: -backDist,
                    clampAltitude: false
                )
                let hRight = SkyFlightController.rightVector(forHeading: arc.heading)
                // Subtle real aerodynamic wingtip-vortex gentle downwash + tight corkscrew curl
                let vortexR = (0.04 + 0.14 * u) * u
                let vortexAng = side * u * 5.2
                let vortexOff = hRight * (cos(vortexAng) * vortexR) + SIMD3<Float>(0, sin(vortexAng) * vortexR - 0.16 * u * u, 0)
                wakePts[i] = arc.position + vortexOff
            }

            let col = SIMD4<Float>(1.0, 0.98, 0.94, trailStrength)
            let phase: Float = side > 0.0 ? 1.73 : 0.0
            let extraBase = SIMD4<Float>(8.0, trailStrength, phase, trailLength)

            var prevA = SIMD3<Float>.zero
            var prevB = SIMD3<Float>.zero
            var prevN = SIMD3<Float>(0, 1, 0)
            var prevSideDir = SkyFlightController.rightVector(forHeading: safeHeading)
            var prevU: Float = 0.0

            for i in 0...steps {
                let u = Float(i) / Float(steps)
                let pt = wakePts[i]
                let tanRaw: SIMD3<Float>
                if i == 0 {
                    tanRaw = wakePts[1] - wakePts[0]
                } else if i == steps {
                    tanRaw = wakePts[i] - wakePts[i - 1]
                } else {
                    tanRaw = wakePts[i + 1] - wakePts[i - 1]
                }
                let tanLenSq = simd_length_squared(tanRaw)
                let tangent = tanLenSq > 1e-8 ? (tanRaw / sqrt(tanLenSq)) : -SkyFlightController.forwardVector(forHeading: safeHeading)

                let toCam = cameraPos - pt
                let toCamLenSq = simd_length_squared(toCam)
                let viewDir = toCamLenSq > 1e-8 ? (toCam / sqrt(toCamLenSq)) : SIMD3<Float>(0, 0.2, 1)
                let prevProjRaw = prevSideDir - tangent * simd_dot(prevSideDir, tangent)
                let prevProjLenSq = simd_length_squared(prevProjRaw)
                let fallbackDir = prevProjLenSq > 1e-6 ? (prevProjRaw / sqrt(prevProjLenSq)) : SIMD3<Float>(1, 0, 0)
                let bbRaw = simd_cross(tangent, viewDir)
                let bbLen = sqrt(simd_length_squared(bbRaw))
                let rawSide = bbLen > 1e-5 ? (bbRaw / bbLen) : fallbackDir
                let alignDot: Float = (i > 0) ? simd_dot(rawSide, fallbackDir) : 1.0
                let bbWeight = meshSmoothstep(0.02, 0.14, bbLen)
                let blendedSide = rawSide * (bbWeight * alignDot) + fallbackDir * (1.0 - bbWeight * abs(alignDot))
                let sideLenSq = simd_length_squared(blendedSide)
                let sideDir = sideLenSq > 1e-8 ? (blendedSide / sqrt(sideLenSq)) : fallbackDir
                prevSideDir = sideDir
                let normRaw = simd_cross(sideDir, tangent)
                let normLenSq = simd_length_squared(normRaw)
                let n = normLenSq > 1e-8 ? (normRaw / sqrt(normLenSq)) : SIMD3<Float>(0, 1, 0)

                let halfW = (0.11 + 0.24 * u) * (0.85 + 0.35 * trailStrength)
                let pA = pt - sideDir * halfW
                let pB = pt + sideDir * halfW

                if i > 0 {
                    out.append(RideVertex(position: prevA, normal: prevN, color: col, uv: SIMD2(0.0, prevU), extra: extraBase))
                    out.append(RideVertex(position: pA,    normal: n,     color: col, uv: SIMD2(0.0, u),     extra: extraBase))
                    out.append(RideVertex(position: prevB, normal: prevN, color: col, uv: SIMD2(1.0, prevU), extra: extraBase))
                    out.append(RideVertex(position: prevB, normal: prevN, color: col, uv: SIMD2(1.0, prevU), extra: extraBase))
                    out.append(RideVertex(position: pA,    normal: n,     color: col, uv: SIMD2(0.0, u),     extra: extraBase))
                    out.append(RideVertex(position: pB,    normal: n,     color: col, uv: SIMD2(1.0, u),     extra: extraBase))
                }
                prevA = pA
                prevB = pB
                prevN = n
                prevU = u
            }
        }
    }

    /// Builds a wide, non-railroading horizon-spanning atmospheric weather-front curtain (`effectKind = 9`)
    /// ahead of the aircraft along its live heading whenever an effort-changing interval boundary approaches within `25 s`:
    /// - Easy -> Hard (`weatherFrontDirection > 0`): brooding wind-sheared storm squall wall rolling across the sky.
    /// - Hard -> Easy (`weatherFrontDirection < 0`): radiant golden-azure sunlit clearing curtain ("cresting the pass").
    public static func appendWeatherFrontCurtain(
        flight: SkyFlightRenderState,
        cue: SkyWorkoutCueState,
        cameraPos: SIMD3<Float>,
        isPaused: Bool,
        into out: inout [RideVertex]
    ) {
        _ = isPaused
        guard cue.isInitialized else { return }
        let intensity = cue.weatherFrontIntensity.isFinite ? max(0.0, min(1.0, cue.weatherFrontIntensity)) : 0.0
        let rawDist = cue.weatherFrontDistanceMeters.isFinite ? cue.weatherFrontDistanceMeters : 0.0
        let dir = cue.weatherFrontDirection.isFinite ? cue.weatherFrontDirection : 0.0
        guard intensity > 0.005, rawDist > 1.0, abs(dir) > 0.5 else { return }
        guard flight.worldPosition.x.isFinite,
              flight.worldPosition.y.isFinite,
              flight.worldPosition.z.isFinite,
              cameraPos.x.isFinite,
              cameraPos.y.isFinite,
              cameraPos.z.isFinite else { return }

        // Place the visual veil cleanly in the forward vista (`16 m ... 1150 m`), oriented perpendicular to live heading
        let curtainDist = max(16.0, min(1150.0, rawDist))
        let safeHeading = flight.headingRadians.isFinite ? flight.headingRadians : 0.0
        let fwd = SkyFlightController.forwardVector(forHeading: safeHeading)
        let right = SkyFlightController.rightVector(forHeading: safeHeading)

        let arcCols = 24
        let vertRows = 5
        let maxHalfAngle: Float = 62.0 * .pi / 180.0
        let bottomY = max(SkyIslandsField.abyssFloorY + 35.0, flight.worldPosition.y - 130.0)
        let topY = min(SkyIslandsField.skyCeilingY + 150.0, flight.worldPosition.y + 265.0)
        let spanY = max(40.0, topY - bottomY)
        let extFade = 1.0 - max(0.0, min(1.0, cue.extendedBlend))
        let closeFade = meshSmoothstep(1.0, 28.0, rawDist)
        let effIntensity = intensity * extFade * closeFade
        guard effIntensity > 0.005 else { return }

        let col = SIMD4<Float>(
            max(0.0, min(1.0, cue.workoutEffort)),
            max(0.0, min(1.0, cue.aheadWeatherEffort)),
            dir > 0.0 ? 1.0 : 0.0,
            effIntensity
        )
        let extra = SIMD4<Float>(9.0, effIntensity, dir, curtainDist)

        var ringPts = [[SIMD3<Float>]](repeating: [SIMD3<Float>](repeating: .zero, count: arcCols + 1), count: vertRows + 1)
        var ringNorms = [SIMD3<Float>](repeating: -fwd, count: arcCols + 1)
        for c in 0...arcCols {
            let u = Float(c) / Float(arcCols)
            let ang = (u - 0.5) * 2.0 * maxHalfAngle
            let radial = fwd * cos(ang) + right * sin(ang)
            let horizPos = SIMD3<Float>(flight.worldPosition.x, 0.0, flight.worldPosition.z) + radial * curtainDist
            ringNorms[c] = -radial
            for r in 0...vertRows {
                let v = Float(r) / Float(vertRows)
                let y = bottomY + v * spanY
                // Subtle natural storm-wall overhang leaning slightly forward near the top for dramatic volumetric depth
                let lean = (v - 0.35) * (dir > 0.0 ? -18.0 : 12.0) * min(1.0, curtainDist / 260.0)
                ringPts[r][c] = SIMD3<Float>(horizPos.x + radial.x * lean, y, horizPos.z + radial.z * lean)
            }
        }

        for r in 0..<vertRows {
            let v0 = Float(r) / Float(vertRows)
            let v1 = Float(r + 1) / Float(vertRows)
            for c in 0..<arcCols {
                let u0 = Float(c) / Float(arcCols)
                let u1 = Float(c + 1) / Float(arcCols)
                let p00 = ringPts[r][c]
                let p10 = ringPts[r][c + 1]
                let p01 = ringPts[r + 1][c]
                let p11 = ringPts[r + 1][c + 1]
                let n0 = ringNorms[c]
                let n1 = ringNorms[c + 1]
                out.append(RideVertex(position: p00, normal: n0, color: col, uv: SIMD2(u0, v0), extra: extra))
                out.append(RideVertex(position: p10, normal: n1, color: col, uv: SIMD2(u1, v0), extra: extra))
                out.append(RideVertex(position: p01, normal: n0, color: col, uv: SIMD2(u0, v1), extra: extra))
                out.append(RideVertex(position: p10, normal: n1, color: col, uv: SIMD2(u1, v0), extra: extra))
                out.append(RideVertex(position: p11, normal: n1, color: col, uv: SIMD2(u1, v1), extra: extra))
                out.append(RideVertex(position: p01, normal: n0, color: col, uv: SIMD2(u0, v1), extra: extra))
            }
        }
    }

    /// Builds crisp full-viewport 3D aerodynamic headwind / wind-shear streaks (`effectKind = 10`) streaming past the
    /// Gossamer wings and cockpit during active effort intervals: strictly `0` vertices in calm Recovery, ramping into
    /// brisk wind-driven filaments during Tempo, Threshold, and VO2 efforts for visceral resistance feedback.
    public static func appendHeadwindStreaks(
        flight: SkyFlightRenderState,
        cue: SkyWorkoutCueState,
        cameraPos: SIMD3<Float>,
        visualTime: Float,
        isPaused: Bool,
        into out: inout [RideVertex]
    ) {
        guard cue.isInitialized && !isPaused else { return }
        guard flight.worldPosition.x.isFinite,
              flight.worldPosition.y.isFinite,
              flight.worldPosition.z.isFinite,
              cameraPos.x.isFinite,
              cameraPos.y.isFinite,
              cameraPos.z.isFinite else { return }

        let effort = max(0.0, min(1.0, cue.workoutEffort.isFinite ? cue.workoutEffort : 0.0))
        let swell = max(0.0, min(1.0, cue.transitionSwell.isFinite ? cue.transitionSwell : 0.0))
        let calm = max(0.0, min(1.0, cue.recoveryCalm.isFinite ? cue.recoveryCalm : 0.0))
        let windStrength = max(0.0, min(1.0, effort + swell * 0.35 - calm * 0.28))
        guard windStrength > 0.04 else { return }

        let safeHeading = flight.headingRadians.isFinite ? flight.headingRadians : 0.0
        let safePitch = flight.pitchAngle.isFinite ? max(-0.36, min(0.38, flight.pitchAngle)) : 0.0
        let horizFwd = SkyFlightController.forwardVector(forHeading: safeHeading)
        let right = SkyFlightController.rightVector(forHeading: safeHeading)
        let worldUp = SIMD3<Float>(0, 1, 0)
        let fwd = simd_normalize(horizFwd * cos(safePitch) + worldUp * sin(safePitch))
        let up = simd_normalize(simd_cross(right, fwd))

        let safeTime = visualTime.isFinite ? visualTime : 0.0
        let safeWisp = cue.wispPhaseOffset.isFinite ? cue.wispPhaseOffset : 0.0
        // Fixed 54-streak pool with per-streak smooth activation fade (zero integer count pop-in!) and strictly
        // monotonic integrated phase (`safeTime * base + safeWisp * gain`) so late-ride effort transitions never reverse or jump!
        let maxStreaks = 54
        let travelSpan: Float = 66.0
        let minAhead: Float = -6.0
        let integratedFlowPhase: Float = safeTime * 0.72 + safeWisp * 2.25

        for i in 0..<maxStreaks {
            let fi = Float(i)
            let activationThreshold = (fi / Float(maxStreaks)) * 0.88
            let slotFade = meshSmoothstep(activationThreshold - 0.08, activationThreshold + 0.08, windStrength)
            if slotFade <= 0.01 { continue }

            // Deterministic low-discrepancy distribution around the flight corridor (keeping pilot & center horizon clear)
            let hAngle = fractMesh(fi * 0.61803399 + 0.17) * (.pi * 2.0)
            let hRad = fractMesh(fi * 0.38196601 + 0.43)
            let hPhase = fractMesh(fi * 0.75487767 + 0.29)
            let hVar = fractMesh(fi * 0.56984029 + 0.11)

            // Wide peripheral wing-flanking corridor leaving the pilot AND central vista horizon cleanly open!
            let rNorm = sqrt(hRad)
            let lateral = cos(hAngle) * (5.2 + 22.0 * rNorm)
            let vertical = sin(hAngle) * (2.0 + 10.5 * rNorm) + 1.2
            if abs(lateral) < 6.8 && vertical > -1.2 && vertical < 7.8 { continue }
            if abs(lateral) < 3.0 && abs(vertical - 1.1) < 2.6 { continue }

            let cycle = fractMesh(hPhase - integratedFlowPhase * (0.78 + 0.44 * hVar))
            let distAlong = minAhead + cycle * travelSpan
            let lifeFade = sin(cycle * .pi)
            let streakAlpha = lifeFade * slotFade * windStrength * (0.50 + 0.50 * hVar)
            if streakAlpha <= 0.015 { continue }

            // Subtle aerodynamic cross-shear so wind filaments feel natural rather than rigid radial rays
            let shearDir = simd_normalize(fwd + right * ((hVar - 0.5) * 0.06 * windStrength) - worldUp * (0.035 * windStrength))
            let streakLen = (3.4 + 6.4 * windStrength) * (0.75 + 0.50 * hVar)
            let center = flight.worldPosition + fwd * distAlong + right * lateral + up * vertical
            let headPt = center + shearDir * (streakLen * 0.5)
            let tailPt = center - shearDir * (streakLen * 0.5)

            let toCam = cameraPos - center
            let toCamLenSq = simd_length_squared(toCam)
            let viewDir = toCamLenSq > 1e-6 ? (toCam / sqrt(toCamLenSq)) : -fwd
            let sideRaw = simd_cross(shearDir, viewDir)
            let sideLenSq = simd_length_squared(sideRaw)
            let sideDir = sideLenSq > 1e-6 ? (sideRaw / sqrt(sideLenSq)) : right
            let normRaw = simd_cross(sideDir, shearDir)
            let normLenSq = simd_length_squared(normRaw)
            let n = normLenSq > 1e-6 ? (normRaw / sqrt(normLenSq)) : up

            let halfW = (0.020 + 0.034 * windStrength) * (0.80 + 0.40 * hVar)
            let pH0 = headPt - sideDir * halfW
            let pH1 = headPt + sideDir * halfW
            let pT0 = tailPt - sideDir * halfW
            let pT1 = tailPt + sideDir * halfW

            let col = SIMD4<Float>(0.88, 0.94, 1.00, streakAlpha)
            let extra = SIMD4<Float>(10.0, windStrength, hVar, streakLen)
            out.append(RideVertex(position: pT0, normal: n, color: col, uv: SIMD2(0.0, 0.0), extra: extra))
            out.append(RideVertex(position: pH0, normal: n, color: col, uv: SIMD2(0.0, 1.0), extra: extra))
            out.append(RideVertex(position: pT1, normal: n, color: col, uv: SIMD2(1.0, 0.0), extra: extra))
            out.append(RideVertex(position: pT1, normal: n, color: col, uv: SIMD2(1.0, 0.0), extra: extra))
            out.append(RideVertex(position: pH0, normal: n, color: col, uv: SIMD2(0.0, 1.0), extra: extra))
            out.append(RideVertex(position: pH1, normal: n, color: col, uv: SIMD2(1.0, 1.0), extra: extra))
        }
    }

    @inline(__always)
    private static func fractMesh(_ x: Float) -> Float {
        x - floor(x)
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

struct SkyMeshRNG {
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
