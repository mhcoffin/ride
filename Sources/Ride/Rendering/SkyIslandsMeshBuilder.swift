import Foundation
import simd

/// Distance-windowed vertex range for O(log N) drawing of sky islands and translucent atmospheric effects.
public struct SkyMeshChunk: Sendable {
    public let minDist: Float
    public let maxDist: Float
    public let vertexStart: Int
    public let vertexCount: Int
}

/// Complete Sky Islands world build output (flight field + opaque terrain/islands/foliage + translucent effects).
public struct SkyIslandsCourseBuild {
    public let field: SkyIslandsField
    public let data: NatureCourseData
    public let islandVertices: [RideVertex]
    public let islandChunks: [SkyMeshChunk]
    public let effectsVertices: [RideVertex]
    public let effectsChunks: [SkyMeshChunk]
}

/// Builds the golden-hour cloudscape terrain, craggy floating sky islands with lush trees & plunging waterfalls,
/// and diegetic translucent atmospheric indicators (warm rising updrafts, cool sinking downdrafts & luminous jet streams).
public enum SkyIslandsMeshBuilder {

    public static func build(for course: Course) -> SkyIslandsCourseBuild {
        let field = SkyIslandsField.generate(for: course)
        let cloudMesh = buildCloudscapeTerrainMesh(course: course, field: field)

        var islandVerts: [RideVertex] = []
        var islandChunks: [SkyMeshChunk] = []
        var effectsVerts: [RideVertex] = []
        var effectsChunks: [SkyMeshChunk] = []

        var broadleaves: [NatureInstance] = []
        var shrubs: [NatureInstance] = []
        var grass: [NatureInstance] = []
        var wildflowers: [NatureInstance] = []
        var boulders: [NatureInstance] = []

        // 1. Floating Sky Islands (craggy underside + lush grass dome + trees/shrubs/wildflowers + plunging waterfalls)
        for island in field.islands {
            let islStart = islandVerts.count
            appendSkyIslandGeometry(island, into: &islandVerts)
            let islCount = islandVerts.count - islStart
            if islCount > 0 {
                islandChunks.append(SkyMeshChunk(
                    minDist: island.courseDistance - island.topRadius - 8.0,
                    maxDist: island.courseDistance + island.topRadius + 8.0,
                    vertexStart: islStart,
                    vertexCount: islCount
                ))
            }

            populateIslandFlora(
                island,
                broadleaves: &broadleaves,
                shrubs: &shrubs,
                grass: &grass,
                wildflowers: &wildflowers,
                boulders: &boulders
            )

            if island.hasWaterfall {
                let wfStart = effectsVerts.count
                appendIslandWaterfall(island, into: &effectsVerts)
                let wfCount = effectsVerts.count - wfStart
                if wfCount > 0 {
                    effectsChunks.append(SkyMeshChunk(
                        minDist: island.courseDistance - island.topRadius - 12.0,
                        maxDist: island.courseDistance + island.topRadius + 12.0,
                        vertexStart: wfStart,
                        vertexCount: wfCount
                    ))
                }
            }
        }

        // 2. Updraft & Downdraft Thermal Columns (helical rising amber ribbons vs cool sinking indigo curtains)
        for thermal in field.thermals {
            let start = effectsVerts.count
            appendThermalVisuals(thermal, into: &effectsVerts)
            let count = effectsVerts.count - start
            if count > 0 {
                effectsChunks.append(SkyMeshChunk(
                    minDist: thermal.courseDistance - thermal.radius - 10.0,
                    maxDist: thermal.courseDistance + thermal.radius + 10.0,
                    vertexStart: start,
                    vertexCount: count
                ))
            }
        }

        // 3. Sweeping Jet Streams (multi-strand horizontal luminous wind-shear streamline ribbons)
        for jet in field.jetStreams {
            let start = effectsVerts.count
            appendJetStreamVisuals(jet, field: field, into: &effectsVerts)
            let count = effectsVerts.count - start
            if count > 0 {
                effectsChunks.append(SkyMeshChunk(
                    minDist: jet.startDistance - 15.0,
                    maxDist: jet.endDistance + 15.0,
                    vertexStart: start,
                    vertexCount: count
                ))
            }
        }

        // Sort instances by course distance for O(log N) distance-windowed instanced drawing
        broadleaves.sort { $0.params.w < $1.params.w }
        shrubs.sort { $0.params.w < $1.params.w }
        grass.sort { $0.params.w < $1.params.w }
        wildflowers.sort { $0.params.w < $1.params.w }
        boulders.sort { $0.params.w < $1.params.w }

        // Soaring golden-hour birds circling around the floating sky islands
        let wildlife = populateSkyBirds(course: course, islands: field.islands)

        let data = NatureCourseData(
            worldVertices: [],
            terrainMesh: cloudMesh,
            roadMesh: .empty,
            waterMesh: .empty,
            coniferInstances: [],
            broadleafInstances: broadleaves,
            birchInstances: [],
            fernInstances: [],
            grassInstances: grass,
            lupineInstances: [],
            wildflowerInstances: wildflowers,
            shrubInstances: shrubs,
            groundCoverInstances: [],
            boulderInstances: boulders,
            wildlife: wildlife
        )

        return SkyIslandsCourseBuild(
            field: field,
            data: data,
            islandVertices: islandVerts,
            islandChunks: islandChunks,
            effectsVertices: effectsVerts,
            effectsChunks: effectsChunks
        )
    }

