import Foundation
import simd

/// A directed segment of the River Valley merging multi-stream network (ordered strictly upstream -> downstream).
public struct RiverValleyChannelSegment: Sendable {
    public let p0: SIMD2<Float>
    public let p1: SIMD2<Float>
    public let bedY0: Float
    public let bedY1: Float
    public let waterY0: Float
    public let waterY1: Float
    public let halfWidth0: Float
    public let halfWidth1: Float
    public let bankTuck: Float
    public let bankSpan: Float
    public let uMid: Float
    public let courseDistMid: Float
    public let branchID: Int
    public let discharge: Float
    public let slope: Float
    public let downstreamDist0: Float
    public let downstreamDist1: Float
}

/// Complete terrain & hydrology evaluation at a world point in River Valley.
public struct RiverValleyTerrainSample: Sendable {
    public let position: SIMD3<Float>
    /// Height above the local valley floor (`valleyFloorY`), driving meadow vs. forested-hill shading.
    public let relH: Float
    /// 0..1: submerged river bed & damp riparian cobble banks.
    public let wetness: Float
    /// 0..1: incised channel / ravine concavity.
    public let gullyConcavity: Float
    /// 0..1: alluvial valley meadow soil & gravel bars.
    public let sediment: Float
    /// 0..1: bordering hill crest / rocky outcrop exposure.
    public let ridgeExposure: Float
    public let isUnderwater: Bool
    public let waterDepth: Float
}

/// Records one Y-confluence where two upstream mountain streams merge into a single downstream branch.
public struct RiverValleyConfluence: Sendable {
    public let u: Float
    public let position: SIMD2<Float>
    public let waterY: Float
    public let courseDistance: Float
    public let downstreamBranchID: Int
    public let upstreamBranchIDs: (Int, Int)
}

/// Complete River Valley world model:
/// 1. Solves a strictly monotonically rising valley-floor elevation profile with alternating wide smooth meadow basins
///    and narrow steeper bedrock cascade/waterfall reaches.
/// 2. Adapts any workout `Course` so the cycling trail stays on the rolling right-hand bordering hills, meandering right
///    and upward into the hills on steep climbs and back left toward the broad valley floor & river on descents, while
///    keeping trail visual height within a scenic bounded hillside band (`4.2 .. 62 m` above the valley floor) on every
///    workout (including multi-hour recovery or sustained threshold climbs) and preserving exact workout metrics.
/// 3. Builds a non-overlapping dendritic multi-stream valley river network originating from the mountain range ahead and
///    merging at successive Y-confluences into a single broad river downstream of the final merger (where the cyclist starts).
/// 4. Evaluates continuous C1 broad-valley + rolling bordering-hills terrain with bank profiles that cleanly tuck every
///    water ribbon edge below dry ground, plus indexed water meshes with 3D step-pool waterfalls, boulders, and wildlife channels.
public final class RiverValleyTerrain: @unchecked Sendable {
    public struct StreamNode: Sendable {
        public let pos: SIMD2<Float>
        public let u: Float
        public let bedY: Float
        public let waterY: Float
        public let halfW: Float
        public let bankTuck: Float
        public let downstreamDist: Float
        public let courseD: Float
        public let slope: Float
        public let discharge: Float
    }

    public struct StreamBranch: Sendable {
        public let id: Int
        public let discharge: Float
        /// Ordered strictly upstream (highest, index 0) -> downstream (lowest, last index).
        public let nodes: [StreamNode]
        public let hasWaterfall: Bool
        public let isTrunk: Bool
    }

    public let adaptedCourse: Course
    public let branches: [StreamBranch]
    public let confluences: [RiverValleyConfluence]
    public let segments: [RiverValleyChannelSegment]
    public let longitudinalSpacing: Float
    public let waterfallDropCount: Int

    /// 99 lateral bands: near-road seams and a sparse, channel-aware catchment grid.
    public static let terrainLateralOffsets: [Float] = {
        var offs: [Float] = [0.0, 2.25, 3.5, 6.0]
        let extraCount = 95
        for i in 1...extraCount {
            let offset: Float
            if i <= 40 {
                offset = 10 + 70 * pow(Float(i) / 40, 1.2)
            } else if i <= 70 {
                offset = 80 + Float(i - 40) / 30 * 320
            } else {
                offset = 400 + pow(Float(i - 70) / Float(extraCount - 70), 1.3) * 3_100
            }
            offs.append(offset)
        }
        return offs
    }()

