import Foundation
import simd

/// Per-instance transform & variation payload shared with Metal `natureVertex` / `natureFragment`.
/// Exactly 32 bytes (two SIMD4<Float>), 16-byte aligned.
public struct NatureInstance {
    public var positionAndScale: SIMD4<Float> // xyz = world position, w = uniform scale
    public var params: SIMD4<Float>           // x = yawRad, y = hueShift (-1..1), z = swayPhase, w = courseDistance

    public init(position: SIMD3<Float>, scale: Float, yaw: Float, hueShift: Float, swayPhase: Float, courseDistance: Float) {
        self.positionAndScale = SIMD4<Float>(position.x, position.y, position.z, scale)
        self.params = SIMD4<Float>(yaw, hueShift, swayPhase, courseDistance)
    }
}

/// Shared reusable geometry archetypes for detailed organic nature rendering (built once per renderer).
public struct NatureArchetypeMeshes {
    public let coniferVertices: [RideVertex]
    public let broadleafVertices: [RideVertex]
    public let birchVertices: [RideVertex]
    /// Multi-silhouette tree variants (3 conifers, 2 broadleaves, 2 birches) to break up forest repetition.
    public let coniferVariants: [[RideVertex]]
    public let broadleafVariants: [[RideVertex]]
    public let birchVariants: [[RideVertex]]
    public let fernShrubVertices: [RideVertex]
    public let grassClumpVertices: [RideVertex]
    public let lupineVertices: [RideVertex]
    public let wildflowerVertices: [RideVertex]
    public let shrubVertices: [RideVertex]
    public let groundCoverVertices: [RideVertex]
    public let boulderVertices: [RideVertex]
}

/// Contiguous index slice of an `IndexedWaterMesh` tagged with its course-distance span and nearby boulder obstacle slice.
public struct WaterMeshChunk: Sendable {
    public let minDist: Float
    public let maxDist: Float
    public let indexStart: Int
    public let indexCount: Int
    public let obstacleStart: Int
    public let obstacleCount: Int

    public init(
        minDist: Float,
        maxDist: Float,
        indexStart: Int,
        indexCount: Int,
        obstacleStart: Int = 0,
        obstacleCount: Int = 0
    ) {
        self.minDist = minDist
        self.maxDist = maxDist
        self.indexStart = indexStart
        self.indexCount = indexCount
        self.obstacleStart = obstacleStart
        self.obstacleCount = obstacleCount
    }
}

/// Shared-vertex indexed water surface mesh (rivers, cascades, glacial tarns) drawn only in the main pass
/// via distance-windowed chunks so 3-hour endurance rides stay compact and incur zero shadow-pass water cost.
public struct IndexedWaterMesh {
    public let vertices: [RideVertex]
    public let indices: [UInt32]
    public let chunks: [WaterMeshChunk]
    /// Real 3D river & cascade boulder obstacles (`xyz = worldPos`, `w = waterline radius`) referenced per chunk
    /// so the water shader deflects flow streamlines, piles up bow waves, and trails frothy V-wakes around actual rocks!
    public let obstacles: [SIMD4<Float>]

    public init(vertices: [RideVertex], indices: [UInt32], chunks: [WaterMeshChunk], obstacles: [SIMD4<Float>] = []) {
        self.vertices = vertices
        self.indices = indices
        self.chunks = chunks
        self.obstacles = obstacles
    }

    public static let empty = IndexedWaterMesh(vertices: [], indices: [], chunks: [], obstacles: [])
}

/// Per-course static world mesh + high-res indexed terrain + sorted instanced foliage placements.
public struct NatureCourseData {
    public let worldVertices: [RideVertex]
    public let terrainMesh: IndexedTerrainMesh
    public let roadMesh: IndexedTerrainMesh
    public let waterMesh: IndexedWaterMesh
    public let coniferInstances: [NatureInstance]
    public let broadleafInstances: [NatureInstance]
    public let birchInstances: [NatureInstance]
    public let fernInstances: [NatureInstance]
    public let grassInstances: [NatureInstance]
    public let lupineInstances: [NatureInstance]
    public let wildflowerInstances: [NatureInstance]
    public let shrubInstances: [NatureInstance]
    public let groundCoverInstances: [NatureInstance]
    public let boulderInstances: [NatureInstance]
    public let wildlife: WildlifeCourseData

    package init(
        worldVertices: [RideVertex], terrainMesh: IndexedTerrainMesh, roadMesh: IndexedTerrainMesh, waterMesh: IndexedWaterMesh,
        coniferInstances: [NatureInstance], broadleafInstances: [NatureInstance], birchInstances: [NatureInstance],
        fernInstances: [NatureInstance], grassInstances: [NatureInstance], lupineInstances: [NatureInstance],
        wildflowerInstances: [NatureInstance], shrubInstances: [NatureInstance], groundCoverInstances: [NatureInstance],
        boulderInstances: [NatureInstance], wildlife: WildlifeCourseData
    ) {
        self.worldVertices = worldVertices
        self.terrainMesh = terrainMesh
        self.roadMesh = roadMesh
        self.waterMesh = waterMesh
        self.coniferInstances = coniferInstances
        self.broadleafInstances = broadleafInstances
        self.birchInstances = birchInstances
        self.fernInstances = fernInstances
        self.grassInstances = grassInstances
        self.lupineInstances = lupineInstances
        self.wildflowerInstances = wildflowerInstances
        self.shrubInstances = shrubInstances
        self.groundCoverInstances = groundCoverInstances
        self.boulderInstances = boulderInstances
        self.wildlife = wildlife
    }
}

public enum NatureMaterialID: Float {
    case barkDark = 6.0
    case coniferNeedles = 7.0
    case broadleafFoliage = 8.0
    case barkBirch = 9.0
    case fernShrub = 10.0
    case grassBlade = 11.0
    case lupine = 12.0
    case wildflower = 13.0
    case shrubFoliage = 14.0
    case groundCover = 15.0
    case riverBoulder = 16.0
}

public enum NatureMeshBuilder {

    /// Cached per-variant maximum horizontal woody-bark radius derived directly from generated conifer meshes,
    /// ensuring wildlife tree footprints stay pinned to actual rendered branch geometry.
    internal static let coniferWoodyBarkRadii: [Float] = (0..<3).map { variant in
        let barkMat = NatureMaterialID.barkDark.rawValue
        var maxR: Float = 0.0
        for v in buildConiferTreeMesh(variant: variant) where v.extra.x == barkMat {
            let r = hypot(v.position.x, v.position.z)
            if r > maxR { maxR = r }
        }
        return maxR
    }

    // MARK: - Build Archetype Meshes (Once at Startup)

    public static func buildArchetypes() -> NatureArchetypeMeshes {
        let conifers = [
            buildConiferTreeMesh(variant: 0),
            buildConiferTreeMesh(variant: 1),
            buildConiferTreeMesh(variant: 2)
        ]
        let broadleaves = [
            buildBroadleafTreeMesh(variant: 0),
            buildBroadleafTreeMesh(variant: 1)
        ]
        let birches = [
            buildBirchTreeMesh(variant: 0),
            buildBirchTreeMesh(variant: 1)
        ]
        return NatureArchetypeMeshes(
            coniferVertices: conifers[0],
            broadleafVertices: broadleaves[0],
            birchVertices: birches[0],
            coniferVariants: conifers,
            broadleafVariants: broadleaves,
            birchVariants: birches,
            fernShrubVertices: buildFernShrubMesh(),
            grassClumpVertices: buildGrassClumpMesh(),
            lupineVertices: buildLupineClusterMesh(),
            wildflowerVertices: buildWildflowerPatchMesh(),
            shrubVertices: buildWoodyShrubMesh(),
            groundCoverVertices: buildLowGroundCoverMesh(),
            boulderVertices: buildRiverBoulderClusterMesh()
        )
    }

    // MARK: - Build Course World + Instanced Forest & Meadow

