import Foundation
import simd

/// Complete River Valley world build output (adapted valley-meandering course + terrain model + GPU meshes/instances).
public struct RiverValleyCourseBuild {
    public let adaptedCourse: Course
    public let terrain: RiverValleyTerrain
    public let data: NatureCourseData
}

/// Builds the complete 3D world geometry, smooth broad-valley terrain, merging river/waterfall water mesh,
/// Forest-Valley-style vegetation grounded flush onto the rendered terrain triangles across the valley floor
/// and visible hills, and wildlife for `VisualStyle.riverValley`.
public enum RiverValleyMeshBuilder {

    public static func buildCourseData(course: Course) -> NatureCourseData {
        build(for: course).data
    }

    public static func build(for baseCourse: Course) -> RiverValleyCourseBuild {
        let terrain = RiverValleyTerrain.generate(for: baseCourse)
        let course = terrain.adaptedCourse

        var worldVerts: [RideVertex] = []
        worldVerts.reserveCapacity(course.samples.count * 48)

        let samples = course.samples
        NatureMeshBuilder.buildNaturalRoad(samples: samples, into: &worldVerts)
        NatureMeshBuilder.buildNaturalRoadsidePosts(samples: samples, into: &worldVerts)
        NatureMeshBuilder.buildNaturalGates(gates: course.gates, into: &worldVerts)
        RiverValleyTrailPlan.narrowGeometry(&worldVerts, course: course)
        let terrainMesh = buildSmoothTerrain(course: course, terrain: terrain)

        var conifers: [NatureInstance] = []
        var broadleaves: [NatureInstance] = []
        var birches: [NatureInstance] = []
        var ferns: [NatureInstance] = []
        var grass: [NatureInstance] = []
        var lupines: [NatureInstance] = []
        var wildflowers: [NatureInstance] = []
        var shrubs: [NatureInstance] = []
        var groundCover: [NatureInstance] = []
        var boulders: [NatureInstance] = []

        populateVegetation(
            course: course,
            terrain: terrain,
            terrainMesh: terrainMesh,
            conifers: &conifers,
            broadleaves: &broadleaves,
            birches: &birches,
            ferns: &ferns,
            grass: &grass,
            shrubs: &shrubs,
            groundCover: &groundCover
        )
        terrain.populateRiverBoulders(into: &boulders)
        let waterMesh = terrain.buildIndexedWaterMesh(boulders: boulders, terrainMesh: terrainMesh)

        let fallbackSearchMargin = max(Float(48.0), terrain.longitudinalSpacing * 2.5)

        NatureMeshBuilder.populateWildflowerAndLupinePatches(
            course: course,
            isAlpine: false,
            evaluate: { s, side, lat in
                let dir = RiverValleyTerrain.terrainLateralDir(sampleRight: s.right, lat: lat)
                let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: dir)
                let grounded = sampleRenderedSurface(for: pt, courseDist: Float(s.distance), terrainMesh: terrainMesh, sideHint: side, latHint: lat, fallbackMargin: fallbackSearchMargin)
                let localRelH = min(pt.relH, max(-2.0, grounded.position.y - s.position.y))
                return (grounded.position, localRelH, !grounded.hitMesh || pt.isUnderwater || pt.wetness > 0.34, grounded.slope, false)
            },
            lupines: &lupines,
            wildflowers: &wildflowers
        )

        // Lateral placement can move a patch along the valley during a tight
        // traverse. Its station must identify the terrain actually underneath.
        for index in wildflowers.indices {
            wildflowers[index].params.w = terrain.approximateCourseDistance(at: -wildflowers[index].positionAndScale.z)
        }
        for index in lupines.indices {
            lupines[index].params.w = terrain.approximateCourseDistance(at: -lupines[index].positionAndScale.z)
        }

        wildflowers.sort { $0.params.w < $1.params.w }
        lupines.sort { $0.params.w < $1.params.w }