    // MARK: - Sculpted Workout-Driven Cloudscape Terrain Mesh

    private static func buildCloudscapeTerrainMesh(course: Course, field: SkyIslandsField) -> IndexedTerrainMesh {
        let totalDist = Float(course.totalDistance)
        guard totalDist > 1.0 else { return .empty }

        // Shared ring & lateral spacing so GPU triangles match `SkyIslandsField.renderedCloudSurfaceHeight` 1:1!
        let latOffsets = SkyIslandsField.cloudLatOffsets
        let cols = latOffsets.count
        let ringStep = SkyIslandsField.cloudRingStep
        let ringCount = max(2, Int(ceil(totalDist / ringStep)) + 1)

        var ringDistances: [Float] = []
        ringDistances.reserveCapacity(ringCount)
        var gridPos = [SIMD3<Float>](repeating: .zero, count: ringCount * cols)
        var gridGap = [Float](repeating: 0, count: ringCount * cols)
        var gridProm = [Float](repeating: 0, count: ringCount * cols)
        var gridPower = [Float](repeating: 0.6, count: ringCount * cols)

        for r in 0..<ringCount {
            let d = min(totalDist, Float(r) * ringStep)
            ringDistances.append(d)
            let sample = course.sample(atDistance: Double(d))
            let hRight = SkyIslandsField.horizontalRight(from: sample)
            let gap1 = field.primaryCloudGapLateral(atDistance: d)
            let gap2 = field.secondaryCloudGapLateral(atDistance: d)
            let baseRefY = sample.position.y - 5.0
            let pFrac = Float(sample.powerFraction)

            for c in 0..<cols {
                let lat = latOffsets[c]
                let y = field.cloudSurfaceHeight(sample: sample, lateral: lat)
                let pos = SIMD3<Float>(
                    sample.position.x + hRight.x * lat,
                    y,
                    sample.position.z + hRight.z * lat
                )
                let idx = r * cols + c
                gridPos[idx] = pos
                let dGap = min(abs(lat - gap1), abs(lat - gap2))
                gridGap[idx] = exp(-pow(dGap / 22.0, 2.0))
                gridProm[idx] = max(-1.0, min(2.0, (y - baseRefY) / 18.0))
                gridPower[idx] = pFrac
            }
        }

        // Smooth analytical central-difference normals across the billowing cloud sea
        var vertices: [RideVertex] = []
        vertices.reserveCapacity(ringCount * cols)
        for r in 0..<ringCount {
            let rPrev = max(0, r - 1)
            let rNext = min(ringCount - 1, r + 1)
            let d = ringDistances[r]
            for c in 0..<cols {
                let cPrev = max(0, c - 1)
                let cNext = min(cols - 1, c + 1)
                let idx = r * cols + c
                let p = gridPos[idx]
                let dS = gridPos[rNext * cols + c] - gridPos[rPrev * cols + c]
                let dX = gridPos[r * cols + cNext] - gridPos[r * cols + cPrev]
                var n = simd_cross(dX, dS)
                if n.y < 0 { n = -n }
                let lenSq = simd_length_squared(n)
                n = lenSq > 1e-6 ? (n / sqrt(lenSq)) : SIMD3<Float>(0, 1, 0)

                let prom = gridProm[idx]
                let gap = gridGap[idx]
                let pFrac = gridPower[idx]
                // Warm golden-ivory crests, soft coral-lavender mist inside cloud troughs & gaps
                let crestT = max(0.0, min(1.0, prom * 0.55 + 0.35))
                let colR: Float = 0.86 + 0.14 * crestT - gap * 0.08
                let colG: Float = 0.77 + 0.17 * crestT - gap * 0.04
                let colB: Float = 0.72 + 0.14 * crestT + gap * 0.10

                vertices.append(RideVertex(
                    position: p,
                    normal: n,
                    color: SIMD4<Float>(colR, colG, colB, 1.0),
                    uv: SIMD2<Float>(latOffsets[c] / 120.0, d),
                    extra: SIMD4<Float>(RideMaterialID.terrain.rawValue, prom, gap, pFrac)
                ))
            }
        }

        let quadsPerStrip = cols - 1
        let indicesPerRingStrip = quadsPerStrip * 6
        var indices: [UInt32] = []
        indices.reserveCapacity((ringCount - 1) * indicesPerRingStrip)

        for r in 0..<(ringCount - 1) {
            let row0 = r * cols
            let row1 = (r + 1) * cols
            for c in 0..<quadsPerStrip {
                let i00 = UInt32(row0 + c)
                let i10 = UInt32(row0 + c + 1)
                let i01 = UInt32(row1 + c)
                let i11 = UInt32(row1 + c + 1)
                indices.append(contentsOf: [i00, i01, i10, i10, i01, i11])
            }
        }

        return IndexedTerrainMesh(
            vertices: vertices,
            indices: indices,
            ringDistances: ringDistances,
            indicesPerRingStrip: indicesPerRingStrip,
            bandCount: quadsPerStrip
        )
    }