    /// Maps a terrain offset value from `terrainLateralOffsets` back to its band index `0..<99`.
    @inline(__always)
    public static func terrainBandIndex(forLat lat: Float) -> Int {
        let offs = terrainLateralOffsets
        var lo = 0, hi = offs.count - 1
        while lo < hi {
            let mid = (lo + hi) >> 1
            if offs[mid] < lat - 1e-3 { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Adaptive error-priority longitudinal ring distances bounded strictly within `<= 6,400` rings (matching Forest
    /// Valley & Alpine High GPU budgets): crisp `<= 5.5 m` uniform rings on normal rides, and on multi-hour rides
    /// a guaranteed base skeleton (`<= 3,400` rings + `<= 5.5 m` confluence rings) refined greedily at the largest
    /// road vertical/lateral and valley-floor chord errors until every span is within tolerance or the 6,400-ring cap is reached.
    func baseTerrainRingDistances(for course: Course) -> [Double] {
        let totalDist = course.totalDistance
        let samples = course.samples
        guard samples.count >= 2, totalDist > 1.0 else { return [] }

        let maxRingBudget = 6380
        let uniformSpacing = Double(max(Float(3.0), Float(totalDist) / 5600.0))
        if uniformSpacing <= 5.5 && Int(ceil(totalDist / uniformSpacing)) + 2 <= maxRingBudget {
            var ringD: [Double] = []
            ringD.reserveCapacity(Int(ceil(totalDist / uniformSpacing)) + 2)
            var d: Double = 0.0
            while d < totalDist - 0.5 {
                ringD.append(d)
                d += uniformSpacing
            }
            ringD.append(totalDist)
            return ringD
        }

        // Precompute valleyFloorY at each course sample once (O(N)) for O(1) error evaluation during heap splits
        let n = samples.count
        var sampleFloorY = [Float](repeating: 0, count: n)
        for i in 0..<n {
            sampleFloorY[i] = valleyFloorY(at: -samples[i].position.z)
        }

        let bankSamples = RiverValleyTerrainLayout.bankSamples(samples: samples, terrain: self)

        // 1. Build guaranteed base skeleton of sample indices (<= ~1,800 uniform base rings + confluence protection),
        //    leaving ~4,400 rings for error-priority refinement (prioritizing road shoulder tolerances over wider bank margins).
        let baseSpan = max(18.0, totalDist / 1800.0)
        var selected = [Bool](repeating: false, count: n)
        selected[0] = true
        selected[n - 1] = true
        var lastD = samples[0].distance
        for i in 1..<(n - 1) {
            let d = samples[i].distance
            let u = -samples[i].position.z
            let nearConf = confluences.contains { abs(u - $0.u) <= 110.0 }
            if nearConf || (d - lastD) >= baseSpan {
                selected[i] = true
                lastD = d
            }
        }

        // Estimate extra rings needed to subdivide coarse confluence legs to <= 5.5 m
        var selectedIndices: [Int] = []
        selectedIndices.reserveCapacity(maxRingBudget)
        for i in 0..<n where selected[i] {
            selectedIndices.append(i)
        }
        var extraConfSubdivisions = 0
        for k in 0..<(selectedIndices.count - 1) {
            let i0 = selectedIndices[k], i1 = selectedIndices[k + 1]
            let span = samples[i1].distance - samples[i0].distance
            let uMid = -0.5 * (samples[i0].position.z + samples[i1].position.z)
            if span > 5.5 && confluences.contains(where: { abs(uMid - $0.u) <= 110.0 }) {
                extraConfSubdivisions += Int(ceil(span / 5.5)) - 1
            }
        }

        // 2. Max-heap error-priority refinement: split spans with the largest road vertical/lateral or valley-floor
        //    chord error first until all spans are within tolerance or the strict 6,400-ring budget is filled!
        struct SpanError {
            let a: Int
            let b: Int
            let splitIdx: Int
            let score: Float
        }

        func evaluateSpan(_ a: Int, _ b: Int) -> SpanError? {
            guard b > a + 1 else { return nil }
            let sA = samples[a], sB = samples[b]
            let dA = sA.distance, spanD = max(0.01, sB.distance - dA)
            let fA = sampleFloorY[a], fB = sampleFloorY[b]
            var bestScore: Float = 0.0
            var bestIdx = (a + b) >> 1
            let roadPatch = RiverValleyRoadChord.patch(a: sA, b: sB, terrain: self)
            for m in (a + 1)..<b {
                let sM = samples[m]
                let frac = Float((sM.distance - dA) / spanD)
                let linRoadY = sA.position.y + (sB.position.y - sA.position.y) * frac
                let linRoadX = sA.position.x + (sB.position.x - sA.position.x) * frac
                let linRoadZ = sA.position.z + (sB.position.z - sA.position.z) * frac
                let linFloorY = fA + (fB - fA) * frac
                let roadYDelta = max(abs(sM.position.y - linRoadY), RiverValleyRoadChord.error(patch: roadPatch, sample: sM))
                let errRoadY: Float = roadYDelta > 0.10 ? 1000 + roadYDelta / 0.05 : roadYDelta / 0.05
                let errRoadX: Float = hypot(sM.position.x - linRoadX, sM.position.z - linRoadZ) / 0.08
                let errFloorY = abs(sampleFloorY[m] - linFloorY) / 0.15
                var riverError: Float = 0
                let uFraction = (sM.position.z - sA.position.z) / min(-0.001, sB.position.z - sA.position.z)
                for bank in bankSamples {
                    let aa = bank[a], bb = bank[b], mm = bank[m]
                    if aa.x.isFinite && bb.x.isFinite && mm.x.isFinite {
                        let error = abs(mm - (aa + (bb - aa) * uFraction))
                        riverError = max(riverError, max(error.x / 0.30, error.y / 0.20))
                    }
                }
                let score = max(riverError, max(errRoadY, max(errRoadX, errFloorY)))
                if score > bestScore {
                    bestScore = score
                    bestIdx = m
                }
            }
            if bestScore > 1.0 {
                return SpanError(a: a, b: b, splitIdx: bestIdx, score: bestScore)
            }
            // Secondary pass (strictly lower priority than any road/valley error > 1.0): split long straight spans > 58 m
            // at their midpoint whenever ring budget remains so river meander never exposes floating outer bank edges.
            if spanD > 58.0 {
                return SpanError(a: a, b: b, splitIdx: (a + b) >> 1, score: Float(spanD) * 0.001)
            }
            return nil
        }

        var heap: [SpanError] = []
        heap.reserveCapacity(selectedIndices.count)

        func heapPush(_ item: SpanError) {
            heap.append(item)
            var idx = heap.count - 1
            while idx > 0 {
                let parent = (idx - 1) >> 1
                if heap[parent].score >= heap[idx].score { break }
                heap.swapAt(parent, idx)
                idx = parent
            }
        }

        func heapPop() -> SpanError? {
            guard !heap.isEmpty else { return nil }
            let top = heap[0]
            let last = heap.removeLast()
            if !heap.isEmpty {
                heap[0] = last
                var idx = 0
                let count = heap.count
                while true {
                    let left = idx * 2 + 1
                    let right = left + 1
                    var largest = idx
                    if left < count && heap[left].score > heap[largest].score { largest = left }
                    if right < count && heap[right].score > heap[largest].score { largest = right }
                    if largest == idx { break }
                    heap.swapAt(idx, largest)
                    idx = largest
                }
            }
            return top
        }

        for k in 0..<(selectedIndices.count - 1) {
            if let span = evaluateSpan(selectedIndices[k], selectedIndices[k + 1]) {
                heapPush(span)
            }
        }

        var totalRings = selectedIndices.count + extraConfSubdivisions
        // Reserve 32 rings of slack so confluence-zone splits never overflow into the tail fallback
        let refineBudget = max(selectedIndices.count, maxRingBudget - 32)
        while totalRings < refineBudget, let worst = heapPop() {
            if !selected[worst.splitIdx] {
                selected[worst.splitIdx] = true
                totalRings += 1
                if let leftSpan = evaluateSpan(worst.a, worst.splitIdx) { heapPush(leftSpan) }
                if let rightSpan = evaluateSpan(worst.splitIdx, worst.b) { heapPush(rightSpan) }
            }
        }

        // 3. Emit sorted ring distances, subdividing confluence legs <= 5.5 m and strictly enforcing <= maxRingBudget
        var ringD: [Double] = []
        ringD.reserveCapacity(min(maxRingBudget, totalRings + 8))
        var prevIdx = 0
        ringD.append(samples[0].distance)
        for i in 1..<n where selected[i] {
            let d0 = samples[prevIdx].distance
            let d1 = samples[i].distance
            let span = d1 - d0
            let uMid = -0.5 * (samples[prevIdx].position.z + samples[i].position.z)
            if span > 5.5 && confluences.contains(where: { abs(uMid - $0.u) <= 110.0 }) && ringD.count < maxRingBudget - 2 {
                let subs = min(maxRingBudget - 1 - ringD.count, Int(ceil(span / 5.5)))
                if subs > 1 {
                    let dt = span / Double(subs)
                    for s in 1...subs {
                        ringD.append(d0 + dt * Double(s))
                    }
                } else {
                    ringD.append(d1)
                }
            } else {
                ringD.append(d1)
            }
            prevIdx = i
        }
        if ringD.count > maxRingBudget {
            ringD = Array(ringD.prefix(maxRingBudget - 1)) + [totalDist]
        } else if let last = ringD.last, abs(totalDist - last) > 0.25 {
            if ringD.count < maxRingBudget { ringD.append(totalDist) }
            else { ringD[ringD.count - 1] = totalDist }
        }
        return ringD
    }

    private let uOrigin: Float
    private let uStep: Float
    private let floorYGrid: [Float]
    private let courseDGrid: [Float]
    private let bucketOrigin: Float
    private let bucketSize: Float = 36.0
    private let bucketCount: Int
    private let bucketOffsets: [Int]
    private let bucketIndices: [Int]

    init(
        adaptedCourse: Course,
        branches: [StreamBranch],
        confluences: [RiverValleyConfluence],
        segments: [RiverValleyChannelSegment],
        longitudinalSpacing: Float,
        waterfallDropCount: Int,
        uOrigin: Float,
        uStep: Float,
        floorYGrid: [Float],
        courseDGrid: [Float],
        bucketOrigin: Float,
        bucketCount: Int,
        bucketOffsets: [Int],
        bucketIndices: [Int]
    ) {
        self.adaptedCourse = adaptedCourse
        self.branches = branches
        self.confluences = confluences
        self.segments = segments
        self.longitudinalSpacing = longitudinalSpacing
        self.waterfallDropCount = waterfallDropCount
        self.uOrigin = uOrigin
        self.uStep = uStep
        self.floorYGrid = floorYGrid
        self.courseDGrid = courseDGrid
        self.bucketOrigin = bucketOrigin
        self.bucketCount = bucketCount
        self.bucketOffsets = bucketOffsets
        self.bucketIndices = bucketIndices
    }

    // MARK: - Valley Axis & Rolling Hillside Geometry Helpers

    /// Gentle organic sweeping center of the broad valley along progress `u = -z` toward the mountain range.
    @inline(__always)
    public static func valleyCenterX(at u: Float) -> Float {
        RiverValleyWatershed.routeAxisX(at: u)
    }

    /// Lateral edge where the right-hand rolling wooded hills begin rising above the valley meadow floor.
    /// A dry alluvial bench between the river and wooded hills leaves connected
    /// habitat for the existing large-animal encounters and a clear trail bank.
    public static let rightHillFootX: Float = 58.0

    /// Natural rolling wooded right-hand hillside height above `valleyFloorY` as a function of `s = max(0, xRel - rightHillFootX)`.
    /// Gently sloped (`~0.22..0.41`) so lush Forest Valley woodland, meadows, wildflowers & sunlight cover the hillsides
    /// and climbs send the trail visibly meandering far right into the hills!
    @inline(__always)
    public static func rightHillBaseHeight(forOffset s: Float) -> Float {
        let u = max(0.0, s)
        return 3.8 + 0.22 * u + (0.0025 * u * u) / (1.0 + u * 0.0110)
    }

    /// Exact inverse of `rightHillBaseHeight` via monotonic binary search.
    public static func rightHillOffset(forHeight h: Float) -> Float {
        if h <= 3.8 { return 0.0 }
        var lo: Float = 0.0
        var hi: Float = 260.0
        for _ in 0..<14 {
            let mid = 0.5 * (lo + hi)
            if rightHillBaseHeight(forOffset: mid) < h {
                lo = mid
            } else {
                hi = mid
            }
        }
        return 0.5 * (lo + hi)
    }

    /// Offset per logical lateral metre: exact at the seam, then a bounded local-normal displacement plus global X.
    @inline(__always)
    public static func terrainLateralDir(sampleRight: SIMD3<Float>, lat: Float) -> SIMD3<Float> {
        guard lat > 2.25 else { return sampleRight }
        // Saturate the local normal displacement at 6 m; put all remaining
        // distance along global X. Both lateral derivatives stay positive,
        // unlike normalized direction interpolation during opposing traverses.
        let local: Float = 2.25 + 3.75 * (1 - exp(-(lat - 2.25) / 3.75))
        let displacement = sampleRight * local + SIMD3<Float>(1, 0, 0) * (lat - local)
        return displacement / lat
    }

    /// Evaluates the valley floor baseline elevation `Y_valley(u)` at any valley progress `u = -z`.
    @inline(__always)
    public func valleyFloorY(at u: Float) -> Float {
        guard !floorYGrid.isEmpty else { return 0 }
        let exact = (u - uOrigin) / uStep
        if exact <= 0 {
            let slope0 = floorYGrid.count >= 2 ? max(0.004, (floorYGrid[1] - floorYGrid[0]) / uStep) : 0.008
            return floorYGrid[0] + (u - uOrigin) * slope0
        }
        let maxIdx = floorYGrid.count - 1
        if exact >= Float(maxIdx) {
            let slopeEnd = floorYGrid.count >= 2 ? max(0.006, (floorYGrid[maxIdx] - floorYGrid[maxIdx - 1]) / uStep) : 0.015
            return floorYGrid[maxIdx] + (u - (uOrigin + Float(maxIdx) * uStep)) * slopeEnd
        }
        let i0 = Int(floor(exact))
        let i1 = min(maxIdx, i0 + 1)
        let frac = exact - Float(i0)
        return floorYGrid[i0] + (floorYGrid[i1] - floorYGrid[i0]) * frac
    }

    /// Maps valley progress `u = -z` back to approximate course distance (meters).
    @inline(__always)
    public func approximateCourseDistance(at u: Float) -> Float {
        guard !courseDGrid.isEmpty else { return max(0, u) }
        let exact = (u - uOrigin) / uStep
        let maxIdx = courseDGrid.count - 1
        if exact <= 0 { return courseDGrid[0] }
        if exact >= Float(maxIdx) { return courseDGrid[maxIdx] }
        let i0 = Int(floor(exact))
        let i1 = min(maxIdx, i0 + 1)
        let frac = exact - Float(i0)
        return courseDGrid[i0] + (courseDGrid[i1] - courseDGrid[i0]) * frac
    }

    // MARK: - Step 2: Continuous Broad-Valley + Rolling Bordering-Hills Terrain Evaluation

    public func evaluate(
        sample: CourseSample,
        side: Float,
        lateralDist: Float,
        lateralDir: SIMD3<Float>
    ) -> RiverValleyTerrainSample {
        let p3 = sample.position + lateralDir * (side * lateralDist)
        return evaluateAt(
            worldXZ: SIMD2<Float>(p3.x, p3.z),
            roadY: sample.position.y,
            roadX: sample.position.x,
            absRoadLat: hypot(p3.x - sample.position.x, p3.z - sample.position.z),
            drama: clamp(sample.mountainScale, 0.72, 1.32)
        )
    }

    public func evaluateWorldPoint(
        sample: CourseSample,
        worldXZ: SIMD2<Float>
    ) -> RiverValleyTerrainSample {
        let dx = worldXZ.x - sample.position.x
        let dz = worldXZ.y - sample.position.z
        let latDist = hypot(dx, dz)
        return evaluateAt(
            worldXZ: worldXZ,
            roadY: sample.position.y,
            roadX: sample.position.x,
            absRoadLat: latDist,
            drama: clamp(sample.mountainScale, 0.72, 1.32)
        )
    }

    private func evaluateAt(
        worldXZ p: SIMD2<Float>,
        roadY: Float,
        roadX: Float,
        absRoadLat: Float,
        drama: Float
    ) -> RiverValleyTerrainSample {
        let u = -p.y
        let vCenterX = Self.valleyCenterX(at: u)
        let vFloorY = valleyFloorY(at: u)
        let xRel = p.x - vCenterX

        // 1. Macro Broad Valley Floor + Rolling Green Wooded Left & Right Bordering Hills
        let warpX = (fbm(x: p.x * 0.0062 + 3.1, y: p.y * 0.0062 - 2.4) - 0.5) * 22.0
        let warpZ = (fbm(x: p.x * 0.0062 - 6.2, y: p.y * 0.0062 + 4.9) - 0.5) * 22.0
        let wp = SIMD2<Float>(p.x + warpX, p.y + warpZ)

        let macroRidge = ridgedNoise(x: wp.x * 0.0046, y: wp.y * 0.0046)
        let erodedRidge = macroRidge * (0.42 + 0.58 * smoothstep(0.18, 0.85, macroRidge))
        let rollingFbm = fbm(x: p.x * 0.014, y: p.y * 0.014)
        let hillUndul = 0.72 + 0.34 * smoothstep(0.16, 0.84, fbm(x: p.x * 0.0032 + 9.2, y: p.y * 0.0032 - 4.7))

        // Broad sunlit valley floor (~175 m wide between bordering hill feet, strictly >= vFloorY + 2.15 m so water never floats!)
        let leftFloorEdge: Float = -140.0 + (fbm(x: u * 0.0042, y: 7.3) - 0.5) * 14.0
        let rightFloorEdge: Float = Self.rightHillFootX

        var macroY: Float
        var hillFactor: Float = 0.0
        var ridgeExposure: Float = 0.0

        if xRel > rightFloorEdge {
            // Rolling wooded right-hand bordering hills (meets meadow at exact vFloorY + 3.80 with zero step!)
            let s = xRel - rightFloorEdge
            let nearHill = Self.rightHillBaseHeight(forOffset: min(s, 200))
            let tail = max(0, Self.rightHillBaseHeight(forOffset: s) - Self.rightHillBaseHeight(forOffset: 200))
            let baseHill: Float = nearHill + 1_000 * (1 - exp(-tail / 1_000))
            let edgeNoiseMask = smoothstep(0.0, 14.0, s)
            let hillMask = smoothstep(8.0, 75.0, s)
            let upperMask = smoothstep(145.0, 320.0, s)
            let hillRelief = (rollingFbm - 0.42) * (4.5 + 11.5 * hillMask) * edgeNoiseMask
                + pow(upperMask, 1.25) * (16.0 + 30.0 * erodedRidge) * hillUndul * drama
            macroY = vFloorY + baseHill + hillRelief
            hillFactor = smoothstep(10.0, 90.0, s)
            ridgeExposure = clamp(erodedRidge * smoothstep(45.0, 165.0, s) * 0.65, 0.0, 0.75)
        } else if xRel < leftFloorEdge {
            // Rolling wooded left-hand bordering hills (meets meadow at exact vFloorY + 2.60 with zero step!)
            let s = leftFloorEdge - xRel
            let footT = smoothstep(0.0, 125.0, s)
            let upperT = smoothstep(65.0, 260.0, s)
            let baseRise = 2.60 + pow(footT, 1.24) * (20.0 + 11.0 * rollingFbm) * drama
                + pow(upperT, 1.32) * (24.0 + 38.0 * erodedRidge) * hillUndul * drama
            macroY = vFloorY + baseRise
            hillFactor = smoothstep(12.0, 95.0, s)
            ridgeExposure = clamp(erodedRidge * smoothstep(50.0, 175.0, s) * 0.65, 0.0, 0.75)
        } else {
            // Broad sunlit alluvial valley meadow floor sitting >= 2.15 m above the river water level,
            // fading noise cleanly to 0 at both hill feet so left meets 2.60 and right meets 3.80 continuously.
            let edgeBlendR = smoothstep(rightFloorEdge - 14.0, rightFloorEdge, xRel)
            let edgeBlendL = 1.0 - smoothstep(leftFloorEdge, leftFloorEdge + 14.0, xRel)
            let noiseFade = 1.0 - max(edgeBlendR, edgeBlendL)
            let floorBench = 2.60 + 1.20 * edgeBlendR + (rollingFbm - 0.45) * 0.90 * noiseFade
            macroY = vFloorY + max(2.15, floorBench)
            hillFactor = 0.0
        }

        // Add broad, bounded relief instead of multiplying an unbounded ramp.
        // Keep the woodland bench usable, with progressively steeper flanks.
        let progress = RiverValleyWatershed.mountainProgress(at: u)
        let broadRidge = fbm(x: p.x * 0.00065 + 1.7, y: p.y * 0.00065 - 3.2)
        let flankDistance = max(0, abs(xRel) - 70)
        let regionalRise: Float = progress * flankDistance * 0.13 * (0.82 + 0.18 * broadRidge)
        macroY += 450 * (1 - exp(-regionalRise / 450)) * hillFactor
        if xRel < -145, bucketCount > 0 {
            let bucket = max(0, min(bucketCount - 1, Int(floor((u - bucketOrigin) / bucketSize))))
            var nearest = abs(xRel)
            for index in bucketOffsets[bucket]..<bucketOffsets[bucket + 1] {
                let segment = segments[bucketIndices[index]]
                nearest = min(nearest, pointToSegmentDistance(p, segment.p0, segment.p1).0)
            }
            let rise = max(0, nearest - 45)
            let basinSlope: Float = 0.13 + 0.18 * progress
            let remoteRise: Float = 1_200 * (1 - exp(-rise * basinSlope / 1_200))
            let ridgeModulation: Float = 0.82 + 0.18 * broadRidge
            let remoteValleyY = vFloorY + 2.6 + remoteRise * ridgeModulation
            let blend = smoothstep(145, 345, -xRel)
            macroY += (remoteValleyY - macroY) * blend
        }

        // 2. Carve Merging Valley River & Stream Channels
        //    - Use exact `min` within each branch (idempotent, zero duplicate-segment bank sag!)
        //    - Use `smoothMin` ONLY between distinct branches at Y-confluences!
        //    - Cross-section reaches `waterY` right at `dist == hw` and rises strictly ABOVE `waterY + 0.40 m`
        //      by `dist == hw + bankTuck` so every water ribbon outer edge tucks cleanly beneath dry banks!
        var carvedY = macroY
        var wetness: Float = 0.0
        var gullyConcavity: Float = 0.0
        var sediment: Float = (1.0 - hillFactor) * 0.44
        var isUnderwater = false
        var waterDepth: Float = 0.0
        var maxWaterSurfaceY: Float = -Float.greatestFiniteMagnitude
        var inChannelCarve: Float = 0.0

        var junctionSync: Float = 0
        for junction in confluences {
            let distance = simd_length(p - junction.position)
            junctionSync = max(junctionSync, 1 - smoothstep(74, 92, distance))
        }

        if bucketCount > 0 {
            let bIdx = max(0, min(bucketCount - 1, Int(floor((u - bucketOrigin) / bucketSize))))
            let start = bucketOffsets[bIdx]
            let end = bucketOffsets[bIdx + 1]
            if start < end {
                // Track the nearest channel segment per distinct branchID (at most 11 branches -> tiny stack loop)
                var bestBranchIDs = [Int]()
                var bestBranchYs = [Float]()
                var bestBranchDistances = [Float]()
                bestBranchIDs.reserveCapacity(4)
                bestBranchYs.reserveCapacity(4)

                for k in start..<end {
                    let seg = segments[bucketIndices[k]]
                    let (dist, t) = pointToSegmentDistance(p, seg.p0, seg.p1)
                    let hw = seg.halfWidth0 + (seg.halfWidth1 - seg.halfWidth0) * t
                    let maxReach = hw + seg.bankSpan
                    if dist >= maxReach { continue }

                    let rawWaterY = seg.waterY0 + (seg.waterY1 - seg.waterY0) * t
                    // All arms of a junction share the same local water plane,
                    // including the rounded segment caps used for carving.
                    let segWaterY = rawWaterY + (vFloorY - rawWaterY) * junctionSync
                    let segBedY = seg.bedY0 + (seg.bedY1 - seg.bedY0) * t + (segWaterY - rawWaterY)
                    let meadowRimY = max(macroY, segWaterY + 2.15)
                    let tuckEdgeY = min(meadowRimY, segWaterY + 1.75)

                    // Piecewise-smooth monotonic bank profile calibrated for 3.2 m lateral mesh triangles:
                    //   dist in [0, 0.78*hw]              -> flat scoured riverbed at segBedY (water always exposed!)
                    //   dist in [0.78*hw, hw]             -> concave bank rising to segWaterY + 0.12
                    //   dist in [hw, hw + 1.65]           -> rises swiftly to tuckEdgeY (waterY + 1.75 m) so even a
                    //                                        3.2 m interpolated triangle sits strictly ABOVE waterY at
                    //                                        the outer ribbon edge (dist == hw + 2.4 m)!
                    //   dist in [hw + 1.65, maxReach]     -> smooth meadow bank transition up to meadowRimY
                    let channelY: Float
                    let bankShoulder = min(seg.bankTuck * 0.68, 1.65)
                    if dist <= hw * 0.78 {
                        channelY = segBedY
                    } else if dist <= hw {
                        let uIn = (dist - hw * 0.78) / max(0.15, hw * 0.22)
                        let sIn = uIn * uIn
                        channelY = segBedY + ((segWaterY + 0.12) - segBedY) * sIn
                    } else if dist <= hw + bankShoulder {
                        let uTuck = (dist - hw) / max(0.15, bankShoulder)
                        let sTuck = smoothstep(0.0, 1.0, uTuck)
                        channelY = (segWaterY + 0.12) + (tuckEdgeY - (segWaterY + 0.12)) * sTuck
                    } else {
                        let uOut = (dist - (hw + bankShoulder)) / max(0.5, seg.bankSpan - bankShoulder)
                        let sOut = smoothstep(0.0, 1.0, uOut)
                        channelY = tuckEdgeY + (meadowRimY - tuckEdgeY) * sOut
                    }

                    // On the low side of a curved/diagonal reach, a small
                    // alluvial berm must contain the local water plane. Fade
                    // the fill back into unmodified ground at the bank limit.
                    let bankFill = 1 - smoothstep(hw + bankShoulder, maxReach, dist)
                    let clampedChanY = min(macroY, channelY) + max(0, channelY - macroY) * bankFill
                    if let existingIdx = bestBranchIDs.firstIndex(of: seg.branchID) {
                        if dist < bestBranchDistances[existingIdx] {
                            bestBranchYs[existingIdx] = clampedChanY
                            bestBranchDistances[existingIdx] = dist
                        }
                    } else {
                        bestBranchIDs.append(seg.branchID)
                        bestBranchYs.append(clampedChanY)
                        bestBranchDistances.append(dist)
                    }

                    let bankWet = 1.0 - smoothstep(hw * 0.88, hw + min(3.8, seg.bankTuck * 2.2), dist)
                    wetness = max(wetness, bankWet)
                    let chanMask = 1.0 - smoothstep(hw * 0.90, hw + seg.bankSpan * 0.65, dist)
                    inChannelCarve = max(inChannelCarve, chanMask)
                    gullyConcavity = max(gullyConcavity, chanMask * smoothstep(0.028, 0.09, seg.slope) * 0.72)
                    sediment = max(sediment, (1.0 - smoothstep(hw, hw + seg.bankSpan * 0.75, dist)) * 0.85)

                    if dist <= hw + seg.bankTuck {
                        maxWaterSurfaceY = max(maxWaterSurfaceY, segWaterY)
                    }
                }

                if !bestBranchYs.isEmpty {
                    var combined = bestBranchYs[0]
                    for idx in 1..<bestBranchYs.count {
                        combined = smoothMin(combined, bestBranchYs[idx], k: 0.55)
                    }
                    carvedY = combined
                }
            }
        }

        // 3. Multi-Scale Nyquist-Bandlimited Slope Detail (faded cleanly near road & inside river channels!)
        let roadDetailFade = smoothstep(2.7, 12.0, absRoadLat)
        let dryMask = 1.0 - clamp(inChannelCarve * 1.45, 0.0, 1.0)
        let baseRelH = carvedY - vFloorY
        let slopeDetail = TerrainDetailNoise.evaluateSlopeDetail(
            worldXZ: p,
            baseRelH: max(0.0, min(28.0, baseRelH * 0.45)),
            absLat: max(0.0, abs(xRel) - 28.0),
            drama: drama,
            dryChannelMask: dryMask,
            roadBlendMask: roadDetailFade,
            longitudinalSpacing: longitudinalSpacing,
            alpineStrength: 0.35 * hillFactor
        )
        var finalY = carvedY + slopeDetail.heightOffset
        ridgeExposure = clamp(ridgeExposure + slopeDetail.ridgeBoost * 0.45, 0.0, 0.82)
        gullyConcavity = clamp(gullyConcavity + slopeDetail.couloirBoost * 0.40, 0.0, 1.0)
        sediment = clamp(sediment + slopeDetail.screeBoost * 0.35, 0.0, 1.0)

        // 4. Cut-and-Fill Trail Benching:
        //    - Unconditional exact road-shoulder lock for absRoadLat <= 2.30 m (guaranteed zero shoulder gap!).
        //    - Gentle uphill cut-slope blend on the right (2.25 m outward, widened for deep cuts) so right hills stay lush green & wooded.
        //    - Valley-facing rim clearance on the left so local hillside bumps never block panoramic river overlooks.
        let roadTargetY = roadY - RiverValleyTrailPlan.groundClearance
        let isValleySide = p.x < roadX
        if absRoadLat <= 2.30 {
            finalY = roadTargetY
            wetness = 0.0
        } else {
            let cutDepth: Float = max(0, macroY - (roadY - 0.34))
            let blendOuter: Float = (isValleySide ? 18.0 : 34.0) + min(140, abs(macroY - (roadY - 0.34)) * 2.4)
            let roadBlend = 1.0 - smoothstep(2.25, blendOuter, absRoadLat)
            if roadBlend > 0.001 {
                let safeBlend = roadBlend * (1.0 - clamp(wetness * 1.35, 0.0, 1.0))
                finalY = finalY + (roadTargetY - finalY) * safeBlend
                if absRoadLat < 6.4 {
                    wetness *= smoothstep(2.25, 6.8, absRoadLat)
                }
            }
            if isValleySide && absRoadLat < 68.0 {
                let rimClearance = smoothstep(2.25, 22.0, absRoadLat) * 1.4
                let rimDrop = RiverValleyTrailPlan.groundClearance
                    + (0.34 - RiverValleyTrailPlan.groundClearance) * smoothstep(2.25, 22.0, absRoadLat)
                let rimCap = roadY - rimDrop - rimClearance
                if finalY > rimCap {
                    let deepCutRelease: Float = 1 - smoothstep(8, 28, cutDepth)
                    let capFade = (1.0 - smoothstep(38.0, 68.0, absRoadLat)) * deepCutRelease
                    finalY = finalY + (rimCap - finalY) * capFade
                }
            }
        }

        if maxWaterSurfaceY > -1e10 && finalY < maxWaterSurfaceY {
            isUnderwater = true
            waterDepth = max(0.0, maxWaterSurfaceY - finalY)
            wetness = 1.0
        }

        return RiverValleyTerrainSample(
            position: SIMD3<Float>(p.x, finalY, p.y),
            relH: finalY - vFloorY,
            wetness: clamp(wetness, 0.0, 1.0),
            gullyConcavity: clamp(gullyConcavity, 0.0, 1.0),
            sediment: clamp(sediment, 0.0, 1.0),
            ridgeExposure: clamp(ridgeExposure, 0.0, 1.0),
            isUnderwater: isUnderwater,
            waterDepth: waterDepth
        )
    }

    // MARK: - Step 3: Indexed Water Surface Mesh (Wide Smooth Pools, Narrow Rapids & 3D Waterfalls!)

    public func buildIndexedWaterMesh(boulders: [NatureInstance] = [], includeRemoteChannels: Bool = false, terrainMesh: IndexedTerrainMesh? = nil) -> IndexedWaterMesh {
        var vertices: [RideVertex] = []
        var indices: [UInt32] = []
        var chunks: [WaterMeshChunk] = []
        var obstacles: [SIMD4<Float>] = []
        let waterMat = RideMaterialID.water.rawValue

        let obstacleCoords: [(pos: SIMD3<Float>, radius: Float, courseD: Float)] = boulders.map { inst in
            let r = 1.15 * inst.positionAndScale.w * (1.0 + abs(inst.params.y) * 0.22)
            return (
                pos: SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z),
                radius: r,
                courseD: inst.params.w
            )
        }
        let obstacleDists = obstacleCoords.map { $0.courseD }

        func collectChunkObstacles(stationsSlice: ArraySlice<(pos: SIMD2<Float>, halfW: Float)>, minD: Float, maxD: Float, maxCount: Int) -> (start: Int, count: Int) {
            guard !obstacleCoords.isEmpty, !stationsSlice.isEmpty else { return (0, 0) }
            var lo = 0, hi = obstacleDists.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if obstacleDists[mid] < minD - 24.0 { lo = mid + 1 } else { hi = mid }
            }
            let startIdx = lo
            lo = startIdx; hi = obstacleDists.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if obstacleDists[mid] <= maxD + 24.0 { lo = mid + 1 } else { hi = mid }
            }
            let endIdx = lo
            guard startIdx < endIdx else { return (0, 0) }

            var candidates: [(distSq: Float, obs: SIMD4<Float>)] = []
            for k in startIdx..<endIdx {
                let b = obstacleCoords[k]
                let b2 = SIMD2<Float>(b.pos.x, b.pos.z)
                var bestMargin = Float.greatestFiniteMagnitude
                for st in stationsSlice {
                    let d = simd_length(b2 - st.pos) - (st.halfW + b.radius + 1.4)
                    if d < bestMargin { bestMargin = d }
                }
                if bestMargin <= 0.0 {
                    candidates.append((distSq: bestMargin, obs: SIMD4<Float>(b.pos.x, b.pos.y, b.pos.z, b.radius)))
                }
            }
            guard !candidates.isEmpty else { return (0, 0) }
            if candidates.count > maxCount {
                candidates.sort { $0.distSq < $1.distSq }
                candidates.removeSubrange(maxCount..<candidates.count)
            }
            let outStart = obstacles.count
            for c in candidates { obstacles.append(c.obs) }
            return (outStart, candidates.count)
        }

        func confluenceMouthOpenFactor(at p: SIMD2<Float>) -> Float {
            var best: Float = 0.0
            for conf in confluences {
                let d = simd_length(p - conf.position)
                if d < 28.0 {
                    best = max(best, 1.0 - smoothstep(6.0, 26.0, d))
                }
            }
            return best
        }

        struct Station {
            let pos: SIMD2<Float>
            let waterY: Float
            let halfW: Float
            let bankTuck: Float
            let downstreamDist: Float
            let slope: Float
            let tang: SIMD2<Float>
            let courseD: Float
            let fallIntensity: Float
            let boilIntensity: Float
            let isOverlap: Bool
        }

        let lateralU: [Float] = [-1.0, -0.5, 0.0, 0.5, 1.0]
        let vertsPerRing = lateralU.count
        let branchByID = Dictionary(uniqueKeysWithValues: branches.map { ($0.id, $0) })
        var confluenceByUpstreamBranch: [Int: RiverValleyConfluence] = [:]
        for conf in confluences {
            confluenceByUpstreamBranch[conf.upstreamBranchIDs.0] = conf
            confluenceByUpstreamBranch[conf.upstreamBranchIDs.1] = conf
        }

        let renderEndU = -(adaptedCourse.samples.last?.position.z ?? 0) + 160
        for branch in branches {
            // The model spans the complete catchment; detailed water is needed
            // only beside the built course and its horizon continuation.
            let nodes = branch.nodes.filter { $0.u <= renderEndU && (includeRemoteChannels || RiverValleyWatershed.isWithinDetailedReach($0.pos)) }
            guard nodes.count >= 2 else { continue }
            let chainSeed = Float(branch.id + 1)

            var stations: [Station] = []
            stations.reserveCapacity(nodes.count * 3)

            for i in 0..<(nodes.count - 1) {
                let a = nodes[i]
                let b = nodes[i + 1]
                let pPrev = nodes[max(0, i - 1)].pos
                let pNext = nodes[min(nodes.count - 1, i + 2)].pos
                let dVec = b.pos - a.pos
                let segLen = max(0.5, simd_length(dVec))
                let tang = dVec / segLen
                let segDrop = max(0.01, a.waterY - b.waterY)
                let segSlope = segDrop / segLen
                let isFinalLeg = (i == nodes.count - 2)

                func evalPos(_ t: Float) -> SIMD2<Float> {
                    let t2 = t * t
                    let t3 = t2 * t
                    return 0.5 * (
                        (2.0 * a.pos)
                        + (-pPrev + b.pos) * t
                        + (2.0 * pPrev - 5.0 * a.pos + 4.0 * b.pos - pNext) * t2
                        + (-pPrev + 3.0 * a.pos - 3.0 * b.pos + pNext) * t3
                    )
                }

                func evalTangent(_ t: Float) -> SIMD2<Float> {
                    let linear = -pPrev + b.pos
                    let quadratic = (2 * pPrev - 5 * a.pos + 4 * b.pos - pNext) * (2 * t)
                    let cubic = (-pPrev + 3 * a.pos - 3 * b.pos + pNext) * (3 * t * t)
                    let derivative = linear + quadratic + cubic
                    return simd_length_squared(derivative) > 0.000001 ? simd_normalize(derivative) : tang
                }

                let nearConfluence = confluences.contains {
                    simd_length(0.5 * (a.pos + b.pos) - $0.position) < 92.0
                }
                if !nearConfluence && segSlope >= 0.052 && segDrop >= 0.62 {
                    let hType = hash21(chainSeed * 23.1 + Float(i) * 9.7, 17.3)
                    let hStep = hash21(chainSeed * 11.3 + Float(i) * 5.7, 7.9)
                    let hShift = hash21(chainSeed * 7.1 + Float(i) * 13.9, 31.1)

                    if hType < 0.56 {
                        let isBigFall = (hType < 0.34)
                        let t0: Float = (hShift < 0.30) ? 0.04 : (0.12 + (hShift - 0.30) * 0.34)
                        let dropRun: Float = isBigFall ? (0.17 + hStep * 0.09) : (0.24 + hStep * 0.12)
                        let dropEndT: Float = min(0.74, t0 + dropRun)
                        let poolMidT: Float = dropEndT + (1.0 - dropEndT) * 0.54

                        let dropAtLip: Float = t0 * 0.18
                        let dropFracEnd: Float = isBigFall
                            ? min(0.92, dropAtLip + 0.72 + hStep * 0.14)
                            : min(0.80, dropAtLip + 0.44 + hStep * 0.18)
                        let dropFracPool: Float = dropFracEnd + (1.0 - dropFracEnd) * 0.55

                        let fallFaceSlope = ((dropFracEnd - dropAtLip) * segDrop) / max(0.35, (dropEndT - t0) * segLen)
                        let poolSlope = ((1.0 - dropFracEnd) * segDrop) / max(0.5, (1.0 - dropEndT) * segLen)
                        let fallPeak: Float = isBigFall ? 0.96 : 0.72
                        let boilPeak: Float = isBigFall ? 1.00 : 0.76

                        var keys: [(t: Float, dropF: Float, slope: Float, fall: Float, boil: Float)] = []
                        if t0 > 0.05 {
                            keys.append((0.0, 0.0, max(0.012, segSlope * 0.30), 0.0, 0.0))
                        }
                        keys.append((t0,       dropAtLip,    fallFaceSlope,                  fallPeak, 0.0))
                        keys.append((dropEndT, dropFracEnd,  max(poolSlope, segSlope * 0.35), 0.0,     boilPeak))
                        keys.append((poolMidT, dropFracPool, poolSlope,                       0.0,     0.0))

                        for key in keys {
                            let linearY = a.waterY - segDrop * key.t
                            let linearBedY = a.bedY + (b.bedY - a.bedY) * key.t
                            let steppedY = a.waterY - segDrop * key.dropF
                            let maxSag = min(0.85, max(0.32, segDrop * 0.70))
                            let waterY = max(steppedY, max(linearY - maxSag, linearBedY + 0.28))
                            let hw = a.halfW + (b.halfW - a.halfW) * key.t
                            let bt = a.bankTuck + (b.bankTuck - a.bankTuck) * key.t
                            let distD = a.downstreamDist + segLen * key.t
                            let cD = a.courseD + (b.courseD - a.courseD) * key.t
                            stations.append(Station(
                                pos: evalPos(key.t),
                                waterY: waterY,
                                halfW: hw,
                                bankTuck: bt,
                                downstreamDist: distD,
                                slope: key.slope,
                                tang: evalTangent(key.t),
                                courseD: cD,
                                fallIntensity: key.fall,
                                boilIntensity: key.boil,
                                isOverlap: false
                            ))
                        }
                        if isFinalLeg {
                            stations.append(Station(pos: b.pos, waterY: b.waterY, halfW: b.halfW, bankTuck: b.bankTuck, downstreamDist: b.downstreamDist, slope: poolSlope, tang: evalTangent(1), courseD: b.courseD, fallIntensity: 0.0, boilIntensity: 0.0, isOverlap: false))
                        }
                        continue
                    }
                }

                // Always emit smooth 6 m Catmull-Rom rings so sweeping broad-river curves stay silky smooth
                let subSteps = 2
                let endK = isFinalLeg ? subSteps : (subSteps - 1)
                for k in 0...endK {
                    let t = Float(k) / Float(subSteps)
                    let pos = evalPos(t)
                    let waterY = a.waterY - segDrop * t
                    let localSlope = max(a.slope * (1.0 - t) + b.slope * t, segSlope)
                    let hw = a.halfW + (b.halfW - a.halfW) * t
                    let bt = a.bankTuck + (b.bankTuck - a.bankTuck) * t
                    let distD = a.downstreamDist + segLen * t
                    let cD = a.courseD + (b.courseD - a.courseD) * t
                    stations.append(Station(
                        pos: pos,
                        waterY: waterY,
                        halfW: hw,
                        bankTuck: bt,
                        downstreamDist: distD,
                        slope: localSlope,
                        tang: evalTangent(t),
                        courseD: cD,
                        fallIntensity: 0.0,
                        boilIntensity: 0.0,
                        isOverlap: false
                    ))
                }
            }

            // Extend upstream child branches smoothly into their parent trunk at Y-confluences (submerged cleanly
            // beneath the parent ribbon so zero downstream step occurs at the overlap edge).
            if let conf = confluenceByUpstreamBranch[branch.id],
               let parent = branchByID[conf.downstreamBranchID],
               parent.nodes.count >= 2,
               let lastSt = stations.last {
                let p0 = parent.nodes[0]
                let p1 = parent.nodes[1]
                let pVec = p1.pos - p0.pos
                let pLen = max(0.5, simd_length(pVec))
                let pTang = pVec / pLen
                for overlapDist: Float in [3.5, 7.5] {
                    let frac = min(0.85, overlapDist / pLen)
                    let pos = p0.pos + pVec * frac
                    let wY = (p0.waterY + (p1.waterY - p0.waterY) * frac) - 0.035
                    let hw = max(lastSt.halfW, p0.halfW + (p1.halfW - p0.halfW) * frac)
                    let bt = max(lastSt.bankTuck, p0.bankTuck)
                    stations.append(Station(
                        pos: pos,
                        waterY: wY,
                        halfW: hw,
                        bankTuck: bt,
                        downstreamDist: lastSt.downstreamDist + pLen * frac,
                        slope: p0.slope,
                        tang: pTang,
                        courseD: p0.courseD,
                        fallIntensity: 0.0,
                        boilIntensity: 0.0,
                        isOverlap: true
                    ))
                }
            }

            guard stations.count >= 2 else { continue }

            let baseVertex = UInt32(vertices.count)
            var prevRingMinY: Float = .greatestFiniteMagnitude
            let stationPosAndW = stations.map { (pos: $0.pos, halfW: $0.halfW) }

            for i in 0..<stations.count {
                let st = stations[i]
                // Rapids have unequal station spacing. Use the exact spline
                // derivative rather than a spacing-biased neighbour chord.
                let tang = st.tang
                let across = SIMD2<Float>(-tang.y, tang.x)

                let prevY = stations[max(0, i - 1)].waterY
                let nextY = stations[min(stations.count - 1, i + 1)].waterY
                let spanD = max(0.35, stations[min(stations.count - 1, i + 1)].downstreamDist - stations[max(0, i - 1)].downstreamDist)
                let geomSlope = max(0.0, (prevY - nextY) / spanD)
                let dropSlope = (st.fallIntensity > 0.5) ? max(st.slope, geomSlope) : (st.slope * 0.68 + geomSlope * 0.32)

                let calmBase: Float = 0.08
                let slopeEnergy = smoothstep(0.010, 0.095, dropSlope) * 0.72
                let fallBoost = max(st.fallIntensity, st.boilIntensity * 0.65) * 0.30
                let energy = clamp(calmBase + slopeEnergy + fallBoost, calmBase, 1.0)

                // Exact parity with evaluateAt bank tuck width so outer ribbon vertices sit cleanly beneath dry banks!
                let w = st.halfW + st.bankTuck
                let uvScale = w / max(0.25, st.halfW)

                let tiltSlope = clamp(dropSlope * 1.15, 0.025, 1.55)
                let surfNorm = simd_normalize(SIMD3<Float>(tang.x * tiltSlope, 1.0, tang.y * tiltSlope))
                let extra = SIMD4<Float>(waterMat, energy, st.halfW, 0.0)
                let parentID = confluenceByUpstreamBranch[branch.id]?.downstreamBranchID
                let parentDischarge = parentID.flatMap { branchByID[$0]?.discharge } ?? branch.discharge
                let flowDischarge = st.isOverlap ? parentDischarge : branch.discharge
                let hydraulic = RiverValleyWatershed.hydraulicGeometry(discharge: flowDischarge, slope: st.slope, maxHalfW: st.halfW)
                let meanVelocity = flowDischarge * RiverValleyWatershed.outletDischarge / RiverValleyWatershed.flowArea(halfWidth: st.halfW, depth: hydraulic.depth)
                let vColor = SIMD4<Float>(st.fallIntensity, st.boilIntensity, meanVelocity, max(st.fallIntensity, st.boilIntensity * 0.5))

                var curRingMinY: Float = .greatestFiniteMagnitude
                let gapPrev2D = i > 0 ? simd_length(st.pos - stations[i - 1].pos) : simd_length(stations[min(stations.count - 1, i + 1)].pos - st.pos)
                let gapNext2D = i < stations.count - 1 ? simd_length(stations[i + 1].pos - st.pos) : gapPrev2D
                let safeSkewCap = min(0.36 * max(0.0, min(gapPrev2D, gapNext2D)), min(0.75, st.halfW * 0.32))
                let diagSkew = (hash21(chainSeed * 19.1 + Float(i) * 7.3, 3.7) - 0.5) * 2.0 * safeSkewCap

                for uLat in lateralU {
                    let lipBend: Float = (st.fallIntensity > 0.25 || st.boilIntensity > 0.25)
                        ? (uLat * diagSkew + ((1.0 - uLat * uLat) * 0.26 + sin(uLat * 2.4 + chainSeed * 1.7 + Float(i) * 0.8) * 0.14) * safeSkewCap * 0.55)
                        : 0.0
                    let physicalU: Float = abs(uLat) == 0.5 ? (uLat < 0 ? -st.halfW / w : st.halfW / w) : uLat
                    var p2 = st.pos + across * (physicalU * w) + tang * lipBend
                    if abs(uLat) > 0.99 {
                        // Curved reaches and width changes can put an outer lip
                        // inside an adjacent segment's wider carve. Extend only
                        // the buried mesh skirt to the actual dry bank.
                        let outward = across * (uLat < 0 ? -1 : 1)
                        func bankHeight(_ point: SIMD2<Float>) -> Float {
                            let d = approximateCourseDistance(at: -point.y)
                            if let hit = terrainMesh?.sampleSurface(at: point, nearCourseDist: d, searchMargin: 80) { return hit.y }
                            return evaluateWorldPoint(sample: adaptedCourse.sample(atDistance: Double(d)), worldXZ: point).position.y
                        }
                        var ground = bankHeight(p2)
                        for _ in 0..<8 {
                            if ground >= st.waterY + 0.15 { break }
                            let candidate: SIMD2<Float> = p2 + outward * 1.5
                            let candidateGround = bankHeight(candidate)
                            // Do not chase a dry rim downstream into lower ground,
                            // turning an otherwise buried skirt into a water wall.
                            if candidateGround < ground { break }
                            p2 = candidate
                            ground = candidateGround
                        }
                    }
                    var minConfDist: Float = .greatestFiniteMagnitude
                    for conf in confluences {
                        minConfDist = min(minConfDist, simd_length(p2 - conf.position))
                    }
                    let confSync: Float = st.isOverlap ? 1.0 : (1.0 - smoothstep(74.0, 92.0, minConfDist))
                    let centerProfile = (1.0 - confSync) * (1.0 - uLat * uLat)
                    let steepBoost = smoothstep(0.04, 0.20, dropSlope)
                    let ribbonY = st.waterY + centerProfile * steepBoost * 0.035
                    let syncedY = valleyFloorY(at: -p2.y) - (st.isOverlap ? 0.035 : 0.0)
                    var yVal = ribbonY + (syncedY - ribbonY) * confSync
                    if i > 0 && confSync < 0.01 {
                        yVal = min(yVal, prevRingMinY.nextDown)
                    }
                    curRingMinY = min(curRingMinY, yVal)
                    // The outer strip is a hidden skirt beyond bankfull, not
                    // flowing water. Fit it below the actual rendered dry bank;
                    // keep its height out of the downstream water-plane guard.
                    if abs(uLat) > 0.99 {
                        let ground = terrainMesh?.sampleSurface(at: p2, nearCourseDist: approximateCourseDistance(at: -p2.y), searchMargin: 80)
                        let fallback = evaluateWorldPoint(sample: adaptedCourse.sample(atDistance: Double(approximateCourseDistance(at: -p2.y))), worldXZ: p2)
                        // An outer band entering another junction arm is open
                        // flowing water, rather than a buried dry-bank skirt.
                        let joinedWater = confSync > 0.01 && fallback.isUnderwater
                        if !joinedWater { yVal = min(yVal, (ground?.y ?? fallback.position.y) - 0.15) }
                    }

                    var bankUV: Float = abs(uLat) == 0.5 ? (uLat < 0 ? -1 : 1) : uLat * uvScale
                    if abs(bankUV) > 0.48 {
                        let mouthOpen = confluenceMouthOpenFactor(at: p2)
                        if mouthOpen > 0.001 {
                            let targetU = (bankUV >= 0 ? 1.0 : -1.0) * Float(0.36)
                            bankUV = bankUV + (targetU - bankUV) * mouthOpen
                        }
                    }

                    vertices.append(RideVertex(
                        position: SIMD3<Float>(p2.x, yVal, p2.y),
                        normal: surfNorm,
                        color: vColor,
                        uv: SIMD2<Float>(bankUV, st.downstreamDist),
                        extra: extra
                    ))
                }
                prevRingMinY = curRingMinY
            }

            let stripCount = UInt32(vertsPerRing - 1)
            let legsPerChunk = 18
            var legStart = 0
            let totalLegs = stations.count - 1
            while legStart < totalLegs {
                let legEnd = min(totalLegs, legStart + legsPerChunk)
                let chunkIndexStart = indices.count
                var minD = Float.greatestFiniteMagnitude
                var maxD = -Float.greatestFiniteMagnitude
                for i in legStart..<legEnd {
                    minD = min(minD, min(stations[i].courseD, stations[i + 1].courseD))
                    maxD = max(maxD, max(stations[i].courseD, stations[i + 1].courseD))
                    let r0 = baseVertex + UInt32(i * vertsPerRing)
                    let r1 = baseVertex + UInt32((i + 1) * vertsPerRing)
                    for sIdx in 0..<stripCount {
                        indices.append(r0 + sIdx); indices.append(r0 + sIdx + 1); indices.append(r1 + sIdx + 1)
                        indices.append(r0 + sIdx); indices.append(r1 + sIdx + 1); indices.append(r1 + sIdx)
                    }
                }
                let cMinD = max(0, minD - 35.0)
                let cMaxD = maxD + 35.0
                let obsSlice = collectChunkObstacles(stationsSlice: stationPosAndW[legStart...legEnd], minD: cMinD, maxD: cMaxD, maxCount: 20)
                chunks.append(WaterMeshChunk(
                    minDist: cMinD,
                    maxDist: cMaxD,
                    indexStart: chunkIndexStart,
                    indexCount: indices.count - chunkIndexStart,
                    obstacleStart: obsSlice.start,
                    obstacleCount: obsSlice.count
                ))
                legStart = legEnd
            }
        }

        // Emit a rounded junction pool cap at every Y-confluence matching the downstream trunk's round-cap
        // riverbed carve radius (`p0.halfW + p0.bankTuck`) so 100% of the confluence bed stays covered by water triangles.
        for conf in confluences where conf.u <= renderEndU && (includeRemoteChannels || RiverValleyWatershed.isWithinDetailedReach(conf.position)) {
            guard let parent = branchByID[conf.downstreamBranchID], parent.nodes.count >= 2 else { continue }
            let p0 = parent.nodes[0]
            let p1 = parent.nodes[1]
            let pVec = p1.pos - p0.pos
            let pLen = max(0.5, simd_length(pVec))
            let pTang = pVec / pLen
            let pAcross = SIMD2<Float>(-pTang.y, pTang.x)
            let capR = p0.halfW + p0.bankTuck
            let capSteps: [(along: Float, widthScale: Float)] = [
                (-capR * 0.96, 0.28),
                (-capR * 0.78, 0.63),
                (-capR * 0.50, 0.87),
                (-capR * 0.22, 0.98),
                ( 0.00,        1.00),
                ( 3.50,        1.00),
                ( 7.00,        1.00)
            ]

            let capBase = UInt32(vertices.count)
            let slopeEnergy = clamp(0.08 + smoothstep(0.010, 0.095, p0.slope) * 0.72, 0.08, 1.0)
            let tiltSlope = clamp(p0.slope * 1.15, 0.025, 1.55)
            let surfNorm = simd_normalize(SIMD3<Float>(pTang.x * tiltSlope, 1.0, pTang.y * tiltSlope))
            let extra = SIMD4<Float>(waterMat, slopeEnergy, p0.halfW, 0.0)
            let vColor = SIMD4<Float>(0, 0, RiverValleyWatershed.velocity(of: p0), 0)

            for step in capSteps {
                let center = p0.pos + pTang * step.along
                let halfSpan = capR * step.widthScale
                let distD = max(0.0, p0.downstreamDist + step.along)
                for uLat in lateralU {
                    let p2 = center + pAcross * (uLat * halfSpan)
                    // Keep the pool on the same geographic water surface as
                    // the trunk and sibling arms, submerged by 1.5 cm.
                    let yVal = valleyFloorY(at: -p2.y) - 0.015
                    vertices.append(RideVertex(
                        position: SIMD3<Float>(p2.x, yVal, p2.y),
                        normal: surfNorm,
                        color: vColor,
                        uv: SIMD2<Float>(uLat * 0.30, distD),
                        extra: extra
                    ))
                }
            }

            let chunkIdxStart = indices.count
            let stripCount = UInt32(vertsPerRing - 1)
            for i in 0..<(capSteps.count - 1) {
                let r0 = capBase + UInt32(i * vertsPerRing)
                let r1 = capBase + UInt32((i + 1) * vertsPerRing)
                for sIdx in 0..<stripCount {
                    indices.append(r0 + sIdx); indices.append(r0 + sIdx + 1); indices.append(r1 + sIdx + 1)
                    indices.append(r0 + sIdx); indices.append(r1 + sIdx + 1); indices.append(r1 + sIdx)
                }
            }
            chunks.append(WaterMeshChunk(
                minDist: max(0, conf.courseDistance - 45.0),
                maxDist: conf.courseDistance + 45.0,
                indexStart: chunkIdxStart,
                indexCount: indices.count - chunkIdxStart,
                obstacleStart: 0,
                obstacleCount: 0
            ))
        }

        chunks.sort { $0.minDist < $1.minDist }
        return IndexedWaterMesh(vertices: vertices, indices: indices, chunks: chunks, obstacles: obstacles)
    }

    // MARK: - Step 4: Riverbank & Rapid Boulders

    public func populateRiverBoulders(into boulders: inout [NatureInstance]) {
        let totalDist = Float(adaptedCourse.totalDistance)
        guard totalDist > 10 else { return }
        let longCourseScale = max(1, Int(ceil(totalDist / 90_000.0)))

        for branch in branches {
            let nodes = branch.nodes
            guard nodes.count >= 3 else { continue }
            let bSeed = Float(branch.id + 1)

            for i in stride(from: 1, to: nodes.count - 1, by: longCourseScale) {
                let node = nodes[i]
                guard node.courseD <= totalDist + 30, RiverValleyWatershed.isWithinDetailedReach(node.pos) else { continue }
                let clampedD = clamp(node.courseD, 0, totalDist)

                let nearConf = confluences.contains { simd_length(node.pos - $0.position) < 22.0 }
                if nearConf { continue }

                let prev = nodes[i - 1].pos
                let next = nodes[i + 1].pos
                let tang = simd_length_squared(next - prev) > 1e-6 ? simd_normalize(next - prev) : SIMD2<Float>(0, 1)
                let across = SIMD2<Float>(-tang.y, tang.x)

                let s = adaptedCourse.sample(atDistance: Double(clampedD))
                let roadP2 = SIMD2<Float>(s.position.x, s.position.z)

                let steepDensity = smoothstep(0.012, 0.065, node.slope)
                for sideIdx in 0..<2 {
                    let bSide: Float = sideIdx == 0 ? -1.0 : 1.0
                    let hSpawn = hash21(bSeed * 17.3 + Float(i) * 3.7, bSide * 11.9)
                    if hSpawn < (0.42 - 0.24 * steepDensity) { continue }

                    let hLat = hash21(bSeed * 7.1 + Float(i) * 5.3, bSide * 23.1)
                    let hScale = hash21(bSeed * 13.3 + Float(i) * 9.7, bSide * 31.7)
                    let hYaw = hash21(bSeed * 29.1 + Float(i) * 4.1, bSide * 41.3)

                    let offset = node.halfW * (0.82 + hLat * 0.36)
                    let bPos2 = node.pos + across * (bSide * offset)
                    let scale = (0.58 + hScale * 1.25) * (0.85 + 0.30 * steepDensity)
                    let hueShift = (hScale - 0.5) * 1.6
                    let boulderRadius = 1.21 * scale * (1.0 + abs(hueShift) * 0.24)
                    if simd_length(bPos2 - roadP2) < 6.4 + boulderRadius { continue }

                    boulders.append(NatureInstance(
                        position: SIMD3<Float>(bPos2.x, node.waterY - 0.16 + hLat * 0.22, bPos2.y),
                        scale: scale,
                        yaw: hYaw * .pi * 2.0,
                        hueShift: hueShift,
                        swayPhase: hLat * 6.28318,
                        courseDistance: clampedD
                    ))
                }

                if node.slope > 0.028 && node.halfW >= 2.2 {
                    let hMid = hash21(bSeed * 37.3 + Float(i) * 6.1, 17.9)
                    if hMid > (0.58 - 0.22 * steepDensity) {
                        let hU = (hash21(bSeed * 21.7 + Float(i) * 8.9, 9.3) - 0.5) * 1.15
                        let midPos2 = node.pos + across * (hU * node.halfW)
                        let scale = 0.52 + hash21(bSeed * 11.3 + Float(i) * 4.7, 53.1) * 0.88
                        let hueShift = hU * 1.2
                        let boulderRadius = 1.21 * scale * (1.0 + abs(hueShift) * 0.24)
                        if simd_length(midPos2 - roadP2) >= 6.6 + boulderRadius {
                            boulders.append(NatureInstance(
                                position: SIMD3<Float>(midPos2.x, node.waterY - 0.20 * scale, midPos2.y),
                                scale: scale,
                                yaw: hMid * .pi * 2.0,
                                hueShift: hueShift,
                                swayPhase: 1.0,
                                courseDistance: clampedD
                            ))
                        }
                    }
                }
            }
        }

        boulders.sort { $0.params.w < $1.params.w }
    }

    // MARK: - Step 5: Wildlife Water Channels

    public func extractWildlifeWaterChannels() -> [WildlifeWaterChannel] {
        var channels: [WildlifeWaterChannel] = []
        channels.reserveCapacity(branches.count)
        for branch in branches where branch.nodes.count >= 3 {
            let relevantNodes = branch.nodes.filter { $0.courseD <= Float(adaptedCourse.totalDistance) + 60 && RiverValleyWatershed.isWithinDetailedReach($0.pos) }
            guard relevantNodes.count >= 3 else { continue }
            let nodes = relevantNodes.map {
                WildlifeWaterNode(
                    position: $0.pos,
                    waterY: $0.waterY,
                    bedY: $0.bedY,
                    halfWidth: $0.halfW,
                    slope: $0.slope,
                    courseDistance: $0.courseD
                )
            }
            channels.append(WildlifeWaterChannel(nodes: nodes, isMainRiver: branch.isTrunk || branch.discharge >= 0.30))
        }
        return channels
    }
}

// MARK: - File-Private Math & Noise Helpers

private func pointToSegmentDistance(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> (Float, Float) {
    let ab = b - a
    let lenSq = simd_length_squared(ab)
    if lenSq < 1e-6 {
        return (simd_length(p - a), 0)
    }
    let t = max(0, min(1, simd_dot(p - a, ab) / lenSq))
    let closest = a + ab * t
    return (simd_length(p - closest), t)
}

private func hash21(_ x: Float, _ y: Float) -> Float {
    let s = sin(x * 127.1 + y * 311.7) * 43758.5453123
    return s - floor(s)
}

private func valueNoise(x: Float, y: Float) -> Float {
    let ix = floor(x), iy = floor(y)
    let fx = x - ix, fy = y - iy
    let ux = fx * fx * (3.0 - 2.0 * fx)
    let uy = fy * fy * (3.0 - 2.0 * fy)
    let a = hash21(ix, iy)
    let b = hash21(ix + 1, iy)
    let c = hash21(ix, iy + 1)
    let d = hash21(ix + 1, iy + 1)
    return (a + (b - a) * ux) + ((c - a) + (a - b - c + d) * ux) * uy
}

private func fbm(x: Float, y: Float) -> Float {
    var v: Float = 0
    var amp: Float = 0.5
    var px = x, py = y
    for _ in 0..<4 {
        v += amp * valueNoise(x: px, y: py)
        px = px * 2.03 + 17.1
        py = py * 2.01 - 11.7
        amp *= 0.5
    }
    return v
}

private func ridgedNoise(x: Float, y: Float) -> Float {
    var v: Float = 0
    var amp: Float = 0.55
    var px = x, py = y
    for _ in 0..<4 {
        let n = 1.0 - abs(valueNoise(x: px, y: py) * 2.0 - 1.0)
        v += amp * (n * n)
        px = px * 2.04 - 9.3
        py = py * 2.02 + 13.7
        amp *= 0.48
    }
    return v
}

private func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
    let t = max(0, min(1, (x - edge0) / max(1e-5, edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)
}

private func smoothMin(_ a: Float, _ b: Float, k: Float) -> Float {
    let h = max(k - abs(a - b), 0.0) / max(1e-5, k)
    return min(a, b) - h * h * k * 0.25
}

private func clamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
    max(lo, min(hi, x))
}