    public static func buildCourseData(course: Course) -> NatureCourseData {
        let hydrology = HydrologyTerrain.generate(for: course)

        var worldVerts: [RideVertex] = []
        worldVerts.reserveCapacity(course.samples.count * 48)

        let samples = course.samples
        buildNaturalRoad(samples: samples, into: &worldVerts)
        let terrainMesh = buildSmoothTerrain(course: course, hydrology: hydrology)
        buildNaturalRoadsidePosts(samples: samples, into: &worldVerts)
        buildNaturalGates(gates: course.gates, into: &worldVerts)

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

        populateNatureInstances(
            course: course,
            hydrology: hydrology,
            conifers: &conifers,
            broadleaves: &broadleaves,
            birches: &birches,
            ferns: &ferns,
            grass: &grass,
            shrubs: &shrubs,
            groundCover: &groundCover
        )
        hydrology.populateRiverBoulders(course: course, into: &boulders)
        let waterMesh = hydrology.buildIndexedWaterMesh(boulders: boulders)

        populateWildflowerAndLupinePatches(
            course: course,
            isAlpine: false,
            evaluate: { s, side, lat in
                let dir = terrainLateralDir(sampleRight: s.right, lat: lat)
                let pt = hydrology.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: dir)
                let ptUp = hydrology.evaluate(sample: s, side: side, lateralDist: lat + 1.8, lateralDir: terrainLateralDir(sampleRight: s.right, lat: lat + 1.8))
                let slope = abs(ptUp.position.y - pt.position.y) / 1.8
                return (pt.position, pt.relH, pt.isUnderwater || pt.wetness > 0.34, slope, false)
            },
            lupines: &lupines,
            wildflowers: &wildflowers
        )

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
                let dir = terrainLateralDir(sampleRight: s.right, lat: lat)
                let pt = hydrology.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: dir)
                let ptUp = hydrology.evaluate(sample: s, side: side, lateralDist: lat + 2.5, lateralDir: terrainLateralDir(sampleRight: s.right, lat: lat + 2.5))
                let slope = abs(ptUp.position.y - pt.position.y) / 2.5
                return (pt.position, pt.relH, pt.isUnderwater || pt.wetness > 0.36, slope, pt.waterDepth)
            },
            evaluateWorldPoint: { s, worldXZ in
                let delta = SIMD3<Float>(worldXZ.x - s.position.x, 0, worldXZ.y - s.position.z)
                let dist = simd_length(delta)
                let side: Float = simd_dot(delta, s.right) >= 0 ? 1.0 : -1.0
                let unitOut = dist > 1e-4 ? (delta / dist) : (s.right * side)
                let latDir = unitOut * side
                let pt = hydrology.evaluate(sample: s, side: side, lateralDist: dist, lateralDir: latDir)
                let ptOut = hydrology.evaluate(sample: s, side: side, lateralDist: dist + 2.0, lateralDir: latDir)
                let perpDelta = delta + SIMD3<Float>(-unitOut.z, 0, unitOut.x) * 2.0
                let perpDist = simd_length(perpDelta)
                let perpDir = (perpDist > 1e-4 ? (perpDelta / perpDist) : unitOut) * side
                let ptPerp = hydrology.evaluate(sample: s, side: side, lateralDist: perpDist, lateralDir: perpDir)
                let slope = hypot(ptOut.position.y - pt.position.y, ptPerp.position.y - pt.position.y) / 2.0
                return (pt.position, pt.relH, pt.isUnderwater || pt.wetness > 0.36, slope, pt.waterDepth)
            },
            bridgeCrossings: [],
            tarns: [],
            hasRoadsidePosts: true,
            perchSites: perchSites,
            waterChannels: hydrology.extractWildlifeWaterChannels(),
            obstacleFootprints: obstacleFootprints,
            treeFootprints: treeFootprints
        )
        let wildlife = WildlifeSystem.populate(course: course, query: wildlifeQuery, terrainMesh: terrainMesh)

        return NatureCourseData(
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
    }

    // MARK: - High-Resolution Hydrology-Driven Smooth Terrain

    /// Blends the lateral offset axis from the local road perpendicular (`sampleRight`) to the global
    /// valley cross-axis (+X) between 14m and 48m off-road, keeping road seams exact while guaranteeing
    /// monotonic forward progression (zero curve-cusp compression or folding spikes on tight bends).
    private static func terrainLateralDir(sampleRight: SIMD3<Float>, lat: Float) -> SIMD3<Float> {
        HydrologyTerrain.terrainLateralDir(sampleRight: sampleRight, lat: lat)
    }

    static func buildSmoothTerrain(
        course: Course,
        hydrology: HydrologyTerrain
    ) -> IndexedTerrainMesh {
        let totalDist = course.totalDistance
        guard course.samples.count >= 2, totalDist > 1.0 else { return .empty }

        // Uniform 2.8m longitudinal rings up to ~17.6 km; on longer multi-hour rides, locally refine
        // left-valley tributary confluences (2.8m) and steep/curved main-river transitions (7.5m) while
        // spacing background rings strictly inside the 6,400-ring GPU ceiling (~80 MB).
        let ringD = HydrologyTerrain.terrainRingDistances(
            totalDistance: totalDist,
            longitudinalSpacing: hydrology.longitudinalSpacing,
            refinementSpans: hydrology.terrainRefinementSpans
        )
        let ringSamples = ringD.map { course.sample(atDistance: $0) }
        guard ringSamples.count >= 2 else { return .empty }

        // 60 dense lateral bands from tucked under road shoulder (5.0m, 0.65m under the 5.65m shoulder outer edge
        // so curved multi-hour terrain chords never open gaps) out to 248m alpine ridgelines.
        let offsets = HydrologyTerrain.terrainLateralOffsets

        // Because the course heading stays bounded within ±33° of -Z, blending outer mountain bands
        // (lat > 38m) smoothly toward the global valley cross-axis (+X) guarantees mathematically
        // monotonic forward progression (z strictly decreasing) with ZERO curve-cusp folding spikes!
        return IndexedTerrainMesh.build(ringSamples: ringSamples, offsets: offsets) { s, side, lat in
            let effRight = terrainLateralDir(sampleRight: s.right, lat: lat)
            let pt = hydrology.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
            // Pack hydrology channels into vertex color for Forest Valley terrain shader:
            // r = wetness, g = gullyConcavity, b = sediment, a = ridgeExposure
            return (
                position: pt.position,
                relH: pt.relH,
                hydro: SIMD4<Float>(pt.wetness, pt.gullyConcavity, pt.sediment, pt.ridgeExposure)
            )
        }
    }

    // MARK: - Natural Country Road

    package static func buildNaturalRoad(samples: [CourseSample], into out: inout [RideVertex]) {
        guard samples.count >= 2 else { return }
        let halfRoad: Float = 4.45
        let shoulderOuter: Float = 5.65

        for i in 0..<(samples.count - 1) {
            let a = samples[i]
            let b = samples[i + 1]
            let distA = Float(a.distance)
            let distB = Float(b.distance)
            let pA = Float(a.powerFraction)
            let pB = Float(b.powerFraction)
            let zoneA = SIMD4<Float>(a.zone.rgb, 1.0)
            let zoneB = SIMD4<Float>(b.zone.rgb, 1.0)

            let aL = a.position - a.right * halfRoad
            let aR = a.position + a.right * halfRoad
            let bL = b.position - b.right * halfRoad
            let bR = b.position + b.right * halfRoad

            addSmoothQuad(
                aL, aR, bR, bL,
                n0: a.up, n1: a.up, n2: b.up, n3: b.up,
                c0: zoneA, c1: zoneA, c2: zoneB, c3: zoneB,
                uv0: SIMD2<Float>(-1, distA), uv1: SIMD2<Float>(1, distA),
                uv2: SIMD2<Float>(1, distB), uv3: SIMD2<Float>(-1, distB),
                e0: SIMD4<Float>(RideMaterialID.road.rawValue, 0, pA, 0),
                e1: SIMD4<Float>(RideMaterialID.road.rawValue, 0, pB, 0),
                into: &out
            )

            let drop = SIMD3<Float>(0, -0.34, 0)
            let aSL = a.position - a.right * shoulderOuter + drop
            let bSL = b.position - b.right * shoulderOuter + drop
            let nSL = simd_normalize(a.up - a.right * 0.25)
            addSmoothQuad(
                aSL, aL, bL, bSL,
                n0: nSL, n1: a.up, n2: b.up, n3: nSL,
                c0: zoneA, c1: zoneA, c2: zoneB, c3: zoneB,
                uv0: SIMD2<Float>(-1.35, distA), uv1: SIMD2<Float>(-1.0, distA),
                uv2: SIMD2<Float>(-1.0, distB), uv3: SIMD2<Float>(-1.35, distB),
                e0: SIMD4<Float>(RideMaterialID.road.rawValue, -0.3, pA, 0),
                e1: SIMD4<Float>(RideMaterialID.road.rawValue, -0.3, pB, 0),
                into: &out
            )

            let aSR = a.position + a.right * shoulderOuter + drop
            let bSR = b.position + b.right * shoulderOuter + drop
            let nSR = simd_normalize(a.up + a.right * 0.25)
            addSmoothQuad(
                aR, aSR, bSR, bR,
                n0: a.up, n1: nSR, n2: nSR, n3: b.up,
                c0: zoneA, c1: zoneA, c2: zoneB, c3: zoneB,
                uv0: SIMD2<Float>(1.0, distA), uv1: SIMD2<Float>(1.35, distA),
                uv2: SIMD2<Float>(1.35, distB), uv3: SIMD2<Float>(1.0, distB),
                e0: SIMD4<Float>(RideMaterialID.road.rawValue, -0.3, pA, 0),
                e1: SIMD4<Float>(RideMaterialID.road.rawValue, -0.3, pB, 0),
                into: &out
            )
        }
    }

    package static func buildNaturalRoadsidePosts(samples: [CourseSample], into out: inout [RideVertex]) {
        var nextPostDist: Double = 22.0
        for s in samples {
            if s.distance >= nextPostDist {
                nextPostDist += 32.0
                for side: Float in [-1, 1] {
                    let base = s.position + s.right * (side * 5.18) + SIMD3<Float>(0, -0.26, 0)
                    addWoodenPost(
                        base: base,
                        right: s.right,
                        forward: s.tangent,
                        color: SIMD4<Float>(s.zone.rgb, 1.0),
                        dist: Float(s.distance),
                        power: Float(s.powerFraction),
                        into: &out
                    )
                }
            }
        }
    }

    private static func addWoodenPost(
        base: SIMD3<Float>,
        right: SIMD3<Float>,
        forward: SIMD3<Float>,
        color: SIMD4<Float>,
        dist: Float,
        power: Float,
        into out: inout [RideVertex]
    ) {
        let up = SIMD3<Float>(0, 1, 0)
        let w: Float = 0.08
        let h: Float = 0.88
        let top = base + up * h
        let extraLo = SIMD4<Float>(RideMaterialID.propBollard.rawValue, 0.0, power, 0.0)
        let extraHi = SIMD4<Float>(RideMaterialID.propBollard.rawValue, 1.0, power, 0.0)

        let p0 = base - right * w - forward * w
        let p1 = base + right * w - forward * w
        let p2 = base + right * w + forward * w
        let p3 = base - right * w + forward * w
        let t0 = top - right * w - forward * w
        let t1 = top + right * w - forward * w
        let t2 = top + right * w + forward * w
        let t3 = top - right * w + forward * w

        addFlatQuad(p0, p1, t1, t0, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extraLo, e1: extraHi, into: &out)
        addFlatQuad(p1, p2, t2, t1, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extraLo, e1: extraHi, into: &out)
        addFlatQuad(p2, p3, t3, t2, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extraLo, e1: extraHi, into: &out)
        addFlatQuad(p3, p0, t0, t3, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extraLo, e1: extraHi, into: &out)
        addFlatQuad(t0, t1, t2, t3, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extraHi, e1: extraHi, into: &out)
    }

    package static func buildNaturalGates(gates: [CourseGate], into out: inout [RideVertex]) {
        let up = SIMD3<Float>(0, 1, 0)
        for gate in gates {
            let col = SIMD4<Float>(gate.zone.rgb, 1.0)
            let halfSpan: Float = 5.35
            let archHeight: Float = gate.isSummit ? 7.4 : 6.2
            let dist = Float(gate.distance)
            let p = Float(gate.targetPowerFraction)
            let timberExtra = SIMD4<Float>(RideMaterialID.gate.rawValue, 1.5, p, 0.0)
            let bannerExtra = SIMD4<Float>(RideMaterialID.gate.rawValue, archHeight, p, 1.0)

            for side: Float in [-1, 1] {
                let pBase = gate.position + gate.right * (side * halfSpan) + SIMD3<Float>(0, -0.3, 0)
                let pTop = gate.position + gate.right * (side * (halfSpan - 0.35)) + up * archHeight
                addBeam(from: pBase, to: pTop, right: gate.right, forward: gate.tangent, width: 0.42, depth: 0.48, color: col, dist: dist, extra: timberExtra, into: &out)
            }

            let topL = gate.position - gate.right * (halfSpan - 0.15) + up * archHeight
            let topR = gate.position + gate.right * (halfSpan - 0.15) + up * archHeight
            addBoxBeam(a: topL, b: topR, up: up, forward: gate.tangent, height: 0.85, depth: 0.52, color: col, dist: dist, extra: bannerExtra, into: &out)
        }
    }

    // MARK: - Populate World-Anchored Forest & Meadow Instances (Sorted by Course Distance)

    private static func populateNatureInstances(
        course: Course,
        hydrology: HydrologyTerrain,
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

        // Keep full lush density even on 2.5-hour endurance rides (<= 90 km), scaling gently only beyond 90 km
        let longCourseScale = max(1.0, totalDist / 90_000.0)

        // 1. Dense Layered Fine Meadow Grass Carpet (continuous verge -> lush mid-meadow -> soft tussock transition!)
        let grassStep: Double = 1.32 * longCourseScale
        var d: Double = 1.2
        var gSeed: Float = 1.0
        while d < totalDist - 2.0 {
            let baseSample = course.sample(atDistance: d)
            for side: Float in [-1, 1] {
                for slot in 0..<9 {
                    let h1 = hash21(gSeed * 1.13 + Float(slot) * 7.3, side * 19.1)
                    let h2 = hash21(gSeed * 2.71 + Float(slot) * 3.7, side * 11.3)
                    let h3 = hash21(gSeed * 4.19 + Float(slot) * 5.1, side * 29.7)

                    // Dense fine carpet from road shoulder edge (5.2..9m), rich meadow (8.5..22m), feathered drifts (21..42m)
                    let lat: Float
                    let bandScale: Float
                    if slot < 3 {
                        lat = 5.25 + h1 * 3.6
                        bandScale = 0.84
                    } else if slot < 7 {
                        lat = 8.4 + pow(h1, 1.12) * 13.0
                        bandScale = 1.02
                    } else {
                        lat = 20.5 + h1 * 21.5
                        bandScale = 1.20
                    }

                    let dJitter = d + Double(h2 - 0.5) * grassStep * 0.95
                    let s = abs(dJitter - d) > 0.35 ? course.sample(atDistance: max(0, min(totalDist, dJitter))) : baseSample
                    let effRight = terrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = hydrology.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
                    if pt.isUnderwater || pt.wetness > 0.38 || pt.relH > 22.0 { continue }

                    let ptSlopeCheck = hydrology.evaluate(sample: s, side: side, lateralDist: lat + 1.8, lateralDir: terrainLateralDir(sampleRight: s.right, lat: lat + 1.8))
                    let grassSlope = abs(ptSlopeCheck.position.y - pt.position.y) / 1.8
                    if grassSlope > 0.48 { continue }

                    let vergeScale: Float = lat < 6.3 ? 0.78 : (1.0 + pt.sediment * 0.14)
                    let scale = (0.78 + h3 * 0.54) * vergeScale * bandScale
                    let yaw = h2 * .pi * 2.0
                    let hueShift = (hash21(gSeed * 3.3, Float(slot) * 13.7) - 0.5) * 2.0
                    let phase = h1 * 6.28318
                    grass.append(NatureInstance(
                        position: pt.position + SIMD3<Float>(0, -0.05 - grassSlope * 0.12, 0),
                        scale: scale,
                        yaw: yaw,
                        hueShift: hueShift,
                        swayPhase: phase,
                        courseDistance: Float(d)
                    ))
                }
            }
            d += grassStep
            gSeed += 1.0
        }

        // 1b. Low Spreading Ground Cover: Woodland Heath, Creeping Juniper & Sedge Tussocks (hugs steep banks & verges!)
        let coverStep: Double = 3.1 * longCourseScale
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
                        lat = 5.6 + h1 * 4.6
                    } else if slot < 3 {
                        lat = 9.5 + pow(h1, 1.15) * 18.5
                    } else {
                        lat = 26.0 + h1 * 26.0
                    }

                    let dJitter = d + Double(h2 - 0.5) * coverStep * 0.85
                    let s = abs(dJitter - d) > 0.4 ? course.sample(atDistance: max(0, min(totalDist, dJitter))) : baseSample
                    let effRight = terrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = hydrology.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
                    if pt.isUnderwater || pt.wetness > 0.42 || pt.relH > 25.0 { continue }

                    let ptSlopeCheck = hydrology.evaluate(sample: s, side: side, lateralDist: lat + 1.8, lateralDir: terrainLateralDir(sampleRight: s.right, lat: lat + 1.8))
                    let slope = abs(ptSlopeCheck.position.y - pt.position.y) / 1.8
                    if slope > 0.66 { continue }

                    // Thrive especially along embankments, slopes, and undulating meadows
                    let bankBoost: Float = slope > 0.24 ? 1.14 : 1.0
                    let scale = (0.76 + h3 * 0.62) * bankBoost
                    groundCover.append(NatureInstance(
                        position: pt.position + SIMD3<Float>(0, -0.09 - slope * 0.20, 0),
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

        // 1c. Multi-Stemmed Woody Woodland & Meadow Shrubs (natural clustered bushes across verges & rolling hills!)
        let shrubStep: Double = 5.4 * longCourseScale
        d = 4.0
        var sSeed: Float = 317.0
        while d < totalDist - 4.0 {
            for side: Float in [-1, 1] {
                let clusterWave = 0.5 + 0.5 * sin(Float(d) * 0.031 + (side > 0 ? 1.2 : 3.9))
                for slot in 0..<4 {
                    let hSkip = hash21(sSeed * 1.9 + Float(slot) * 7.7, side * 13.3)
                    if hSkip < (0.34 - 0.14 * clusterWave) { continue }

                    let h1 = hash21(sSeed * 2.3 + Float(slot) * 11.1, side * 17.9)
                    let h2 = hash21(sSeed * 3.7 + Float(slot) * 5.3, side * 23.1)
                    let h3 = hash21(sSeed * 6.1 + Float(slot) * 9.7, side * 37.3)

                    let lat: Float
                    if slot == 0 {
                        lat = 7.3 + h1 * 5.4
                    } else if slot < 3 {
                        lat = 11.8 + pow(h1, 1.15) * 23.0
                    } else {
                        lat = 33.0 + h1 * 34.0
                    }

                    let dJitter = d + Double(h2 - 0.5) * shrubStep * 0.8
                    let s = course.sample(atDistance: max(0, min(totalDist, dJitter)))
                    let effRight = terrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = hydrology.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
                    if pt.isUnderwater || pt.wetness > 0.44 || pt.relH > 26.0 || pt.gullyConcavity > 0.72 { continue }

                    let ptSlopeCheck = hydrology.evaluate(sample: s, side: side, lateralDist: lat + 2.0, lateralDir: terrainLateralDir(sampleRight: s.right, lat: lat + 2.0))
                    let slope = abs(ptSlopeCheck.position.y - pt.position.y) / 2.0
                    if slope > 0.62 { continue }

                    let roadsideCap: Float = lat < 9.0 ? 0.92 : 1.0
                    let scale = min(1.35, (0.68 + h3 * 0.58) * (lat > 28.0 ? 1.18 : roadsideCap))
                    let hueShift = (hash21(sSeed * 5.3, Float(slot) * 27.1) - 0.5) * 2.0
                    shrubs.append(NatureInstance(
                        position: pt.position + SIMD3<Float>(0, -0.08 - slope * 0.20, 0),
                        scale: scale,
                        yaw: h2 * .pi * 2.0,
                        hueShift: hueShift,
                        swayPhase: h1 * 6.28318,
                        courseDistance: Float(d)
                    ))

                    // Often tuck a smaller companion bush right beside the primary shrub for natural clustered thickets!
                    if h3 > 0.56 && slot < 3 {
                        let compLat = lat + (h1 > 0.5 ? 1.15 : -1.05)
                        if compLat >= 7.2 {
                            let compD = max(0, min(totalDist, dJitter + Double((h3 - 0.72) * 3.2)))
                            let cs = course.sample(atDistance: compD)
                            let compRight = terrainLateralDir(sampleRight: cs.right, lat: compLat)
                            let cpt = hydrology.evaluate(sample: cs, side: side, lateralDist: compLat, lateralDir: compRight)
                            if !cpt.isUnderwater && cpt.wetness <= 0.44 && cpt.relH <= 26.0 && cpt.gullyConcavity <= 0.72 {
                                let cptUp = hydrology.evaluate(sample: cs, side: side, lateralDist: compLat + 2.0, lateralDir: terrainLateralDir(sampleRight: cs.right, lat: compLat + 2.0))
                                let compSlope = abs(cptUp.position.y - cpt.position.y) / 2.0
                                if compSlope <= 0.62 {
                                    shrubs.append(NatureInstance(
                                        position: cpt.position + SIMD3<Float>(0, -0.08 - compSlope * 0.20, 0),
                                        scale: scale * (0.58 + h1 * 0.24),
                                        yaw: (h2 + 0.41) * .pi * 2.0,
                                        hueShift: max(-1.0, min(1.0, hueShift + (h1 - 0.5) * 0.35)),
                                        swayPhase: h2 * 6.28318,
                                        courseDistance: Float(d)
                                    ))
                                }
                            }
                        }
                    }
                }
            }
            d += shrubStep
            sSeed += 1.0
        }

        // 2. Pinnate Woodland Ferns (flourish along moist riverbanks, shaded gullies & under trees)
        let fernStep: Double = 6.5 * longCourseScale
        d = 4.5
        var fSeed: Float = 101.0
        while d < totalDist - 4.0 {
            let s = course.sample(atDistance: d)
            for side: Float in [-1, 1] {
                for slot in 0..<3 {
                    let h1 = hash21(fSeed * 1.7 + Float(slot) * 9.1, side * 17.3)
                    let h2 = hash21(fSeed * 3.1 + Float(slot) * 5.9, side * 23.7)
                    let lat: Float = slot == 2 ? (18.0 + h1 * 28.0) : (6.5 + pow(h1, 1.2) * 20.0)
                    let pt = hydrology.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: terrainLateralDir(sampleRight: s.right, lat: lat))
                    if pt.isUnderwater || pt.wetness > 0.58 || pt.relH > 24.0 { continue }

                    let ptSlopeCheck = hydrology.evaluate(sample: s, side: side, lateralDist: lat + 2.0, lateralDir: terrainLateralDir(sampleRight: s.right, lat: lat + 2.0))
                    let fernSlope = abs(ptSlopeCheck.position.y - pt.position.y) / 2.0
                    if fernSlope > 0.52 { continue }

                    let isMoistSite = pt.gullyConcavity > 0.25 || pt.wetness > 0.12
                    if slot == 1 && !isMoistSite && h1 < 0.35 { continue }
                    if slot == 2 && !isMoistSite { continue }

                    let moistureBoost: Float = isMoistSite ? 1.16 : 1.0
                    let scale = (0.78 + h2 * 0.65) * moistureBoost
                    ferns.append(NatureInstance(
                        position: pt.position + SIMD3<Float>(0, -0.10 - fernSlope * 0.18, 0),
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

        // 3. Hydrology-Aware Mixed Forest Trees (keeps riverbeds & sheer cliffs bare, favors riparian birches & alpine conifers)
        let treeStep: Double = 14.5
        d = 8.0
        var tSeed: Float = 500.0
        while d < totalDist - 6.0 {
            for side: Float in [-1, 1] {
                // Slow organic alternation between open meadow clearings and clustered groves
                let groveWave: Float = 0.5 + 0.5 * sin(Float(d) * 0.014 + (side > 0 ? 0.5 : 3.2))
                let bandRanges: [(Float, Float)] = [
                    (10.5, 19.5),
                    (20.5, 36.5),
                    (37.5, 62.0),
                    (63.0, 92.0),
                    (93.0, 118.0)
                ]
                for (bandIdx, range) in bandRanges.enumerated() {
                    let hSkip = hash21(tSeed * 1.9 + Float(bandIdx) * 11.3, side * 7.1)
                    let skipThreshold: Float
                    switch bandIdx {
                    case 0: skipThreshold = 0.58 - 0.16 * groveWave
                    case 1: skipThreshold = 0.48 - 0.14 * groveWave
                    case 2: skipThreshold = 0.42 - 0.12 * groveWave
                    case 3: skipThreshold = 0.38 - 0.10 * groveWave
                    default: skipThreshold = 0.46 - 0.10 * groveWave
                    }
                    if hSkip < skipThreshold { continue }

                    let hLat = hash21(tSeed * 2.3 + Float(bandIdx) * 5.7, side * 13.9)
                    let hJit = hash21(tSeed * 3.7 + Float(bandIdx) * 8.3, side * 17.1)
                    let hSpecies = hash21(tSeed * 5.1 + Float(bandIdx) * 14.9, side * 29.3)
                    let hScale = hash21(tSeed * 7.3 + Float(bandIdx) * 3.1, side * 41.7)
                    let hHue = hash21(tSeed * 9.7 + Float(bandIdx) * 6.3, side * 53.1)

                    let lat = range.0 + hLat * (range.1 - range.0)
                    let dJit = max(0, min(totalDist, d + Double((hJit - 0.5) * 11.0)))
                    let s = course.sample(atDistance: dJit)
                    let effRight = terrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = hydrology.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)

                    // Never place trees in rivers/creeks, on wet cobble bars, or above alpine treeline
                    if pt.isUnderwater || pt.wetness > 0.38 || pt.relH > 54.0 { continue }

                    // Estimate local slope via finite difference so sheer rock cliffs stay naturally bare
                    let latUp = lat + 2.5
                    let latDn = max(5.6, lat - 2.5)
                    let ptUp = hydrology.evaluate(sample: s, side: side, lateralDist: latUp, lateralDir: terrainLateralDir(sampleRight: s.right, lat: latUp))
                    let ptDn = hydrology.evaluate(sample: s, side: side, lateralDist: latDn, lateralDir: terrainLateralDir(sampleRight: s.right, lat: latDn))
                    let localSlope = abs(ptUp.position.y - ptDn.position.y) / max(1.0, latUp - latDn)
                    if localSlope > 0.56 { continue }

                    // Hydrology-driven ecology:
                    // - Silver birches love damp riverbanks & tributary gullies
                    // - Douglas firs / spruces dominate higher slopes & exposed interfluve spurs
                    // - Broadleaf oaks / maples prefer sunlit lower valley terraces
                    let isRiparian = pt.wetness > 0.10 || pt.gullyConcavity > 0.35
                    let elevConiferBias: Float = smoothstep(10.0, 32.0, pt.relH) * 0.44 + pt.ridgeExposure * 0.22
                    let speciesRoll = hSpecies - elevConiferBias
                    let depthBoost: Float = bandIdx >= 2 ? 1.16 : 1.0
                    let treelineTaper: Float = 1.0 - smoothstep(36.0, 54.0, pt.relH) * 0.28
                    let scale = (0.82 + hScale * 0.58) * depthBoost * treelineTaper

                    let inst = NatureInstance(
                        position: pt.position + SIMD3<Float>(0, -0.42 - localSlope * 0.65, 0),
                        scale: scale,
                        yaw: hJit * .pi * 2.0,
                        hueShift: (hHue - 0.5) * 2.0,
                        swayPhase: hLat * 6.28318,
                        courseDistance: Float(d)
                    )

                    if isRiparian && hSpecies > 0.42 {
                        birches.append(inst)
                    } else if speciesRoll < 0.47 {
                        conifers.append(inst)
                    } else if speciesRoll < 0.81 {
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

    // MARK: - Archetype 1: Wild, Disorderly & Naturally Sagging Alpine Spruce / Douglas Fir (3 Distinct Silhouettes)

    private static func buildConiferTreeMesh(variant: Int = 0) -> [RideVertex] {
        var out: [RideVertex] = []
        let barkMat = NatureMaterialID.barkDark.rawValue
        let needleMat = NatureMaterialID.coniferNeedles.rawValue

        // Variant 0: Tall irregular alpine spruce
        // Variant 1: Broad, dense lower-skirted Douglas fir
        // Variant 2: Wind-sculpted asymmetric crooked sub-alpine spruce/pine
        let seedOff: Float = Float(variant) * 37.3
        let heightScale: Float = (variant == 1) ? 0.90 : ((variant == 2) ? 1.08 : 1.00)
        let widthScale: Float  = (variant == 1) ? 1.24 : ((variant == 2) ? 0.86 : 1.00)
        let leanX: Float       = (variant == 2) ? 0.34 : ((variant == 1) ? -0.10 : 0.0)
        let leanZ: Float       = (variant == 2) ? -0.18 : ((variant == 1) ? 0.08 : 0.0)

        // 1. Gently crooked, naturally tapered furrowed bark trunk
        let trunkRings: [(y: Float, r: Float, xOff: Float, zOff: Float)] = [
            (-0.6, 0.38 * widthScale,  0.00,  0.00),
            ( 0.7 * heightScale, 0.26 * widthScale,  0.03 + leanX * 0.12, -0.02 + leanZ * 0.12),
            ( 3.0 * heightScale, 0.19 * widthScale,  0.09 + leanX * 0.35,  0.04 + leanZ * 0.35),
            ( 5.8 * heightScale, 0.14 * widthScale,  0.04 + leanX * 0.62,  0.10 + leanZ * 0.62),
            ( 8.6 * heightScale, 0.09 * widthScale, -0.04 + leanX * 0.84,  0.06 + leanZ * 0.84),
            (11.0 * heightScale, 0.045, -0.02 + leanX * 0.96, -0.02 + leanZ * 0.96),
            (12.6 * heightScale, 0.014,  leanX,  leanZ)
        ]
        addTaperedTube(
            rings: trunkRings,
            sides: 8,
            materialID: barkMat,
            color: SIMD4<Float>(0.29, 0.20, 0.13, 1.0),
            into: &out
        )

        func trunkCenter(at y: Float) -> SIMD3<Float> {
            for i in 0..<(trunkRings.count - 1) {
                let a = trunkRings[i]
                let b = trunkRings[i + 1]
                if y <= b.y || i == trunkRings.count - 2 {
                    let frac = max(0, min(1, (y - a.y) / max(1e-4, b.y - a.y)))
                    return SIMD3<Float>(
                        a.xOff + (b.xOff - a.xOff) * frac,
                        y,
                        a.zOff + (b.zOff - a.zOff) * frac
                    )
                }
            }
            return SIMD3<Float>(0, y, 0)
        }

        // Helper: emits a curved 3-segment feathered needle bough (root -> q1 -> q2 -> tip) with natural sag,
        // twist/roll, and tented 3D volume so branches never look like flat horizontal plates!
        func addCurvedBough(
            p0: SIMD3<Float>,
            p1: SIMD3<Float>,
            p2: SIMD3<Float>,
            p3: SIMD3<Float>,
            perpBase: SIMD3<Float>,
            w0: Float, w1: Float, w2: Float, w3: Float,
            tentDrop: Float,
            rollRad: Float,
            heightNorm: Float,
            shade: Float
        ) {
            let up = SIMD3<Float>(0, 1, 0)
            let cr = cos(rollRad), sr = sin(rollRad)
            let side = simd_normalize(perpBase * cr + up * sr)
            let tentUp = simd_normalize(up * cr - perpBase * sr)

            let pts = [p0, p1, p2, p3]
            let widths = [w0, w1, w2, w3]
            let vCoords: [Float] = [0.04, 0.36, 0.72, 1.00]
            let tentFracs: [Float] = [0.45, 1.00, 0.85, 0.30]
            let aos: [Float] = [0.30, 0.62, 0.88, 1.04]
            let sways: [Float] = [0.10 * heightNorm, 0.36, 0.72, 1.00]
            let cols: [SIMD4<Float>] = [
                SIMD4<Float>(0.07 * shade, 0.20 * shade, 0.10 * shade, 1.0),
                SIMD4<Float>(0.11 * shade, 0.29 * shade, 0.13 * shade, 1.0),
                SIMD4<Float>(0.15 * shade, 0.37 * shade, 0.16 * shade, 1.0),
                SIMD4<Float>(0.21 * shade, 0.46 * shade, 0.19 * shade, 1.0)
            ]

            var vL: [RideVertex] = []
            var vC: [RideVertex] = []
            var vR: [RideVertex] = []
            vL.reserveCapacity(4); vC.reserveCapacity(4); vR.reserveCapacity(4)

            for i in 0..<4 {
                let prev = pts[max(0, i - 1)]
                let next = pts[min(3, i + 1)]
                let tang = simd_normalize(next - prev)
                let nCenter = simd_normalize(tentUp * 0.86 + tang * 0.24)
                let nLeft = simd_normalize(nCenter - side * 0.56)
                let nRight = simd_normalize(nCenter + side * 0.56)

                let drop = tentUp * (-tentDrop * tentFracs[i])
                let cPos = pts[i]
                let lPos = cPos - side * widths[i] + drop
                let rPos = cPos + side * widths[i] + drop

                let uvEdgeL: Float = (i == 3) ? 0.20 : 0.0
                let uvEdgeR: Float = (i == 3) ? 0.80 : 1.0
                let ex = SIMD4<Float>(needleMat, min(1.0, heightNorm + Float(i) * 0.025), aos[i], sways[i])

                vL.append(RideVertex(position: lPos, normal: nLeft,   color: cols[i], uv: SIMD2<Float>(uvEdgeL, vCoords[i]), extra: ex))
                vC.append(RideVertex(position: cPos, normal: nCenter, color: cols[i], uv: SIMD2<Float>(0.50,    vCoords[i]), extra: ex))
                vR.append(RideVertex(position: rPos, normal: nRight,  color: cols[i], uv: SIMD2<Float>(uvEdgeR, vCoords[i]), extra: ex))
            }

            for i in 0..<3 {
                out.append(vL[i]); out.append(vC[i]); out.append(vC[i + 1])
                out.append(vL[i]); out.append(vC[i + 1]); out.append(vL[i + 1])
                out.append(vC[i]); out.append(vR[i]); out.append(vR[i + 1])
                out.append(vC[i]); out.append(vR[i + 1]); out.append(vC[i + 1])
            }
        }

        // 2. A few weathered bare lower deadwood stubs peeking beneath the lowest sagging boughs
        for sIdx in 0..<3 {
            let sy: Float = 1.15 + Float(sIdx) * 0.42 + hash21(Float(sIdx) * 4.3, 1.9) * 0.25
            let sang = Float(sIdx) * 2.25 + 0.65
            let sdir = SIMD3<Float>(cos(sang), -0.36 - hash21(Float(sIdx), 7.7) * 0.25, sin(sang))
            let root = trunkCenter(at: sy)
            let tip = root + simd_normalize(sdir) * (0.95 + hash21(Float(sIdx) * 2.1, 9.3) * 0.65)
            addBranchSegment(from: root, to: tip, rStart: 0.048, rEnd: 0.015, sides: 5, materialID: barkMat, color: SIMD4<Float>(0.24, 0.17, 0.12, 1.0), into: &out)
        }

        // 3. Continuous, Disorderly Golden-Angle Branching (ZERO neat horizontal pagoda whorls!)
        //    84 irregular primary boughs + drooping secondary sub-fronds with varied heavy snow-sag J-curves!
        let branchCount = (variant == 1) ? 90 : ((variant == 2) ? 74 : 84)
        let yStart: Float = (variant == 1 ? 1.35 : (variant == 2 ? 2.45 : 1.65)) * heightScale
        let yEnd: Float = 12.10 * heightScale
        let goldenAngle: Float = 2.3999632

        for i in 0..<branchCount {
            let baseT = Float(i) / Float(branchCount - 1) // 0 bottom -> 1 top
            let h1 = hash21(Float(i) * 1.73 + seedOff, 11.3)
            let h2 = hash21(Float(i) * 3.19 + seedOff, 23.7)
            let h3 = hash21(Float(i) * 5.41 + seedOff, 37.1)
            let h4 = hash21(Float(i) * 7.87 + seedOff, 53.9)
            let h5 = hash21(Float(i) * 9.29 + seedOff, 71.3)

            // Occasional natural gap / wind-broken recess for authentic irregular wild-conifer character
            let gapProb: Float = (variant == 2) ? 0.16 : 0.09
            if h5 < gapProb && i > 4 && i < branchCount - 8 { continue }

            // Continuous irregular height along trunk (breaks up any horizontal layer bands completely!)
            let t = max(0.0, min(1.0, baseT + (h1 - 0.5) * 0.055))
            let yBase = yStart + t * (yEnd - yStart)

            // Golden-angle azimuth + strong chaotic jitter so branches cluster unevenly like real spruce
            let angle = Float(i) * goldenAngle + seedOff * 0.17 + (h2 - 0.5) * 0.78
            let horizDir = SIMD3<Float>(cos(angle), 0, sin(angle))
            let horizPerp = SIMD3<Float>(-sin(angle), 0, cos(angle))

            // Asymmetric organic crown envelope: wide irregular shaggy lower skirt tapering to jagged alpine spire
            let asymMod: Float = 1.0 + 0.22 * sin(angle + 0.8 + seedOff) + 0.16 * cos(angle * 2.0 - 1.3)
            let profile = pow(1.0 - t * (variant == 1 ? 0.84 : 0.89), variant == 1 ? 0.68 : 0.78)
            // Mix shorter inner filler branches (0.58x) with bold reaching character limbs (1.32x)!
            let lenChar: Float = (h3 > 0.84) ? (1.16 + h4 * 0.26) : (0.58 + h3 * 0.58)
            let bLen = (3.45 * profile + 0.36) * lenChar * asymMod * widthScale
            let bWid = (1.18 * profile + 0.30) * (0.76 + h4 * 0.44) * (0.85 + 0.15 * widthScale)

            // Natural disorderly sag! Lower & mid branches frequently sag steeply under snow/weight,
            // some curving sharply down into a spruce J-curve, others angling loosely out or gently up near the top!
            let heavySagWeight = pow(1.0 - t, 1.15)
            let sagStyle = hash21(Float(i) * 4.7, 19.3)
            let midSag: Float
            let tipSag: Float
            let tipCurlUp: Float
            if t < 0.78 {
                if sagStyle < 0.48 {
                    // Heavy sagging spruce/fir bough: bows noticeably downward then flares outward/slightly up at tip!
                    let sagMag = (1.15 + h1 * 1.25) * heavySagWeight + 0.22
                    midSag = sagMag * 0.78
                    tipSag = sagMag * 1.08
                    tipCurlUp = (0.12 + h5 * 0.22) * (0.5 + 0.5 * profile)
                } else if sagStyle < 0.82 {
                    // Moderate uneven droop
                    let sagMag = (0.55 + h2 * 0.85) * heavySagWeight + 0.12
                    midSag = sagMag * 0.46
                    tipSag = sagMag * 1.02
                    tipCurlUp = 0.04
                } else {
                    // Scraggly ascending/horizontal mid-crown branch (adds vertical disorder!)
                    midSag = -0.14 - h4 * 0.20
                    tipSag = (0.15 - h4 * 0.35) * heavySagWeight
                    tipCurlUp = 0.18
                }
            } else {
                // Upper spire shoots angle chaotically upward and outward
                midSag = -0.18 - h1 * 0.24
                tipSag = -0.26 - h3 * 0.34
                tipCurlUp = 0.12
            }

            // Slight sideways crooked bend & axial roll so limbs twist organically in 3D
            let sideSweep = (h5 - 0.5) * bLen * 0.26
            let rollRad = (h2 - 0.5) * 0.62

            let root = trunkCenter(at: yBase) + horizDir * 0.05
            let p1 = root + horizDir * (bLen * 0.34) + horizPerp * (sideSweep * 0.35) + SIMD3<Float>(0, -midSag * 0.52, 0)
            let p2 = root + horizDir * (bLen * 0.70) + horizPerp * (sideSweep * 0.80) + SIMD3<Float>(0, -midSag, 0)
            let p3 = root + horizDir * bLen + horizPerp * sideSweep + SIMD3<Float>(0, -tipSag + tipCurlUp, 0)

            // Visible woody branch stem underneath major lower/mid boughs for extra realism
            if bLen > 1.75 && t < 0.68 {
                addBranchSegment(
                    from: root + SIMD3<Float>(0, -0.05, 0),
                    to: p2 + SIMD3<Float>(0, -0.08, 0),
                    rStart: 0.042 * (0.6 + 0.5 * profile),
                    rEnd: 0.014,
                    sides: 5,
                    materialID: barkMat,
                    color: SIMD4<Float>(0.26, 0.18, 0.12, 1.0),
                    into: &out
                )
            }

            let shade = 0.74 + 0.28 * t + (h3 - 0.5) * 0.20
            addCurvedBough(
                p0: root, p1: p1, p2: p2, p3: p3,
                perpBase: horizPerp,
                w0: bWid * 0.36, w1: bWid * 0.62, w2: bWid * 0.56, w3: bWid * 0.22,
                tentDrop: 0.20 + 0.14 * profile,
                rollRad: rollRad,
                heightNorm: t,
                shade: shade
            )

            // Hanging secondary shaggy spruce sub-fronds drooping off larger lower/mid branches!
            // Breaks up horizontal silhouettes and creates that authentic drooping alpine spruce texture.
            if bLen > 1.45 && t < 0.76 && h4 > 0.32 {
                let subSide: Float = (h2 > 0.5) ? 1.0 : -1.0
                let subStart = (h1 > 0.5) ? p1 : simd_mix(p1, p2, SIMD3<Float>(repeating: 0.55))
                let subYaw = angle + subSide * (0.48 + h5 * 0.42)
                let sDir = SIMD3<Float>(cos(subYaw), 0, sin(subYaw))
                let sPerp = SIMD3<Float>(-sin(subYaw), 0, cos(subYaw))
                let sLen = bLen * (0.42 + h3 * 0.22)
                let sDrop = (0.55 + h1 * 0.65) * heavySagWeight + 0.18

                let sp1 = subStart + sDir * (sLen * 0.35) + SIMD3<Float>(0, -sDrop * 0.38, 0)
                let sp2 = subStart + sDir * (sLen * 0.72) + SIMD3<Float>(0, -sDrop * 0.85, 0)
                let sp3 = subStart + sDir * sLen + SIMD3<Float>(0, -sDrop, 0)
                let sWid = bWid * 0.58

                addCurvedBough(
                    p0: subStart, p1: sp1, p2: sp2, p3: sp3,
                    perpBase: sPerp,
                    w0: sWid * 0.34, w1: sWid * 0.56, w2: sWid * 0.48, w3: sWid * 0.18,
                    tentDrop: 0.16,
                    rollRad: subSide * (0.35 + h4 * 0.35),
                    heightNorm: t,
                    shade: shade * 0.92
                )
            }
        }

        // 4. Irregular wind-tufted alpine spruce leader crown (uneven vertical shoots, not a symmetric cone!)
        let crownCenter = trunkCenter(at: 11.7 * heightScale)
        for k in 0..<4 {
            let ang = Float(k) * 1.57 + hash21(Float(k) * 3.1, 5.7) * 0.55
            let side = SIMD3<Float>(cos(ang), 0, sin(ang))
            let n = simd_normalize(SIMD3<Float>(-sin(ang) * 0.35, 0.93, cos(ang) * 0.35))
            let hTop: Float = 1.35 + hash21(Float(k) * 7.3, 2.1) * 0.75
            let wBot: Float = 0.48 + hash21(Float(k) * 2.9, 8.3) * 0.26
            let leanOff = side * ((hash21(Float(k) * 5.1, 4.3) - 0.5) * 0.18)
            let bL = crownCenter + SIMD3<Float>(0, -0.35 + Float(k % 2) * 0.25, 0) - side * wBot
            let bR = crownCenter + SIMD3<Float>(0, -0.35 + Float(k % 2) * 0.25, 0) + side * wBot
            let tL = crownCenter + SIMD3<Float>(0, hTop, 0) + leanOff - side * 0.12
            let tR = crownCenter + SIMD3<Float>(0, hTop, 0) + leanOff + side * 0.12
            let cLo = SIMD4<Float>(0.14, 0.35, 0.15, 1.0)
            let cHi = SIMD4<Float>(0.22, 0.47, 0.20, 1.0)
            let eLo = SIMD4<Float>(needleMat, 0.92, 0.80, 0.80)
            let eHi = SIMD4<Float>(needleMat, 1.00, 1.02, 1.00)
            addSmoothQuad(bL, bR, tR, tL, n0: n, n1: n, n2: n, n3: n, c0: cLo, c1: cLo, c2: cHi, c3: cHi, uv0: SIMD2<Float>(0, 0.08), uv1: SIMD2<Float>(1, 0.08), uv2: SIMD2<Float>(0.85, 1.0), uv3: SIMD2<Float>(0.15, 1.0), e0: eLo, e1: eHi, into: &out)
        }

        return out
    }

    // MARK: - Archetype 2: Natural Multi-Leaf Broadleaf Oak / Maple (2 Distinct Crown Silhouettes)

    private static func buildBroadleafTreeMesh(variant: Int = 0) -> [RideVertex] {
        var out: [RideVertex] = []
        let barkMat = NatureMaterialID.barkDark.rawValue
        let leafMat = NatureMaterialID.broadleafFoliage.rawValue
        let tallMode = (variant == 1)
        let hMul: Float = tallMode ? 1.18 : 1.00
        let wMul: Float = tallMode ? 0.86 : 1.06
        let seedOff: Float = Float(variant) * 53.7

        // 1. Flared trunk up to primary fork
        let mainTrunk: [(y: Float, r: Float, xOff: Float, zOff: Float)] = [
            (-0.6, 0.48 * wMul,  0.00,  0.00),
            ( 0.4, 0.34 * wMul,  0.02, -0.02),
            ( 1.9 * hMul, 0.27 * wMul, tallMode ? -0.08 : 0.06, 0.02),
            ( 3.2 * hMul, 0.22 * wMul, tallMode ? -0.12 : 0.04, 0.04)
        ]
        addTaperedTube(rings: mainTrunk, sides: 8, materialID: barkMat, color: SIMD4<Float>(0.30, 0.22, 0.16, 1.0), into: &out)

        // 2. Five sturdy diverging primary & secondary limbs reaching into the crown
        let forkOrigin = SIMD3<Float>(tallMode ? -0.10 : 0.04, 2.95 * hMul, 0.04)
        let limbSpecs: [(end: SIMD3<Float>, r0: Float, r1: Float)] = [
            (SIMD3<Float>( 2.35 * wMul, 5.45 * hMul,  0.90 * wMul), 0.17, 0.055),
            (SIMD3<Float>(-2.15 * wMul, 5.60 * hMul,  1.15 * wMul), 0.16, 0.055),
            (SIMD3<Float>( 0.70 * wMul, 5.50 * hMul, -2.25 * wMul), 0.16, 0.055),
            (SIMD3<Float>(-1.40 * wMul, 5.95 * hMul, -1.75 * wMul), 0.15, 0.050),
            (SIMD3<Float>( 0.15 * wMul, 6.85 * hMul,  0.30 * wMul), 0.15, 0.045)
        ]
        for limb in limbSpecs {
            addBranchSegment(
                from: forkOrigin,
                to: limb.end,
                rStart: limb.r0,
                rEnd: limb.r1,
                sides: 6,
                materialID: barkMat,
                color: SIMD4<Float>(0.29, 0.21, 0.15, 1.0),
                into: &out
            )
        }

        let canopyCenter = SIMD3<Float>(0.0, 6.55 * hMul, 0.0)

        // 3. Layered crossed botanical multi-leaf spray cards with rich internal canopy self-shadowing
        let lobeAnchors: [(center: SIMD3<Float>, spread: Float, cardSize: Float, count: Int, tone: Float)] = [
            // Recessed inner crown leaf clusters (deeper shaded interior around the main limb forks)
            (SIMD3<Float>( 0.00, 6.15 * hMul,  0.00), 1.35 * wMul, 1.90, 8, 0.64),
            (SIMD3<Float>( 1.05 * wMul, 5.75 * hMul,  0.45 * wMul), 1.15 * wMul, 1.80, 5, 0.68),
            (SIMD3<Float>(-1.05 * wMul, 5.95 * hMul, -0.40 * wMul), 1.15 * wMul, 1.80, 5, 0.68),
            // Lower outer boughs
            (SIMD3<Float>( 2.45 * wMul, 5.10 * hMul,  0.95 * wMul), 1.35 * wMul, 1.85, 7, 0.84),
            (SIMD3<Float>(-2.35 * wMul, 5.20 * hMul,  1.15 * wMul), 1.35 * wMul, 1.85, 7, 0.82),
            (SIMD3<Float>( 0.70 * wMul, 5.05 * hMul, -2.35 * wMul), 1.35 * wMul, 1.85, 7, 0.80),
            (SIMD3<Float>(-1.50 * wMul, 5.30 * hMul, -1.90 * wMul), 1.30 * wMul, 1.80, 6, 0.83),
            (SIMD3<Float>( 0.25 * wMul, 5.10 * hMul,  2.30 * wMul), 1.30 * wMul, 1.80, 6, 0.85),
            // Mid crown body
            (SIMD3<Float>( 1.65 * wMul, 6.75 * hMul,  1.20 * wMul), 1.45 * wMul, 1.95, 7, 0.94),
            (SIMD3<Float>(-1.75 * wMul, 6.85 * hMul,  0.40 * wMul), 1.45 * wMul, 1.95, 7, 0.96),
            (SIMD3<Float>( 1.25 * wMul, 6.80 * hMul, -1.55 * wMul), 1.40 * wMul, 1.90, 6, 0.92),
            (SIMD3<Float>(-0.90 * wMul, 7.00 * hMul, -1.40 * wMul), 1.40 * wMul, 1.90, 6, 0.95),
            // Upper sunlit crown
            (SIMD3<Float>( 0.85 * wMul, 8.25 * hMul,  0.45 * wMul), 1.30 * wMul, 1.85, 5, 1.04),
            (SIMD3<Float>(-0.95 * wMul, 8.35 * hMul, -0.35 * wMul), 1.30 * wMul, 1.85, 5, 1.06),
            (SIMD3<Float>( 0.05 * wMul, 8.95 * hMul,  0.05 * wMul), 1.25 * wMul, 1.80, 5, 1.08)
        ]

        var cardSeed: Float = 1.0 + seedOff
        for lobe in lobeAnchors {
            for k in 0..<lobe.count {
                let h1 = hash21(cardSeed * 2.3 + Float(k) * 5.7, 13.1)
                let h2 = hash21(cardSeed * 4.1 + Float(k) * 8.9, 29.7)
                let h3 = hash21(cardSeed * 6.7 + Float(k) * 3.1, 47.3)

                let theta = h1 * .pi * 2.0
                let phi = (h2 - 0.42) * 1.45
                let offsetDir = SIMD3<Float>(cos(theta) * cos(phi), sin(phi), sin(theta) * cos(phi))
                let cardCenter = lobe.center + offsetDir * (lobe.spread * (0.35 + h3 * 0.65))

                let col = SIMD4<Float>(
                    0.18 * lobe.tone * (0.90 + h1 * 0.22),
                    0.41 * lobe.tone * (0.92 + h2 * 0.18),
                    0.13 * lobe.tone * (0.90 + h3 * 0.20),
                    1.0
                )
                addLeafSprayCrossCard(
                    center: cardCenter,
                    size: lobe.cardSize * (0.82 + h3 * 0.36),
                    canopyCenter: canopyCenter,
                    canopyHeightMin: 3.7 * hMul,
                    canopyHeightMax: 10.2 * hMul,
                    seed: cardSeed * 17.3 + Float(k) * 3.7,
                    materialID: leafMat,
                    color: col,
                    into: &out
                )
                cardSeed += 1.0
            }
        }

        return out
    }

    // MARK: - Archetype 3: Graceful Airy Silver Birch (2 Natural Forms + Tamed Botanical Foliage!)

    private static func buildBirchTreeMesh(variant: Int = 0) -> [RideVertex] {
        var out: [RideVertex] = []
        let barkMat = NatureMaterialID.barkBirch.rawValue
        let leafMat = NatureMaterialID.broadleafFoliage.rawValue
        let singleStem = (variant == 1)
        let seedOff: Float = Float(variant) * 71.9

        // Primary slender pale birch trunk (warmer natural silver-cream rather than stark chalk white)
        let mainTrunk: [(y: Float, r: Float, xOff: Float, zOff: Float)] = singleStem ? [
            (-0.5, 0.24,  0.00,  0.00),
            ( 1.4, 0.17, -0.06,  0.05),
            ( 3.6, 0.13, -0.18,  0.14),
            ( 6.0, 0.085, -0.10, 0.22),
            ( 8.6, 0.045,  0.04, 0.18)
        ] : [
            (-0.5, 0.22, 0.00, 0.00),
            ( 1.2, 0.16, 0.08, 0.03),
            ( 3.2, 0.13, 0.16, 0.07),
            ( 5.4, 0.09, 0.12, 0.11),
            ( 7.8, 0.05, 0.05, 0.08)
        ]
        addTaperedTube(rings: mainTrunk, sides: 7, materialID: barkMat, color: SIMD4<Float>(0.80, 0.77, 0.72, 1.0), into: &out)

        // Companion twin stem on variant 0; slender side fork on variant 1
        if !singleStem {
            let twinTrunk: [(y: Float, r: Float, xOff: Float, zOff: Float)] = [
                (-0.5, 0.16, -0.14, -0.08),
                ( 1.4, 0.11, -0.34, -0.16),
                ( 3.6, 0.085, -0.55, -0.22),
                ( 6.0, 0.045, -0.72, -0.26)
            ]
            addTaperedTube(rings: twinTrunk, sides: 6, materialID: barkMat, color: SIMD4<Float>(0.78, 0.75, 0.70, 1.0), into: &out)
        } else {
            addBranchSegment(from: SIMD3<Float>(-0.14, 3.2, 0.12), to: SIMD3<Float>(-1.45, 5.9, -0.55), rStart: 0.075, rEnd: 0.022, sides: 5, materialID: barkMat, color: SIMD4<Float>(0.77, 0.74, 0.69, 1.0), into: &out)
        }

        // Slender ascending silver birch limbs
        addBranchSegment(from: SIMD3<Float>(0.14, 3.8, 0.08), to: SIMD3<Float>(1.45, 6.2, 0.65), rStart: 0.065, rEnd: 0.022, sides: 5, materialID: barkMat, color: SIMD4<Float>(0.77, 0.74, 0.69, 1.0), into: &out)
        addBranchSegment(from: SIMD3<Float>(0.12, 4.4, 0.09), to: SIMD3<Float>(-0.95, 7.1, 1.15), rStart: 0.06, rEnd: 0.022, sides: 5, materialID: barkMat, color: SIMD4<Float>(0.77, 0.74, 0.69, 1.0), into: &out)
        addBranchSegment(from: SIMD3<Float>(0.10, 4.9, 0.10), to: SIMD3<Float>(0.55, 7.5, -1.25), rStart: 0.055, rEnd: 0.02, sides: 5, materialID: barkMat, color: SIMD4<Float>(0.77, 0.74, 0.69, 1.0), into: &out)

        let canopyCenter = SIMD3<Float>(0.0, singleStem ? 7.2 : 6.8, 0.0)
        let yShift: Float = singleStem ? 0.55 : 0.0
        // Airy multi-leaf birch crown with deeper interior core shading & natural botanical foliage tones!
        let birchLobes: [(center: SIMD3<Float>, spread: Float, cardSize: Float, count: Int, tone: Float)] = [
            (SIMD3<Float>( 0.05, 6.85 + yShift,  0.05), 1.05, 1.65, 7, 0.68),
            (SIMD3<Float>( 1.35, 5.85 + yShift,  0.65), 1.10, 1.65, 6, 0.84),
            (SIMD3<Float>(-1.25, 5.65 + yShift, -0.45), 1.10, 1.65, 6, 0.82),
            (SIMD3<Float>(-0.85, 6.85 + yShift,  1.05), 1.15, 1.70, 6, 0.90),
            (SIMD3<Float>( 0.60, 7.10 + yShift, -1.15), 1.15, 1.70, 6, 0.88),
            (SIMD3<Float>( 0.15, 7.65 + yShift,  0.15), 1.25, 1.75, 6, 0.94),
            (SIMD3<Float>(-0.70, 8.45 + yShift,  0.20), 1.05, 1.60, 5, 0.98),
            (SIMD3<Float>( 0.70, 8.55 + yShift,  0.35), 1.05, 1.60, 5, 1.00),
            (SIMD3<Float>( 0.10, 9.35 + yShift,  0.05), 1.00, 1.55, 5, 1.04)
        ]

        var seed: Float = 200.0 + seedOff
        for lobe in birchLobes {
            for k in 0..<lobe.count {
                let h1 = hash21(seed * 3.1 + Float(k) * 7.3, 19.3)
                let h2 = hash21(seed * 5.7 + Float(k) * 4.1, 31.7)
                let h3 = hash21(seed * 8.3 + Float(k) * 9.7, 53.1)

                let theta = h1 * .pi * 2.0
                let phi = (h2 - 0.40) * 1.45
                let offsetDir = SIMD3<Float>(cos(theta) * cos(phi), sin(phi), sin(theta) * cos(phi))
                let cardCenter = lobe.center + offsetDir * (lobe.spread * (0.32 + h3 * 0.68))

                // Natural sunlit mountain silver-birch olive-emerald foliage (no neon chartreuse glow!)
                let col = SIMD4<Float>(
                    0.23 * lobe.tone * (0.90 + h1 * 0.20),
                    0.44 * lobe.tone * (0.92 + h2 * 0.16),
                    0.14 * lobe.tone * (0.88 + h3 * 0.20),
                    1.0
                )
                addLeafSprayCrossCard(
                    center: cardCenter,
                    size: lobe.cardSize * (0.80 + h3 * 0.38),
                    canopyCenter: canopyCenter,
                    canopyHeightMin: 4.5 + yShift,
                    canopyHeightMax: 10.4 + yShift,
                    seed: seed * 11.7 + Float(k) * 5.1,
                    materialID: leafMat,
                    color: col,
                    into: &out
                )
                seed += 1.0
            }
        }

        return out
    }

    // MARK: - Archetype 4: Layered 16-Frond Pinnate Woodland Fern Rosette

    private static func buildFernShrubMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let fernMat = NatureMaterialID.fernShrub.rawValue

        // Two-tiered botanical rosette: 10 arching mature outer fronds + 6 upright young inner fronds
        let frondCount = 16
        for f in 0..<frondCount {
            let isInner = f >= 10
            let tierIdx = isInner ? (f - 10) : f
            let tierTotal = isInner ? 6 : 10
            let h1 = hash21(Float(f) * 3.1, 17.3)
            let h2 = hash21(Float(f) * 7.7, 29.1)
            let angle = (Float(tierIdx) / Float(tierTotal)) * .pi * 2.0 + (isInner ? 0.31 : 0.0) + (h1 - 0.5) * 0.28
            let dir = SIMD3<Float>(cos(angle), 0, sin(angle))
            let perp = SIMD3<Float>(-sin(angle), 0, cos(angle))

            let len: Float = isInner ? (0.48 + h2 * 0.28) : (0.90 + h2 * 0.52)
            let maxH: Float = isInner ? (0.44 + h1 * 0.26) : (0.42 + h1 * 0.34)
            let width: Float = isInner ? (0.19 + h2 * 0.08) : (0.29 + h2 * 0.12)

            let p0 = SIMD3<Float>(0, 0.0, 0) + dir * (isInner ? 0.02 : 0.05)
            let p1 = dir * (len * 0.32) + SIMD3<Float>(0, maxH * (isInner ? 0.68 : 0.78), 0)
            let p2 = dir * (len * 0.68) + SIMD3<Float>(0, maxH * (isInner ? 0.98 : 0.95), 0)
            let p3 = dir * len + SIMD3<Float>(0, maxH * (isInner ? 0.82 : 0.44), 0)

            let w0 = width * 0.36
            let w1 = width * 0.96
            let w2 = width * 0.66
            let w3 = width * 0.14

            let tone = (isInner ? 1.00 : 0.84) + h1 * 0.20
            let cRoot = SIMD4<Float>(0.08 * tone, 0.22 * tone, 0.07 * tone, 1.0)
            let cMid  = SIMD4<Float>(0.14 * tone, 0.38 * tone, 0.11 * tone, 1.0)
            let cTip  = SIMD4<Float>(0.24 * tone, 0.49 * tone, 0.15 * tone, 1.0)

            let nUp = simd_normalize(SIMD3<Float>(dir.x * 0.22, 0.96, dir.z * 0.22))
            let nL  = simd_normalize(nUp - perp * 0.32)
            let nR  = simd_normalize(nUp + perp * 0.32)

            let e0 = SIMD4<Float>(fernMat, 0.05, 0.38, 0.05)
            let e1 = SIMD4<Float>(fernMat, 0.42, 0.74, 0.38)
            let e2 = SIMD4<Float>(fernMat, 0.78, 0.94, 0.75)
            let e3 = SIMD4<Float>(fernMat, 1.00, 1.02, 1.00)

            let v0L = RideVertex(position: p0 - perp * w0, normal: nL, color: cRoot, uv: SIMD2<Float>(0, 0.02), extra: e0)
            let v0R = RideVertex(position: p0 + perp * w0, normal: nR, color: cRoot, uv: SIMD2<Float>(1, 0.02), extra: e0)
            let v1L = RideVertex(position: p1 - perp * w1 + SIMD3<Float>(0, -0.03, 0), normal: nL, color: cMid, uv: SIMD2<Float>(0, 0.35), extra: e1)
            let v1C = RideVertex(position: p1 + SIMD3<Float>(0, 0.03, 0), normal: nUp, color: cMid, uv: SIMD2<Float>(0.5, 0.35), extra: e1)
            let v1R = RideVertex(position: p1 + perp * w1 + SIMD3<Float>(0, -0.03, 0), normal: nR, color: cMid, uv: SIMD2<Float>(1, 0.35), extra: e1)
            let v2L = RideVertex(position: p2 - perp * w2 + SIMD3<Float>(0, -0.025, 0), normal: nL, color: cMid, uv: SIMD2<Float>(0, 0.72), extra: e2)
            let v2C = RideVertex(position: p2 + SIMD3<Float>(0, 0.02, 0), normal: nUp, color: cTip, uv: SIMD2<Float>(0.5, 0.72), extra: e2)
            let v2R = RideVertex(position: p2 + perp * w2 + SIMD3<Float>(0, -0.025, 0), normal: nR, color: cMid, uv: SIMD2<Float>(1, 0.72), extra: e2)
            let v3L = RideVertex(position: p3 - perp * w3, normal: nL, color: cTip, uv: SIMD2<Float>(0.35, 1.0), extra: e3)
            let v3R = RideVertex(position: p3 + perp * w3, normal: nR, color: cTip, uv: SIMD2<Float>(0.65, 1.0), extra: e3)

            out.append(v0L); out.append(v1C); out.append(v1L)
            out.append(v0L); out.append(v0R); out.append(v1C)
            out.append(v0R); out.append(v1R); out.append(v1C)

            out.append(v1L); out.append(v1C); out.append(v2C)
            out.append(v1L); out.append(v2C); out.append(v2L)
            out.append(v1C); out.append(v1R); out.append(v2R)
            out.append(v1C); out.append(v2R); out.append(v2C)

            out.append(v2L); out.append(v2C); out.append(v3L)
            out.append(v2C); out.append(v3R); out.append(v3L)
            out.append(v2C); out.append(v2R); out.append(v3R)
        }

        return out
    }

    // MARK: - Archetype 5: Fine, Dense Multi-Tuft Wild Meadow Grass (62 Fine Blades + 8 Seed-Head Culms)

    private static func buildGrassClumpMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let grassMat = NatureMaterialID.grassBlade.rawValue

        // 6 organically overlapping tussock centers inside a compact ~1.05m radius patch
        let tuftCenters: [SIMD3<Float>] = [
            SIMD3<Float>( 0.00, 0,  0.00),
            SIMD3<Float>( 0.62, 0,  0.22),
            SIMD3<Float>(-0.58, 0,  0.34),
            SIMD3<Float>( 0.24, 0, -0.64),
            SIMD3<Float>(-0.46, 0, -0.52),
            SIMD3<Float>( 0.72, 0, -0.38)
        ]

        // 1. 36 fine under-turf & fescue blades (1.7..2.8 cm wide, 0.14..0.34 m tall, 3 tris each)
        for b in 0..<36 {
            let h1 = hash21(Float(b) * 2.13, 3.71)
            let h2 = hash21(Float(b) * 4.97, 8.23)
            let h3 = hash21(Float(b) * 7.61, 14.37)
            let h4 = hash21(Float(b) * 11.29, 22.13)

            let tc = tuftCenters[b % tuftCenters.count]
            let rLocal = sqrt(h1) * 0.42
            let aLocal = h2 * .pi * 2.0
            let origin = tc + SIMD3<Float>(cos(aLocal) * rLocal, 0, sin(aLocal) * rLocal)

            // Radiate gently outward from the tuft hub with organic jitter
            let radDir = simd_length_squared(origin - tc) > 1e-4 ? simd_normalize(origin - tc) : SIMD3<Float>(cos(aLocal), 0, sin(aLocal))
            let leanAngle = atan2(radDir.z, radDir.x) + (h3 - 0.5) * 1.45
            let leanDir = SIMD3<Float>(cos(leanAngle), 0, sin(leanAngle))
            let sideDir = SIMD3<Float>(-sin(leanAngle), 0, cos(leanAngle))

            let height: Float = 0.14 + h4 * 0.20
            let baseW: Float = 0.017 + h2 * 0.011
            let bend: Float = height * (0.32 + h1 * 0.42)

            let p0 = origin
            let p1 = origin + leanDir * (bend * 0.36) + SIMD3<Float>(0, height * 0.58, 0)
            let p2 = origin + leanDir * bend + SIMD3<Float>(0, height, 0)

            let w0 = baseW * 0.5
            let w1 = baseW * 0.28

            // Mix lush meadow green, cool blue-green fescue, and ~15% warm sun-cured dry straw blades
            let isDry = (b % 7 == 0)
            let warmMix = isDry ? 1.0 : (h3 * 0.42)
            let cRoot = isDry
                ? SIMD4<Float>(0.24, 0.22, 0.11, 1.0)
                : SIMD4<Float>(0.10 + warmMix * 0.05, 0.24, 0.08, 1.0)
            let cMid = isDry
                ? SIMD4<Float>(0.42, 0.38, 0.18, 1.0)
                : SIMD4<Float>(0.19 + warmMix * 0.13, 0.44 + warmMix * 0.04, 0.12 + (1.0 - warmMix) * 0.03, 1.0)
            let cTip = isDry
                ? SIMD4<Float>(0.56, 0.48, 0.24, 1.0)
                : SIMD4<Float>(0.34 + warmMix * 0.20, 0.58 + warmMix * 0.05, 0.15, 1.0)

            let n0 = simd_normalize(SIMD3<Float>(leanDir.x * 0.24, 0.96, leanDir.z * 0.24))
            let n1 = simd_normalize(SIMD3<Float>(leanDir.x * 0.46, 0.88, leanDir.z * 0.46))

            let e0 = SIMD4<Float>(grassMat, 0.00, h4, 0.0)
            let e1 = SIMD4<Float>(grassMat, 0.58, h4, 0.0)
            let e2 = SIMD4<Float>(grassMat, 1.00, h4, 0.0)

            let v0L = RideVertex(position: p0 - sideDir * w0, normal: n0, color: cRoot, uv: SIMD2<Float>(0, 0), extra: e0)
            let v0R = RideVertex(position: p0 + sideDir * w0, normal: n0, color: cRoot, uv: SIMD2<Float>(1, 0), extra: e0)
            let v1L = RideVertex(position: p1 - sideDir * w1, normal: n0, color: cMid, uv: SIMD2<Float>(0, 0.58), extra: e1)
            let v1R = RideVertex(position: p1 + sideDir * w1, normal: n0, color: cMid, uv: SIMD2<Float>(1, 0.58), extra: e1)
            let v2  = RideVertex(position: p2, normal: n1, color: cTip, uv: SIMD2<Float>(0.5, 1.0), extra: e2)

            out.append(v0L); out.append(v0R); out.append(v1R)
            out.append(v0L); out.append(v1R); out.append(v1L)
            out.append(v1L); out.append(v1R); out.append(v2)
        }

        // 2. 26 gracefully arching mid & tall meadow fescue/timothy blades (2.1..3.5 cm wide, 0.34..0.60 m tall, 5 tris each)
        for b in 0..<26 {
            let h1 = hash21(Float(b) * 3.17 + 41.0, 5.71)
            let h2 = hash21(Float(b) * 6.43 + 41.0, 11.13)
            let h3 = hash21(Float(b) * 9.19 + 41.0, 17.97)
            let h4 = hash21(Float(b) * 13.7 + 41.0, 27.3)

            let tc = tuftCenters[b % tuftCenters.count]
            let rLocal = sqrt(h1) * 0.46
            let aLocal = h2 * .pi * 2.0
            let origin = tc + SIMD3<Float>(cos(aLocal) * rLocal, 0, sin(aLocal) * rLocal)

            let leanAngle = h3 * .pi * 2.0
            let leanDir = SIMD3<Float>(cos(leanAngle), 0, sin(leanAngle))
            let sideDir = SIMD3<Float>(-sin(leanAngle), 0, cos(leanAngle))

            let height: Float = 0.34 + h4 * 0.26
            let baseW: Float = 0.021 + h2 * 0.014
            let bend: Float = height * (0.34 + h1 * 0.44)

            let p0 = origin
            let p1 = origin + leanDir * (bend * 0.24) + SIMD3<Float>(0, height * 0.44, 0)
            let p2 = origin + leanDir * (bend * 0.64) + SIMD3<Float>(0, height * 0.82, 0)
            let p3 = origin + leanDir * bend + SIMD3<Float>(0, height * 0.96, 0)

            let w0 = baseW * 0.50
            let w1 = baseW * 0.36
            let w2 = baseW * 0.16

            let isDry = (b % 8 == 3)
            let warmMix = isDry ? 1.0 : (h3 * 0.50)
            let cRoot = isDry
                ? SIMD4<Float>(0.22, 0.21, 0.11, 1.0)
                : SIMD4<Float>(0.11 + warmMix * 0.04, 0.26, 0.08, 1.0)
            let cMid = isDry
                ? SIMD4<Float>(0.44, 0.40, 0.19, 1.0)
                : SIMD4<Float>(0.21 + warmMix * 0.14, 0.47 + warmMix * 0.05, 0.12, 1.0)
            let cTip = isDry
                ? SIMD4<Float>(0.62, 0.54, 0.26, 1.0)
                : SIMD4<Float>(0.38 + warmMix * 0.22, 0.61 + warmMix * 0.06, 0.16, 1.0)

            let n0 = simd_normalize(SIMD3<Float>(leanDir.x * 0.22, 0.97, leanDir.z * 0.22))
            let n1 = simd_normalize(SIMD3<Float>(leanDir.x * 0.45, 0.89, leanDir.z * 0.45))

            let e0 = SIMD4<Float>(grassMat, 0.00, h4, 0.0)
            let e1 = SIMD4<Float>(grassMat, 0.44, h4, 0.0)
            let e2 = SIMD4<Float>(grassMat, 0.82, h4, 0.0)
            let e3 = SIMD4<Float>(grassMat, 1.00, h4, 0.0)

            let v0L = RideVertex(position: p0 - sideDir * w0, normal: n0, color: cRoot, uv: SIMD2<Float>(0, 0), extra: e0)
            let v0R = RideVertex(position: p0 + sideDir * w0, normal: n0, color: cRoot, uv: SIMD2<Float>(1, 0), extra: e0)
            let v1L = RideVertex(position: p1 - sideDir * w1, normal: n0, color: cMid, uv: SIMD2<Float>(0, 0.44), extra: e1)
            let v1R = RideVertex(position: p1 + sideDir * w1, normal: n0, color: cMid, uv: SIMD2<Float>(1, 0.44), extra: e1)
            let v2L = RideVertex(position: p2 - sideDir * w2, normal: n1, color: cMid, uv: SIMD2<Float>(0, 0.82), extra: e2)
            let v2R = RideVertex(position: p2 + sideDir * w2, normal: n1, color: cMid, uv: SIMD2<Float>(1, 0.82), extra: e2)
            let v3  = RideVertex(position: p3, normal: n1, color: cTip, uv: SIMD2<Float>(0.5, 1.0), extra: e3)

            out.append(v0L); out.append(v0R); out.append(v1R)
            out.append(v0L); out.append(v1R); out.append(v1L)
            out.append(v1L); out.append(v1R); out.append(v2R)
            out.append(v1L); out.append(v2R); out.append(v2L)
            out.append(v2L); out.append(v2R); out.append(v3)
        }

        // 3. 8 slender nodding meadow grass seed-head culms (golden-tan oat/timothy panicle plumes!)
        for cIdx in 0..<8 {
            let h1 = hash21(Float(cIdx) * 4.71 + 91.0, 6.31)
            let h2 = hash21(Float(cIdx) * 8.13 + 91.0, 14.9)
            let h3 = hash21(Float(cIdx) * 11.7 + 91.0, 23.7)

            let tc = tuftCenters[cIdx % tuftCenters.count]
            let aLocal = h1 * .pi * 2.0
            let rLocal = 0.08 + h2 * 0.34
            let origin = tc + SIMD3<Float>(cos(aLocal) * rLocal, 0, sin(aLocal) * rLocal)

            let leanAngle = h3 * .pi * 2.0
            let leanDir = SIMD3<Float>(cos(leanAngle), 0, sin(leanAngle))
            let sideDir = SIMD3<Float>(-sin(leanAngle), 0, cos(leanAngle))

            let stemH: Float = 0.46 + h2 * 0.24
            let leanDist: Float = stemH * (0.28 + h1 * 0.24)
            let pBase = origin
            let pNeck = origin + leanDir * (leanDist * 0.68) + SIMD3<Float>(0, stemH * 0.84, 0)
            let pMid  = origin + leanDir * (leanDist * 0.90) + SIMD3<Float>(0, stemH * 0.96, 0)
            let pTip  = origin + leanDir * (leanDist * 1.12) + SIMD3<Float>(0, stemH * 0.99, 0)

            let stalkW: Float = 0.0065
            let stalkCol0 = SIMD4<Float>(0.24, 0.36, 0.13, 1.0)
            let stalkCol1 = SIMD4<Float>(0.48, 0.48, 0.22, 1.0)
            let plumeCol0 = SIMD4<Float>(0.68, 0.58, 0.30, 1.0)
            let plumeCol1 = SIMD4<Float>(0.84, 0.74, 0.44, 1.0)
            let nStem = simd_normalize(SIMD3<Float>(leanDir.x * 0.25, 0.96, leanDir.z * 0.25))

            // Slender stalk quad
            let es0 = SIMD4<Float>(grassMat, 0.0, h3, 0.0)
            let es1 = SIMD4<Float>(grassMat, 0.82, h3, 0.0)
            let s0L = RideVertex(position: pBase - sideDir * stalkW, normal: nStem, color: stalkCol0, uv: SIMD2<Float>(0, 0), extra: es0)
            let s0R = RideVertex(position: pBase + sideDir * stalkW, normal: nStem, color: stalkCol0, uv: SIMD2<Float>(1, 0), extra: es0)
            let s1L = RideVertex(position: pNeck - sideDir * (stalkW * 0.7), normal: nStem, color: stalkCol1, uv: SIMD2<Float>(0, 0.82), extra: es1)
            let s1R = RideVertex(position: pNeck + sideDir * (stalkW * 0.7), normal: nStem, color: stalkCol1, uv: SIMD2<Float>(1, 0.82), extra: es1)
            out.append(s0L); out.append(s0R); out.append(s1R)
            out.append(s0L); out.append(s1R); out.append(s1L)

            // Crossed feathered seed-head plume (extra.w = 2.0 -> warm translucent golden-straw seed head in shader!)
            let plumeW: Float = 0.022 + h1 * 0.010
            let ep0 = SIMD4<Float>(grassMat, 0.84, h3, 2.0)
            let ep1 = SIMD4<Float>(grassMat, 0.94, h3, 2.0)
            let ep2 = SIMD4<Float>(grassMat, 1.00, h3, 2.0)
            for plane in 0..<2 {
                let axis = plane == 0 ? sideDir : simd_normalize(leanDir * 0.7 + sideDir * 0.7)
                let vN = RideVertex(position: pNeck, normal: nStem, color: plumeCol0, uv: SIMD2<Float>(0.5, 0.0), extra: ep0)
                let vML = RideVertex(position: pMid - axis * plumeW, normal: nStem, color: plumeCol1, uv: SIMD2<Float>(0.0, 0.55), extra: ep1)
                let vMR = RideVertex(position: pMid + axis * plumeW, normal: nStem, color: plumeCol1, uv: SIMD2<Float>(1.0, 0.55), extra: ep1)
                let vT = RideVertex(position: pTip, normal: nStem, color: plumeCol1, uv: SIMD2<Float>(0.5, 1.0), extra: ep2)
                out.append(vN); out.append(vML); out.append(vMR)
                out.append(vML); out.append(vT); out.append(vMR)
            }
        }

        // 4. Preserve delicate small meadow wildflower blossoms (buttercup gold & meadow daisy white)
        let flowerColors: [SIMD4<Float>] = [
            SIMD4<Float>(0.98, 0.84, 0.22, 1.0),
            SIMD4<Float>(0.98, 0.97, 0.92, 1.0)
        ]
        for f in 0..<2 {
            let fx: Float = f == 0 ? 0.52 : -0.60
            let fz: Float = f == 0 ? -0.38 : 0.48
            let fh: Float = f == 0 ? 0.44 : 0.39
            let center = SIMD3<Float>(fx, fh, fz)
            let fCol = flowerColors[f]
            let fExtra = SIMD4<Float>(grassMat, 0.92, Float(f), 1.0)
            let r: Float = 0.068
            let nUp = SIMD3<Float>(0, 1, 0)
            for k in 0..<2 {
                let rot = Float(k) * (.pi / 3.0)
                let pA = center + SIMD3<Float>(cos(rot) * r, 0.015, sin(rot) * r)
                let pB = center + SIMD3<Float>(cos(rot + 2.094) * r, 0.015, sin(rot + 2.094) * r)
                let pC = center + SIMD3<Float>(cos(rot + 4.188) * r, 0.015, sin(rot + 4.188) * r)
                out.append(RideVertex(position: pA, normal: nUp, color: fCol, uv: SIMD2<Float>(0.5, 1.0), extra: fExtra))
                out.append(RideVertex(position: pB, normal: nUp, color: fCol, uv: SIMD2<Float>(0.5, 1.0), extra: fExtra))
                out.append(RideVertex(position: pC, normal: nUp, color: fCol, uv: SIMD2<Float>(0.5, 1.0), extra: fExtra))
            }
        }

        return out
    }

    // MARK: - Archetype 8: Multi-Stemmed Woody Alpine & Woodland Shrub (Dwarf Juniper / Bilberry / Alpenrose)

    private static func buildWoodyShrubMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let barkMat = NatureMaterialID.barkDark.rawValue
        let shrubMat = NatureMaterialID.shrubFoliage.rawValue
        let barkCol = SIMD4<Float>(0.24, 0.17, 0.12, 1.0)
        let canopyCenter = SIMD3<Float>(0, 0.34, 0)

        // 1. 7 gnarled radiating woody stems with forked twigs (extra.w = 2.0 -> dissolves at shrub distance!)
        let stemCount = 7
        var tipPositions: [SIMD3<Float>] = []
        tipPositions.reserveCapacity(stemCount * 3)

        for i in 0..<stemCount {
            let h1 = hash21(Float(i) * 3.7, 11.3)
            let h2 = hash21(Float(i) * 7.1, 23.9)
            let h3 = hash21(Float(i) * 11.3, 37.1)
            let ang = (Float(i) / Float(stemCount)) * .pi * 2.0 + (h1 - 0.5) * 0.42
            let dir = SIMD3<Float>(cos(ang), 0, sin(ang))
            let perp = SIMD3<Float>(-sin(ang), 0, cos(ang))

            let base = dir * (0.04 + h2 * 0.08) + SIMD3<Float>(0, -0.08, 0)
            let midReach: Float = 0.24 + h1 * 0.22
            let midH: Float = 0.26 + h3 * 0.20
            let mid = dir * midReach + perp * ((h2 - 0.5) * 0.12) + SIMD3<Float>(0, midH, 0)

            let endReach: Float = midReach + 0.24 + h2 * 0.26
            let endH: Float = midH + 0.20 + h1 * 0.28
            let end = dir * endReach + perp * ((h3 - 0.5) * 0.18) + SIMD3<Float>(0, endH, 0)

            addBranchSegment(from: base, to: mid, rStart: 0.026, rEnd: 0.016, sides: 4, materialID: barkMat, color: barkCol, flagW: 2.0, into: &out)
            addBranchSegment(from: mid, to: end, rStart: 0.016, rEnd: 0.008, sides: 4, materialID: barkMat, color: barkCol, flagW: 2.0, into: &out)

            // Secondary lateral fork off mid-stem
            let forkSide: Float = (i % 2 == 0) ? 1.0 : -1.0
            let forkEnd = mid + dir * (0.14 + h3 * 0.16) + perp * (forkSide * (0.18 + h1 * 0.14)) + SIMD3<Float>(0, 0.14 + h2 * 0.18, 0)
            addBranchSegment(from: mid, to: forkEnd, rStart: 0.013, rEnd: 0.007, sides: 4, materialID: barkMat, color: barkCol, flagW: 2.0, into: &out)

            tipPositions.append(end)
            tipPositions.append(forkEnd)
            tipPositions.append(mid + SIMD3<Float>(0, 0.10, 0))
        }

        // 2. 22 dense fine-leaf shrub twig sprays distributed organically around branch tips & crown dome
        for (idx, tip) in tipPositions.enumerated() {
            let h1 = hash21(Float(idx) * 5.3, 43.1)
            let h2 = hash21(Float(idx) * 9.7, 19.7)
            let size: Float = (idx % 3 == 2) ? (0.44 + h1 * 0.16) : (0.50 + h1 * 0.20)
            let col = SIMD4<Float>(0.17 + h2 * 0.07, 0.36 + h1 * 0.10, 0.14 + (1.0 - h2) * 0.04, 1.0)
            addLeafSprayCrossCard(
                center: tip + SIMD3<Float>((h1 - 0.5) * 0.08, 0.04, (h2 - 0.5) * 0.08),
                size: size,
                canopyCenter: canopyCenter,
                canopyHeightMin: 0.04,
                canopyHeightMax: 0.96,
                canopyRadius: 0.92,
                seed: 210.0 + Float(idx) * 7.9,
                materialID: shrubMat,
                color: col,
                into: &out
            )
        }
        // Central crown cap cluster so the top of the shrub never looks hollow
        addLeafSprayCrossCard(
            center: SIMD3<Float>(0.02, 0.68, -0.03),
            size: 0.60,
            canopyCenter: canopyCenter,
            canopyHeightMin: 0.04,
            canopyHeightMax: 0.96,
            canopyRadius: 0.92,
            seed: 407.3,
            materialID: shrubMat,
            color: SIMD4<Float>(0.21, 0.42, 0.16, 1.0),
            into: &out
        )

        return out
    }

    // MARK: - Archetype 9: Spreading Low Ground Cover (Alpine Heath / Creeping Juniper Cushion & Sedge Tussock)

    private static func buildLowGroundCoverMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let coverMat = NatureMaterialID.groundCover.rawValue
        let grassMat = NatureMaterialID.grassBlade.rawValue
        let cushionCenter = SIMD3<Float>(0, 0.08, 0)

        // 1. 9 low spreading feathery heath / creeping juniper / thyme fans hugging the slope
        for i in 0..<9 {
            let h1 = hash21(Float(i) * 4.3, 13.7)
            let h2 = hash21(Float(i) * 8.9, 27.1)
            let isCenter = (i == 0)
            let ang = isCenter ? (h1 * .pi * 2.0) : ((Float(i - 1) / 8.0) * .pi * 2.0 + (h1 - 0.5) * 0.36)
            let dir = SIMD3<Float>(cos(ang), 0, sin(ang))
            let perp = SIMD3<Float>(-sin(ang), 0, cos(ang))

            let reach: Float = isCenter ? 0.06 : (0.28 + h2 * 0.34)
            let hBase: Float = isCenter ? 0.18 : (0.10 + h1 * 0.12)
            let cPos = dir * reach + SIMD3<Float>(0, hBase, 0)
            let fanW: Float = 0.46 + h2 * 0.24
            let fanL: Float = 0.50 + h1 * 0.26

            let ao = isCenter ? 0.95 : (0.64 + 0.36 * h1)
            let hNorm = min(1.0, (hBase + 0.14) / 0.44)
            let col = SIMD4<Float>(0.20 + h1 * 0.08, 0.36 + h2 * 0.08, 0.16 + (1.0 - h1) * 0.04, 1.0)
            let shadeN = simd_normalize((cPos - cushionCenter) * 0.45 + SIMD3<Float>(0, 0.92, 0))

            // Primary low-pitched spreading fan (tilted 20..38 deg above ground so it reads lush from grazing chase camera!)
            let tiltUp = simd_normalize(dir * 0.82 + SIMD3<Float>(0, 0.56 + h1 * 0.22, 0))
            let p00 = cPos - perp * (fanW * 0.5) - tiltUp * (fanL * 0.35)
            let p10 = cPos + perp * (fanW * 0.5) - tiltUp * (fanL * 0.35)
            let p11 = cPos + perp * (fanW * 0.5) + tiltUp * (fanL * 0.65)
            let p01 = cPos - perp * (fanW * 0.5) + tiltUp * (fanL * 0.65)

            let e0 = SIMD4<Float>(coverMat, max(0.05, hNorm * 0.35), ao * 0.78, 1.0)
            let e1 = SIMD4<Float>(coverMat, hNorm, ao, 1.0)
            out.append(RideVertex(position: p00, normal: shadeN, color: col, uv: SIMD2<Float>(0, 0), extra: e0))
            out.append(RideVertex(position: p10, normal: shadeN, color: col, uv: SIMD2<Float>(1, 0), extra: e0))
            out.append(RideVertex(position: p11, normal: shadeN, color: col, uv: SIMD2<Float>(1, 1), extra: e1))
            out.append(RideVertex(position: p00, normal: shadeN, color: col, uv: SIMD2<Float>(0, 0), extra: e0))
            out.append(RideVertex(position: p11, normal: shadeN, color: col, uv: SIMD2<Float>(1, 1), extra: e1))
            out.append(RideVertex(position: p01, normal: shadeN, color: col, uv: SIMD2<Float>(0, 1), extra: e1))

            // Crossed steeper upright sprig card so the cushion has crisp 3D depth from side/front views
            let upAxis = simd_normalize(dir * 0.30 + SIMD3<Float>(0, 0.95, 0))
            let crossW = fanW * 0.44
            let crossH = fanL * 0.62
            let q00 = cPos - dir * crossW - SIMD3<Float>(0, 0.06, 0)
            let q10 = cPos + dir * crossW - SIMD3<Float>(0, 0.06, 0)
            let q11 = cPos + dir * crossW + upAxis * crossH
            let q01 = cPos - dir * crossW + upAxis * crossH
            out.append(RideVertex(position: q00, normal: shadeN, color: col, uv: SIMD2<Float>(0, 0), extra: e0))
            out.append(RideVertex(position: q10, normal: shadeN, color: col, uv: SIMD2<Float>(1, 0), extra: e0))
            out.append(RideVertex(position: q11, normal: shadeN, color: col, uv: SIMD2<Float>(1, 1), extra: e1))
            out.append(RideVertex(position: q00, normal: shadeN, color: col, uv: SIMD2<Float>(0, 0), extra: e0))
            out.append(RideVertex(position: q11, normal: shadeN, color: col, uv: SIMD2<Float>(1, 1), extra: e1))
            out.append(RideVertex(position: q01, normal: shadeN, color: col, uv: SIMD2<Float>(0, 1), extra: e1))
        }

        // 2. 20 fine radiating alpine sedge / bunchgrass blades poking organically through the heath cushion
        for b in 0..<20 {
            let h1 = hash21(Float(b) * 3.11 + 61.0, 9.7)
            let h2 = hash21(Float(b) * 6.73 + 61.0, 19.3)
            let h3 = hash21(Float(b) * 11.17 + 61.0, 31.1)

            let ang = (Float(b) / 20.0) * .pi * 2.0 + (h1 - 0.5) * 0.38
            let rOrigin = 0.06 + sqrt(h2) * 0.42
            let origin = SIMD3<Float>(cos(ang) * rOrigin, -0.02, sin(ang) * rOrigin)
            let leanDir = SIMD3<Float>(cos(ang + (h3 - 0.5) * 0.5), 0, sin(ang + (h3 - 0.5) * 0.5))
            let sideDir = SIMD3<Float>(-leanDir.z, 0, leanDir.x)

            let height: Float = 0.24 + h3 * 0.24
            let baseW: Float = 0.018 + h1 * 0.010
            let bend: Float = height * (0.40 + h2 * 0.35)

            let p0 = origin
            let p1 = origin + leanDir * (bend * 0.38) + SIMD3<Float>(0, height * 0.60, 0)
            let p2 = origin + leanDir * bend + SIMD3<Float>(0, height, 0)
            let w0 = baseW * 0.5
            let w1 = baseW * 0.26

            let isStraw = (b % 4 == 0)
            let cRoot = isStraw ? SIMD4<Float>(0.24, 0.22, 0.12, 1.0) : SIMD4<Float>(0.13, 0.26, 0.10, 1.0)
            let cMid  = isStraw ? SIMD4<Float>(0.44, 0.39, 0.19, 1.0) : SIMD4<Float>(0.24, 0.44, 0.15, 1.0)
            let cTip  = isStraw ? SIMD4<Float>(0.62, 0.53, 0.26, 1.0) : SIMD4<Float>(0.42, 0.56, 0.19, 1.0)

            let n0 = simd_normalize(SIMD3<Float>(leanDir.x * 0.28, 0.95, leanDir.z * 0.28))
            let n1 = simd_normalize(SIMD3<Float>(leanDir.x * 0.48, 0.87, leanDir.z * 0.48))
            let e0 = SIMD4<Float>(grassMat, 0.00, h3, 0.0)
            let e1 = SIMD4<Float>(grassMat, 0.60, h3, 0.0)
            let e2 = SIMD4<Float>(grassMat, 1.00, h3, 0.0)

            let v0L = RideVertex(position: p0 - sideDir * w0, normal: n0, color: cRoot, uv: SIMD2<Float>(0, 0), extra: e0)
            let v0R = RideVertex(position: p0 + sideDir * w0, normal: n0, color: cRoot, uv: SIMD2<Float>(1, 0), extra: e0)
            let v1L = RideVertex(position: p1 - sideDir * w1, normal: n0, color: cMid, uv: SIMD2<Float>(0, 0.60), extra: e1)
            let v1R = RideVertex(position: p1 + sideDir * w1, normal: n0, color: cMid, uv: SIMD2<Float>(1, 0.60), extra: e1)
            let v2  = RideVertex(position: p2, normal: n1, color: cTip, uv: SIMD2<Float>(0.5, 1.0), extra: e2)

            out.append(v0L); out.append(v0R); out.append(v1R)
            out.append(v0L); out.append(v1R); out.append(v1L)
            out.append(v1L); out.append(v1R); out.append(v2)
        }

        return out
    }

    // MARK: - Archetype 10: Water-Worn Alpine Granite River Boulder Cluster (Main Boulder + 2 Nestled Cobbles)

    private static func buildRiverBoulderClusterMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let boulderMat = NatureMaterialID.riverBoulder.rawValue

        func appendSculptedRock(
            center: SIMD3<Float>,
            radii: SIMD3<Float>,
            seed: Float,
            subdivisions: Int,
            baseColor: SIMD4<Float>
        ) {
            let px = SIMD3<Float>( 1,  0,  0), nx = SIMD3<Float>(-1,  0,  0)
            let py = SIMD3<Float>( 0,  1,  0), ny = SIMD3<Float>( 0, -1,  0)
            let pz = SIMD3<Float>( 0,  0,  1), nz = SIMD3<Float>( 0,  0, -1)
            var tris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
                (py, pz, px), (py, px, nz), (py, nz, nx), (py, nx, pz),
                (ny, px, pz), (ny, nz, px), (ny, nx, nz), (ny, pz, nx)
            ]
            for _ in 0..<subdivisions {
                var next: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = []
                next.reserveCapacity(tris.count * 4)
                for (a, b, c) in tris {
                    let ab = simd_normalize(a + b)
                    let bc = simd_normalize(b + c)
                    let ca = simd_normalize(c + a)
                    next.append((a, ab, ca))
                    next.append((ab, b, bc))
                    next.append((ca, bc, c))
                    next.append((ab, bc, ca))
                }
                tris = next
            }

            func displace(_ u: SIMD3<Float>) -> SIMD3<Float> {
                // Organic fractured-yet-water-worn granite facets (asymmetric planes + rounded river-tumbled shoulders)
                let f1 = sin(u.x * 3.1 + seed) * cos(u.z * 2.7 - seed * 0.7) * 0.16
                let f2 = sin(u.y * 4.3 + u.x * 2.4 + seed * 1.9) * 0.10
                let f3 = cos(u.z * 5.7 - u.y * 3.9 + seed * 2.3) * 0.065
                // Gently flatten underside so boulders seat solidly in cobble bars & streambeds
                let flatBottom: Float = u.y < -0.15 ? (1.0 - (-u.y - 0.15) * 0.36) : 1.0
                let rScale = max(0.68, 1.0 + f1 + f2 + f3)
                return center + SIMD3<Float>(u.x * radii.x * rScale, u.y * radii.y * rScale * flatBottom, u.z * radii.z * rScale)
            }

            let minY = center.y - radii.y * 0.82
            let spanY = max(0.15, radii.y * 1.85)

            for (a, b, c) in tris {
                let pa = displace(a)
                let pb = displace(b)
                let pc = displace(c)
                let faceN = simd_normalize(simd_cross(pb - pa, pc - pa))
                // Blend faceted rock plane normal (62%) with smooth spherical normal (38%) for crisp natural granite!
                let na = simd_normalize(faceN * 0.62 + a * 0.38)
                let nb = simd_normalize(faceN * 0.62 + b * 0.38)
                let nc = simd_normalize(faceN * 0.62 + c * 0.38)

                for (p, n, u) in [(pa, na, a), (pb, nb, b), (pc, nc, c)] {
                    let hNorm = max(0.0, min(1.0, (p.y - minY) / spanY))
                    let ao = max(0.36, min(1.05, 0.42 + 0.56 * hNorm + 0.12 * max(0.0, n.y)))
                    let uv = SIMD2<Float>(atan2(u.z, u.x) * 0.318 + 0.5, hNorm)
                    let ex = SIMD4<Float>(boulderMat, hNorm, ao, 0.0)
                    out.append(RideVertex(position: p, normal: n, color: baseColor, uv: uv, extra: ex))
                }
            }
        }

        // Primary water-worn granite river boulder (~1.6m wide x 0.95m tall at scale 1.0)
        appendSculptedRock(
            center: SIMD3<Float>(0.0, 0.30, 0.0),
            radii: SIMD3<Float>(0.84, 0.54, 0.70),
            seed: 1.7,
            subdivisions: 2,
            baseColor: SIMD4<Float>(0.46, 0.46, 0.44, 1.0)
        )
        // Two smaller companion river cobbles nestled organically against the main boulder's flanks
        appendSculptedRock(
            center: SIMD3<Float>(0.76, 0.14, 0.38),
            radii: SIMD3<Float>(0.42, 0.28, 0.36),
            seed: 5.3,
            subdivisions: 1,
            baseColor: SIMD4<Float>(0.40, 0.41, 0.40, 1.0)
        )
        appendSculptedRock(
            center: SIMD3<Float>(-0.68, 0.12, -0.44),
            radii: SIMD3<Float>(0.36, 0.24, 0.32),
            seed: 9.1,
            subdivisions: 1,
            baseColor: SIMD4<Float>(0.50, 0.49, 0.46, 1.0)
        )

        return out
    }

    // MARK: - Archetype 6: Tall Alpine Lupine Cluster (Palmate Leaf Rosettes & Spiraling Violet Flower Spires!)

    private static func buildLupineClusterMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let mat = NatureMaterialID.lupine.rawValue
        let stemCol = SIMD4<Float>(0.18, 0.38, 0.14, 1.0)
        let leafDark = SIMD4<Float>(0.14, 0.34, 0.13, 1.0)
        let leafTip  = SIMD4<Float>(0.24, 0.48, 0.18, 1.0)

        // 1. Basal rosette of signature palmate lupine leaves (5 starbursts x 7 radiating leaflets!)
        for rIdx in 0..<5 {
            let angBase = Float(rIdx) / 5.0 * .pi * 2.0 + 0.35
            let rad = 0.14 + hash21(Float(rIdx) * 3.1, 7.9) * 0.24
            let center = SIMD3<Float>(cos(angBase) * rad, 0.16 + hash21(Float(rIdx), 11.3) * 0.12, sin(angBase) * rad)

            // Short petiole stalk from ground up to palmate hub
            let root = SIMD3<Float>(center.x * 0.45, 0.0, center.z * 0.45)
            let sideAxis = simd_normalize(SIMD3<Float>(-center.z, 0.0, center.x + 0.001))
            let sw: Float = 0.014
            let nStem = SIMD3<Float>(0, 1, 0)
            let e0 = SIMD4<Float>(mat, 0.0, 0.7, 0.0)
            let e1 = SIMD4<Float>(mat, 0.22, 0.85, 0.0)
            out.append(RideVertex(position: root - sideAxis * sw, normal: nStem, color: stemCol, uv: SIMD2<Float>(0, 0), extra: e0))
            out.append(RideVertex(position: root + sideAxis * sw, normal: nStem, color: stemCol, uv: SIMD2<Float>(1, 0), extra: e0))
            out.append(RideVertex(position: center + sideAxis * (sw * 0.7), normal: nStem, color: stemCol, uv: SIMD2<Float>(1, 1), extra: e1))
            out.append(RideVertex(position: root - sideAxis * sw, normal: nStem, color: stemCol, uv: SIMD2<Float>(0, 0), extra: e0))
            out.append(RideVertex(position: center + sideAxis * (sw * 0.7), normal: nStem, color: stemCol, uv: SIMD2<Float>(1, 1), extra: e1))
            out.append(RideVertex(position: center - sideAxis * (sw * 0.7), normal: nStem, color: stemCol, uv: SIMD2<Float>(0, 1), extra: e1))

            // 7 slender radiating palmate leaflets fanning out from hub
            let leaflets = 7
            for l in 0..<leaflets {
                let la = Float(l) / Float(leaflets) * .pi * 2.0 + angBase * 0.4
                let dir = SIMD3<Float>(cos(la), 0.0, sin(la))
                let perp = SIMD3<Float>(-dir.z, 0.0, dir.x)
                let len: Float = 0.16 + hash21(Float(rIdx * 7 + l), 4.7) * 0.06
                let w: Float = 0.028
                let pMid = center + dir * (len * 0.56) + SIMD3<Float>(0, 0.025, 0)
                let pTip = center + dir * len + SIMD3<Float>(0, -0.022, 0)
                let norm = simd_normalize(SIMD3<Float>(dir.x * 0.22, 0.96, dir.z * 0.22))
                let eHub = SIMD4<Float>(mat, 0.18, 0.78, 0.0)
                let eMid = SIMD4<Float>(mat, 0.24, 0.92, 0.0)
                let eTip = SIMD4<Float>(mat, 0.26, 1.00, 0.0)
                let vHub = RideVertex(position: center, normal: norm, color: leafDark, uv: SIMD2<Float>(0.5, 0), extra: eHub)
                let vL   = RideVertex(position: pMid - perp * w, normal: norm, color: leafDark, uv: SIMD2<Float>(0, 0.6), extra: eMid)
                let vR   = RideVertex(position: pMid + perp * w, normal: norm, color: leafTip, uv: SIMD2<Float>(1, 0.6), extra: eMid)
                let vTip = RideVertex(position: pTip, normal: norm, color: leafTip, uv: SIMD2<Float>(0.5, 1), extra: eTip)
                out.append(vHub); out.append(vL); out.append(vTip)
                out.append(vHub); out.append(vTip); out.append(vR)
            }
        }

        // 2. Six tall, lush upright Lupine flower spires (tapered spiraling racemes of pea-blossom florets!)
        let spireSpecs: [(x: Float, z: Float, h: Float, leanX: Float, leanZ: Float, seed: Float)] = [
            ( 0.00,  0.00, 1.16,  0.03, -0.02, 1.1),
            ( 0.22,  0.14, 0.98,  0.10,  0.07, 2.3),
            (-0.24,  0.12, 1.04, -0.11,  0.05, 3.7),
            ( 0.16, -0.22, 0.88,  0.08, -0.11, 5.1),
            (-0.18, -0.20, 0.92, -0.09, -0.10, 6.7),
            ( 0.04,  0.28, 0.76,  0.02,  0.13, 8.3)
        ]

        let colDeepIndigo = SIMD4<Float>(0.26, 0.18, 0.68, 1.0)
        let colRoyalViolet = SIMD4<Float>(0.44, 0.28, 0.84, 1.0)
        let colSoftKeel   = SIMD4<Float>(0.78, 0.72, 0.96, 1.0)

        for sp in spireSpecs {
            let base = SIMD3<Float>(sp.x, 0.0, sp.z)
            let top  = SIMD3<Float>(sp.x + sp.leanX, sp.h, sp.z + sp.leanZ)
            let axis = simd_normalize(top - base)
            let refSide = simd_normalize(simd_cross(axis, SIMD3<Float>(0, 0, 1)))
            let refFwd  = simd_normalize(simd_cross(refSide, axis))

            // Crossed slender upright flower stem
            for plane in 0..<2 {
                let sDir = plane == 0 ? refSide : refFwd
                let sNorm = plane == 0 ? refFwd : refSide
                let r0: Float = 0.017
                let r1: Float = 0.006
                let eB = SIMD4<Float>(mat, 0.0, 0.72, 0.0)
                let eT = SIMD4<Float>(mat, 0.95, 0.95, 0.0)
                let p0L = base - sDir * r0, p0R = base + sDir * r0
                let p1L = top  - sDir * r1, p1R = top  + sDir * r1
                out.append(RideVertex(position: p0L, normal: sNorm, color: stemCol, uv: SIMD2<Float>(0, 0), extra: eB))
                out.append(RideVertex(position: p0R, normal: sNorm, color: stemCol, uv: SIMD2<Float>(1, 0), extra: eB))
                out.append(RideVertex(position: p1R, normal: sNorm, color: stemCol, uv: SIMD2<Float>(1, 1), extra: eT))
                out.append(RideVertex(position: p0L, normal: sNorm, color: stemCol, uv: SIMD2<Float>(0, 0), extra: eB))
                out.append(RideVertex(position: p1R, normal: sNorm, color: stemCol, uv: SIMD2<Float>(1, 1), extra: eT))
                out.append(RideVertex(position: p1L, normal: sNorm, color: stemCol, uv: SIMD2<Float>(0, 1), extra: eT))
            }

            // 10 dense spiraling tiers of 3D lupine florets covering the upper 62% of the spire!
            let tiers = 10
            let bloomStart: Float = 0.36
            let bloomEnd: Float = 0.99
            for ti in 0..<tiers {
                let grad = Float(ti) / Float(tiers - 1) // 0 = lowest open florets, 1 = tight apex buds
                let tH = bloomStart + grad * (bloomEnd - bloomStart)
                let tierCenter = base + (top - base) * tH
                // Classic lupine conical-lanceolate taper: broadest at lower-mid spire, tapering to pointed tip
                let env = sin(min(1.0, (grad + 0.14) * 0.88) * .pi) * 0.55 + (1.0 - grad) * 0.55
                let petalLen: Float = 0.026 + env * 0.068
                let petalW: Float   = 0.015 + env * 0.036
                let floretsInTier = grad > 0.80 ? 3 : 5

                for fi in 0..<floretsInTier {
                    let phi = (Float(fi) / Float(floretsInTier)) * .pi * 2.0 + Float(ti) * 2.39996 + sp.seed
                    let radDir = refSide * cos(phi) + refFwd * sin(phi)
                    let tanDir = -refSide * sin(phi) + refFwd * cos(phi)
                    let upTilt: Float = 0.24 + grad * 0.52
                    let outDir = simd_normalize(radDir + axis * upTilt)
                    let norm = simd_normalize(radDir * 0.72 + axis * 0.68)

                    // Rich natural color gradient: creamy lavender inner keel lower down -> vivid royal violet -> deep indigo apex buds
                    let isLightAccent = ((ti + fi) % 3 == 0) && grad < 0.72
                    let baseFCol: SIMD4<Float>
                    if grad > 0.76 {
                        baseFCol = colDeepIndigo
                    } else if isLightAccent {
                        baseFCol = colSoftKeel
                    } else {
                        baseFCol = colRoyalViolet
                    }

                    let pBase = tierCenter + radDir * 0.008
                    let pMid  = pBase + outDir * (petalLen * 0.55)
                    let pTip  = pBase + outDir * petalLen + axis * (petalLen * 0.12)

                    let ePetal = SIMD4<Float>(mat, tH, grad, 1.0) // flagW = 1.0 => lupine flower petal!
                    let vB = RideVertex(position: pBase, normal: norm, color: colDeepIndigo, uv: SIMD2<Float>(0.5, 0), extra: ePetal)
                    let vL = RideVertex(position: pMid - tanDir * petalW, normal: norm, color: baseFCol, uv: SIMD2<Float>(0, 0.55), extra: ePetal)
                    let vR = RideVertex(position: pMid + tanDir * petalW, normal: norm, color: baseFCol, uv: SIMD2<Float>(1, 0.55), extra: ePetal)
                    let vT = RideVertex(position: pTip, normal: norm, color: baseFCol, uv: SIMD2<Float>(0.5, 1), extra: ePetal)

                    out.append(vB); out.append(vL); out.append(vT)
                    out.append(vB); out.append(vT); out.append(vR)
                }
            }
        }
        return out
    }

    // MARK: - Archetype 7: Mixed Alpine Wildflower Bouquet Patch (Paintbrush, Arnica, Daisies, Gentians & Asters!)

    private static func buildWildflowerPatchMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let mat = NatureMaterialID.wildflower.rawValue
        let stemDark = SIMD4<Float>(0.15, 0.36, 0.12, 1.0)
        let stemTip  = SIMD4<Float>(0.24, 0.48, 0.15, 1.0)
        let centerGold = SIMD4<Float>(0.96, 0.76, 0.14, 1.0)
        let petalWhite = SIMD4<Float>(0.98, 0.98, 0.96, 1.0)

        // 16 curved slender stems + 16 colorful 3D multi-petal blossoms across a ~1.35m natural bouquet!
        let blossomCount = 16
        for i in 0..<blossomCount {
            let fi = Float(i)
            let ang = fi * 2.399963 + 0.25 // golden-angle phyllotaxis across the patch
            let rDist = sqrt((fi + 0.5) / Float(blossomCount)) * 0.66
            let bx = cos(ang) * rDist
            let bz = sin(ang) * rDist
            let h = 0.34 + hash21(fi * 3.7, 9.1) * 0.44
            let leanAmt = 0.06 + hash21(fi * 5.3, 2.7) * 0.16
            let leanDir = SIMD3<Float>(cos(ang + 0.4), 0, sin(ang + 0.4))

            let p0 = SIMD3<Float>(bx, 0.0, bz)
            let pMid = SIMD3<Float>(bx, h * 0.52, bz) + leanDir * (leanAmt * 0.45)
            let pTop = SIMD3<Float>(bx, h, bz) + leanDir * leanAmt

            // Curved green flower stalk (2 segments)
            let side = SIMD3<Float>(-leanDir.z, 0, leanDir.x)
            let sw0: Float = 0.015, sw1: Float = 0.010, sw2: Float = 0.007
            let nS = simd_normalize(SIMD3<Float>(leanDir.x * 0.3, 0.95, leanDir.z * 0.3))
            let e0 = SIMD4<Float>(mat, 0.0, 0.72, 0.0)
            let e1 = SIMD4<Float>(mat, 0.52, 0.85, 0.0)
            let e2 = SIMD4<Float>(mat, 0.95, 0.95, 0.0)
            out.append(RideVertex(position: p0 - side * sw0, normal: nS, color: stemDark, uv: SIMD2<Float>(0, 0), extra: e0))
            out.append(RideVertex(position: p0 + side * sw0, normal: nS, color: stemDark, uv: SIMD2<Float>(1, 0), extra: e0))
            out.append(RideVertex(position: pMid + side * sw1, normal: nS, color: stemTip, uv: SIMD2<Float>(1, 0.5), extra: e1))
            out.append(RideVertex(position: p0 - side * sw0, normal: nS, color: stemDark, uv: SIMD2<Float>(0, 0), extra: e0))
            out.append(RideVertex(position: pMid + side * sw1, normal: nS, color: stemTip, uv: SIMD2<Float>(1, 0.5), extra: e1))
            out.append(RideVertex(position: pMid - side * sw1, normal: nS, color: stemTip, uv: SIMD2<Float>(0, 0.5), extra: e1))

            out.append(RideVertex(position: pMid - side * sw1, normal: nS, color: stemTip, uv: SIMD2<Float>(0, 0.5), extra: e1))
            out.append(RideVertex(position: pMid + side * sw1, normal: nS, color: stemTip, uv: SIMD2<Float>(1, 0.5), extra: e1))
            out.append(RideVertex(position: pTop + side * sw2, normal: nS, color: stemTip, uv: SIMD2<Float>(1, 1.0), extra: e2))
            out.append(RideVertex(position: pMid - side * sw1, normal: nS, color: stemTip, uv: SIMD2<Float>(0, 0.5), extra: e1))
            out.append(RideVertex(position: pTop + side * sw2, normal: nS, color: stemTip, uv: SIMD2<Float>(1, 1.0), extra: e2))
            out.append(RideVertex(position: pTop - side * sw2, normal: nS, color: stemTip, uv: SIMD2<Float>(0, 1.0), extra: e2))

            // Add 1 basal meadow leaf blade next to every second stem
            if i % 2 == 0 {
                let lDir = SIMD3<Float>(cos(ang + 1.2), 0, sin(ang + 1.2))
                let lPerp = SIMD3<Float>(-lDir.z, 0, lDir.x)
                let lMid = p0 + lDir * 0.12 + SIMD3<Float>(0, 0.14, 0)
                let lTip = p0 + lDir * 0.25 + SIMD3<Float>(0, 0.11, 0)
                let eLeaf = SIMD4<Float>(mat, 0.22, 0.86, 0.0)
                out.append(RideVertex(position: p0, normal: nS, color: stemDark, uv: SIMD2<Float>(0.5, 0), extra: e0))
                out.append(RideVertex(position: lMid - lPerp * 0.026, normal: nS, color: stemTip, uv: SIMD2<Float>(0, 0.5), extra: eLeaf))
                out.append(RideVertex(position: lTip, normal: nS, color: stemTip, uv: SIMD2<Float>(0.5, 1), extra: eLeaf))
                out.append(RideVertex(position: p0, normal: nS, color: stemDark, uv: SIMD2<Float>(0.5, 0), extra: e0))
                out.append(RideVertex(position: lTip, normal: nS, color: stemTip, uv: SIMD2<Float>(0.5, 1), extra: eLeaf))
                out.append(RideVertex(position: lMid + lPerp * 0.026, normal: nS, color: stemTip, uv: SIMD2<Float>(1, 0.5), extra: eLeaf))
            }

            // Role encoded in extra.z: 0.0 = primary patch bloom, 0.5 = companion bloom, 1.0 = bright white accent
            let role: Float = (i % 5 == 0) ? 1.0 : ((i % 3 == 0) ? 0.5 : 0.0)
            let flowerNormal = simd_normalize(SIMD3<Float>(leanDir.x * 0.32, 0.94, leanDir.z * 0.32))
            let fRight = simd_normalize(simd_cross(flowerNormal, SIMD3<Float>(0, 0, 1)))
            let fFwd   = simd_normalize(simd_cross(fRight, flowerNormal))

            if i % 4 == 3 {
                // Tufted vertical Paintbrush / Alpine Clover flower head (3 stacked bract whorls!)
                let eBract = SIMD4<Float>(mat, 0.96, role, 1.0)
                for tier in 0..<3 {
                    let tf = Float(tier) / 2.0
                    let tc = pTop - flowerNormal * ((1.0 - tf) * 0.11)
                    let bLen: Float = 0.070 - tf * 0.020
                    let bW: Float   = 0.032 - tf * 0.008
                    for k in 0..<4 {
                        let pa = Float(k) * (.pi * 0.5) + Float(tier) * 0.78 + fi
                        let pDir = fRight * cos(pa) + fFwd * sin(pa)
                        let pSide = -fRight * sin(pa) + fFwd * cos(pa)
                        let tipDir = simd_normalize(pDir * 0.65 + flowerNormal * 0.75)
                        let pM = tc + tipDir * (bLen * 0.55)
                        let pE = tc + tipDir * bLen
                        let pn = simd_normalize(pDir * 0.5 + flowerNormal * 0.85)
                        out.append(RideVertex(position: tc, normal: pn, color: petalWhite, uv: SIMD2<Float>(0.5, 0), extra: eBract))
                        out.append(RideVertex(position: pM - pSide * bW, normal: pn, color: petalWhite, uv: SIMD2<Float>(0, 0.6), extra: eBract))
                        out.append(RideVertex(position: pE, normal: pn, color: petalWhite, uv: SIMD2<Float>(0.5, 1), extra: eBract))
                        out.append(RideVertex(position: tc, normal: pn, color: petalWhite, uv: SIMD2<Float>(0.5, 0), extra: eBract))
                        out.append(RideVertex(position: pE, normal: pn, color: petalWhite, uv: SIMD2<Float>(0.5, 1), extra: eBract))
                        out.append(RideVertex(position: pM + pSide * bW, normal: pn, color: petalWhite, uv: SIMD2<Float>(1, 0.6), extra: eBract))
                    }
                }
            } else {
                // Cupped 5-petal mountain daisy / buttercup / arnica / gentian blossom + golden pollen center!
                let petalLen: Float = 0.080 + hash21(fi * 7.1, 3.3) * 0.042
                let petalW: Float   = petalLen * 0.42
                let ePetal = SIMD4<Float>(mat, 0.96, role, 1.0)
                for p in 0..<5 {
                    let pa = Float(p) / 5.0 * .pi * 2.0 + fi * 0.7
                    let pDir = fRight * cos(pa) + fFwd * sin(pa)
                    let pSide = -fRight * sin(pa) + fFwd * cos(pa)
                    let pBase = pTop + pDir * 0.010
                    let pMid  = pTop + pDir * (petalLen * 0.58) + flowerNormal * (petalLen * 0.16)
                    let pEnd  = pTop + pDir * petalLen + flowerNormal * (petalLen * 0.24)
                    let pn = simd_normalize(flowerNormal * 0.84 + pDir * 0.26)
                    out.append(RideVertex(position: pBase, normal: pn, color: petalWhite, uv: SIMD2<Float>(0.5, 0), extra: ePetal))
                    out.append(RideVertex(position: pMid - pSide * petalW, normal: pn, color: petalWhite, uv: SIMD2<Float>(0, 0.6), extra: ePetal))
                    out.append(RideVertex(position: pEnd, normal: pn, color: petalWhite, uv: SIMD2<Float>(0.5, 1), extra: ePetal))
                    out.append(RideVertex(position: pBase, normal: pn, color: petalWhite, uv: SIMD2<Float>(0.5, 0), extra: ePetal))
                    out.append(RideVertex(position: pEnd, normal: pn, color: petalWhite, uv: SIMD2<Float>(0.5, 1), extra: ePetal))
                    out.append(RideVertex(position: pMid + pSide * petalW, normal: pn, color: petalWhite, uv: SIMD2<Float>(1, 0.6), extra: ePetal))
                }
                // Warm golden pollen center disk (flagW = 2.0)
                let cr: Float = petalLen * 0.30
                let eCenter = SIMD4<Float>(mat, 0.96, role, 2.0)
                let cTop = pTop + flowerNormal * 0.024
                for k in 0..<5 {
                    let a0 = Float(k) / 5.0 * .pi * 2.0
                    let a1 = Float(k + 1) / 5.0 * .pi * 2.0
                    let q0 = pTop + (fRight * cos(a0) + fFwd * sin(a0)) * cr + flowerNormal * 0.010
                    let q1 = pTop + (fRight * cos(a1) + fFwd * sin(a1)) * cr + flowerNormal * 0.010
                    out.append(RideVertex(position: q0, normal: flowerNormal, color: centerGold, uv: SIMD2<Float>(0, 0), extra: eCenter))
                    out.append(RideVertex(position: q1, normal: flowerNormal, color: centerGold, uv: SIMD2<Float>(1, 0), extra: eCenter))
                    out.append(RideVertex(position: cTop, normal: flowerNormal, color: centerGold, uv: SIMD2<Float>(0.5, 1), extra: eCenter))
                }
            }
        }
        return out
    }

    // MARK: - Sweeping Natural Wildflower & Lupine Meadow Patch Placement (Shared Across Worlds!)

    public static func populateWildflowerAndLupinePatches(
        course: Course,
        isAlpine: Bool,
        evaluate: (_ sample: CourseSample, _ side: Float, _ lat: Float) -> (position: SIMD3<Float>, relH: Float, isBlocked: Bool, slope: Float, nearBridge: Bool),
        lupines: inout [NatureInstance],
        wildflowers: inout [NatureInstance]
    ) {
        let totalDist = course.totalDistance
        guard totalDist > 12 else { return }

        // Place natural sweeping floral drifts along both sides of the pass every ~15..22m!
        var d: Double = 8.0
        var patchSeed: Float = isAlpine ? 31.0 : 97.0
        while d < totalDist - 8.0 {
            for side: Float in [-1, 1] {
                let hExist = hash21(patchSeed * 1.7, side * 13.3)
                if hExist < 0.24 { continue } // natural gaps so patches read as true organic drifts!

                let hType  = hash21(patchSeed * 2.9, side * 23.7)
                let hLat   = hash21(patchSeed * 4.3, side * 37.1)
                let hSpan  = hash21(patchSeed * 6.1, side * 41.9)
                let hHue   = hash21(patchSeed * 7.9, side * 53.3)

                // ~48% bold Lupine drifts (royal violet/indigo/lavender spires), ~52% vibrant Mixed Wildflower drifts!
                let isLupineDrift = hType < 0.48
                let centerLat: Float = 6.2 + pow(hLat, 1.15) * (isAlpine ? 22.0 : 18.0)
                let alongRadius: Float = 4.2 + hSpan * 7.2
                let acrossRadius: Float = 2.0 + hash21(patchSeed * 8.7, side * 19.1) * 4.6
                let patchHue: Float = (hHue - 0.5) * 2.0 // cohesive color theme per patch!
                let clumpCount = isLupineDrift ? (11 + Int(hSpan * 11.0)) : (11 + Int(hSpan * 10.0))

                for k in 0..<clumpCount {
                    let fk = Float(k)
                    let ha = hash21(patchSeed * 11.3 + fk * 3.7, side * 17.9)
                    let hr = hash21(patchSeed * 13.1 + fk * 5.9, side * 29.3)
                    let hs = hash21(patchSeed * 17.3 + fk * 7.1, side * 43.7)

                    // Concentrated organic elliptical cluster (denser heart, feathering gently at edges)
                    let angle = ha * .pi * 2.0
                    let r = pow(hr, 0.62)
                    let dOff = Double(cos(angle) * r * alongRadius)
                    let lat = max(5.25, centerLat + sin(angle) * r * acrossRadius)
                    let sampleDist = max(2.0, min(totalDist - 2.0, d + dOff))
                    let s = course.sample(atDistance: sampleDist)

                    let res = evaluate(s, side, lat)
                    if res.isBlocked || res.slope > 0.44 || res.relH > (isAlpine ? 23.0 : 21.0) { continue }
                    if res.nearBridge && lat < 7.8 { continue }

                    let edgeTaper: Float = 1.0 - r * 0.24
                    let vergeTaper: Float = lat < 6.4 ? 0.80 : 1.0
                    let localHue = max(-1.0, min(1.0, patchHue + (hs - 0.5) * 0.32))
                    let yaw = hash21(patchSeed + fk * 9.3, 61.7) * .pi * 2.0
                    let phase = ha * 6.28318

                    // Mix ~20% companion blooms inside each drift so lupine patches have golden arnica accents
                    // and wildflower patches occasionally sprout tall lupine spires!
                    let spawnLupine = isLupineDrift ? (k % 5 != 4) : (k % 6 == 0)
                    if spawnLupine {
                        let scale = (0.82 + hs * 0.52) * edgeTaper * vergeTaper
                        lupines.append(NatureInstance(
                            position: res.position + SIMD3<Float>(0, -0.05 - res.slope * 0.10, 0),
                            scale: scale,
                            yaw: yaw,
                            hueShift: localHue,
                            swayPhase: phase,
                            courseDistance: Float(sampleDist)
                        ))
                    } else {
                        let scale = (0.86 + hs * 0.50) * edgeTaper * vergeTaper
                        wildflowers.append(NatureInstance(
                            position: res.position + SIMD3<Float>(0, -0.05 - res.slope * 0.10, 0),
                            scale: scale,
                            yaw: yaw,
                            hueShift: localHue,
                            swayPhase: phase,
                            courseDistance: Float(sampleDist)
                        ))
                    }
                }
            }
            d += 15.5 + Double(hash21(patchSeed * 3.3, 5.1)) * 7.5
            patchSeed += 1.0
        }

        lupines.sort { $0.params.w < $1.params.w }
        wildflowers.sort { $0.params.w < $1.params.w }
    }

    // MARK: - Organic Geometry Building Blocks

    /// Crossed 3D slightly arched leaf-spray card pair (2 intersecting quads at ~72°),
    /// designed to be carved into crisp multi-leaf clusters via alpha-to-coverage in `natureFragment`.
    private static func addLeafSprayCrossCard(
        center: SIMD3<Float>,
        size: Float,
        canopyCenter: SIMD3<Float>,
        canopyHeightMin: Float,
        canopyHeightMax: Float,
        canopyRadius: Float = 3.6,
        seed: Float,
        materialID: Float,
        color: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let fromCanopy = center - canopyCenter
        let canopyNorm = simd_length_squared(fromCanopy) > 1e-5 ? simd_normalize(fromCanopy) : SIMD3<Float>(0, 1, 0)
        let hNorm = max(0, min(1, (center.y - canopyHeightMin) / max(0.5, canopyHeightMax - canopyHeightMin)))
        let radialDist = min(1.0, simd_length(fromCanopy) / max(0.25, canopyRadius))
        // Crown AO: rich shaded interior & underside (floored at 0.42 so looking up into canopy stays lush green, never black)
        let ao = max(0.42, min(1.08, 0.40 + 0.40 * hNorm + 0.30 * radialDist))
        let half = size * 0.5

        let yawBase = hash21(seed, 3.1) * .pi * 2.0
        let pitchBase = (hash21(seed, 9.7) - 0.42) * 0.85

        // Two crossed angled cards per cluster so the foliage reads full and volumetric from all angles!
        for plane in 0..<2 {
            let yaw = yawBase + Float(plane) * 1.25
            let pitch = pitchBase + (plane == 0 ? 0.25 : -0.35)

            let right = SIMD3<Float>(cos(yaw), sin(pitch) * 0.38, sin(yaw))
            let rNorm = simd_normalize(right)
            let upRaw = SIMD3<Float>(-sin(yaw) * sin(pitch), cos(pitch), cos(yaw) * sin(pitch))
            let uNorm = simd_normalize(upRaw)
            let faceNorm = simd_normalize(simd_cross(rNorm, uNorm))

            // Blend spherical canopy normal (72%) + subtle local card normal (28%) for cohesive volumetric tree shading!
            let shadeNorm = simd_normalize(canopyNorm * 0.72 + (faceNorm.y < 0 ? -faceNorm : faceNorm) * 0.28)

            let p00 = center - rNorm * half - uNorm * half
            let p10 = center + rNorm * half - uNorm * half
            let p11 = center + rNorm * half + uNorm * half
            let p01 = center - rNorm * half + uNorm * half

            // extra.w = 1.0 flags alpha-tested multi-leaf cluster card in natureFragment!
            let e = SIMD4<Float>(materialID, hNorm, ao, 1.0)
            let v00 = RideVertex(position: p00, normal: shadeNorm, color: color, uv: SIMD2<Float>(0, 0), extra: e)
            let v10 = RideVertex(position: p10, normal: shadeNorm, color: color, uv: SIMD2<Float>(1, 0), extra: e)
            let v11 = RideVertex(position: p11, normal: shadeNorm, color: color, uv: SIMD2<Float>(1, 1), extra: e)
            let v01 = RideVertex(position: p01, normal: shadeNorm, color: color, uv: SIMD2<Float>(0, 1), extra: e)

            out.append(v00); out.append(v10); out.append(v11)
            out.append(v00); out.append(v11); out.append(v01)
        }
    }

    private static func addTaperedTube(
        rings: [(y: Float, r: Float, xOff: Float, zOff: Float)],
        sides: Int,
        materialID: Float,
        color: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        guard rings.count >= 2 else { return }
        let maxY = max(0.1, rings.last!.y)

        for rIdx in 0..<(rings.count - 1) {
            let a = rings[rIdx]
            let b = rings[rIdx + 1]
            let ha = max(0, min(1, a.y / maxY))
            let hb = max(0, min(1, b.y / maxY))

            for s in 0..<sides {
                let u0 = Float(s) / Float(sides)
                let u1 = Float(s + 1) / Float(sides)
                let ang0 = u0 * .pi * 2.0
                let ang1 = u1 * .pi * 2.0

                let n0n = simd_normalize(SIMD3<Float>(cos(ang0), 0.08, sin(ang0)))
                let n1n = simd_normalize(SIMD3<Float>(cos(ang1), 0.08, sin(ang1)))

                let flare0: Float = rIdx == 0 ? (1.0 + 0.16 * sin(ang0 * 4.0)) : 1.0
                let flare1: Float = rIdx == 0 ? (1.0 + 0.16 * sin(ang1 * 4.0)) : 1.0

                let p00 = SIMD3<Float>(a.xOff + cos(ang0) * a.r * flare0, a.y, a.zOff + sin(ang0) * a.r * flare0)
                let p01 = SIMD3<Float>(a.xOff + cos(ang1) * a.r * flare1, a.y, a.zOff + sin(ang1) * a.r * flare1)
                let p10 = SIMD3<Float>(b.xOff + cos(ang0) * b.r, b.y, b.zOff + sin(ang0) * b.r)
                let p11 = SIMD3<Float>(b.xOff + cos(ang1) * b.r, b.y, b.zOff + sin(ang1) * b.r)

                let eA = SIMD4<Float>(materialID, ha, 0.7, 0.0)
                let eB = SIMD4<Float>(materialID, hb, 0.7, 0.0)

                let v00 = RideVertex(position: p00, normal: n0n, color: color, uv: SIMD2<Float>(u0, a.y), extra: eA)
                let v01 = RideVertex(position: p01, normal: n1n, color: color, uv: SIMD2<Float>(u1, a.y), extra: eA)
                let v10 = RideVertex(position: p10, normal: n0n, color: color, uv: SIMD2<Float>(u0, b.y), extra: eB)
                let v11 = RideVertex(position: p11, normal: n1n, color: color, uv: SIMD2<Float>(u1, b.y), extra: eB)

                out.append(v00); out.append(v01); out.append(v11)
                out.append(v00); out.append(v11); out.append(v10)
            }
        }
    }

    private static func addBranchSegment(
        from a: SIMD3<Float>,
        to b: SIMD3<Float>,
        rStart: Float,
        rEnd: Float,
        sides: Int,
        materialID: Float,
        color: SIMD4<Float>,
        flagW: Float = 0.0,
        into out: inout [RideVertex]
    ) {
        let axis = b - a
        let len = simd_length(axis)
        guard len > 1e-4 else { return }
        let dir = axis / len
        let refUp = abs(dir.y) > 0.92 ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 1, 0)
        let uAxis = simd_normalize(simd_cross(dir, refUp))
        let vAxis = simd_normalize(simd_cross(uAxis, dir))

        for s in 0..<sides {
            let u0 = Float(s) / Float(sides)
            let u1 = Float(s + 1) / Float(sides)
            let ang0 = u0 * .pi * 2.0
            let ang1 = u1 * .pi * 2.0

            let rad0 = uAxis * cos(ang0) + vAxis * sin(ang0)
            let rad1 = uAxis * cos(ang1) + vAxis * sin(ang1)

            let p00 = a + rad0 * rStart
            let p01 = a + rad1 * rStart
            let p10 = b + rad0 * rEnd
            let p11 = b + rad1 * rEnd

            let h0: Float = flagW > 1.5 ? max(0.0, min(1.0, (a.y - 0.04) / 0.92)) : 0.35
            let h1: Float = flagW > 1.5 ? max(0.0, min(1.0, (b.y - 0.04) / 0.92)) : 0.65
            let e0 = SIMD4<Float>(materialID, h0, 0.65, flagW)
            let e1 = SIMD4<Float>(materialID, h1, 0.70, flagW)

            let v00 = RideVertex(position: p00, normal: rad0, color: color, uv: SIMD2<Float>(u0, 0), extra: e0)
            let v01 = RideVertex(position: p01, normal: rad1, color: color, uv: SIMD2<Float>(u1, 0), extra: e0)
            let v10 = RideVertex(position: p10, normal: rad0, color: color, uv: SIMD2<Float>(u0, len), extra: e1)
            let v11 = RideVertex(position: p11, normal: rad1, color: color, uv: SIMD2<Float>(u1, len), extra: e1)

            out.append(v00); out.append(v01); out.append(v11)
            out.append(v00); out.append(v11); out.append(v10)
        }
    }

    // MARK: - Low-Level Helpers

    private static func addSmoothQuad(
        _ v0: SIMD3<Float>, _ v1: SIMD3<Float>, _ v2: SIMD3<Float>, _ v3: SIMD3<Float>,
        n0: SIMD3<Float>, n1: SIMD3<Float>, n2: SIMD3<Float>, n3: SIMD3<Float>,
        c0: SIMD4<Float>, c1: SIMD4<Float>, c2: SIMD4<Float>, c3: SIMD4<Float>,
        uv0: SIMD2<Float>, uv1: SIMD2<Float>, uv2: SIMD2<Float>, uv3: SIMD2<Float>,
        e0: SIMD4<Float>, e1: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let rv0 = RideVertex(position: v0, normal: n0, color: c0, uv: uv0, extra: e0)
        let rv1 = RideVertex(position: v1, normal: n1, color: c1, uv: uv1, extra: e0)
        let rv2 = RideVertex(position: v2, normal: n2, color: c2, uv: uv2, extra: e1)
        let rv3 = RideVertex(position: v3, normal: n3, color: c3, uv: uv3, extra: e1)
        out.append(rv0); out.append(rv1); out.append(rv2)
        out.append(rv0); out.append(rv2); out.append(rv3)
    }

    private static func addFlatQuad(
        _ v0: SIMD3<Float>, _ v1: SIMD3<Float>, _ v2: SIMD3<Float>, _ v3: SIMD3<Float>,
        color: SIMD4<Float>,
        uv0: SIMD2<Float>, uv1: SIMD2<Float>,
        e0: SIMD4<Float>, e1: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let eA = v1 - v0
        let eB = v2 - v0
        var n = simd_cross(eA, eB)
        let l2 = simd_length_squared(n)
        n = l2 > 1e-10 ? n / sqrt(l2) : SIMD3<Float>(0, 1, 0)
        out.append(RideVertex(position: v0, normal: n, color: color, uv: uv0, extra: e0))
        out.append(RideVertex(position: v1, normal: n, color: color, uv: uv1, extra: e0))
        out.append(RideVertex(position: v2, normal: n, color: color, uv: uv1, extra: e1))
        out.append(RideVertex(position: v0, normal: n, color: color, uv: uv0, extra: e0))
        out.append(RideVertex(position: v2, normal: n, color: color, uv: uv1, extra: e1))
        out.append(RideVertex(position: v3, normal: n, color: color, uv: uv0, extra: e1))
    }

    private static func addBeam(
        from a: SIMD3<Float>,
        to b: SIMD3<Float>,
        right: SIMD3<Float>,
        forward: SIMD3<Float>,
        width: Float,
        depth: Float,
        color: SIMD4<Float>,
        dist: Float,
        extra: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let hw = right * (width * 0.5)
        let hd = forward * (depth * 0.5)
        let a0 = a - hw - hd, a1 = a + hw - hd, a2 = a + hw + hd, a3 = a - hw + hd
        let b0 = b - hw - hd, b1 = b + hw - hd, b2 = b + hw + hd, b3 = b - hw + hd
        let uv0 = SIMD2<Float>(0, dist), uv1 = SIMD2<Float>(1, dist)
        addFlatQuad(a0, a1, b1, b0, color: color, uv0: uv0, uv1: uv1, e0: extra, e1: extra, into: &out)
        addFlatQuad(a1, a2, b2, b1, color: color, uv0: uv0, uv1: uv1, e0: extra, e1: extra, into: &out)
        addFlatQuad(a2, a3, b3, b2, color: color, uv0: uv0, uv1: uv1, e0: extra, e1: extra, into: &out)
        addFlatQuad(a3, a0, b0, b3, color: color, uv0: uv0, uv1: uv1, e0: extra, e1: extra, into: &out)
    }

    private static func addBoxBeam(
        a: SIMD3<Float>,
        b: SIMD3<Float>,
        up: SIMD3<Float>,
        forward: SIMD3<Float>,
        height: Float,
        depth: Float,
        color: SIMD4<Float>,
        dist: Float,
        extra: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let hh = up * (height * 0.5)
        let hd = forward * (depth * 0.5)
        let a0 = a - hh - hd, a1 = a + hh - hd, a2 = a + hh + hd, a3 = a - hh + hd
        let b0 = b - hh - hd, b1 = b + hh - hd, b2 = b + hh + hd, b3 = b - hh + hd
        let uv0 = SIMD2<Float>(0, dist), uv1 = SIMD2<Float>(1, dist)
        addFlatQuad(a0, b0, b1, a1, color: color, uv0: uv0, uv1: uv1, e0: extra, e1: extra, into: &out)
        addFlatQuad(a1, b1, b2, a2, color: color, uv0: uv0, uv1: uv1, e0: extra, e1: extra, into: &out)
        addFlatQuad(a2, b2, b3, a3, color: color, uv0: uv0, uv1: uv1, e0: extra, e1: extra, into: &out)
        addFlatQuad(a3, b3, b0, a0, color: color, uv0: uv0, uv1: uv1, e0: extra, e1: extra, into: &out)
    }

    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0, min(1, (x - edge0) / max(1e-6, edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

    private static func mixFloat(_ a: Float, _ b: Float, _ t: Float) -> Float {
        a + (b - a) * t
    }

    private static func hash21(_ x: Float, _ y: Float) -> Float {
        let p = sin(x * 127.1 + y * 311.7) * 43758.5453
        return p - floor(p)
    }

    private static func valueNoise(_ x: Float, _ y: Float) -> Float {
        let ix = floor(x), iy = floor(y)
        let fx = x - ix, fy = y - iy
        let ux = fx * fx * (3 - 2 * fx)
        let uy = fy * fy * (3 - 2 * fy)
        let a = hash21(ix, iy)
        let b = hash21(ix + 1, iy)
        let c = hash21(ix, iy + 1)
        let d = hash21(ix + 1, iy + 1)
        return (a * (1 - ux) + b * ux) * (1 - uy) + (c * (1 - ux) + d * ux) * uy
    }

    private static func fbm(x: Float, y: Float) -> Float {
        var val: Float = 0
        var amp: Float = 0.55
        var freq: Float = 1.0
        for _ in 0..<3 {
            val += amp * valueNoise(x * freq, y * freq)
            freq *= 2.05
            amp *= 0.48
        }
        return val
    }

    private static func ridgedNoise(x: Float, y: Float) -> Float {
        var val: Float = 0
        var amp: Float = 0.65
        var freq: Float = 1.0
        for _ in 0..<3 {
            let n = 1.0 - abs(valueNoise(x * freq, y * freq) * 2.0 - 1.0)
            val += amp * n * n
            freq *= 2.1
            amp *= 0.45
        }
        return val
    }
}