    // MARK: - Floating Sky Island 3D Geometry (Grass Dome + Overhanging Moss Rim + Craggy Inverted Spire)

    private static func islandRadialNoise(angle: Float, ringFrac: Float, seed: UInt64) -> Float {
        let s1 = Float(seed & 0x3FF) * 0.013
        let s2 = Float((seed >> 10) & 0x3FF) * 0.017
        let s3 = Float((seed >> 20) & 0x3FF) * 0.019
        let lobe1 = sin(angle * 3.0 + s1 + ringFrac * 1.4) * 0.14
        let lobe2 = cos(angle * 5.0 - s2 + ringFrac * 2.2) * 0.085
        let lobe3 = sin(angle * 7.0 + s3 - ringFrac * 3.1) * 0.045
        return 1.0 + lobe1 + lobe2 + lobe3
    }

    private static func appendSkyIslandGeometry(_ island: SkyIsland, into out: inout [RideVertex]) {
        let segs = 28
        let center = island.worldPosition
        let R = island.topRadius
        let D = island.depth
        let seed = island.seed

        // Helper for local grassy top surface height at (rFrac, angle)
        func topY(rFrac: Float, angle: Float) -> Float {
            let dome = (1.0 - rFrac * rFrac) * min(2.8, R * 0.19)
            let undul = sin(angle * 2.0 + Float(seed & 0xFF) * 0.05) * 0.42 * rFrac * (1.0 - rFrac * 0.45)
            // Carve a slight mossy channel lip toward the waterfall spout
            var fallDip: Float = 0
            if island.hasWaterfall {
                let dAng = atan2(sin(angle - island.waterfallAngle), cos(angle - island.waterfallAngle))
                let lipWidth = max(0.24, island.waterfallWidth / max(2.0, R))
                let inLip = max(0.0, 1.0 - abs(dAng) / lipWidth)
                fallDip = inLip * inLip * rFrac * 0.78
            }
            return dome + undul - fallDip
        }

        // 1. Lush domed grassy meadow plateau (3 concentric rings + overhanging mossy rim!)
        let topRings: [Float] = [0.0, 0.38, 0.74, 1.04]
        var ringVerts: [[SIMD3<Float>]] = []
        for (ri, rf) in topRings.enumerated() {
            var ring: [SIMD3<Float>] = []
            for s in 0..<segs {
                let ang = (Float(s) / Float(segs)) * .pi * 2.0
                let rad = R * rf * (ri == 0 ? 0.0 : islandRadialNoise(angle: ang, ringFrac: 0.0, seed: seed))
                let yOff = topY(rFrac: rf, angle: ang)
                ring.append(center + SIMD3<Float>(cos(ang) * rad, yOff, sin(ang) * rad))
            }
            ringVerts.append(ring)
        }

        // Emit lush grass top triangles (`matID = 7.0`, `extra.w = 0.0` = grass top)
        for ri in 0..<(topRings.count - 1) {
            for s in 0..<segs {
                let sNext = (s + 1) % segs
                let p00 = ringVerts[ri][s]
                let p10 = ringVerts[ri][sNext]
                let p01 = ringVerts[ri + 1][s]
                let p11 = ringVerts[ri + 1][sNext]

                let grassTint0 = SIMD4<Float>(0.24, 0.46, 0.14, 1.0)
                let grassTint1 = SIMD4<Float>(0.32, 0.52, 0.16, 1.0)
                let edgeTint = SIMD4<Float>(0.20, 0.42, 0.13, 1.0)
                let cInner = (ri == 0) ? grassTint1 : grassTint0
                let cOuter = (ri == topRings.count - 2) ? edgeTint : grassTint0

                let extraTop = SIMD4<Float>(RideMaterialID.bridge.rawValue, 1.0, Float(ri) / 3.0, 0.0)
                if ri == 0 {
                    var n = triNormal(p00, p11, p01, fallback: SIMD3<Float>(0, 1, 0))
                    if n.y < 0 { n = -n }
                    appendTri(p00, p11, p01, n: n, c0: cInner, c1: cOuter, c2: cOuter, uv0: SIMD2(0, 0), uv1: SIMD2(1, 0.38), uv2: SIMD2(0.5, 0.38), extra: extraTop, into: &out)
                } else {
                    appendQuad(p00, p10, p01, p11, c00: cInner, c10: cInner, c01: cOuter, c11: cOuter, extra: extraTop, dist: island.courseDistance, orientUpward: true, into: &out)
                }
            }
        }

        // 2. Craggy inverted-cone floating cliff underside using shared SkyIsland.cliffProfile!
        let cliffProfile = SkyIsland.cliffProfile

        var cliffRings: [[SIMD3<Float>]] = []
        for (ci, prof) in cliffProfile.enumerated() {
            var ring: [SIMD3<Float>] = []
            for s in 0..<segs {
                let ang = (Float(s) / Float(segs)) * .pi * 2.0
                if ci == 0 {
                    ring.append(ringVerts.last![s])
                } else if ci == cliffProfile.count - 1 {
                    let tipOffX = sin(Float(seed & 0xFF) * 0.21) * R * 0.08
                    let tipOffZ = cos(Float((seed >> 8) & 0xFF) * 0.19) * R * 0.08
                    ring.append(center + SIMD3<Float>(tipOffX, -D, tipOffZ))
                } else {
                    let cragNoise = islandRadialNoise(angle: ang, ringFrac: prof.df * 1.65, seed: seed ^ 0xA5A5)
                    // Sharp angular rock fracture notches along the underside
                    let facet = 1.0 + sin(ang * 9.0 + prof.df * 8.0 + Float(seed & 0x7F)) * 0.075
                    let rad = R * prof.rScale * cragNoise * facet
                    let ledgeJitter = sin(ang * 4.0 + prof.df * 5.0 + Float(seed & 0x3F)) * D * 0.032
                    let yOff = -D * prof.df + ledgeJitter
                    ring.append(center + SIMD3<Float>(cos(ang) * rad, yOff, sin(ang) * rad))
                }
            }
            cliffRings.append(ring)
        }

        for ci in 0..<(cliffProfile.count - 1) {
            let moss0 = cliffProfile[ci].moss
            let moss1 = cliffProfile[ci + 1].moss
            let df0 = cliffProfile[ci].df
            let df1 = cliffProfile[ci + 1].df
            for s in 0..<segs {
                let sNext = (s + 1) % segs
                let p00 = cliffRings[ci][s]
                let p10 = cliffRings[ci][sNext]
                let p01 = cliffRings[ci + 1][s]
                let p11 = cliffRings[ci + 1][sNext]

                // Earthy-mossy upper skirt blending down into dark weathered craggy basalt/granite underside
                let c0 = SIMD4<Float>(0.24 - df0 * 0.08, 0.25 - df0 * 0.09, 0.18 - df0 * 0.05, 1.0)
                let c1 = SIMD4<Float>(0.24 - df1 * 0.08, 0.25 - df1 * 0.09, 0.18 - df1 * 0.05, 1.0)
                let extraCliff = SIMD4<Float>(RideMaterialID.bridge.rawValue, moss0 * 0.5 + moss1 * 0.5, df0, 1.0)

                if ci == cliffProfile.count - 2 {
                    var n = triNormal(p00, p01, p10, fallback: SIMD3<Float>(0, -1, 0))
                    let mid = (p00 + p01 + p10) * (1.0 / 3.0)
                    let outDir = SIMD3<Float>(mid.x - center.x, -0.35, mid.z - center.z)
                    if simd_dot(n, outDir) < 0 { n = -n }
                    appendTri(p00, p01, p10, n: n, c0: c0, c1: c1, c2: c0, uv0: SIMD2(Float(s) / Float(segs), df0), uv1: SIMD2(Float(s) / Float(segs), 1.0), uv2: SIMD2(Float(s + 1) / Float(segs), df0), extra: extraCliff, into: &out)
                } else {
                    appendQuad(p00, p01, p10, p11, c00: c0, c10: c1, c01: c0, c11: c1, extra: extraCliff, dist: island.courseDistance, outwardFrom: center, into: &out)
                }
            }
        }

        // 3. Secondary hanging rocky root-spires tucked naturally beneath the tapered cliff envelope
        var rng = SkyMeshRNG(seed: seed ^ 0x55AA_33CC)
        let spireCount = island.isOuterVista ? 2 : 4
        for _ in 0..<spireCount {
            let ang = rng.nextRange(0, .pi * 2.0)
            let radFrac = rng.nextRange(0.28, 0.52)
            let baseRad = R * radFrac
            let spireTopY = -D * rng.nextRange(0.14, 0.26)
            let spireLen = D * rng.nextRange(0.18, 0.30)
            let spireR = R * rng.nextRange(0.06, 0.11)
            let spireBase = center + SIMD3<Float>(cos(ang) * baseRad, spireTopY, sin(ang) * baseRad)
            let spireTip = spireBase + SIMD3<Float>(rng.nextRange(-0.35, 0.35), -spireLen, rng.nextRange(-0.35, 0.35))

            let sides = 5
            let extraSpire = SIMD4<Float>(RideMaterialID.bridge.rawValue, 0.04, 0.72, 1.0)
            let rockCol = SIMD4<Float>(0.18, 0.19, 0.16, 1.0)
            for k in 0..<sides {
                let a0 = Float(k) / Float(sides) * .pi * 2.0
                let a1 = Float(k + 1) / Float(sides) * .pi * 2.0
                let b0 = spireBase + SIMD3<Float>(cos(a0) * spireR, 0, sin(a0) * spireR)
                let b1 = spireBase + SIMD3<Float>(cos(a1) * spireR, 0, sin(a1) * spireR)
                var n = triNormal(b0, spireTip, b1, fallback: SIMD3<Float>(cos(a0), -0.3, sin(a0)))
                let mid = (b0 + b1) * 0.5 - spireBase
                if simd_dot(n, SIMD3<Float>(mid.x, -0.15, mid.z)) < 0 { n = -n }
                appendTri(b0, spireTip, b1, n: n, c0: rockCol, c1: rockCol * 0.85, c2: rockCol, uv0: SIMD2(0, 0), uv1: SIMD2(0.5, 1), uv2: SIMD2(1, 0), extra: extraSpire, into: &out)
            }
        }
    }