        let perchSites = WildlifeSystem.extractPerchSites(
            course: course,
            conifers: conifers,
            broadleaves: broadleaves,
            birches: birches,
            shrubs: shrubs
        )
        let obstacleFootprints = WildlifeSystem.extractObstacleFootprints(boulders: boulders)
        let treeFootprints = WildlifeSystem.extractTreeFootprints(
            conifers: conifers,
            broadleaves: broadleaves,
            birches: birches
        )
        let wildlifeQuery = WildlifeTerrainQuery(
            evaluate: { s, side, lat in
                let dir = RiverValleyTerrain.terrainLateralDir(sampleRight: s.right, lat: lat)
                let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: dir)
                let grounded = sampleRenderedSurface(for: pt, courseDist: Float(s.distance), terrainMesh: terrainMesh, sideHint: side, latHint: lat, fallbackMargin: fallbackSearchMargin)
                let localRelH = min(pt.relH, max(-2.0, grounded.position.y - s.position.y))
                return (grounded.position, localRelH, !grounded.hitMesh || pt.isUnderwater || pt.wetness > 0.36, grounded.slope, pt.waterDepth)
            },
            evaluateWorldPoint: { s, worldXZ in
                let pt = terrain.evaluateWorldPoint(sample: s, worldXZ: worldXZ)
                let dx = worldXZ.x - s.position.x
                let dz = worldXZ.y - s.position.z
                let estSide: Float = (dx * s.right.x + dz * s.right.z) >= 0 ? 1.0 : -1.0
                let estLat = hypot(dx, dz)
                let grounded = sampleRenderedSurface(for: pt, courseDist: Float(s.distance), terrainMesh: terrainMesh, sideHint: estSide, latHint: estLat, fallbackMargin: fallbackSearchMargin)
                let localRelH = min(pt.relH, max(-2.0, grounded.position.y - s.position.y))
                return (grounded.position, localRelH, !grounded.hitMesh || pt.isUnderwater || pt.wetness > 0.36, grounded.slope, pt.waterDepth)
            },
            bridgeCrossings: [],
            tarns: [],
            hasRoadsidePosts: true,
            perchSites: perchSites,
            waterChannels: terrain.extractWildlifeWaterChannels(),
            obstacleFootprints: obstacleFootprints,
            treeFootprints: treeFootprints
        )
        let populatedWildlife = WildlifeSystem.populate(course: course, query: wildlifeQuery, terrainMesh: terrainMesh)
        let wildlife = RiverValleyTrailPlan.narrowPostPerches(populatedWildlife, course: course)

        let data = NatureCourseData(
            worldVertices: worldVerts,
            terrainMesh: terrainMesh,
            roadMesh: .empty,
            waterMesh: waterMesh,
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
        return RiverValleyCourseBuild(adaptedCourse: course, terrain: terrain, data: data)
    }

    /// Fast exact rendered-triangle lookup: checks the local 3x3 `(ring, band)` quad patch on `side` first
    /// (~18 triangles, ~900x faster than full-strip scan), falling back to `IndexedTerrainMesh.sampleSurface`
    /// only if a tight bend shifts the query outside the local patch.
    private static func sampleRenderedSurface(
        for pt: RiverValleyTerrainSample,
        courseDist: Float,
        terrainMesh: IndexedTerrainMesh,
        sideHint: Float? = nil,
        latHint: Float? = nil,
        fallbackMargin: Float = 48.0
    ) -> (position: SIMD3<Float>, slope: Float, hitMesh: Bool) {
        let xz = SIMD2<Float>(pt.position.x, pt.position.z)
        if let hit = sampleLocalQuadPatch(
            mesh: terrainMesh,
            worldXZ: xz,
            courseDist: courseDist,
            sideHint: sideHint,
            latHint: latHint,
            searchMargin: fallbackMargin
        ) {
            return (SIMD3<Float>(pt.position.x, hit.y, pt.position.z), hit.slope, true)
        }
        if let hit = terrainMesh.sampleSurface(at: xz, nearCourseDist: courseDist, searchMargin: fallbackMargin) {
            return (SIMD3<Float>(pt.position.x, hit.y, pt.position.z), hit.slope, true)
        }
        return (pt.position, 0.0, false)
    }

    private static func sampleLocalQuadPatch(
        mesh: IndexedTerrainMesh,
        worldXZ: SIMD2<Float>,
        courseDist: Float,
        sideHint: Float?,
        latHint: Float?,
        searchMargin: Float
    ) -> (y: Float, slope: Float)? {
        guard let side = sideHint, let lat = latHint,
              mesh.ringCount >= 2, mesh.bandCount >= 2, mesh.indicesPerRingStrip >= 6 else {
            return nil
        }
        let ringD = mesh.ringDistances
        // Binary search nearest longitudinal ring strip
        var lo = 0, hi = ringD.count - 1
        while lo < hi {
            let mid = (lo + hi) >> 1
            if ringD[mid] < courseDist { lo = mid + 1 } else { hi = mid }
        }
        let rCenter = max(0, min(ringD.count - 2, lo - 1))

        let px = worldXZ.x
        let pz = worldXZ.y
        let verts = mesh.vertices
        let bCenter: Int
        if side < 0 && mesh.bandCount >= 76 {
            let row0 = rCenter * mesh.bandCount
            var bLo = 0, bHi = mesh.bandCount - 1
            while bLo < bHi {
                let mid = (bLo + bHi) >> 1
                if verts[row0 + mid].position.x > px { bLo = mid + 1 } else { bHi = mid }
            }
            bCenter = max(0, min(mesh.bandCount - 2, bLo - 1))
        } else {
            let offs = RiverValleyTerrain.terrainLateralOffsets
            var bLo = 0, bHi = min(offs.count, mesh.bandCount) - 1
            while bLo < bHi {
                let mid = (bLo + bHi) >> 1
                if offs[mid] < lat { bLo = mid + 1 } else { bHi = mid }
            }
            bCenter = max(0, min(mesh.bandCount - 2, bLo - 1))
        }

        let sideIdx = side < 0 ? 0 : 1
        let quadsPerSide = mesh.bandCount - 1
        let allowed = mesh.stripRange(minDist: courseDist - searchMargin, maxDist: courseDist + searchMargin)
        let rMin = max(allowed.lowerBound, max(0, rCenter - 2))
        let rMax = min(allowed.upperBound - 1, min(mesh.ringCount - 2, rCenter + 2))
        guard rMin <= rMax else { return nil }
        let bMin = max(0, bCenter - 2)
        let bMax = min(quadsPerSide - 1, bCenter + 2)

        var bestY: Float = -Float.greatestFiniteMagnitude
        var bestSlope: Float = 0.0
        var found = false

        let idxs = mesh.indices
        let perStrip = mesh.indicesPerRingStrip

        for r in rMin...rMax {
            let stripBase = r * perStrip + sideIdx * quadsPerSide * 6
            for b in bMin...bMax {
                let qBase = stripBase + b * 6
                for tri in 0..<2 {
                    let k = qBase + tri * 3
                    let p0 = verts[Int(idxs[k])].position
                    let p1 = verts[Int(idxs[k + 1])].position
                    let p2 = verts[Int(idxs[k + 2])].position

                    let minX = min(p0.x, min(p1.x, p2.x))
                    let maxX = max(p0.x, max(p1.x, p2.x))
                    if px < minX - 1e-4 || px > maxX + 1e-4 { continue }
                    let minZ = min(p0.z, min(p1.z, p2.z))
                    let maxZ = max(p0.z, max(p1.z, p2.z))
                    if pz < minZ - 1e-4 || pz > maxZ + 1e-4 { continue }

                    let v0x = p1.x - p0.x, v0z = p1.z - p0.z
                    let v1x = p2.x - p0.x, v1z = p2.z - p0.z
                    let det = v0x * v1z - v1x * v0z
                    if abs(det) < 1e-6 { continue }
                    let invDet = 1.0 / det
                    let dx = px - p0.x, dz = pz - p0.z
                    let v = (dx * v1z - v1x * dz) * invDet
                    if v < -1e-4 || v > 1.0001 { continue }
                    let w = (v0x * dz - dx * v0z) * invDet
                    if w < -1e-4 || v + w > 1.0001 { continue }
                    let u = 1.0 - v - w
                    if u < -1e-4 { continue }

                    let y = u * p0.y + v * p1.y + w * p2.y
                    if !found || y > bestY {
                        let n = simd_cross(p1 - p0, p2 - p0)
                        let slope = hypot(n.x, n.z) / max(1e-4, abs(n.y))
                        bestY = y
                        bestSlope = slope
                        found = true
                    }
                }
            }
        }
        return found ? (bestY, bestSlope) : nil
    }

    // MARK: - Smooth Broad-Valley Indexed Terrain Mesh

    static func buildSmoothTerrain(
        course: Course,
        terrain: RiverValleyTerrain
    ) -> IndexedTerrainMesh {
        let totalDist = course.totalDistance
        guard course.samples.count >= 2, totalDist > 1.0 else { return .empty }

        let ringD = terrain.terrainRingDistances(for: course)
        let ringSamples = ringD.map { course.sample(atDistance: $0) }
        guard ringSamples.count >= 2 else { return .empty }

        let offsets = RiverValleyTerrain.terrainLateralOffsets
        let leftRows = RiverValleyTerrainLayout.leftRows(samples: ringSamples, terrain: terrain)
        return IndexedTerrainMesh.build(ringSamples: ringSamples, offsets: offsets) { s, side, lat in
            let pt: RiverValleyTerrainSample
            if side < 0 {
                let bIdx = RiverValleyTerrain.terrainBandIndex(forLat: lat)
                if bIdx <= 3 {
                    pt = terrain.evaluate(sample: s, side: -1.0, lateralDist: lat, lateralDir: s.right)
                } else {
                    let worldXZ = leftRows[s.distance]![bIdx]
                    pt = terrain.evaluateWorldPoint(sample: s, worldXZ: worldXZ)
                }
            } else {
                let effRight = RiverValleyTerrain.terrainLateralDir(sampleRight: s.right, lat: lat)
                pt = terrain.evaluate(sample: s, side: 1.0, lateralDist: lat, lateralDir: effRight)
            }
            // Keep bordering valley hills lush green woodland & meadows (below the shader's ~28 m snowline),
            // reserving crisp snowfields for the towering distant mountain range ahead!
            let hillRelH = max(-4.0, min(21.5, pt.relH * 0.28))
            return (
                position: pt.position,
                relH: hillRelH,
                hydro: SIMD4<Float>(pt.wetness, pt.gullyConcavity, pt.sediment, pt.ridgeExposure)
            )
        }
    }

    // MARK: - Forest-Valley-Style Vegetation Across Valley Floor & Visible Hills

    private static func populateVegetation(
        course: Course,
        terrain: RiverValleyTerrain,
        terrainMesh: IndexedTerrainMesh,
        conifers: inout [NatureInstance],
        broadleaves: inout [NatureInstance],
        birches: inout [NatureInstance],
        ferns: inout [NatureInstance],
        grass: inout [NatureInstance],
        shrubs: inout [NatureInstance],
        groundCover: inout [NatureInstance]
    ) {
        let totalDist = course.totalDistance
        guard totalDist > 5 else { return }

        let longCourseScale = max(1.0, totalDist / 90_000.0)
        let fallbackSearchMargin = max(Float(48.0), terrain.longitudinalSpacing * 2.5)

        // 1. Dense Layered Fine Meadow Grass Carpet along trail verges and sunlit slopes
        let grassStep: Double = 1.38 * longCourseScale
        var d: Double = 1.2
        var gSeed: Float = 1.0
        while d < totalDist - 2.0 {
            let baseSample = course.sample(atDistance: d)
            for side: Float in [-1, 1] {
                for slot in 0..<8 {
                    let h1 = hash21(gSeed * 1.13 + Float(slot) * 7.3, side * 19.1)
                    let h2 = hash21(gSeed * 2.71 + Float(slot) * 3.7, side * 11.3)
                    let h3 = hash21(gSeed * 4.19 + Float(slot) * 5.1, side * 29.7)

                    let lat: Float
                    let bandScale: Float
                    if slot == 0 {
                        lat = 2.20 + h1 * 0.95
                        bandScale = 0.55
                    } else if slot < 3 {
                        lat = 3.20 + h1 * 3.55
                        bandScale = 0.72
                    } else if slot < 6 {
                        lat = 8.4 + pow(h1, 1.12) * 14.5
                        bandScale = 1.04
                    } else {
                        lat = 22.0 + h1 * 24.0
                        bandScale = 1.22
                    }

                    let dJitter = d + Double(h2 - 0.5) * grassStep * 0.95
                    let s = abs(dJitter - d) > 0.35 ? course.sample(atDistance: max(0, min(totalDist, dJitter))) : baseSample
                    // Traverses cover less valley area per metre of trail.
                    // Keep off-path flora density proportional to that area,
                    // rather than layering several copies over the same meadow.
                    let areaDensity: Float = min(1, abs(s.tangent.z) / 0.88)
                    if lat > 8 && hash21(Float(s.distance) * 0.17, lat + side * 173) > areaDensity { continue }
                    let effRight = RiverValleyTerrain.terrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
                    if pt.isUnderwater || pt.wetness > 0.38 { continue }
                    let grounded = sampleRenderedSurface(for: pt, courseDist: Float(s.distance), terrainMesh: terrainMesh, sideHint: side, latHint: lat, fallbackMargin: fallbackSearchMargin)
                    guard grounded.hitMesh else { continue }
                    let localRelH = min(pt.relH, max(-2.0, grounded.position.y - s.position.y))
                    if localRelH > 22.0 || grounded.slope > 0.52 { continue }

                    let vergeScale: Float = lat < 6.3 ? 0.78 : (1.0 + pt.sediment * 0.14)
                    let scale = (0.78 + h3 * 0.54) * vergeScale * bandScale
                    grass.append(NatureInstance(
                        position: grounded.position + SIMD3<Float>(0, -0.05 - grounded.slope * 0.12, 0),
                        scale: scale,
                        yaw: h2 * .pi * 2.0,
                        hueShift: (hash21(gSeed * 3.3, Float(slot) * 13.7) - 0.5) * 2.0,
                        swayPhase: h1 * 6.28318,
                        courseDistance: Float(d)
                    ))
                }
            }
            d += grassStep
            gSeed += 1.0
        }

        // 1b. Low Spreading Ground Cover (Woodland Heath, Creeping Juniper & Sedge Tussocks)
        let coverStep: Double = 3.2 * longCourseScale
        d = 2.0
        var cSeed: Float = 211.0
        while d < totalDist - 3.0 {
            let baseSample = course.sample(atDistance: d)
            for side: Float in [-1, 1] {
                for slot in 0..<4 {
                    let h1 = hash21(cSeed * 1.41 + Float(slot) * 8.3, side * 15.7)
                    let h2 = hash21(cSeed * 2.93 + Float(slot) * 4.7, side * 21.1)
                    let h3 = hash21(cSeed * 5.17 + Float(slot) * 6.1, side * 31.3)

                    let lat: Float
                    if slot == 0 {
                        lat = 3.25 + h1 * 4.55
                    } else if slot < 3 {
                        lat = 9.5 + pow(h1, 1.15) * 20.0
                    } else {
                        lat = 28.0 + h1 * 34.0
                    }

                    let dJitter = d + Double(h2 - 0.5) * coverStep * 0.85
                    let s = abs(dJitter - d) > 0.4 ? course.sample(atDistance: max(0, min(totalDist, dJitter))) : baseSample
                    // Traverses cover less valley area per metre of trail.
                    // Keep off-path flora density proportional to that area,
                    // rather than layering several copies over the same meadow.
                    let areaDensity: Float = min(1, abs(s.tangent.z) / 0.88)
                    if lat > 8 && hash21(Float(s.distance) * 0.17, lat + side * 173) > areaDensity { continue }
                    let effRight = RiverValleyTerrain.terrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
                    if pt.isUnderwater || pt.wetness > 0.42 { continue }
                    let grounded = sampleRenderedSurface(for: pt, courseDist: Float(s.distance), terrainMesh: terrainMesh, sideHint: side, latHint: lat, fallbackMargin: fallbackSearchMargin)
                    guard grounded.hitMesh else { continue }
                    let localRelH = min(pt.relH, max(-2.0, grounded.position.y - s.position.y))
                    if localRelH > 26.0 || grounded.slope > 0.68 { continue }

                    let bankBoost: Float = grounded.slope > 0.24 ? 1.14 : 1.0
                    // Low verge plants leave the narrower shoulder clear and avoid
                    // oversized overlapping cards immediately beside the rider.
                    let vergeScale: Float = slot == 0 ? 0.65 : 1.0
                    let scale = (0.76 + h3 * 0.62) * bankBoost * vergeScale
                    groundCover.append(NatureInstance(
                        position: grounded.position + SIMD3<Float>(0, -0.09 - grounded.slope * 0.20, 0),
                        scale: scale,
                        yaw: h2 * .pi * 2.0,
                        hueShift: (hash21(cSeed * 4.7, Float(slot) * 19.3) - 0.5) * 2.0,
                        swayPhase: h1 * 6.28318,
                        courseDistance: Float(d)
                    ))
                }
            }
            d += coverStep
            cSeed += 1.0
        }

        // 1c. Multi-Stemmed Woody Shrubs across verges, valley-floor riverbanks & visible hillsides
        let shrubStep: Double = 5.6 * longCourseScale
        d = 4.0
        var sSeed: Float = 317.0
        while d < totalDist - 4.0 {
            for side: Float in [-1, 1] {
                let clusterWave = 0.5 + 0.5 * sin(Float(d) * 0.031 + (side > 0 ? 1.2 : 3.9))
                let slotCount = side < 0 ? 5 : 4
                for slot in 0..<slotCount {
                    let hSkip = hash21(sSeed * 1.9 + Float(slot) * 7.7, side * 13.3)
                    if hSkip < (0.34 - 0.14 * clusterWave) { continue }

                    let h1 = hash21(sSeed * 2.3 + Float(slot) * 11.1, side * 17.9)
                    let h2 = hash21(sSeed * 3.7 + Float(slot) * 5.3, side * 23.1)
                    let h3 = hash21(sSeed * 6.1 + Float(slot) * 9.7, side * 37.3)

                    let lat: Float
                    if slot == 0 {
                        lat = 7.3 + h1 * 5.4
                    } else if slot < 3 {
                        lat = 12.0 + pow(h1, 1.15) * 26.0
                    } else if slot == 3 {
                        lat = 36.0 + h1 * 42.0
                    } else {
                        lat = 78.0 + h1 * 65.0
                    }

                    let dJitter = d + Double(h2 - 0.5) * shrubStep * 0.8
                    let s = course.sample(atDistance: max(0, min(totalDist, dJitter)))
                    // Traverses cover less valley area per metre of trail.
                    // Keep off-path flora density proportional to that area,
                    // rather than layering several copies over the same meadow.
                    let areaDensity: Float = min(1, abs(s.tangent.z) / 0.88)
                    if lat > 8 && hash21(Float(s.distance) * 0.17, lat + side * 173) > areaDensity { continue }
                    let effRight = RiverValleyTerrain.terrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
                    if pt.isUnderwater || pt.wetness > 0.44 { continue }
                    let grounded = sampleRenderedSurface(for: pt, courseDist: Float(s.distance), terrainMesh: terrainMesh, sideHint: side, latHint: lat, fallbackMargin: fallbackSearchMargin)
                    guard grounded.hitMesh else { continue }
                    let localRelH = min(pt.relH, max(-2.0, grounded.position.y - s.position.y))
                    if localRelH > 32.0 || grounded.slope > 0.64 { continue }

                    let roadsideCap: Float = lat < 9.0 ? 0.92 : 1.0
                    let scale = min(1.42, (0.68 + h3 * 0.58) * (lat > 32.0 ? 1.22 : roadsideCap))
                    let hueShift = (hash21(sSeed * 5.3, Float(slot) * 27.1) - 0.5) * 2.0
                    shrubs.append(NatureInstance(
                        position: grounded.position + SIMD3<Float>(0, -0.08 - grounded.slope * 0.20, 0),
                        scale: scale,
                        yaw: h2 * .pi * 2.0,
                        hueShift: hueShift,
                        swayPhase: h1 * 6.28318,
                        courseDistance: Float(d)
                    ))
                }
            }
            d += shrubStep
            sSeed += 1.0
        }

        // 2. Pinnate Woodland Ferns (flourish near riverbanks, damp meadows & trailside shade)
        let fernStep: Double = 6.8 * longCourseScale
        d = 4.5
        var fSeed: Float = 101.0
        while d < totalDist - 4.0 {
            let s = course.sample(atDistance: d)
            for side: Float in [-1, 1] {
                for slot in 0..<3 {
                    let h1 = hash21(fSeed * 1.7 + Float(slot) * 9.1, side * 17.3)
                    let h2 = hash21(fSeed * 3.1 + Float(slot) * 5.9, side * 23.7)
                    let lat: Float = slot == 2 ? (18.0 + h1 * 36.0) : (6.5 + pow(h1, 1.2) * 20.0)
                    let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: RiverValleyTerrain.terrainLateralDir(sampleRight: s.right, lat: lat))
                    if pt.isUnderwater || pt.wetness > 0.58 { continue }
                    let grounded = sampleRenderedSurface(for: pt, courseDist: Float(s.distance), terrainMesh: terrainMesh, sideHint: side, latHint: lat, fallbackMargin: fallbackSearchMargin)
                    guard grounded.hitMesh else { continue }
                    let localRelH = min(pt.relH, max(-2.0, grounded.position.y - s.position.y))
                    if localRelH > 26.0 || grounded.slope > 0.54 { continue }

                    let isMoistSite = pt.gullyConcavity > 0.22 || pt.wetness > 0.12
                    if slot == 1 && !isMoistSite && h1 < 0.35 { continue }
                    if slot == 2 && !isMoistSite { continue }

                    let scale = (0.78 + h2 * 0.65) * (isMoistSite ? 1.16 : 1.0)
                    ferns.append(NatureInstance(
                        position: grounded.position + SIMD3<Float>(0, -0.10 - grounded.slope * 0.18, 0),
                        scale: scale,
                        yaw: h1 * .pi * 2.0,
                        hueShift: (h2 - 0.5) * 2.0,
                        swayPhase: h2 * 6.28318,
                        courseDistance: Float(d)
                    ))
                }
            }
            d += fernStep
            fSeed += 1.0
        }

        // 3. Mixed Forest Trees Dispersed Across the Broad Valley Floor AND Visible Left & Right Hills!
        let treeStep: Double = 14.5 * longCourseScale
        d = 8.0
        var tSeed: Float = 500.0
        while d < totalDist - 6.0 {
            let leftBands: [(minLat: Float, maxLat: Float, skipBase: Float)] = [
                (11.5, 22.0, 0.72),   // selectively framed roadside groves -> open valley overlooks!
                (23.0, 58.0, 0.48),   // lower right slope & near valley riverbank
                (59.0, 120.0, 0.46),  // broad valley floor meadows & islands between merging streams
                (121.0, 195.0, 0.42), // far valley floor & foot of left bordering hills
                (196.0, 290.0, 0.38), // mid visible left bordering hills
                (291.0, 400.0, 0.44)  // upper visible left bordering hills
            ]
            let rightBands: [(minLat: Float, maxLat: Float, skipBase: Float)] = [
                (10.5, 20.5, 0.56),   // trailside right groves
                (21.5, 44.0, 0.44),   // lower right hills
                (45.0, 82.0, 0.40),   // mid right hills
                (83.0, 138.0, 0.38),  // upper right hills
                (139.0, 215.0, 0.45)  // high right ridge forest
            ]

            for side: Float in [-1, 1] {
                let groveWave: Float = 0.5 + 0.5 * sin(Float(d) * 0.013 + (side > 0 ? 0.6 : 3.1))
                let bands = side < 0 ? leftBands : rightBands

                for (bandIdx, band) in bands.enumerated() {
                    let hSkip = hash21(tSeed * 1.9 + Float(bandIdx) * 11.3, side * 7.1)
                    if hSkip < (band.skipBase - 0.13 * groveWave) { continue }

                    let hLat = hash21(tSeed * 2.3 + Float(bandIdx) * 5.7, side * 13.9)
                    let hJit = hash21(tSeed * 3.7 + Float(bandIdx) * 8.3, side * 17.1)
                    let hSpecies = hash21(tSeed * 5.1 + Float(bandIdx) * 14.9, side * 29.3)
                    let hScale = hash21(tSeed * 7.3 + Float(bandIdx) * 3.1, side * 41.7)
                    let hHue = hash21(tSeed * 9.7 + Float(bandIdx) * 6.3, side * 53.1)

                    let lat = band.minLat + hLat * (band.maxLat - band.minLat)
                    let dJit = max(0, min(totalDist, d + Double((hJit - 0.5) * 11.5)))
                    let s = course.sample(atDistance: dJit)
                    // Traverses cover less valley area per metre of trail.
                    // Keep off-path flora density proportional to that area,
                    // rather than layering several copies over the same meadow.
                    let areaDensity: Float = min(1, abs(s.tangent.z) / 0.88)
                    if lat > 8 && hash21(Float(s.distance) * 0.17, lat + side * 173) > areaDensity { continue }
                    let effRight = RiverValleyTerrain.terrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)

                    if pt.isUnderwater || pt.wetness > 0.38 || pt.relH > 118.0 { continue }

                    let grounded = sampleRenderedSurface(for: pt, courseDist: Float(s.distance), terrainMesh: terrainMesh, sideHint: side, latHint: lat, fallbackMargin: fallbackSearchMargin)
                    guard grounded.hitMesh, grounded.slope <= 0.58 else { continue }

                    // Keep a connected, dry alluvial meadow beside the trail.
                    // Large animals need room to walk between the broader river
                    // and wooded hills without reducing their encounter density.
                    if side < 0 && lat > 20 && lat < 62 && grounded.slope < 0.30 { continue }

                    if side < 0 && bandIdx == 0 && (s.position.y - grounded.position.y) > 4.5 && hSkip < 0.84 {
                        continue
                    }

                    let isRiparian = pt.wetness > 0.10 || (pt.relH < 7.0 && pt.sediment > 0.62)
                    let elevConiferBias: Float = smoothstep(10.0, 42.0, pt.relH) * 0.48 + pt.ridgeExposure * 0.22
                    let speciesRoll = hSpecies - elevConiferBias
                    let depthBoost: Float = bandIdx >= 2 ? (bandIdx >= 4 ? 1.24 : 1.14) : 1.0
                    let treelineTaper: Float = 1.0 - smoothstep(78.0, 118.0, pt.relH) * 0.30
                    let scale = (0.84 + hScale * 0.58) * depthBoost * treelineTaper

                    let inst = NatureInstance(
                        position: grounded.position + SIMD3<Float>(0, -0.44 - grounded.slope * 0.68, 0),
                        scale: scale,
                        yaw: hJit * .pi * 2.0,
                        hueShift: (hHue - 0.5) * 2.0,
                        swayPhase: hLat * 6.28318,
                        courseDistance: Float(d)
                    )

                    if isRiparian && hSpecies > 0.40 {
                        birches.append(inst)
                    } else if speciesRoll < 0.48 {
                        conifers.append(inst)
                    } else if speciesRoll < 0.80 {
                        broadleaves.append(inst)
                    } else {
                        birches.append(inst)
                    }
                }
            }
            d += treeStep
            tSeed += 1.0
        }
    }
}

private func hash21(_ x: Float, _ y: Float) -> Float {
    let s = sin(x * 127.1 + y * 311.7) * 43758.5453123
    return s - floor(s)
}

private func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
    let t = max(0, min(1, (x - edge0) / max(1e-5, edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)
}
