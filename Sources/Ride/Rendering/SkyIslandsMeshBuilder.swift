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

        var conifers: [NatureInstance] = []
        var broadleaves: [NatureInstance] = []
        var birches: [NatureInstance] = []
        var ferns: [NatureInstance] = []
        var shrubs: [NatureInstance] = []
        var grass: [NatureInstance] = []
        var lupines: [NatureInstance] = []
        var wildflowers: [NatureInstance] = []
        var groundCover: [NatureInstance] = []
        var boulders: [NatureInstance] = []

        // 1. Floating Sky Islands (smoothly contoured hills + ponds/streams + rich flora groves + plunging waterfalls)
        for island in field.islands {
            let islStart = islandVerts.count
            let topGrid = appendSkyIslandGeometry(island, into: &islandVerts)
            let islCount = islandVerts.count - islStart
            if islCount > 0 {
                islandChunks.append(SkyMeshChunk(
                    minDist: island.courseDistance - island.topRadius * 1.4 - 12.0,
                    maxDist: island.courseDistance + island.topRadius * 1.4 + 12.0,
                    vertexStart: islStart,
                    vertexCount: islCount
                ))
            }

            populateIslandFlora(
                island,
                topGrid: topGrid,
                conifers: &conifers,
                broadleaves: &broadleaves,
                birches: &birches,
                ferns: &ferns,
                shrubs: &shrubs,
                grass: &grass,
                lupines: &lupines,
                wildflowers: &wildflowers,
                groundCover: &groundCover,
                boulders: &boulders
            )

            // Shimmering island spring pond, meandering brook & plunging waterfall mist curtain
            let fxStart = effectsVerts.count
            if !island.isOuterVista || island.hasWaterfall {
                appendIslandWaterFeatures(island, into: &effectsVerts)
            }
            if island.hasWaterfall {
                appendIslandWaterfall(island, into: &effectsVerts)
            }
            let fxCount = effectsVerts.count - fxStart
            if fxCount > 0 {
                effectsChunks.append(SkyMeshChunk(
                    minDist: island.courseDistance - island.topRadius * 1.4 - 18.0,
                    maxDist: island.courseDistance + island.topRadius * 1.4 + 18.0,
                    vertexStart: fxStart,
                    vertexCount: fxCount
                ))
            }
        }

        // 2. Updraft & Downdraft Thermal Columns (helical rising amber ribbons vs cool sinking indigo curtains)
        for thermal in field.thermals {
            let start = effectsVerts.count
            appendThermalVisuals(thermal, into: &effectsVerts)
            let count = effectsVerts.count - start
            if count > 0 {
                effectsChunks.append(SkyMeshChunk(
                    minDist: thermal.courseDistance - thermal.radius - 14.0,
                    maxDist: thermal.courseDistance + thermal.radius + 14.0,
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
                    minDist: jet.startDistance - 18.0,
                    maxDist: jet.endDistance + 18.0,
                    vertexStart: start,
                    vertexCount: count
                ))
            }
        }

        // Sort instances by course distance for O(log N) distance-windowed instanced drawing
        conifers.sort { $0.params.w < $1.params.w }
        broadleaves.sort { $0.params.w < $1.params.w }
        birches.sort { $0.params.w < $1.params.w }
        ferns.sort { $0.params.w < $1.params.w }
        shrubs.sort { $0.params.w < $1.params.w }
        grass.sort { $0.params.w < $1.params.w }
        lupines.sort { $0.params.w < $1.params.w }
        wildflowers.sort { $0.params.w < $1.params.w }
        groundCover.sort { $0.params.w < $1.params.w }
        boulders.sort { $0.params.w < $1.params.w }

        // Soaring golden-hour birds circling around the floating sky islands
        let wildlife = populateSkyBirds(course: course, islands: field.islands)

        let data = NatureCourseData(
            worldVertices: [],
            terrainMesh: cloudMesh,
            roadMesh: .empty,
            waterMesh: .empty,
            coniferInstances: conifers,
            broadleafInstances: broadleaves,
            birchInstances: birches,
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

    // MARK: - Floating Sky Island 3D Geometry (Smoothly Contoured Highland Meadow + Overhanging Moss Rim + Craggy Spire)

    /// Fast O(1) barycentric lookup over the exact emitted polar plateau triangles so flora roots never float!
    private struct IslandTopSurfaceGrid {
        let center: SIMD3<Float>
        let topRings: [Float]
        let segs: Int
        let ringPositions: [[SIMD3<Float>]]
        let topRadius: Float
        let seed: UInt64

        func sampleEmittedLocalY(localX: Float, localZ: Float, fallbackY: Float) -> Float {
            let worldXZ = SIMD2<Float>(center.x + localX, center.z + localZ)
            var ang = atan2(localZ, localX)
            if ang < 0 { ang += .pi * 2.0 }
            let rimN = max(0.65, SkyIsland.radialNoise(angle: ang, ringFrac: 0.0, seed: seed))
            let rFrac = hypot(localX, localZ) / max(1.0, topRadius * rimN)

            // Locate enclosing radial ring pair & angular sector
            var riCenter = 0
            for ri in 0..<(topRings.count - 1) {
                if rFrac <= topRings[ri + 1] {
                    riCenter = ri
                    break
                }
                riCenter = ri
            }
            let sCenter = Int(floor(ang / (.pi * 2.0) * Float(segs))) % segs

            @inline(__always)
            func triY(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Float? {
                let v0x = b.x - a.x, v0z = b.z - a.z
                let v1x = c.x - a.x, v1z = c.z - a.z
                let v2x = worldXZ.x - a.x, v2z = worldXZ.y - a.z
                let denom = v0x * v1z - v1x * v0z
                guard abs(denom) > 1e-6 else { return nil }
                let inv = 1.0 / denom
                let u = (v2x * v1z - v1x * v2z) * inv
                let v = (v0x * v2z - v2x * v0z) * inv
                if u >= -0.005 && v >= -0.005 && (u + v) <= 1.005 {
                    return (a.y + (b.y - a.y) * u + (c.y - a.y) * v) - center.y
                }
                return nil
            }

            let riMin = max(0, riCenter - 1)
            let riMax = min(topRings.count - 2, riCenter + 1)
            for ri in riMin...riMax {
                for ds in -1...1 {
                    let s = (sCenter + ds + segs) % segs
                    let sNext = (s + 1) % segs
                    let p00 = ringPositions[ri][s]
                    let p10 = ringPositions[ri][sNext]
                    let p01 = ringPositions[ri + 1][s]
                    let p11 = ringPositions[ri + 1][sNext]
                    if ri == 0 {
                        if let y = triY(p00, p11, p01) { return y }
                    } else {
                        if let y = triY(p00, p01, p10) { return y }
                        if let y = triY(p10, p01, p11) { return y }
                    }
                }
            }
            return fallbackY
        }
    }

    private static func appendSkyIslandGeometry(_ island: SkyIsland, into out: inout [RideVertex]) -> IslandTopSurfaceGrid {
        let segs = island.isOuterVista ? 28 : 56
        let center = island.worldPosition
        let R = island.topRadius
        let D = island.depth
        let seed = island.seed

        // 1. High-resolution smoothly contoured grassy plateau with hills, spring pond basin & meandering brook!
        let topRings: [Float] = island.isOuterVista
            ? [0.0, 0.25, 0.50, 0.72, 0.90, 1.04]
            : [0.0, 0.08, 0.16, 0.24, 0.32, 0.40, 0.48, 0.56, 0.64, 0.72, 0.80, 0.88, 0.96, 1.04]
        let eps = max(0.35, R * 0.014)

        struct TopGridVertex {
            let pos: SIMD3<Float>
            let norm: SIMD3<Float>
            let color: SIMD4<Float>
            let extra: SIMD4<Float>
            let uv: SIMD2<Float>
        }

        func makeTopVertex(rf: Float, ang: Float) -> TopGridVertex {
            let rad = R * rf * (rf < 1e-4 ? 0.0 : SkyIsland.radialNoise(angle: ang, ringFrac: 0.0, seed: seed))
            let lx = cos(ang) * rad
            let lz = sin(ang) * rad
            let samp = island.topSurfaceSample(localX: lx, localZ: lz)

            // Smooth analytical central-difference surface normal (strictly upward-facing!)
            let hx0 = island.topSurfaceSample(localX: lx - eps, localZ: lz).y
            let hx1 = island.topSurfaceSample(localX: lx + eps, localZ: lz).y
            let hz0 = island.topSurfaceSample(localX: lx, localZ: lz - eps).y
            let hz1 = island.topSurfaceSample(localX: lx, localZ: lz + eps).y
            var n = simd_normalize(SIMD3<Float>((hx0 - hx1) / (2.0 * eps), 1.0, (hz0 - hz1) / (2.0 * eps)))
            if n.y < 0.35 {
                n = simd_normalize(SIMD3<Float>(n.x, max(0.45, abs(n.y)), n.z))
            }

            let hNorm = max(0.0, min(1.0, samp.y / max(1.0, island.maxTopSurfaceHeight)))
            let moist = samp.moisture
            let bedMask = max(0.0, min(1.0, samp.waterDepth * 1.4))
            // Blend sunlit golden-olive hillcrests -> lush emerald meadow -> rich mossy bank -> damp pebble riverbed
            var col = SIMD4<Float>(
                0.22 + 0.14 * hNorm - 0.06 * moist,
                0.44 + 0.10 * hNorm + 0.04 * moist,
                0.13 + 0.03 * hNorm + 0.03 * moist,
                1.0
            )
            let bedCol = SIMD4<Float>(0.18, 0.22, 0.17, 1.0)
            col = col * (1.0 - bedMask) + bedCol * bedMask
            let edgeFrac = max(0.0, min(1.0, (rf - 0.55) / 0.49))
            let extraTop = SIMD4<Float>(RideMaterialID.bridge.rawValue, max(moist, bedMask), edgeFrac, 0.0)
            return TopGridVertex(
                pos: center + SIMD3<Float>(lx, samp.y, lz),
                norm: n,
                color: col,
                extra: extraTop,
                uv: SIMD2<Float>(lx / max(1.0, R), lz / max(1.0, R))
            )
        }

        let centerVert = makeTopVertex(rf: 0.0, ang: 0.0)
        var ringVerts: [[TopGridVertex]] = []
        ringVerts.reserveCapacity(topRings.count)
        for (ri, rf) in topRings.enumerated() {
            var ring: [TopGridVertex] = []
            ring.reserveCapacity(segs)
            if ri == 0 {
                for _ in 0..<segs { ring.append(centerVert) }
            } else {
                for s in 0..<segs {
                    let ang = (Float(s) / Float(segs)) * .pi * 2.0
                    ring.append(makeTopVertex(rf: rf, ang: ang))
                }
            }
            ringVerts.append(ring)
        }

        // Emit smooth-shaded contoured grassy plateau triangles (`matID = 7.0`, `extra.w = 0.0`)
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

        // 2. Craggy inverted-cone floating cliff underside with smooth averaged vertex normals!
        let cliffProfile = SkyIsland.cliffProfile
        let cliffRingCount = cliffProfile.count

        var cliffRings: [[SIMD3<Float>]] = []
        cliffRings.reserveCapacity(cliffRingCount)
        for (ci, prof) in cliffProfile.enumerated() {
            var ring: [SIMD3<Float>] = []
            ring.reserveCapacity(segs)
            for s in 0..<segs {
                let ang = (Float(s) / Float(segs)) * .pi * 2.0
                if ci == 0 {
                    ring.append(ringVerts.last![s].pos)
                } else if ci == cliffRingCount - 1 {
                    let tipOffX = sin(Float(seed & 0xFF) * 0.21) * R * 0.08
                    let tipOffZ = cos(Float((seed >> 8) & 0xFF) * 0.19) * R * 0.08
                    ring.append(center + SIMD3<Float>(tipOffX, -D, tipOffZ))
                } else {
                    let cragNoise = SkyIsland.radialNoise(angle: ang, ringFrac: prof.df * 1.65, seed: seed ^ 0xA5A5)
                    let facet = 1.0 + sin(ang * 9.0 + prof.df * 8.0 + Float(seed & 0x7F)) * 0.075
                    let rad = R * prof.rScale * cragNoise * facet
                    let ledgeJitter = sin(ang * 4.0 + prof.df * 5.0 + Float(seed & 0x3F)) * D * 0.032
                    let yOff = -D * prof.df + ledgeJitter
                    ring.append(center + SIMD3<Float>(cos(ang) * rad, yOff, sin(ang) * rad))
                }
            }
            cliffRings.append(ring)
        }

        // Compute smooth outward-facing vertex normals across the craggy cliff grid (eliminates blocky rim faceting!)
        var cliffNorms: [[SIMD3<Float>]] = []
        cliffNorms.reserveCapacity(cliffRingCount)
        for ci in 0..<cliffRingCount {
            var nRing: [SIMD3<Float>] = []
            nRing.reserveCapacity(segs)
            let cPrev = max(0, ci - 1)
            let cNext = min(cliffRingCount - 1, ci + 1)
            for s in 0..<segs {
                if ci == cliffRingCount - 1 {
                    nRing.append(SIMD3<Float>(0, -1, 0))
                    continue
                }
                let sPrev = (s + segs - 1) % segs
                let sNext = (s + 1) % segs
                let dAng = cliffRings[ci][sNext] - cliffRings[ci][sPrev]
                let dDown = cliffRings[cNext][s] - cliffRings[cPrev][s]
                var n = simd_cross(dDown, dAng)
                let p = cliffRings[ci][s]
                let radialOut = SIMD3<Float>(p.x - center.x, -0.22 * R, p.z - center.z)
                let lenSq = simd_length_squared(n)
                if lenSq > 1e-8 {
                    n /= sqrt(lenSq)
                    if simd_dot(n, radialOut) < 0 { n = -n }
                } else {
                    n = simd_normalize(radialOut)
                }
                nRing.append(n)
            }
            cliffNorms.append(nRing)
        }

        for ci in 0..<(cliffRingCount - 1) {
            let moss0 = cliffProfile[ci].moss
            let moss1 = cliffProfile[ci + 1].moss
            let df0 = cliffProfile[ci].df
            let df1 = cliffProfile[ci + 1].df
            let c0 = SIMD4<Float>(0.24 - df0 * 0.08, 0.25 - df0 * 0.09, 0.18 - df0 * 0.05, 1.0)
            let c1 = SIMD4<Float>(0.24 - df1 * 0.08, 0.25 - df1 * 0.09, 0.18 - df1 * 0.05, 1.0)
            let ex0 = SIMD4<Float>(RideMaterialID.bridge.rawValue, moss0, df0, 1.0)
            let ex1 = SIMD4<Float>(RideMaterialID.bridge.rawValue, moss1, df1, 1.0)

            for s in 0..<segs {
                let sNext = (s + 1) % segs
                let p00 = cliffRings[ci][s],     n00 = cliffNorms[ci][s]
                let p10 = cliffRings[ci][sNext], n10 = cliffNorms[ci][sNext]
                let p01 = cliffRings[ci + 1][s],     n01 = cliffNorms[ci + 1][s]
                let p11 = cliffRings[ci + 1][sNext], n11 = cliffNorms[ci + 1][sNext]
                let u0 = Float(s) / Float(segs)
                let u1 = Float(s + 1) / Float(segs)

                if ci == cliffRingCount - 2 {
                    out.append(RideVertex(position: p00, normal: n00, color: c0, uv: SIMD2(u0, df0), extra: ex0))
                    out.append(RideVertex(position: p01, normal: n01, color: c1, uv: SIMD2(u0, 1.0), extra: ex1))
                    out.append(RideVertex(position: p10, normal: n10, color: c0, uv: SIMD2(u1, df0), extra: ex0))
                } else {
                    out.append(RideVertex(position: p00, normal: n00, color: c0, uv: SIMD2(u0, df0), extra: ex0))
                    out.append(RideVertex(position: p01, normal: n01, color: c1, uv: SIMD2(u0, df1), extra: ex1))
                    out.append(RideVertex(position: p10, normal: n10, color: c0, uv: SIMD2(u1, df0), extra: ex0))

                    out.append(RideVertex(position: p10, normal: n10, color: c0, uv: SIMD2(u1, df0), extra: ex0))
                    out.append(RideVertex(position: p01, normal: n01, color: c1, uv: SIMD2(u0, df1), extra: ex1))
                    out.append(RideVertex(position: p11, normal: n11, color: c1, uv: SIMD2(u1, df1), extra: ex1))
                }
            }
        }

        // 3. Secondary hanging rocky root-spires tucked naturally beneath the tapered cliff envelope
        var rng = SkyMeshRNG(seed: seed ^ 0x55AA_33CC)
        let spireCount = island.isOuterVista ? 2 : 5
        for _ in 0..<spireCount {
            let ang = rng.nextRange(0, .pi * 2.0)
            let radFrac = rng.nextRange(0.28, 0.52)
            let baseRad = R * radFrac
            let spireTopY = -D * rng.nextRange(0.14, 0.26)
            let spireLen = D * rng.nextRange(0.18, 0.30)
            let spireR = R * rng.nextRange(0.06, 0.11)
            let spireBase = center + SIMD3<Float>(cos(ang) * baseRad, spireTopY, sin(ang) * baseRad)
            let spireTip = spireBase + SIMD3<Float>(rng.nextRange(-0.55, 0.55), -spireLen, rng.nextRange(-0.55, 0.55))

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
        return IslandTopSurfaceGrid(
            center: center,
            topRings: topRings,
            segs: segs,
            ringPositions: ringVerts.map { $0.map(\.pos) },
            topRadius: R,
            seed: seed
        )
    }

    // MARK: - Lush Multi-Layered Island Flora (Tree Groves, Birches, Conifers, Shrubs, Ferns, Boulders & Wildflower Meadows)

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

        // Helper: check that the emitted terrain height `meshY` is strictly above both pond and brook water polygons!
        func isDryOnEmittedMesh(lx: Float, lz: Float, meshY: Float) -> Bool {
            let dp = SIMD2<Float>(lx - pond.center.x, lz - pond.center.y)
            let dPond = hypot(dp.x, dp.y)
            let pondEdgeR = island.pondBoundaryRadius(atAngle: atan2(dp.y, dp.x)) * 1.04
            if dPond <= pondEdgeR && meshY <= pond.waterY + 0.08 {
                return false
            }
            if island.hasWaterfall {
                let spec = island.brookPathSpec()
                let u = simd_dot(SIMD2<Float>(lx, lz) - spec.origin, spec.dir) / spec.length
                if u >= island.brookOutletU() - 0.04 && u <= 1.04 {
                    let bs = island.brookSample(atU: max(0.0, min(1.0, u)))
                    let across = abs(simd_dot(SIMD2<Float>(lx, lz) - bs.centerXZ, bs.perp))
                    if across <= bs.halfWidth * 1.08 && meshY <= bs.waterY + 0.08 {
                        return false
                    }
                }
            }
            return true
        }

        // Helper: find a dry contoured meadow point within [minFrac, maxFrac] * R anchored to exact emitted triangle Y!
        func sampleDryPoint(minFrac: Float, maxFrac: Float, attempts: Int = 10) -> (lx: Float, lz: Float, y: Float, moisture: Float)? {
            for _ in 0..<attempts {
                let ang = rng.nextRange(0, .pi * 2.0)
                let frac = sqrt(rng.nextRange(minFrac * minFrac, maxFrac * maxFrac))
                let rimN = min(1.0, SkyIsland.radialNoise(angle: ang, ringFrac: 0.0, seed: island.seed))
                let rad = R * frac * rimN
                let lx = cos(ang) * rad
                let lz = sin(ang) * rad
                let s = island.topSurfaceSample(localX: lx, localZ: lz)
                if s.waterDepth < 0.04 {
                    let meshY = topGrid.sampleEmittedLocalY(localX: lx, localZ: lz, fallbackY: s.y)
                    if isDryOnEmittedMesh(lx: lx, lz: lz, meshY: meshY) {
                        return (lx, lz, meshY, s.moisture)
                    }
                }
            }
            return nil
        }

        // 1. Crowning hero broadleaf tree on a high sunlit knoll (uses shared island.heroTreeScale for exact hull parity!)
        let heroScale = island.heroTreeScale
        if let heroPt = sampleDryPoint(minFrac: 0.04, maxFrac: SkyIsland.maxHeroOffsetFrac, attempts: 12) {
            broadleaves.append(NatureInstance(
                position: center + SIMD3<Float>(heroPt.lx, heroPt.y - 0.22, heroPt.lz),
                scale: heroScale,
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.14, 0.32),
                swayPhase: rng.nextRange(0, .pi * 2.0),
                courseDistance: island.courseDistance
            ))
        }

        // 2. Rich companion tree groves (broadleaves, silver birches & alpine conifers) across the rolling highland meadow
        let groveCount = island.isOuterVista ? max(4, Int(R * 0.12)) : max(10, min(20, Int(R * 0.42)))
        for _ in 0..<groveCount {
            guard let pt = sampleDryPoint(minFrac: 0.20, maxFrac: SkyIsland.maxCompanionRadialFrac, attempts: 10) else {
                continue
            }
            let pos = center + SIMD3<Float>(pt.lx, pt.y - 0.22, pt.lz)
            let treeSc = heroScale * rng.nextRange(0.38, SkyIsland.maxCompanionScaleRatio)
            let kindRoll = rng.nextUnit()
            if kindRoll < 0.54 {
                broadleaves.append(NatureInstance(
                    position: pos,
                    scale: treeSc,
                    yaw: rng.nextRange(0, .pi * 2.0),
                    hueShift: rng.nextRange(-0.22, 0.38),
                    swayPhase: rng.nextRange(0, .pi * 2.0),
                    courseDistance: island.courseDistance
                ))
            } else if kindRoll < 0.82 {
                birches.append(NatureInstance(
                    position: pos,
                    scale: treeSc,
                    yaw: rng.nextRange(0, .pi * 2.0),
                    hueShift: rng.nextRange(-0.18, 0.35),
                    swayPhase: rng.nextRange(0, .pi * 2.0),
                    courseDistance: island.courseDistance
                ))
            } else {
                conifers.append(NatureInstance(
                    position: pos,
                    scale: treeSc * 0.92,
                    yaw: rng.nextRange(0, .pi * 2.0),
                    hueShift: rng.nextRange(-0.15, 0.20),
                    swayPhase: rng.nextRange(0, .pi * 2.0),
                    courseDistance: island.courseDistance
                ))
            }
        }

        // 3. Woodland shrubs framing tree groves, pond edges, stream banks & turf rim (strictly within hull!)
        let shrubCount = island.isOuterVista ? 6 : max(22, min(46, Int(R * 0.95)))
        for si in 0..<shrubCount {
            let pt: (lx: Float, lz: Float, y: Float, moisture: Float)?
            if si < shrubCount / 3 && !island.isOuterVista {
                // Hug the lush shoreline of the highland spring pond
                let a = rng.nextRange(0, .pi * 2.0)
                let dist = pond.radius * rng.nextRange(1.08, 1.48)
                let lx = pond.center.x + cos(a) * dist
                let lz = pond.center.y + sin(a) * dist
                if hypot(lx, lz) < R * 0.84 {
                    let s = island.topSurfaceSample(localX: lx, localZ: lz)
                    let meshY = topGrid.sampleEmittedLocalY(localX: lx, localZ: lz, fallbackY: s.y)
                    if s.waterDepth < 0.04 && isDryOnEmittedMesh(lx: lx, lz: lz, meshY: meshY) {
                        pt = (lx, lz, meshY, s.moisture)
                    } else {
                        pt = sampleDryPoint(minFrac: 0.16, maxFrac: 0.82)
                    }
                } else {
                    pt = sampleDryPoint(minFrac: 0.16, maxFrac: 0.82)
                }
            } else {
                pt = sampleDryPoint(minFrac: 0.14, maxFrac: 0.84)
            }
            guard let p = pt else { continue }
            shrubs.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, p.y - 0.14, p.lz),
                scale: rng.nextRange(0.70, 1.28),
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.22, 0.36),
                swayPhase: rng.nextRange(0, .pi * 2.0),
                courseDistance: island.courseDistance
            ))
        }

        // Skip micro meadow detail on far outer vista islands to preserve GPU fillrate
        guard !island.isOuterVista else { return }

        // 4. Mossy boulders ringing the pond shore, framing the waterfall lip, and dotting meadow ridges
        let boulderCount = max(6, min(14, Int(R * 0.28)))
        for bi in 0..<boulderCount {
            var lx: Float = 0
            var lz: Float = 0
            if bi < 2 && island.hasWaterfall {
                // Anchor weathered mossy boulders right beside the waterfall rim spillway!
                let sideSign: Float = (bi == 0) ? -1.0 : 1.0
                let ang = island.waterfallAngle + sideSign * max(0.14, island.waterfallWidth * 0.65 / max(5.0, R))
                let rimN = SkyIsland.radialNoise(angle: ang, ringFrac: 0.0, seed: island.seed)
                let rad = R * rimN * rng.nextRange(0.84, 0.94)
                lx = cos(ang) * rad
                lz = sin(ang) * rad
            } else if bi < boulderCount / 2 + 2 {
                // Pond-shore stepping stones & mossy granite rocks strictly on dry shoreline rim
                let a = rng.nextRange(0, .pi * 2.0)
                let dist = pond.radius * rng.nextRange(1.06, 1.38)
                lx = pond.center.x + cos(a) * dist
                lz = pond.center.y + sin(a) * dist
                if hypot(lx, lz) > R * 0.86 { continue }
            } else if let dry = sampleDryPoint(minFrac: 0.18, maxFrac: 0.84) {
                lx = dry.lx; lz = dry.lz
            } else {
                continue
            }
            let surf = island.topSurfaceSample(localX: lx, localZ: lz)
            let meshY = topGrid.sampleEmittedLocalY(localX: lx, localZ: lz, fallbackY: surf.y)
            guard surf.waterDepth < 0.04 && isDryOnEmittedMesh(lx: lx, lz: lz, meshY: meshY) else { continue }
            boulders.append(NatureInstance(
                position: center + SIMD3<Float>(lx, meshY - 0.30, lz),
                scale: rng.nextRange(0.55, 1.32),
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.22, 0.24),
                swayPhase: 0,
                courseDistance: island.courseDistance
            ))
        }

        // 5. Lush woodland ferns along damp pond/brook banks and beneath tree shade
        let fernCount = max(10, min(24, Int(R * 0.50)))
        for fi in 0..<fernCount {
            let pt: (lx: Float, lz: Float, y: Float, moisture: Float)?
            if fi < fernCount / 2 {
                let a = rng.nextRange(0, .pi * 2.0)
                let dist = pond.radius * rng.nextRange(1.02, 1.50)
                let lx = pond.center.x + cos(a) * dist
                let lz = pond.center.y + sin(a) * dist
                if hypot(lx, lz) < R * 0.86 {
                    let s = island.topSurfaceSample(localX: lx, localZ: lz)
                    let meshY = topGrid.sampleEmittedLocalY(localX: lx, localZ: lz, fallbackY: s.y)
                    if s.waterDepth < 0.04 && isDryOnEmittedMesh(lx: lx, lz: lz, meshY: meshY) {
                        pt = (lx, lz, meshY, s.moisture)
                    } else {
                        pt = sampleDryPoint(minFrac: 0.12, maxFrac: 0.84)
                    }
                } else {
                    pt = sampleDryPoint(minFrac: 0.12, maxFrac: 0.84)
                }
            } else {
                pt = sampleDryPoint(minFrac: 0.12, maxFrac: 0.84)
            }
            guard let p = pt else { continue }
            ferns.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, p.y - 0.08, p.lz),
                scale: rng.nextRange(0.85, 1.55),
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.18, 0.30),
                swayPhase: rng.nextRange(0, .pi * 2.0),
                courseDistance: island.courseDistance
            ))
        }

        // 6. Creeping meadow ground-cover cushions, swaying grass tufts, wildflowers & lupine spires
        let coverCount = max(8, min(18, Int(R * 0.38)))
        for _ in 0..<coverCount {
            guard let p = sampleDryPoint(minFrac: 0.14, maxFrac: 0.88) else { continue }
            groundCover.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, p.y - 0.06, p.lz),
                scale: rng.nextRange(0.95, 1.65),
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.20, 0.35),
                swayPhase: rng.nextRange(0, .pi * 2.0),
                courseDistance: island.courseDistance
            ))
        }

        let grassCount = max(24, min(52, Int(R * 1.15)))
        for _ in 0..<grassCount {
            guard let p = sampleDryPoint(minFrac: 0.08, maxFrac: 0.90) else { continue }
            grass.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, p.y - 0.08, p.lz),
                scale: rng.nextRange(1.0, 1.65),
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.15, 0.45),
                swayPhase: rng.nextRange(0, .pi * 2.0),
                courseDistance: island.courseDistance
            ))
        }

        let flowerCount = max(12, min(26, Int(R * 0.58)))
        for _ in 0..<flowerCount {
            guard let p = sampleDryPoint(minFrac: 0.14, maxFrac: 0.88) else { continue }
            wildflowers.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, p.y - 0.05, p.lz),
                scale: rng.nextRange(0.95, 1.55),
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.35, 0.25),
                swayPhase: rng.nextRange(0, .pi * 2.0),
                courseDistance: island.courseDistance
            ))
        }

        let lupineCount = max(6, min(14, Int(R * 0.32)))
        for _ in 0..<lupineCount {
            guard let p = sampleDryPoint(minFrac: 0.18, maxFrac: 0.85) else { continue }
            lupines.append(NatureInstance(
                position: center + SIMD3<Float>(p.lx, p.y - 0.05, p.lz),
                scale: rng.nextRange(0.95, 1.50),
                yaw: rng.nextRange(0, .pi * 2.0),
                hueShift: rng.nextRange(-0.25, 0.25),
                swayPhase: rng.nextRange(0, .pi * 2.0),
                courseDistance: island.courseDistance
            ))
        }
    }

    // MARK: - Island Highland Spring Pond & Meandering Brook Water Features (Translucent Pass, effectKind = 6)

    private static func appendIslandWaterFeatures(_ island: SkyIsland, into out: inout [RideVertex]) {
        let center = island.worldPosition
        let pond = island.pondSpec
        let seed = island.seed
        let phase = Float(seed & 0xFF) * 0.11
        let waterCol = SIMD4<Float>(0.36, 0.78, 0.84, 1.0)
        let upN = SIMD3<Float>(0, 1, 0)

        // 1. Shimmering highland spring pond surface (`extra.x = 6.0`, `extra.y = 0.0` = tranquil pond)
        let pondSegs = island.isOuterVista ? 14 : 24
        let pondCenter3 = center + SIMD3<Float>(pond.center.x, pond.waterY, pond.center.y)
        let pondExtra = SIMD4<Float>(6.0, 0.0, phase, pond.radius)
        for i in 0..<pondSegs {
            let a0 = Float(i) / Float(pondSegs) * (.pi * 2.0)
            let a1 = Float(i + 1) / Float(pondSegs) * (.pi * 2.0)
            let r0 = island.pondBoundaryRadius(atAngle: a0) * 1.02
            let r1 = island.pondBoundaryRadius(atAngle: a1) * 1.02
            let p0 = center + SIMD3<Float>(pond.center.x + cos(a0) * r0, pond.waterY, pond.center.y + sin(a0) * r0)
            let p1 = center + SIMD3<Float>(pond.center.x + cos(a1) * r1, pond.waterY, pond.center.y + sin(a1) * r1)
            out.append(RideVertex(position: pondCenter3, normal: upN, color: waterCol, uv: SIMD2(0.0, Float(i) / Float(pondSegs)), extra: pondExtra))
            out.append(RideVertex(position: p0,          normal: upN, color: waterCol, uv: SIMD2(1.0, Float(i) / Float(pondSegs)), extra: pondExtra))
            out.append(RideVertex(position: p1,          normal: upN, color: waterCol, uv: SIMD2(1.0, Float(i + 1) / Float(pondSegs)), extra: pondExtra))
        }

        // 2. Meandering brook ribbon flowing smoothly from actual lobed pond outlet -> waterfall rim lip!
        guard island.hasWaterfall else { return }
        let spec = island.brookPathSpec()
        let uStart = island.brookOutletU()
        let steps = island.isOuterVista ? 8 : 16
        let streamExtra = SIMD4<Float>(6.0, 1.0, phase, spec.length * (1.0 - uStart))
        var prevL = SIMD3<Float>.zero
        var prevR = SIMD3<Float>.zero
        var prevV: Float = 0

        for i in 0...steps {
            let vFrac = Float(i) / Float(steps)
            let u = uStart + (1.0 - uStart) * vFrac
            let bs = island.brookSample(atU: u)
            let pL2 = bs.centerXZ - bs.perp * bs.halfWidth
            let pR2 = bs.centerXZ + bs.perp * bs.halfWidth
            let pL = center + SIMD3<Float>(pL2.x, bs.waterY, pL2.y)
            let pR = center + SIMD3<Float>(pR2.x, bs.waterY, pR2.y)

            if i > 0 {
                out.append(RideVertex(position: prevL, normal: upN, color: waterCol, uv: SIMD2(0.0, prevV), extra: streamExtra))
                out.append(RideVertex(position: pL,    normal: upN, color: waterCol, uv: SIMD2(0.0, vFrac), extra: streamExtra))
                out.append(RideVertex(position: prevR, normal: upN, color: waterCol, uv: SIMD2(1.0, prevV), extra: streamExtra))
                out.append(RideVertex(position: prevR, normal: upN, color: waterCol, uv: SIMD2(1.0, prevV), extra: streamExtra))
                out.append(RideVertex(position: pL,    normal: upN, color: waterCol, uv: SIMD2(0.0, vFrac), extra: streamExtra))
                out.append(RideVertex(position: pR,    normal: upN, color: waterCol, uv: SIMD2(1.0, vFrac), extra: streamExtra))
            }
            prevL = pL
            prevR = pR
            prevV = vFrac
        }
    }

    // MARK: - Plunging Island Waterfall Mist Curtain (Translucent Pass, effectKind = 0)

    private static func appendIslandWaterfall(_ island: SkyIsland, into out: inout [RideVertex]) {
        let ang = island.waterfallAngle
        let dir = SIMD3<Float>(cos(ang), 0, sin(ang))
        let tangent = SIMD3<Float>(-sin(ang), 0, cos(ang))
        let rimNoise = SkyIsland.radialNoise(angle: ang, ringFrac: 0.0, seed: island.seed)
        let rimDist = island.topRadius * rimNoise * 1.03
        let lipCenter = island.worldPosition + dir * rimDist + SIMD3<Float>(0, -0.28, 0)

        let halfW = max(1.8, island.waterfallWidth * 0.56)
        let drop = max(24.0, island.waterfallDrop)
        let steps = 16

        // Build curved plunging curtain with gentle parabolic outward arc + slight mist flare toward bottom
        var leftPts: [SIMD3<Float>] = []
        var rightPts: [SIMD3<Float>] = []
        var vs: [Float] = []

        for i in 0...steps {
            let t = Float(i) / Float(steps)
            // Start slightly inland on the plateau so the meandering brook feeds seamlessly over the mossy lip!
            let horizOut: Float = (i == 0) ? -1.8 : (sqrt(t) * 4.2)
            let yDrop: Float = (i == 0) ? 0.05 : (-pow(t, 1.18) * drop)
            let widthFlare: Float = 1.0 + t * 0.68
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