    // MARK: - Island Flora (Majestic Spreading Hero Tree + Companion Trees, Shrubs, Grass & Wildflowers)

    private static func populateIslandFlora(
        _ island: SkyIsland,
        broadleaves: inout [NatureInstance],
        shrubs: inout [NatureInstance],
        grass: inout [NatureInstance],
        wildflowers: inout [NatureInstance],
        boulders: inout [NatureInstance]
    ) {
        var rng = SkyMeshRNG(seed: island.seed ^ 0x91E1_0DA5)
        let center = island.worldPosition
        let R = island.topRadius
        let domePeak = min(2.8, R * 0.19)

        // Hero spreading canopy tree crowning the plateau (uses shared island.heroTreeScale for exact hull parity!)
        let heroOffsetR = R * rng.nextRange(0.0, SkyIsland.maxHeroOffsetFrac)
        let heroOffsetAng = rng.nextRange(0, .pi * 2.0)
        let heroScale = island.heroTreeScale
        let heroPos = center + SIMD3<Float>(
            cos(heroOffsetAng) * heroOffsetR,
            domePeak * (1.0 - (heroOffsetR / max(1, R)) * (heroOffsetR / max(1, R))) - 0.18,
            sin(heroOffsetAng) * heroOffsetR
        )
        broadleaves.append(NatureInstance(
            position: heroPos,
            scale: heroScale,
            yaw: rng.nextRange(0, .pi * 2.0),
            hueShift: rng.nextRange(-0.15, 0.35), // warm golden-sunlit lush green canopy
            swayPhase: rng.nextRange(0, .pi * 2.0),
            courseDistance: island.courseDistance
        ))

        // Companion smaller trees on medium & grand islands (kept within hull envelope bounds)
        let companionCount = R > 15.0 ? 2 : (R > 10.5 ? 1 : 0)
        for _ in 0..<companionCount {
            let ang = rng.nextRange(0, .pi * 2.0)
            if island.hasWaterfall && abs(atan2(sin(ang - island.waterfallAngle), cos(ang - island.waterfallAngle))) < 0.45 {
                continue
            }
            let rFrac = rng.nextRange(0.32, SkyIsland.maxCompanionRadialFrac)
            let rad = R * rFrac
            let yOff = (1.0 - rFrac * rFrac) * domePeak - 0.15
            let pos = center + SIMD3<Float>(cos(ang) * rad, yOff, sin(ang) * rad)
            broadleaves.append(NatureInstance(
                position: pos,
                scale: heroScale * rng.nextRange(0.38, SkyIsland.maxCompanionScaleRatio),
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.25, 0.40),
                swayPhase: rng.nextRange(0, .pi * 2.0),
                courseDistance: island.courseDistance
            ))
        }

        // Lush bushes & mossy shrubs framing the tree roots and overhanging turf edge (within hull envelope)
        let shrubCount = island.isOuterVista ? 3 : max(4, Int(R * 0.55))
        for _ in 0..<shrubCount {
            let ang = rng.nextRange(0, .pi * 2.0)
            let rFrac = rng.nextRange(0.20, 0.72)
            let rad = R * rFrac
            let yOff = (1.0 - rFrac * rFrac) * domePeak - 0.12
            let pos = center + SIMD3<Float>(cos(ang) * rad, yOff, sin(ang) * rad)
            shrubs.append(NatureInstance(
                position: pos,
                scale: rng.nextRange(0.65, 1.15),
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.2, 0.35),
                swayPhase: rng.nextRange(0, .pi * 2.0),
                courseDistance: island.courseDistance
            ))
        }

        // Skip micro grass/wildflowers on far outer vista islands to preserve GPU fillrate
        guard !island.isOuterVista else { return }

        let grassCount = max(6, Int(R * 0.9))
        for _ in 0..<grassCount {
            let ang = rng.nextRange(0, .pi * 2.0)
            let rFrac = sqrt(rng.nextUnit()) * 0.88
            let rad = R * rFrac
            let yOff = (1.0 - rFrac * rFrac) * domePeak - 0.08
            let pos = center + SIMD3<Float>(cos(ang) * rad, yOff, sin(ang) * rad)
            grass.append(NatureInstance(
                position: pos,
                scale: rng.nextRange(0.85, 1.45),
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.15, 0.45),
                swayPhase: rng.nextRange(0, .pi * 2.0),
                courseDistance: island.courseDistance
            ))
        }

        let flowerCount = max(3, Int(R * 0.38))
        for _ in 0..<flowerCount {
            let ang = rng.nextRange(0, .pi * 2.0)
            let rFrac = rng.nextRange(0.25, 0.85)
            let rad = R * rFrac
            let yOff = (1.0 - rFrac * rFrac) * domePeak - 0.05
            let pos = center + SIMD3<Float>(cos(ang) * rad, yOff, sin(ang) * rad)
            wildflowers.append(NatureInstance(
                position: pos,
                scale: rng.nextRange(0.85, 1.35),
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.35, 0.25),
                swayPhase: rng.nextRange(0, .pi * 2.0),
                courseDistance: island.courseDistance
            ))
        }

        // A couple of mossy boulders near the waterfall lip or tree roots
        let boulderCount = island.hasWaterfall ? 2 : 1
        for bi in 0..<boulderCount {
            let ang = (bi == 0 && island.hasWaterfall)
                ? (island.waterfallAngle + rng.nextRange(-0.32, 0.32))
                : rng.nextRange(0, .pi * 2.0)
            let rFrac = rng.nextRange(0.58, 0.84)
            let rad = R * rFrac
            let yOff = (1.0 - rFrac * rFrac) * domePeak - 0.25
            boulders.append(NatureInstance(
                position: center + SIMD3<Float>(cos(ang) * rad, yOff, sin(ang) * rad),
                scale: rng.nextRange(0.45, 0.95),
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.2, 0.2),
                swayPhase: 0,
                courseDistance: island.courseDistance
            ))
        }
    }

    // MARK: - Plunging Island Waterfall Mist Curtain (Translucent Pass, effectKind = 0)

    private static func appendIslandWaterfall(_ island: SkyIsland, into out: inout [RideVertex]) {
        let ang = island.waterfallAngle
        let dir = SIMD3<Float>(cos(ang), 0, sin(ang))
        let tangent = SIMD3<Float>(-sin(ang), 0, cos(ang))
        let rimNoise = islandRadialNoise(angle: ang, ringFrac: 0.0, seed: island.seed)
        let rimDist = island.topRadius * rimNoise * 0.96
        let lipCenter = island.worldPosition + dir * rimDist + SIMD3<Float>(0, -0.35, 0)

        let halfW = max(1.1, island.waterfallWidth * 0.5)
        let drop = max(18.0, island.waterfallDrop)
        let steps = 14

        // Build curved plunging curtain with gentle parabolic outward arc + slight mist flare toward bottom
        var leftPts: [SIMD3<Float>] = []
        var rightPts: [SIMD3<Float>] = []
        var vs: [Float] = []

        for i in 0...steps {
            let t = Float(i) / Float(steps)
            // Start slightly inland on the plateau so stream feeds seamlessly over the grassy lip!
            let horizOut: Float = (i == 0) ? -1.4 : (sqrt(t) * 2.8)
            let yDrop: Float = (i == 0) ? 0.15 : (-pow(t, 1.18) * drop)
            let widthFlare: Float = 1.0 + t * 0.62
            let mid = lipCenter + dir * horizOut + SIMD3<Float>(0, yDrop, 0)
            leftPts.append(mid - tangent * (halfW * widthFlare))
            rightPts.append(mid + tangent * (halfW * widthFlare))
            vs.append(t)
        }

        let phase = Float(island.seed & 0xFF) * 0.07
        let col = SIMD4<Float>(0.88, 0.96, 1.0, 1.0)
        for i in 0..<steps {
            let p00 = leftPts[i]
            let p10 = rightPts[i]
            let p01 = leftPts[i + 1]
            let p11 = rightPts[i + 1]
            let v0 = vs[i]
            let v1 = vs[i + 1]
            let n = dir
            let e0 = SIMD4<Float>(0.0, v0, phase, drop)
            let e1 = SIMD4<Float>(0.0, v1, phase, drop)
            out.append(RideVertex(position: p00, normal: n, color: col, uv: SIMD2(0, v0), extra: e0))
            out.append(RideVertex(position: p01, normal: n, color: col, uv: SIMD2(0, v1), extra: e1))
            out.append(RideVertex(position: p10, normal: n, color: col, uv: SIMD2(1, v0), extra: e0))
            out.append(RideVertex(position: p10, normal: n, color: col, uv: SIMD2(1, v0), extra: e0))
            out.append(RideVertex(position: p01, normal: n, color: col, uv: SIMD2(0, v1), extra: e1))
            out.append(RideVertex(position: p11, normal: n, color: col, uv: SIMD2(1, v1), extra: e1))
        }
    }

    // MARK: - Diegetic Updraft & Downdraft Helical Mist Ribbons (effectKind = 1 updraft, 2 downdraft)

    private static func appendThermalVisuals(_ thermal: SkyThermalZone, into out: inout [RideVertex]) {
        let isUpdraft = (thermal.kind == .updraft)
        let effectKind: Float = isUpdraft ? 1.0 : 2.0
        let height = max(24.0, thermal.topY - thermal.baseY)
        let centerXZ = SIMD3<Float>(thermal.basePosition.x, thermal.baseY, thermal.basePosition.z)

        // Warm golden-amber sunlit wisps for updrafts; cool sapphire/violet-blue descending mist curtains for downdrafts
        let color = isUpdraft
            ? SIMD4<Float>(1.00, 0.80, 0.36, 1.0)
            : SIMD4<Float>(0.42, 0.68, 1.00, 1.0)

        let strandCount = 4
        let steps = 28
        let turns: Float = isUpdraft ? 2.65 : -2.15
        let ribbonHalfW: Float = isUpdraft ? 1.65 : 1.85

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
                // Updrafts flare gently outward as warm air expands; downdrafts funnel gracefully inward as cool air sinks
                let flare: Float = isUpdraft ? (0.72 + 0.44 * v) : (1.16 - 0.36 * v)
                let r = thermal.radius * radiusScale * flare
                let theta = baseAngle + v * turns * .pi * 2.0
                let radial = SIMD3<Float>(cos(theta), 0, sin(theta))
                let centerPt = centerXZ + SIMD3<Float>(radial.x * r, y, radial.z * r)

                // Tilt ribbon face outward & slightly upward so it reads crisply from both side and panoramic overhead angles!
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

    // MARK: - Diegetic Horizontal Jet Stream Slipstream Ribbons (effectKind = 3)

    private static func appendJetStreamVisuals(_ jet: SkyJetStream, field: SkyIslandsField, into out: inout [RideVertex]) {
        let stepMeters: Float = 7.5
        let steps = max(8, Int(ceil(jet.length / stepMeters)))
        let strandCount = 5
        let ribbonHalfW: Float = 1.35
        // Luminous silver-cyan & pale golden sky-wind streamlines
        let color = SIMD4<Float>(0.76, 0.96, 1.00, 1.0)

        for sIdx in 0..<strandCount {
            let strandAng = Float(sIdx) / Float(strandCount) * .pi * 2.0
            let phase = Float(jet.id) * 2.13 + Float(sIdx) * 1.25
            let ringR = jet.tubeRadius * ((sIdx % 2 == 0) ? 0.68 : 0.42)

            var prevA = SIMD3<Float>.zero
            var prevB = SIMD3<Float>.zero
            var prevU: Float = 0

            for i in 0...steps {
                let u = Float(i) / Float(steps)
                let dist = jet.startDistance + u * jet.length
                let sample = field.course.sample(atDistance: Double(dist))
                let hRight = SkyIslandsField.horizontalRight(from: sample)
                let centerPos = jet.centerPosition(in: field, atDistance: dist)

                // Gentle helical wind-shear twist along the jet stream tube
                let twist = strandAng + u * 2.2
                let offset = hRight * (cos(twist) * ringR) + SIMD3<Float>(0, sin(twist) * ringR * 0.62, 0)
                let pt = centerPos + offset

                // Orient ribbon flat/tilted tangentially to the tube so it catches light from behind & above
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

    // MARK: - Soaring Birds Around Sky Islands

    private static func populateSkyBirds(course: Course, islands: [SkyIsland]) -> WildlifeCourseData {
        var instances: [WildlifeSpecies: [WildlifeInstance]] = [:]
        var eagles: [WildlifeInstance] = []
        var vultures: [WildlifeInstance] = []
        var rng = SkyMeshRNG(seed: 0xB14D_5C1E)

        for (idx, island) in islands.enumerated() where idx % 2 == 0 {
            let birdPos = island.worldPosition + SIMD3<Float>(
                rng.nextRange(-island.topRadius, island.topRadius),
                island.canopyHeight + rng.nextRange(4.0, 14.0),
                rng.nextRange(-island.topRadius, island.topRadius)
            )
            if idx % 4 == 0 {
                eagles.append(WildlifeInstance(
                    position: birdPos,
                    scale: rng.nextRange(1.0, 1.35),
                    yaw: rng.nextRange(0, .pi * 2.0),
                    orbitOrWalk: island.topRadius * rng.nextRange(1.1, 1.6),
                    phase: rng.nextRange(0, .pi * 2.0),
                    courseDistance: island.courseDistance,
                    densityThreshold: rng.nextRange(0.12, 0.92),
                    hueShift: rng.nextRange(-0.2, 0.25),
                    animSpeed: rng.nextRange(0.22, 0.36),
                    isPrehistoric: false
                ))
            } else {
                vultures.append(WildlifeInstance(
                    position: birdPos,
                    scale: rng.nextRange(0.95, 1.25),
                    yaw: rng.nextRange(0, .pi * 2.0),
                    orbitOrWalk: island.topRadius * rng.nextRange(0.95, 1.45),
                    phase: rng.nextRange(0, .pi * 2.0),
                    courseDistance: island.courseDistance,
                    densityThreshold: rng.nextRange(0.15, 0.92),
                    hueShift: rng.nextRange(-0.2, 0.25),
                    animSpeed: rng.nextRange(0.18, 0.32),
                    isPrehistoric: false
                ))
            }
        }
        eagles.sort { $0.motionParams.w < $1.motionParams.w }
        vultures.sort { $0.motionParams.w < $1.motionParams.w }
        if !eagles.isEmpty { instances[.eagle] = eagles }
        if !vultures.isEmpty { instances[.vulture] = vultures }
        return WildlifeCourseData(instances: instances, flockPlans: [:], walkerPlans: [:], terrainQuery: nil)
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

    @inline(__always)
    private static func appendQuad(
        _ p00: SIMD3<Float>, _ p10: SIMD3<Float>, _ p01: SIMD3<Float>, _ p11: SIMD3<Float>,
        c00: SIMD4<Float>, c10: SIMD4<Float>, c01: SIMD4<Float>, c11: SIMD4<Float>,
        extra: SIMD4<Float>,
        dist: Float,
        orientUpward: Bool = false,
        outwardFrom: SIMD3<Float>? = nil,
        into out: inout [RideVertex]
    ) {
        let n0 = triNormal(p00, p01, p10, fallback: SIMD3<Float>(0, 1, 0))
        let n1 = triNormal(p10, p01, p11, fallback: n0)
        var n = simd_normalize(n0 + n1)
        if orientUpward && n.y < 0 {
            n = -n
        } else if let center = outwardFrom {
            let mid = (p00 + p10 + p01 + p11) * 0.25
            let radial = SIMD3<Float>(mid.x - center.x, -0.15, mid.z - center.z)
            if simd_dot(n, radial) < 0 { n = -n }
        }
        out.append(RideVertex(position: p00, normal: n, color: c00, uv: SIMD2(0, dist), extra: extra))
        out.append(RideVertex(position: p01, normal: n, color: c01, uv: SIMD2(0, dist), extra: extra))
        out.append(RideVertex(position: p10, normal: n, color: c10, uv: SIMD2(1, dist), extra: extra))
        out.append(RideVertex(position: p10, normal: n, color: c10, uv: SIMD2(1, dist), extra: extra))
        out.append(RideVertex(position: p01, normal: n, color: c01, uv: SIMD2(0, dist), extra: extra))
        out.append(RideVertex(position: p11, normal: n, color: c11, uv: SIMD2(1, dist), extra: extra))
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
