import Foundation
import simd

/// A directed segment of the procedural dendritic river & tributary network.
public struct HydrologyChannelSegment: Sendable {
    public let p0: SIMD2<Float>
    public let p1: SIMD2<Float>
    public let y0: Float
    public let y1: Float
    public let waterY0: Float
    public let waterY1: Float
    public let halfWidth0: Float
    public let halfWidth1: Float
    public let valleySpan: Float
    public let courseDistMid: Float
    public let branchID: Int
    public let order: UInt8       // 3 = main alpine river, 2 = tributary creek, 1 = upland gully/rill
    public let isWet: Bool        // true if carrying visible flowing water
    public let downstreamDist0: Float
    public let downstreamDist1: Float
}

/// Complete geomorphological & hydrological terrain evaluation at a world point.
public struct HydrologyTerrainSample: Sendable {
    public let position: SIMD3<Float>
    public let relH: Float
    public let wetness: Float          // 0..1: submerged bed & damp riparian cobble banks
    public let gullyConcavity: Float   // 0..1: carved fluvial ravine / couloir concavity
    public let sediment: Float         // 0..1: alluvial floodplain soil, pebble bars & talus scree
    public let ridgeExposure: Float    // 0..1: crisp interfluve / watershed divide crest
    public let isUnderwater: Bool
    public let waterDepth: Float       // >= 0: meters of standing/flowing water above terrain surface
}

/// Hydrology-first (river-network) terrain generator inspired by Genevaux et al. (SIGGRAPH 2013)
/// and fluvial stream-power / interfluve watershed divide synthesis:
///   1. Generates a meandering main valley river (Strahler Order 3) along the valley floor.
///   2. Grows dendritic tributary creeks (Order 2) and alpine gullies/rills (Order 1) up both flanking mountain ranges.
///   3. Synthesizes the continuous terrain heightfield directly from distance-to-channel profiles,
///      watershed divides (d2 - d1 interfluve crests), floodplain terraces, cut-and-fill road benching,
///      and domain-warped geological strata.
public final class HydrologyTerrain: @unchecked Sendable {
    public let segments: [HydrologyChannelSegment]
    public let mainRiverSegmentCount: Int
    public let tributaryCount: Int
    public let watershedReachCount: Int
    /// Target longitudinal terrain ring spacing (meters), shared with `evaluate` for Nyquist band-limiting.
    public let longitudinalSpacing: Float
    /// Merged `[minD, maxD, step]` course-distance spans requiring localized terrain ring refinement on longer rides
    /// (`2.8 m` across left-valley tributary confluences; `6.5 m` across steep/curved main-river transitions).
    public let terrainRefinementSpans: [(minD: Float, maxD: Float, step: Float)]

    private struct RiverNode {
        let pos: SIMD2<Float>
        let bedY: Float
        let waterY: Float
        let halfW: Float
        let downstreamDist: Float   // strictly increasing in the physical downhill flow direction!
        let courseD: Float
        let slope: Float            // positive downhill gradient (m drop / m horizontal)
        let isHeadwaterTip: Bool
    }

    private let bucketSize: Float = 32.0
    private let bucketOrigin: Float
    private let bucketCount: Int
    private let bucketOffsets: [Int]
    private let bucketIndices: [Int]
    private let mainRiverChains: [[RiverNode]]
    private let wetTributaryChains: [[(pos: SIMD2<Float>, bedY: Float, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float, courseD: Float)]]

    private init(
        segments: [HydrologyChannelSegment],
        mainRiverSegmentCount: Int,
        tributaryCount: Int,
        watershedReachCount: Int,
        longitudinalSpacing: Float,
        terrainRefinementSpans: [(minD: Float, maxD: Float, step: Float)],
        bucketOrigin: Float,
        bucketCount: Int,
        bucketOffsets: [Int],
        bucketIndices: [Int],
        mainRiverChains: [[RiverNode]],
        wetTributaryChains: [[(pos: SIMD2<Float>, bedY: Float, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float, courseD: Float)]]
    ) {
        self.segments = segments
        self.mainRiverSegmentCount = mainRiverSegmentCount
        self.tributaryCount = tributaryCount
        self.watershedReachCount = watershedReachCount
        self.longitudinalSpacing = longitudinalSpacing
        self.terrainRefinementSpans = terrainRefinementSpans
        self.bucketOrigin = bucketOrigin
        self.bucketCount = bucketCount
        self.bucketOffsets = bucketOffsets
        self.bucketIndices = bucketIndices
        self.mainRiverChains = mainRiverChains
        self.wetTributaryChains = wetTributaryChains
    }

    // MARK: - Step 1: Generate Watershed-Partitioned Strictly-Downhill River & Tributary Network

    public static func generate(for course: Course) -> HydrologyTerrain {
        let totalDist = Float(max(40.0, course.totalDistance))
        let riverStep: Float = 12.0
        let nodeCount = max(4, Int(ceil((totalDist + 80.0) / riverStep)) + 1)

        // Sample road elevation & grade along the corridor
        var rawRoadY = [Float](repeating: 0, count: nodeCount)
        var rawCourseD = [Float](repeating: 0, count: nodeCount)
        var rawDrama = [Float](repeating: 1.0, count: nodeCount)
        var rawGrade = [Float](repeating: 0, count: nodeCount)

        for i in 0..<nodeCount {
            let d = -40.0 + Float(i) * riverStep
            let clampedD = Double(max(0, min(totalDist, d)))
            let s = course.sample(atDistance: clampedD)
            rawCourseD[i] = d
            rawRoadY[i] = s.position.y
            rawDrama[i] = s.mountainScale
            rawGrade[i] = Float(s.grade)
        }

        // Low-pass filter road elevation for clean macro watershed detection
        let smoothRadius = 7
        var smoothRoadY = [Float](repeating: 0, count: nodeCount)
        var smoothGrade = [Float](repeating: 0, count: nodeCount)
        for i in 0..<nodeCount {
            var ySum: Float = 0
            var gSum: Float = 0
            var wSum: Float = 0
            for k in -smoothRadius...smoothRadius {
                let idx = max(0, min(nodeCount - 1, i + k))
                let u = Float(k) / Float(smoothRadius + 1)
                let w = 1.0 - u * u
                ySum += rawRoadY[idx] * w
                gSum += rawGrade[idx] * w
                wSum += w
            }
            smoothRoadY[i] = ySum / wSum
            smoothGrade[i] = gSum / wSum
        }

        // 1A. Detect True Watershed Divides (Mountain Passes / Summits) & Valley Basins (Troughs)
        // A physical river NEVER flows uphill or crosses over a mountain summit!
        struct Extremum {
            let index: Int
            let isSummit: Bool   // true = watershed divide (high), false = valley basin (low)
            let y: Float
        }

        var rawExtrema: [Extremum] = []
        rawExtrema.append(Extremum(index: 0, isSummit: smoothRoadY[0] >= smoothRoadY[min(nodeCount - 1, 1)], y: smoothRoadY[0]))
        for i in 1..<(nodeCount - 1) {
            let prev = smoothRoadY[i - 1]
            let curr = smoothRoadY[i]
            let next = smoothRoadY[i + 1]
            if curr >= prev && curr > next {
                rawExtrema.append(Extremum(index: i, isSummit: true, y: curr))
            } else if curr <= prev && curr < next {
                rawExtrema.append(Extremum(index: i, isSummit: false, y: curr))
            }
        }
        rawExtrema.append(Extremum(
            index: nodeCount - 1,
            isSummit: smoothRoadY[nodeCount - 1] >= smoothRoadY[max(0, nodeCount - 2)],
            y: smoothRoadY[nodeCount - 1]
        ))

        // Enforce alternating summit/trough sequence and prune tiny bumps (< 4.5m prominence)
        var extrema: [Extremum] = []
        for ex in rawExtrema {
            if let last = extrema.last, last.isSummit == ex.isSummit {
                if (ex.isSummit && ex.y > last.y) || (!ex.isSummit && ex.y < last.y) {
                    extrema[extrema.count - 1] = ex
                }
            } else {
                extrema.append(ex)
            }
        }
        let minProminence: Float = 4.5
        var changed = true
        while changed && extrema.count > 2 {
            changed = false
            for k in 1..<(extrema.count - 1) {
                let dLeft = abs(extrema[k].y - extrema[k - 1].y)
                let dRight = abs(extrema[k + 1].y - extrema[k].y)
                if min(dLeft, dRight) < minProminence {
                    // Remove the shallow wiggle pair
                    if dLeft <= dRight && k >= 1 && k + 1 < extrema.count {
                        extrema.remove(at: k)
                        if k - 1 >= 0 && k < extrema.count && extrema[k - 1].isSummit == extrema[k].isSummit {
                            let keep = (extrema[k].isSummit ? (extrema[k].y > extrema[k - 1].y) : (extrema[k].y < extrema[k - 1].y)) ? k : (k - 1)
                            extrema.remove(at: keep == k ? (k - 1) : k)
                        }
                        changed = true
                        break
                    } else if k + 1 < extrema.count - 1 {
                        extrema.remove(at: k + 1)
                        if k < extrema.count - 1 && extrema[k].isSummit == extrema[k + 1].isSummit {
                            let keep = (extrema[k + 1].isSummit ? (extrema[k + 1].y > extrema[k].y) : (extrema[k + 1].y < extrema[k].y)) ? (k + 1) : k
                            extrema.remove(at: keep == k ? (k + 1) : k)
                        }
                        changed = true
                        break
                    }
                }
            }
        }

        // Precompute left-valley river centerline coordinates & base drops at every corridor node
        var basePos2 = [SIMD2<Float>](repeating: .zero, count: nodeCount)
        var baseRight2 = [SIMD2<Float>](repeating: SIMD2<Float>(1, 0), count: nodeCount)
        var baseTargetWaterY = [Float](repeating: 0, count: nodeCount)
        var baseClimbFactor = [Float](repeating: 0, count: nodeCount)

        for i in 0..<nodeCount {
            let d = rawCourseD[i]
            let clampedD = Double(max(0, min(totalDist, d)))
            let s = course.sample(atDistance: clampedD)
            let extraFwd: Float = d < 0 ? d : (d > totalDist ? d - totalDist : 0)
            let roadPos = s.position + s.tangent * extraFwd

            let climbFactor = smoothstep(0.015, 0.10, abs(smoothGrade[i]))
            let meander = sin(d * 0.0115 + 0.6) * 7.2
                        + sin(d * 0.027 - 1.2) * 3.0
                        + (fbm(x: d * 0.008, y: 3.1) - 0.5) * 6.5
            let riverLat = max(21.0, min(43.0, 27.5 + climbFactor * 5.0 + meander))

            let pos3 = roadPos - s.right * riverLat
            basePos2[i] = SIMD2<Float>(pos3.x, pos3.z)
            baseRight2[i] = SIMD2<Float>(s.right.x, s.right.z)
            baseClimbFactor[i] = climbFactor

            let targetDrop = 2.15 + climbFactor * 2.4 + (fbm(x: d * 0.006, y: 9.4) - 0.5) * 0.8
            let baseY = min(smoothRoadY[i], rawRoadY[i])
            baseTargetWaterY[i] = baseY - max(1.85, targetDrop)
        }

        // 1B. Build Strictly-Downhill Main River Reaches (Order 3) — ONE per Watershed Basin Slope!
        // Every chain is ordered strictly HIGHEST (headwater, index 0) -> LOWEST (valley outlet, last index)
        // so water ALWAYS flows strictly downhill (rushing TOWARD the cyclist on climbs, WITH the cyclist on descents!).
        var mainChains: [[RiverNode]] = []
        var segments: [HydrologyChannelSegment] = []
        segments.reserveCapacity(nodeCount * 6)
        var nextBranchID = 0

        // Track corridor node -> (chainIdx, localNodeIdx) so left tributaries know exact local downhill direction!
        var corridorRiverLookup = [(chainIdx: Int, nodeIdx: Int)?](repeating: nil, count: nodeCount)

        let passTrimNodes = 3  // Leave ~36m dry alpine saddle at each interior mountain pass!
        let minDropPerStep: Float = 0.06  // Guarantees strictly downhill gravity even across flat meadows

        for rIdx in 0..<max(1, extrema.count - 1) {
            let exA = extrema[rIdx]
            let exB = extrema[min(extrema.count - 1, rIdx + 1)]
            let loIdx = min(exA.index, exB.index)
            let hiIdx = max(exA.index, exB.index)
            guard hiIdx > loIdx else { continue }

            // Is the road climbing from loIdx -> hiIdx?
            // If yes, the river flows DOWNHILL BACKWARD (hiIdx -> loIdx), i.e., rushing TOWARD the climbing cyclist!
            // If no, the river flows DOWNHILL FORWARD (loIdx -> hiIdx), i.e., flowing WITH the descending cyclist!
            let isRoadClimbing = exB.y > exA.y + 0.5
            let isStartInteriorPass = (rIdx > 0) && exA.isSummit
            let isEndInteriorPass = (rIdx + 1 < extrema.count - 1) && exB.isSummit

            let trimStart = isStartInteriorPass ? min(hiIdx - 1, loIdx + passTrimNodes) : loIdx
            let trimEnd = isEndInteriorPass ? max(trimStart + 1, hiIdx - passTrimNodes) : hiIdx
            guard trimEnd > trimStart else { continue }

            // Ordered indices strictly from HIGHEST (headwater) -> LOWEST (outlet)
            let orderedIndices: [Int] = isRoadClimbing
                ? Array((trimStart...trimEnd).reversed())
                : Array(trimStart...trimEnd)
            guard orderedIndices.count >= 2 else { continue }

            let startsAtPassHeadwater = isRoadClimbing ? isEndInteriorPass : isStartInteriorPass
            let endsAtInteriorTrough = isRoadClimbing ? (rIdx > 0 && !exA.isSummit) : (rIdx + 1 < extrema.count - 1 && !exB.isSummit)

            // Enforce STRICT monotonic downhill waterY along orderedIndices (high -> low) while staying below road!
            var chainWaterY = [Float](repeating: 0, count: orderedIndices.count)
            chainWaterY[0] = baseTargetWaterY[orderedIndices[0]]
            for k in 1..<orderedIndices.count {
                let idx = orderedIndices[k]
                let desired = baseTargetWaterY[idx]
                // Never rise uphill; drop at least minDropPerStep per 12m segment!
                chainWaterY[k] = min(desired, chainWaterY[k - 1] - minDropPerStep)
            }

            // Build strictly downhill RiverNodes with natural Strahler width growth (narrow headwaters -> broad valley river)
            let chainIndex = mainChains.count
            var chain: [RiverNode] = []
            chain.reserveCapacity(orderedIndices.count + 5)

            var cumDownstreamDist: Float = 0
            for k in 0..<orderedIndices.count {
                let idx = orderedIndices[k]
                let pos = basePos2[idx]
                if k > 0 {
                    cumDownstreamDist += simd_length(pos - basePos2[orderedIndices[k - 1]])
                }

                // Downstream widening: headwater streams below a mountain pass start narrow (~1.3..2.5m)
                // and widen gracefully as tributaries feed in toward the valley floor (~6.5..9.5m)!
                let headwaterT: Float = startsAtPassHeadwater
                    ? smoothstep(0.0, 210.0, cumDownstreamDist)
                    : smoothstep(-80.0, 140.0, cumDownstreamDist)
                let valleyWidth = 6.2 + (1.0 - baseClimbFactor[idx]) * 3.0 + sin(rawCourseD[idx] * 0.021) * 0.9
                var halfW = 1.65 + (valleyWidth - 1.65) * headwaterT
                let isTip = (k == 0 && startsAtPassHeadwater)
                if isTip {
                    halfW = 0.65
                } else if k == 1 && startsAtPassHeadwater {
                    halfW = min(halfW, 1.45)
                }

                let wY = isTip ? (chainWaterY[k] - 0.18) : chainWaterY[k]
                let bedDepth: Float = (0.75 + 0.95 * headwaterT) + (1.0 - baseClimbFactor[idx]) * 0.35
                let bedY = wY - bedDepth

                let prevK = max(0, k - 1)
                let nextK = min(orderedIndices.count - 1, k + 1)
                let segHoriz = max(1.0, simd_length(basePos2[orderedIndices[nextK]] - basePos2[orderedIndices[prevK]]))
                let localSlope = max(0.002, (chainWaterY[prevK] - chainWaterY[nextK]) / segHoriz)

                corridorRiverLookup[idx] = (chainIdx: chainIndex, nodeIdx: chain.count)
                chain.append(RiverNode(
                    pos: pos,
                    bedY: bedY,
                    waterY: wY,
                    halfW: halfW,
                    downstreamDist: cumDownstreamDist,
                    courseD: rawCourseD[idx],
                    slope: localSlope,
                    isHeadwaterTip: isTip
                ))
            }

            // At an interior valley trough (basin low), add a scenic outlet bend curving smoothly out left
            // so the river visibly drains downhill out of the valley canyon rather than ending abruptly!
            if endsAtInteriorTrough, let lastNode = chain.last, let prevNode = chain.dropLast().last {
                let lastIdx = orderedIndices.last!
                let outward = simd_normalize(-baseRight2[lastIdx])
                let curTang = simd_normalize(lastNode.pos - prevNode.pos)
                var outPos = lastNode.pos
                var outWaterY = lastNode.waterY
                var outDist = lastNode.downstreamDist
                var outHalfW = lastNode.halfW
                for stepIdx in 1...4 {
                    let frac = Float(stepIdx) / 4.0
                    let dir = simd_normalize(curTang * (1.0 - frac * 0.85) + outward * (0.35 + frac * 0.95))
                    let stepLen: Float = 16.0
                    outPos = outPos + dir * stepLen
                    outWaterY -= 0.48
                    outDist += stepLen
                    outHalfW = min(11.5, outHalfW + 0.45)
                    chain.append(RiverNode(
                        pos: outPos,
                        bedY: outWaterY - 1.85,
                        waterY: outWaterY,
                        halfW: outHalfW,
                        downstreamDist: outDist,
                        courseD: lastNode.courseD,
                        slope: 0.03,
                        isHeadwaterTip: false
                    ))
                }
            }

            let branchID = nextBranchID
            nextBranchID += 1
            for k in 0..<(chain.count - 1) {
                let a = chain[k]
                let b = chain[k + 1]
                segments.append(HydrologyChannelSegment(
                    p0: a.pos, p1: b.pos,
                    y0: a.bedY, y1: b.bedY,
                    waterY0: a.waterY, waterY1: b.waterY,
                    halfWidth0: a.halfW, halfWidth1: b.halfW,
                    valleySpan: 68.0,
                    courseDistMid: (a.courseD + b.courseD) * 0.5,
                    branchID: branchID,
                    order: 3,
                    isWet: true,
                    downstreamDist0: a.downstreamDist,
                    downstreamDist1: b.downstreamDist
                ))
            }
            mainChains.append(chain)
        }
        let mainSegCount = segments.count

        // 1C. Grow Dendritic Tributaries (Order 2 creeks + Order 1 gullies) following Playfair's Law!
        // Every tributary enters the main river at an ACUTE ANGLE POINTING STRICTLY DOWNSTREAM,
        // and its water ribbon is ordered strictly HIGHEST (headwater) -> LOWEST (confluence)!
        var tributaryCount = 0
        var wetChains: [[(pos: SIMD2<Float>, bedY: Float, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float, courseD: Float)]] = []
        var rawLeftConfluenceSpans: [(minD: Float, maxD: Float)] = []

        func spawnTributary(
            startPos: SIMD2<Float>,
            startY: Float,
            startLat: Float,
            outwardDir: SIMD2<Float>,
            upstreamBiasDir: SIMD2<Float>,   // points UPSTREAM along main river so Y-junction opens upstream & points downstream!
            fwdDir: SIMD2<Float>,
            courseD: Float,
            drama: Float,
            seed: Float,
            isLeftValley: Bool,
            parentRiverSlope: Float = 0.0
        ) {
            let branchID = nextBranchID
            nextBranchID += 1
            tributaryCount += 1

            let side: Float = isLeftValley ? -1.0 : 1.0
            let clampedDrama = clamp(drama, 0.7, 1.35)

            let hAngle = hash21(seed * 1.73, isLeftValley ? 11.3 : 29.7)
            let hLen = hash21(seed * 3.17, isLeftValley ? 17.9 : 41.1)
            let hSteep = hash21(seed * 5.23, isLeftValley ? 23.1 : 53.3)

            // Playfair's Law: walk uphill into the mountains biased strictly UPSTREAM (+upstreamBiasDir)
            // by 26°..50°, so water flowing down the tributary ALWAYS joins the river at an acute downstream angle!
            let upstreamSkew = 0.46 + hAngle * 0.56
            var dir = simd_normalize(outwardDir + upstreamBiasDir * upstreamSkew)

            let segCount = 7
            let totalReach: Float = 160.0 + hLen * 70.0
            let segLen = totalReach / Float(segCount)
            let baseRise = (24.0 + hSteep * 28.0) * clampedDrama

            var curP = startPos
            var curY = startY
            var prevLegEndHW: Float = isLeftValley ? 1.85 : 1.55
            var uphillNodes: [(pos: SIMD2<Float>, bedY: Float, waterY: Float, halfW: Float, isWet: Bool, slope: Float, courseD: Float)] = [
                (pos: startPos, bedY: startY, waterY: startY + 0.58, halfW: prevLegEndHW, isWet: true, slope: 0.12, courseD: courseD)
            ]

            for sIdx in 0..<segCount {
                let t0 = Float(sIdx) / Float(segCount)
                let t1 = Float(sIdx + 1) / Float(segCount)

                let bend = (hash21(seed * 2.9 + Float(sIdx) * 7.1, isLeftValley ? 3.7 : 8.9) - 0.5) * 0.36
                let cB = cos(bend), sB = sin(bend)
                dir = simd_normalize(SIMD2<Float>(dir.x * cB - dir.y * sB, dir.x * sB + dir.y * cB))
                if simd_dot(dir, outwardDir) < 0.45 {
                    dir = simd_normalize(dir + outwardDir * 0.55)
                }

                let nextP = curP + dir * segLen
                let nextLat = startLat + simd_dot(nextP - startPos, outwardDir)
                let nextProjD = courseD + simd_dot(nextP - startPos, fwdDir)
                let localSample = course.sample(atDistance: Double(max(0, min(totalDist, nextProjD))))

                // Guarantee the tributary bed is ALWAYS incised cleanly below the surrounding mountain slope
                let envAtNext = computeMacroEnvelopeY(
                    roadY: localSample.position.y,
                    side: side,
                    lateralDist: max(12.0, nextLat),
                    drama: clamp(localSample.mountainScale, 0.7, 1.35),
                    p: nextP
                )
                let targetFluvialY = startY + baseRise * pow(t1, 1.38)
                // Deeply incise steep mountain tributaries into real rocky V-ravines (not shallow perched ditches!)
                let carvedCeiling = envAtNext - (2.8 + t1 * 4.4)
                // Strictly rising uphill (on left-valley confluences >= 0.44m per leg -> >= 0.11m per sub-step so
                // downhill 0.08m clamp never sinks the confluence). On sIdx == 0, aim to match the parent river's
                // upstream slope, while strictly respecting `carvedCeiling` so tributaries never perch above terrain.
                let legUpstreamProj = max(0.0, simd_dot(nextP - curP, upstreamBiasDir))
                let parentSlopeTargetY: Float = (isLeftValley && sIdx == 0) ? (curY + parentRiverSlope * legUpstreamProj + 0.18) : targetFluvialY
                let minLegRise: Float = isLeftValley ? 0.44 : 0.35
                let nextY = max(curY + minLegRise, min(max(targetFluvialY, parentSlopeTargetY), carvedCeiling))

                // Hydraulic geometry: steep mountain torrents cut narrow gorges rather than broad rivers!
                // Carry prevLegEndHW across segment joins for continuous width (zero step jumps at joins).
                let legEstSlope = max(0.0, (nextY - curY) / max(1.0, segLen))
                let steepNarrow: Float = 1.0 / (1.0 + max(0.0, legEstSlope - 0.08) * 2.2)
                let w0 = prevLegEndHW
                let mouthStartW: Float = isLeftValley ? 1.85 : 1.55
                let widthTaper: Float = isLeftValley ? 0.90 : 0.80
                let minLegW: Float = (isLeftValley && sIdx == 0) ? 1.25 : 0.72
                let w1 = max(minLegW, (mouthStartW - t1 * widthTaper) * steepNarrow)
                prevLegEndHW = w1
                let isDeeplyIncised = (envAtNext - nextY) > 1.4
                let isPerennial = (isLeftValley ? (sIdx < 3) : (sIdx < 2 && isDeeplyIncised))
                let dDown0 = totalReach - Float(sIdx + 1) * segLen
                let dDown1 = totalReach - Float(sIdx) * segLen
                let waterOff0: Float = isPerennial ? (0.58 * (1.0 - t0 * 0.28)) : -0.5
                let waterOff1: Float = isPerennial ? (0.58 * (1.0 - t1 * 0.28)) : -0.5

                if isPerennial {
                    // Subdivide each ~25m wet tributary leg into 4 sinuous step-pool cascade sub-segments (~6m each!)
                    // so hillside streams snake organically down ravines with rock-step drops & pools (no straight chutes!).
                    let subDiv = 4
                    let legDir = simd_normalize(nextP - curP)
                    let legPerp = SIMD2<Float>(-legDir.y, legDir.x)
                    let legRise = max(0.25, nextY - curY)
                    let meandAmp: Float = 0.95 + hash21(seed * 7.3 + Float(sIdx), 13.7) * 0.85

                    var prevSubP = curP
                    var prevSubBedY = curY
                    var prevSubWaterY = curY + waterOff0
                    var prevSubHW = w0
                    var prevSubDistDown = dDown1

                    for sub in 1...subDiv {
                        let f = Float(sub) / Float(subDiv)
                        let globalT = t0 + (t1 - t0) * f
                        // Organic S-meander vanishes at confluence (sIdx == 0 && sub == 0) and leg joins for C0 continuity
                        let envS = sin(f * .pi)
                        let sSign: Float = ((sIdx + sub) % 2 == 0) ? 1.0 : -1.0
                        let latOff = envS * meandAmp * (0.65 * sin(f * .pi * 2.0 + seed * 1.7) + 0.35 * sSign)
                        let subP = curP + (nextP - curP) * f + legPerp * latOff

                        // Smooth C1 ravine bed in terrain segments (step-pool drops are sculpted into buildIndexedWaterMesh!)
                        // Left-valley min +0.09m rise per sub-step guarantees reversing with -0.08m never sinks the confluence.
                        let minSubRise: Float = isLeftValley ? 0.09 : 0.06
                        let subBedY = max(prevSubBedY + minSubRise, curY + legRise * f)
                        let subWaterOff = 0.58 * (1.0 - globalT * 0.28)
                        let subWaterY = max(prevSubWaterY + minSubRise, subBedY + subWaterOff)

                        // Gentle organic fluvial width breathing (constricted on steep cascade chutes!)
                        let swell: Float = 1.0 + 0.14 * sin(f * .pi * 2.0 + seed * 1.7)
                        let baseW = w0 + (w1 - w0) * f
                        let subHW = max(0.52, baseW * swell)

                        let subSegLen = max(0.5, simd_length(subP - prevSubP))
                        let subSlope = max(0.015, (subWaterY - prevSubWaterY) / subSegLen)
                        let subDistDown = max(0.0, dDown1 - f * segLen)

                        let subNodeD = clamp(courseD + simd_dot(subP - startPos, fwdDir), 0, totalDist)
                        uphillNodes.append((pos: subP, bedY: subBedY, waterY: subWaterY, halfW: subHW, isWet: true, slope: subSlope, courseD: subNodeD))

                        let subProjD = courseD + simd_dot(0.5 * (prevSubP + subP) - startPos, fwdDir)
                        segments.append(HydrologyChannelSegment(
                            p0: subP, p1: prevSubP,
                            y0: subBedY, y1: prevSubBedY,
                            waterY0: subWaterY, waterY1: prevSubWaterY,
                            halfWidth0: subHW, halfWidth1: prevSubHW,
                            valleySpan: 42.0 - globalT * 10.0,
                            courseDistMid: subProjD,
                            branchID: branchID,
                            order: 2,
                            isWet: true,
                            downstreamDist0: subDistDown,
                            downstreamDist1: prevSubDistDown
                        ))

                        prevSubP = subP
                        prevSubBedY = subBedY
                        prevSubWaterY = subWaterY
                        prevSubHW = subHW
                        prevSubDistDown = subDistDown
                    }
                } else {
                    // Store dry upper mountain ravine segment oriented STRICTLY DOWNHILL (p0 = higher nextP -> p1 = lower curP)!
                    let projD = courseD + simd_dot(0.5 * (curP + nextP) - startPos, fwdDir)
                    segments.append(HydrologyChannelSegment(
                        p0: nextP, p1: curP,
                        y0: nextY, y1: curY,
                        waterY0: nextY + waterOff1, waterY1: curY + waterOff0,
                        halfWidth0: w1, halfWidth1: w0,
                        valleySpan: 42.0 - t0 * 10.0,
                        courseDistMid: projD,
                        branchID: branchID,
                        order: 2,
                        isWet: false,
                        downstreamDist0: dDown0,
                        downstreamDist1: dDown1
                    ))
                }

                // Spawn Order-1 dendritic alpine gullies/rills branching off mid-slope nodes
                if sIdx == 1 || sIdx == 3 || sIdx == 4 {
                    let forkSide: Float = (sIdx % 2 == 0 ? 1.0 : -1.0) * (hAngle > 0.5 ? 1.0 : -1.0)
                    let forkBranchID = nextBranchID
                    nextBranchID += 1
                    let forkAngle: Float = forkSide * (0.55 + hash21(seed + Float(sIdx) * 13.1, 7.3) * 0.30)
                    let cF = cos(forkAngle), sF = sin(forkAngle)
                    var fDir = simd_normalize(SIMD2<Float>(dir.x * cF - dir.y * sF, dir.x * sF + dir.y * cF))
                    if simd_dot(fDir, outwardDir) < 0.25 {
                        fDir = simd_normalize(fDir + outwardDir * 0.45)
                    }

                    var fp = nextP
                    var fy = nextY
                    let fSegs = 3
                    let fLen: Float = 24.0 + hash21(seed * 4.1 + Float(sIdx), 19.3) * 16.0
                    let fRise: Float = (10.0 + hSteep * 14.0) * clampedDrama
                    for fs in 0..<fSegs {
                        let ft1 = Float(fs + 1) / Float(fSegs)
                        let fNextP = fp + fDir * fLen
                        let fNextY = nextY + fRise * pow(ft1, 1.28)
                        let fProjD = courseD + simd_dot(0.5 * (fp + fNextP) - startPos, fwdDir)
                        segments.append(HydrologyChannelSegment(
                            p0: fNextP, p1: fp,
                            y0: fNextY, y1: fy,
                            waterY0: fNextY - 0.5, waterY1: fy - 0.5,
                            halfWidth0: max(0.35, 0.9 - ft1 * 0.45),
                            halfWidth1: max(0.45, 1.1 - ft1 * 0.45),
                            valleySpan: 24.0,
                            courseDistMid: fProjD,
                            branchID: forkBranchID,
                            order: 1,
                            isWet: false,
                            downstreamDist0: 0,
                            downstreamDist1: fLen
                        ))
                        fp = fNextP
                        fy = fNextY
                    }
                }

                curP = nextP
                curY = nextY
            }

            // Convert perennial tributary chain to STRICTLY DOWNHILL order (headwater -> confluence)!
            if uphillNodes.count >= 2 {
                let downhill = Array(uphillNodes.reversed())
                var wetChain: [(pos: SIMD2<Float>, bedY: Float, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float, courseD: Float)] = []
                wetChain.reserveCapacity(downhill.count)
                var distDown: Float = 0
                for k in 0..<downhill.count {
                    if k > 0 {
                        distDown += simd_length(downhill[k].pos - downhill[k - 1].pos)
                    }
                    // Ensure strictly decreasing waterY & bedY downhill along wetChain
                    let prevY = wetChain.last?.waterY ?? (downhill[k].waterY + 0.5)
                    let wY = k == 0 ? downhill[k].waterY : min(downhill[k].waterY, prevY - 0.08)
                    let prevBedY = wetChain.last?.bedY ?? (downhill[k].bedY + 0.5)
                    let bY = k == 0 ? min(downhill[k].bedY, wY - 0.22) : min(min(downhill[k].bedY, prevBedY - 0.04), wY - 0.18)
                    let hw = k == 0 ? min(downhill[k].halfW, 0.55) : downhill[k].halfW
                    wetChain.append((pos: downhill[k].pos, bedY: bY, waterY: wY, halfW: hw, downstreamDist: distDown, slope: downhill[k].slope, courseD: downhill[k].courseD))
                }
                wetChains.append(wetChain)
                if isLeftValley {
                    // Record the terrain-ring courseD span covering the final 20 m into the confluence mouth
                    // (compensating for terrainLateralDir bend shift on curves) so longer courses locally refine
                    // terrain rings to ~2.8 m across every mouth instead of bridging over tributaries.
                    var minRingD = Float.greatestFiniteMagnitude
                    var maxRingD = -Float.greatestFiniteMagnitude
                    var distFromMouth: Float = 0
                    for idx in stride(from: wetChain.count - 1, through: 0, by: -1) {
                        let n = wetChain[idx]
                        if idx < wetChain.count - 1 {
                            distFromMouth += simd_length(n.pos - wetChain[idx + 1].pos)
                        }
                        var ringD = clamp(n.courseD, 0, totalDist)
                        for _ in 0..<3 {
                            let cs = course.sample(atDistance: Double(ringD))
                            let rel = n.pos - SIMD2<Float>(cs.position.x, cs.position.z)
                            let tang2 = SIMD2<Float>(cs.tangent.x, cs.tangent.z)
                            let right2 = SIMD2<Float>(cs.right.x, cs.right.z)
                            let estLat = max(5.5, -simd_dot(rel, right2))
                            let latDir3 = Self.terrainLateralDir(sampleRight: cs.right, lat: estLat)
                            let latDir2 = SIMD2<Float>(latDir3.x, latDir3.z)
                            // Exact 2x2 intersection of ring ray (cs.pos + deltaD*tang2 - lat*latDir2 == n.pos)
                            let det = tang2.y * latDir2.x - tang2.x * latDir2.y
                            if abs(det) > 1e-4 {
                                let deltaD = (rel.y * latDir2.x - rel.x * latDir2.y) / det
                                ringD = clamp(ringD + deltaD, 0, totalDist)
                            }
                        }
                        minRingD = min(minRingD, ringD)
                        maxRingD = max(maxRingD, ringD)
                        if distFromMouth >= 19.0 { break }
                    }
                    if minRingD <= maxRingD {
                        rawLeftConfluenceSpans.append((
                            minD: max(0, minRingD - 2.0),
                            maxD: min(totalDist, maxRingD + 2.0)
                        ))
                    }
                }
            }
        }

        // Spawn Left-side tributaries branching uphill off active Main River reaches (skipping dry mountain passes!)
        let baseRingSpacing = max(Float(2.8), totalDist / 6200.0)
        // Up to ~17.6 km (baseRingSpacing <= 2.85 m), uniform 2.8 m rings already resolve every confluence
        // with zero extra rings. On longer rides, cap left-valley tributary count around ~115 so localized
        // 2.8 m confluence refinement + 6.5 m main-river transition refinement both stay comfortably inside
        // the 6,400-ring budget while keeping background spacing close to HEAD.
        let leftTribLongScale: Float = baseRingSpacing > 2.85 ? max(1.0, totalDist / 8_500.0) : 1.0
        var dLeft: Float = 16.0
        var leftSeed: Float = 1.0
        while dLeft < totalDist + 20.0 {
            let nodeIdx = max(0, min(nodeCount - 1, Int(((dLeft + 40.0) / riverStep).rounded())))
            if let ref = corridorRiverLookup[nodeIdx] {
                let chain = mainChains[ref.chainIdx]
                let nIdx = ref.nodeIdx
                // Skip right at the very tip of a headwater spring
                if nIdx >= 1 && nIdx < chain.count - 1 {
                    let riverNode = chain[nIdx]
                    let downhillTang = simd_normalize(chain[min(chain.count - 1, nIdx + 1)].pos - chain[max(0, nIdx - 1)].pos)
                    let s = course.sample(atDistance: Double(max(0, min(totalDist, dLeft))))
                    let outward = simd_normalize(SIMD2<Float>(-s.right.x, -s.right.z))
                    let fwd = simd_normalize(SIMD2<Float>(s.tangent.x, s.tangent.z))
                    let startPos = riverNode.pos + outward * (riverNode.halfW * 0.12)
                    let startLat = simd_length(startPos - SIMD2<Float>(s.position.x, s.position.z))
                    let upstreamNode = chain[max(0, nIdx - 1)]
                    let upstreamSlope = max(
                        riverNode.slope,
                        (upstreamNode.waterY - riverNode.waterY) / max(1.0, simd_length(upstreamNode.pos - riverNode.pos))
                    )
                    spawnTributary(
                        startPos: startPos,
                        startY: riverNode.waterY - 0.58,
                        startLat: startLat,
                        outwardDir: outward,
                        upstreamBiasDir: -downhillTang,
                        fwdDir: fwd,
                        courseD: dLeft,
                        drama: s.mountainScale,
                        seed: leftSeed,
                        isLeftValley: true,
                        parentRiverSlope: upstreamSlope
                    )
                }
            }
            let jitter = hash21(leftSeed * 2.3, 4.1) * 30.0
            dLeft += (58.0 + jitter) * leftTribLongScale
            leftSeed += 1.0
        }

        // Spawn Right-side mountain creeks & ravines climbing from right meadow draws into the massif
        var dRight: Float = 28.0
        var rightSeed: Float = 100.0
        while dRight < totalDist + 20.0 {
            let s = course.sample(atDistance: Double(max(0, min(totalDist, dRight))))
            let outward = simd_normalize(SIMD2<Float>(s.right.x, s.right.z))
            let fwd = simd_normalize(SIMD2<Float>(s.tangent.x, s.tangent.z))
            // Point uphill along local grade direction so right draws also match watershed slope
            let upstreamBias = s.grade >= 0 ? fwd : -fwd
            let startLat: Float = 24.0 + hash21(rightSeed * 1.9, 6.7) * 10.0
            let startPos3 = s.position + s.right * startLat
            let startPos2 = SIMD2<Float>(startPos3.x, startPos3.z)
            let envStart = computeMacroEnvelopeY(
                roadY: s.position.y,
                side: 1.0,
                lateralDist: startLat,
                drama: clamp(s.mountainScale, 0.7, 1.35),
                p: startPos2
            )
            spawnTributary(
                startPos: startPos2,
                startY: envStart - 2.1,
                startLat: startLat,
                outwardDir: outward,
                upstreamBiasDir: upstreamBias,
                fwdDir: fwd,
                courseD: dRight,
                drama: s.mountainScale,
                seed: rightSeed,
                isLeftValley: false
            )
            let jitter = hash21(rightSeed * 3.1, 9.7) * 28.0
            dRight += 56.0 + jitter
            rightSeed += 1.0
        }

        // 1D. Build Flat CSR Corridor Spatial Buckets for Zero-ARC-Contention Parallel Queries
        let bucketSize: Float = 32.0
        let bucketOrigin: Float = -128.0
        let bucketCount = max(4, Int(ceil((totalDist + 320.0) / bucketSize)) + 2)
        var tempBuckets = [[Int]](repeating: [], count: bucketCount)

        for (segIdx, seg) in segments.enumerated() {
            let b = max(0, min(bucketCount - 1, Int(floor((seg.courseDistMid - bucketOrigin) / bucketSize))))
            tempBuckets[b].append(segIdx)
        }

        var bucketOffsets = [Int](repeating: 0, count: bucketCount + 1)
        var bucketIndices: [Int] = []
        bucketIndices.reserveCapacity(segments.count)
        for b in 0..<bucketCount {
            bucketOffsets[b] = bucketIndices.count
            bucketIndices.append(contentsOf: tempBuckets[b])
        }
        bucketOffsets[bucketCount] = bucketIndices.count

        // Build merged localized terrain refinement spans on longer courses (baseRingSpacing > 2.85 m):
        // - 2.8 m across every left-valley wet tributary confluence mouth
        // - 7.5 m across steep concave grade breaks, narrow chutes & sharp lateral bends on the main river
        //   (budget-capped <= 360 rings so total rings always stay <= 6,400 with near-HEAD background spacing).
        var mergedSpans: [(minD: Float, maxD: Float, step: Float)] = []
        var ringSpacing = baseRingSpacing
        if baseRingSpacing > 2.85 {
            var allRawSpans: [(minD: Float, maxD: Float, step: Float)] = rawLeftConfluenceSpans.map {
                (minD: $0.minD, maxD: $0.maxD, step: Float(2.8))
            }
            if baseRingSpacing > 6.5 {
                var riverCandidates: [(minD: Float, maxD: Float, severity: Float)] = []
                for chain in mainChains where chain.count >= 3 {
                    for k in 1..<(chain.count - 1) {
                        let prev = chain[k - 1]
                        let cur = chain[k]
                        let next = chain[k + 1]
                        if cur.courseD < 0 || cur.courseD > totalDist { continue }
                        let dIn = cur.pos - prev.pos
                        let dOut = next.pos - cur.pos
                        let lenIn = max(1.0, simd_length(dIn))
                        let lenOut = max(1.0, simd_length(dOut))
                        let slopeIn = (prev.waterY - cur.waterY) / lenIn
                        let slopeOut = (cur.waterY - next.waterY) / lenOut
                        let concavity = max(0.0, slopeIn - slopeOut)
                        let bendDot = simd_dot(dIn / lenIn, dOut / lenOut)
                        let bendAngle = acos(max(-1.0, min(1.0, bendDot))) // radians
                        let narrowSteep: Float = (cur.halfW < 4.5 && cur.slope > 0.055) ? (cur.slope * 2.0) : 0.0
                        let severity = concavity * 8.0 + max(0.0, bendAngle - 0.14) * 3.0 + narrowSteep
                        if severity > 0.16 {
                            // Map river node pos to exact terrain ringD on curves
                            var ringD = clamp(cur.courseD, 0, totalDist)
                            for _ in 0..<2 {
                                let cs = course.sample(atDistance: Double(ringD))
                                let rel = cur.pos - SIMD2<Float>(cs.position.x, cs.position.z)
                                let tang2 = SIMD2<Float>(cs.tangent.x, cs.tangent.z)
                                let right2 = SIMD2<Float>(cs.right.x, cs.right.z)
                                let estLat = max(5.5, -simd_dot(rel, right2))
                                let latDir3 = Self.terrainLateralDir(sampleRight: cs.right, lat: estLat)
                                let latDir2 = SIMD2<Float>(latDir3.x, latDir3.z)
                                let det = tang2.y * latDir2.x - tang2.x * latDir2.y
                                if abs(det) > 1e-4 {
                                    ringD = clamp(ringD + (rel.y * latDir2.x - rel.x * latDir2.y) / det, 0, totalDist)
                                }
                            }
                            let spanMin = max(0, min(cur.courseD, ringD) - 12.0)
                            let spanMax = min(totalDist, max(cur.courseD, ringD) + 12.0)
                            riverCandidates.append((minD: spanMin, maxD: spanMax, severity: severity))
                        }
                    }
                }
                // Merge adjacent river candidates first, keeping peak severity per cluster, then take top budget-fitting clusters
                let sortedRiver = riverCandidates.sorted { $0.minD < $1.minD }
                var clusteredRiver: [(minD: Float, maxD: Float, severity: Float)] = []
                for c in sortedRiver {
                    if let last = clusteredRiver.last, c.minD <= last.maxD + 6.5 {
                        clusteredRiver[clusteredRiver.count - 1].maxD = max(last.maxD, c.maxD)
                        clusteredRiver[clusteredRiver.count - 1].severity = max(last.severity, c.severity)
                    } else {
                        clusteredRiver.append(c)
                    }
                }
                let mainStep: Float = 7.5
                var mainRingBudget = 360
                for cluster in clusteredRiver.sorted(by: { $0.severity > $1.severity }) {
                    let cost = max(2, Int(ceil((cluster.maxD - cluster.minD) / mainStep)) + 1)
                    if cost <= mainRingBudget {
                        allRawSpans.append((minD: cluster.minD, maxD: cluster.maxD, step: mainStep))
                        mainRingBudget -= cost
                    }
                }
            }

            if !allRawSpans.isEmpty {
                // Sort and split/merge overlapping spans while preserving the finer step (2.8 m) inside confluences
                let sorted = allRawSpans.sorted { $0.minD < $1.minD }
                for span in sorted {
                    if let last = mergedSpans.last, span.minD <= last.maxD + 2.8 {
                        if abs(last.step - span.step) < 0.1 {
                            mergedSpans[mergedSpans.count - 1].maxD = max(last.maxD, span.maxD)
                        } else if span.step < last.step {
                            // Finer confluence span overrides the overlapped portion of a coarser river span
                            let prevMax = last.maxD
                            if span.minD > last.minD + 0.5 {
                                mergedSpans[mergedSpans.count - 1].maxD = span.minD
                                mergedSpans.append(span)
                            } else {
                                mergedSpans[mergedSpans.count - 1] = (minD: last.minD, maxD: max(last.minD, span.maxD), step: span.step)
                            }
                            if prevMax > span.maxD + 0.5 {
                                mergedSpans.append((minD: span.maxD, maxD: prevMax, step: last.step))
                            }
                        } else {
                            // Coarser river span extends past the end of a finer confluence span
                            if span.maxD > last.maxD + 0.5 {
                                mergedSpans.append((minD: last.maxD, maxD: span.maxD, step: span.step))
                            }
                        }
                    } else {
                        mergedSpans.append(span)
                    }
                }
                var refinedRings = 0
                var refinedLen: Float = 0
                for span in mergedSpans {
                    let len = max(0, span.maxD - span.minD)
                    refinedLen += len
                    refinedRings += max(2, Int(ceil(len / span.step)) + 1)
                }
                let remainingLen = max(1.0, totalDist - refinedLen)
                let remainingBudget = max(1400, 6220 - refinedRings)
                ringSpacing = max(Float(2.8), remainingLen / Float(remainingBudget))
            }
        }
        return HydrologyTerrain(
            segments: segments,
            mainRiverSegmentCount: mainSegCount,
            tributaryCount: tributaryCount,
            watershedReachCount: mainChains.count,
            longitudinalSpacing: ringSpacing,
            terrainRefinementSpans: mergedSpans,
            bucketOrigin: bucketOrigin,
            bucketCount: bucketCount,
            bucketOffsets: bucketOffsets,
            bucketIndices: bucketIndices,
            mainRiverChains: mainChains,
            wetTributaryChains: wetChains
        )
    }

    // MARK: - Step 2: C1-Continuous Hydrology-First Terrain Evaluation (Smooth-Min Fluvial Field)

    /// Smoothly blends the terrain lateral axis from road-right toward +X between 14 m and 48 m out so
    /// valley mesh rings never self-intersect on tight bends.
    public static func terrainLateralDir(sampleRight: SIMD3<Float>, lat: Float) -> SIMD3<Float> {
        let bendBlend = smoothstep(14.0, 48.0, lat)
        return simd_normalize(sampleRight * (1.0 - bendBlend) + SIMD3<Float>(1, 0, 0) * bendBlend)
    }

    /// Evaluates terrain elevation and hydrological/geomorphological attributes at any point off the road.
    /// Uses C1-continuous polynomial smooth-minimum (`smin`) over river & tributary valley profiles so
    /// dendritic ravines and interfluve watershed divides blend seamlessly with zero Voronoi cliff discontinuities.
    public func evaluate(
        sample: CourseSample,
        side: Float,
        lateralDist: Float,
        lateralDir: SIMD3<Float>? = nil
    ) -> HydrologyTerrainSample {
        let dir = lateralDir ?? Self.terrainLateralDir(sampleRight: sample.right, lat: lateralDist)
        let base = sample.position + dir * (side * lateralDist)
        if lateralDist <= 5.55 {
            return HydrologyTerrainSample(
                position: base + SIMD3<Float>(0, -0.32, 0),
                relH: -0.32,
                wetness: 0.0,
                gullyConcavity: 0.0,
                sediment: 0.35,
                ridgeExposure: 0.0,
                isUnderwater: false,
                waterDepth: 0.0
            )
        }

        let p = SIMD2<Float>(base.x, base.z)
        let courseD = Float(sample.distance)
        let drama = clamp(sample.mountainScale, 0.7, 1.35)
        let roadY = sample.position.y

        // Query nearby corridor buckets (±6 buckets = ±192m along corridor so curved outer ridges never clip a segment)
        let maxBucket = max(0, bucketCount - 1)
        let centerB = max(0, min(maxBucket, Int(floor((courseD - bucketOrigin) / bucketSize))))
        let bMin = max(0, centerB - 6)
        let bMax = min(maxBucket, centerB + 6)

        // Smooth domain-warped world coordinates (low-frequency macro mountains + crisp weathered ridges)
        let warpX = (fbm(x: p.x * 0.0075 + 4.2, y: p.y * 0.0075 - 1.7) - 0.5) * 24.0
        let warpZ = (fbm(x: p.x * 0.0075 - 7.3, y: p.y * 0.0075 + 5.9) - 0.5) * 24.0
        let wp = SIMD2<Float>(p.x + warpX, p.y + warpZ)

        let macroRidge = ridgedNoise(x: wp.x * 0.0052, y: wp.y * 0.0052)
        let rollingFbm = fbm(x: p.x * 0.018, y: p.y * 0.018)

        // 2A. Macro Valley & Mountain Envelope (shared with tributary carving!)
        let farLatNorm = clamp((lateralDist - 5.55) / 235.0, 0.0, 1.0)
        let envelopeY = computeMacroEnvelopeY(roadY: roadY, side: side, lateralDist: lateralDist, drama: drama, p: p)

        // 2B. Smooth-Min Fluvial Carving from the Dendritic River & Tributary Network!
        var carvedY = envelopeY
        var riverDist: Float = 1e6
        var riverHalfW: Float = 7.0
        var riverWaterY: Float = roadY - 2.6
        var riverBedY: Float = roadY - 4.2

        var tribD1: Float = 1e6
        var tribD2: Float = 1e6
        var bestTribBranch: Int = -1

        var maxWetness: Float = 0.0
        var maxGully: Float = 0.0
        var maxSediment: Float = 0.0
        var isUnderwater = false
        var waterSurfaceY: Float = -Float.greatestFiniteMagnitude
        var wetTribSurfaceY: Float = Float.greatestFiniteMagnitude
        var wetTribWaterY: Float = -Float.greatestFiniteMagnitude
        var wetTribBreachMask: Float = 0.0

        // Lazily evaluate organic bank meander & point-bar asymmetry at most once per point (skipped on dry far slopes)
        var bankNoiseLoaded = false
        var bankN1: Float = 0.0
        var barAsym: Float = 0.5
        @inline(__always)
        func ensureBankNoise() {
            if !bankNoiseLoaded {
                bankN1 = fbm(x: p.x * 0.058 + 3.7, y: p.y * 0.058 - 5.1) - 0.5
                barAsym = fbm(x: p.x * 0.045 - 7.1, y: p.y * 0.045 + 4.3) // 0 = steep mossy cut-bank, 1 = broad gravel bar
                bankNoiseLoaded = true
            }
        }

        if bucketCount > 0 && bMin <= bMax {
            let idxStart = bucketOffsets[bMin]
            let idxEnd = bucketOffsets[bMax + 1]
            if idxStart < idxEnd {
                bucketIndices.withUnsafeBufferPointer { bPtr in
                    segments.withUnsafeBufferPointer { sPtr in
                        for k in idxStart..<idxEnd {
                            let seg = sPtr[bPtr[k]]
                            let (dist, t) = pointToSegmentDistance(p, seg.p0, seg.p1)
                            let maxDist = seg.valleySpan * 2.2
                            if dist >= maxDist { continue }

                            let chBedY = seg.y0 + (seg.y1 - seg.y0) * t
                            let chWaterY = seg.waterY0 + (seg.waterY1 - seg.waterY0) * t
                            let chHalfW = seg.halfWidth0 + (seg.halfWidth1 - seg.halfWidth0) * t

                            if seg.order == 3 {
                                if dist < riverDist {
                                    riverDist = dist
                                    riverHalfW = chHalfW
                                    riverWaterY = chWaterY
                                    riverBedY = chBedY
                                }
                                continue
                            }

                            // Track nearest two distinct tributary branches for interfluve watershed divide shading
                            if dist < tribD1 {
                                if seg.branchID != bestTribBranch {
                                    tribD2 = tribD1
                                }
                                tribD1 = dist
                                bestTribBranch = seg.branchID
                            } else if seg.branchID != bestTribBranch && dist < tribD2 {
                                tribD2 = dist
                            }

                            // Order 2 & Order 1 organic irregular fluvial ravine funnel surface (steep creeks incise crisp V-ravines!)
                            if seg.order == 2 || seg.isWet {
                                ensureBankNoise()
                            }
                            let effHalfW = seg.isWet ? max(0.60, chHalfW * (1.0 + bankN1 * 0.34)) : chHalfW
                            // Keep wet creek beds gently guarded against local quad bridging while staying inside bankTuck (chHalfW + 1.00m).
                            let gridGuardHW: Float = 1.40 + smoothstep(32.0, 62.0, lateralDist) * 0.75
                            let carveHalfW = seg.isWet ? min(chHalfW + 0.85, max(gridGuardHW, effHalfW * 1.03)) : effHalfW
                            let localAsym: Float = (seg.order == 2 || seg.isWet) ? barAsym : 0.5
                            let dBank = max(0, dist - carveHalfW)
                            let segSlope = max(0.0, (seg.waterY0 - seg.waterY1) / max(0.5, seg.downstreamDist1 - seg.downstreamDist0))
                            let gorgeSteep = seg.isWet ? clamp((segSlope - 0.06) * 4.5, 0.0, 1.0) : 0.0
                            let valleyWallSlope: Float = seg.order == 2
                                ? (0.34 + (1.0 - localAsym) * 0.30 + gorgeSteep * 0.28)
                                : 0.56
                            let edgeLift: Float = 0.28 + (1.0 - localAsym) * 0.22 + gorgeSteep * 0.18
                            // Modest cascade scour keeps step-pool drops above terrain without over-excavating banks.
                            let cascadeScour: Float = seg.isWet ? (0.22 + gorgeSteep * 0.80) : 0.0
                            let carvedBedY = chBedY - cascadeScour
                            let segSurfaceY: Float
                            if dist < carveHalfW {
                                let u = dist / max(0.25, carveHalfW)
                                let bankRise = max(0.42, (chWaterY - carvedBedY) + edgeLift)
                                let bedExp: Float = seg.isWet ? 2.50 : (1.9 + (1.0 - localAsym) * 0.45)
                                segSurfaceY = carvedBedY + bankRise * pow(u, bedExp)
                            } else {
                                let bankY = seg.isWet ? (chWaterY + edgeLift) : (chBedY + 0.28)
                                segSurfaceY = bankY + pow(dBank, 0.94) * valleyWallSlope
                            }

                            // Crisp smooth-min ravine incision: tighter V-gorge cut on steep wet creeks (Nyquist-safe on 2.8m mesh!)
                            let kSmooth: Float = seg.order == 2 ? (3.6 - gorgeSteep * 0.9) : 3.0
                            let carveWeight = 1.0 - smoothstep(seg.valleySpan * 1.15, maxDist, dist)
                            let carvedCand = smoothMin(carvedY, segSurfaceY, k: kSmooth)
                            carvedY = carvedY + (carvedCand - carvedY) * carveWeight

                            // Hydrological attributes for biome shading & riparian vegetation (irregular broken-up pebble banks!)
                            if seg.isWet {
                                // Track the wet tributary's mouth profile so Step 2C releases riverbank levee influence
                                // ONLY where the levee actually stands above the tributary water surface (preventing
                                // both blocked mouths and unnecessary outer-bank depression).
                                let mouthPad: Float = 1.65
                                if dist < carveHalfW + mouthPad {
                                    let breachT = 1.0 - smoothstep(carveHalfW * 0.78, carveHalfW + mouthPad, dist)
                                    wetTribBreachMask = max(wetTribBreachMask, breachT)
                                    if segSurfaceY < wetTribSurfaceY {
                                        wetTribSurfaceY = segSurfaceY
                                        wetTribWaterY = chWaterY
                                    }
                                }
                                let wetReach: Float = max(0.7, (1.2 + barAsym * 2.4 + bankN1 * 0.9) * (1.0 - gorgeSteep * 0.32))
                                let w = max(0, (1.0 - smoothstep(0.0, wetReach, dBank)) * (0.72 + 0.28 * barAsym))
                                maxWetness = max(maxWetness, w)
                                if dist < carveHalfW * 0.90 && carvedY < chWaterY - 0.02 {
                                    isUnderwater = true
                                }
                                if dist <= max(carveHalfW, chHalfW) + 0.25 {
                                    waterSurfaceY = max(waterSurfaceY, chWaterY)
                                }
                            }
                            let g = exp(-pow(dBank / max(5.0, seg.valleySpan * 0.34), 1.5)) * (seg.order == 2 ? (0.92 + gorgeSteep * 0.08) : 0.78) * carveWeight
                            maxGully = max(maxGully, g)
                            maxSediment = max(maxSediment, g * 0.62)
                        }
                    }
                }
            }
        }

        // 2C. Carve the Main Valley River (Order 3) with Irregular Meandering Banks, Gravel Point Bars & Cut-Banks!
        var effRiverHalfW = riverHalfW
        if riverDist < 85.0 {
            ensureBankNoise()
            let baseRiverHW = max(1.0, riverHalfW * (1.0 + bankN1 * 0.34))
            // Keep narrow headwater main-river beds guarded against coarse lateral bands (3.2m at lat=40m)
            // while remaining >= 0.85m strictly inside the main river's 2.35m bankTuck.
            let riverGridGuard: Float = 2.2 + smoothstep(26.0, 52.0, lateralDist) * 0.9
            effRiverHalfW = max(baseRiverHW, min(riverHalfW + 1.5, riverGridGuard))
            let rBarAsym = barAsym

            let dBank = max(0, riverDist - effRiverHalfW)
            let terraceW: Float = 13.0 + rollingFbm * 8.0 + rBarAsym * 4.5
            let riverSurfaceY: Float
            if riverDist <= effRiverHalfW {
                let u = riverDist / max(0.25, effRiverHalfW)
                let edgeLift: Float = 0.28 + (1.0 - rBarAsym) * 0.40
                let bankRise = (riverWaterY - riverBedY) + edgeLift
                riverSurfaceY = riverBedY + bankRise * pow(u, 1.95 + (1.0 - rBarAsym) * 0.55)
                maxWetness = max(maxWetness, 1.0 - smoothstep(0.75, 1.0, u) * 0.18)
                maxSediment = max(maxSediment, 0.92)
                maxGully = max(maxGully, 0.70)
            } else {
                let edgeLift: Float = 0.28 + (1.0 - rBarAsym) * 0.40
                let bankY = riverWaterY + edgeLift
                let hillD = max(0, dBank - terraceW)
                let terraceRise = smoothstep(0, terraceW, dBank) * (1.15 + (1.0 - rBarAsym) * 0.65)
                riverSurfaceY = bankY + terraceRise + pow(hillD, 0.96) * 0.34
                // Broad cobble point bars on inner flats, narrow grassy edge on steeper cut-banks (zero straight curb!)
                let wetReach: Float = max(1.4, 2.2 + rBarAsym * 5.8 + bankN1 * 2.2)
                let bankWet = (1.0 - smoothstep(0.0, wetReach, dBank)) * (0.68 + 0.32 * rBarAsym)
                maxWetness = max(maxWetness, bankWet)
                maxSediment = max(maxSediment, (1.0 - smoothstep(0.0, terraceW + 8.0, dBank)) * 0.85)
                maxGully = max(maxGully, exp(-pow(dBank / 18.0, 1.5)) * 0.55)
            }

            // Always shrink smoothMin k near wet tributaries so Step 2C's k/4 (1.875m) dip never craters
            // mouths or drops ground below outer ribbon edges; only release riverbank levee influence where
            // the levee actually stands above the tributary's water level.
            let invMask = 1.0 - wetTribBreachMask
            let sminRiverK: Float = 1.4 + 6.1 * invMask * invMask
            let leveeBlocking: Float = (wetTribBreachMask > 0.001 && wetTribWaterY > -Float.greatestFiniteMagnitude)
                ? smoothstep(-0.25, 0.15, riverSurfaceY - wetTribWaterY)
                : 0.0
            let effectiveBreach = wetTribBreachMask * leveeBlocking
            let riverInfluence = (1.0 - smoothstep(effRiverHalfW + 1.5, effRiverHalfW + 18.0, riverDist)) * (1.0 - effectiveBreach)
            let riverOuterFade = 1.0 - smoothstep(52.0, 85.0, riverDist)
            let sminRiver = smoothMin(carvedY, riverSurfaceY, k: sminRiverK)
            let targetRiverY = sminRiver + (riverSurfaceY - sminRiver) * riverInfluence
            carvedY = carvedY + (targetRiverY - carvedY) * riverOuterFade
            if effectiveBreach > 0.001 && wetTribSurfaceY < Float.greatestFiniteMagnitude {
                let breachedY = smoothMin(carvedY, wetTribSurfaceY, k: 0.65)
                carvedY = carvedY + (breachedY - carvedY) * effectiveBreach
                if wetTribBreachMask > 0.60 && carvedY < wetTribWaterY - 0.02 {
                    isUnderwater = true
                }
            }

            if riverDist <= effRiverHalfW * 0.98 && carvedY < riverWaterY - 0.02 {
                isUnderwater = true
            }
            if riverDist <= effRiverHalfW * 1.08 {
                waterSurfaceY = max(waterSurfaceY, riverWaterY)
            }
        }

        // 2D. Interfluve Watershed Divides, Stratified Rock Ledges & Multi-Scale Geomorphological Detail
        // Between adjacent tributaries (tribD1 ≈ tribD2), lift gentle natural alpine spurs
        let divide = tribD2 < 220.0 ? clamp(1.0 - (tribD2 - tribD1) / max(18.0, tribD2 * 0.72), 0.0, 1.0) : 0.35
        let divideCrest = pow(divide, 1.45) * smoothstep(28.0, 95.0, lateralDist) * (1.0 - maxGully * 0.85) * (1.0 - wetTribBreachMask)
        let spurLift = divideCrest * (6.5 + 16.0 * farLatNorm) * (0.45 + 0.55 * macroRidge) * drama

        // Subtle horizontal rock strata bands on exposed high peaks
        let preStrataY = carvedY + spurLift
        let strataMask = smoothstep(18.0, 48.0, preStrataY - roadY) * smoothstep(0.25, 0.75, divideCrest + farLatNorm * 0.45)
        let strataLedge = sin(preStrataY * 0.42 + macroRidge * 2.4) * 0.75 * strataMask

        // Layer small- & medium-scale ground slope detail (meadow hummocks, hillside outcrops,
        // and sharp crags/couloirs/arêtes on bare distant mountain peaks) while keeping riverbeds smooth
        let riverDryMask = smoothstep(effRiverHalfW + 1.2, effRiverHalfW + 7.5, riverDist)
        let wetSafety = 1.0 - smoothstep(0.10, 0.50, maxWetness)
        let dryChannelMask = riverDryMask * wetSafety
        let detailRoadBlend = smoothstep(5.8, 11.8, lateralDist)

        let slopeDetail = TerrainDetailNoise.evaluateSlopeDetail(
            worldXZ: p,
            baseRelH: preStrataY - roadY,
            absLat: lateralDist,
            drama: drama,
            dryChannelMask: dryChannelMask,
            roadBlendMask: detailRoadBlend,
            longitudinalSpacing: longitudinalSpacing,
            alpineStrength: 0.94
        )

        let hydroY = preStrataY + strataLedge + slopeDetail.heightOffset
        maxGully = clamp(max(maxGully, slopeDetail.couloirBoost * 0.85), 0.0, 1.0)
        maxSediment = clamp(max(maxSediment, slopeDetail.screeBoost), 0.0, 1.0)
        let baseRidgeExposure = clamp(divideCrest * 0.85 + smoothstep(0.35, 0.95, farLatNorm) * macroRidge * 0.45, 0.0, 1.0)
        let ridgeExposure = clamp(max(baseRidgeExposure, slopeDetail.ridgeBoost), 0.0, 1.0)

        // 2E. Road Corridor Cut-and-Fill Terrace Blend (5.55m -> 15.0m)
        let vergeEdgeY = roadY - 0.32
        let blendOuter: Float = side < 0 ? min(15.0, max(9.5, riverDist - riverHalfW + lateralDist - 6.5)) : 15.0
        let roadBlend = smoothstep(5.55, max(8.5, blendOuter), lateralDist)

        // Subtle organic roadside drainage swale / verge
        let shoulderContour = sin(smoothstep(5.55, 11.5, lateralDist) * .pi) * (side > 0 ? 0.22 : -0.14)
        let finalY = vergeEdgeY + (hydroY - vergeEdgeY) * roadBlend + shoulderContour * (1.0 - roadBlend * 0.6)

        // Never mark immediate road embankment as underwater
        let finalUnderwater = isUnderwater && (lateralDist > 12.5)
        let finalWaterDepth: Float = (lateralDist > 12.5 && waterSurfaceY > finalY) ? (waterSurfaceY - finalY) : 0.0

        return HydrologyTerrainSample(
            position: SIMD3<Float>(base.x, finalY, base.z),
            relH: finalY - roadY,
            wetness: maxWetness * roadBlend,
            gullyConcavity: maxGully * roadBlend,
            sediment: max(maxSediment * roadBlend, (1.0 - roadBlend) * 0.35),
            ridgeExposure: ridgeExposure * roadBlend,
            isUnderwater: finalUnderwater,
            waterDepth: finalWaterDepth
        )
    }

    // MARK: - Step 3: Build Indexed, Distance-Chunked Step-Pool River & Mountain Creek Water Ribbons

    public func buildWaterMeshes(into out: inout [RideVertex]) {
        let mesh = buildIndexedWaterMesh()
        out.reserveCapacity(out.count + mesh.indices.count)
        for idx in mesh.indices {
            out.append(mesh.vertices[Int(idx)])
        }
    }

    public func buildIndexedWaterMesh(boulders: [NatureInstance] = []) -> IndexedWaterMesh {
        let waterMat = RideMaterialID.water.rawValue
        var vertices: [RideVertex] = []
        var indices: [UInt32] = []
        var chunks: [WaterMeshChunk] = []
        var obstacles: [SIMD4<Float>] = []

        func collectChunkObstacles(
            stationsSlice: ArraySlice<(pos: SIMD2<Float>, halfW: Float)>,
            minD: Float,
            maxD: Float,
            maxCount: Int
        ) -> (start: Int, count: Int) {
            guard !boulders.isEmpty, !stationsSlice.isEmpty else { return (0, 0) }
            let loD = minD - 20.0
            let hiD = maxD + 20.0
            var lo = 0
            var hi = boulders.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if boulders[mid].params.w < loD { lo = mid + 1 } else { hi = mid }
            }
            var candidates: [(obs: SIMD4<Float>, priority: Float)] = []
            var idx = lo
            while idx < boulders.count && boulders[idx].params.w <= hiD {
                let b = boulders[idx]
                let bp = SIMD2<Float>(b.positionAndScale.x, b.positionAndScale.z)
                let effR = max(0.35, b.positionAndScale.w * 0.88)
                var bestMargin: Float = 1e6
                for st in stationsSlice {
                    let d = simd_length(bp - st.pos)
                    let margin = d - (st.halfW + effR + 0.85)
                    if margin < bestMargin { bestMargin = margin }
                }
                if bestMargin < 0.0 {
                    candidates.append((SIMD4<Float>(bp.x, b.positionAndScale.y, bp.y, effR), bestMargin))
                }
                idx += 1
            }
            guard !candidates.isEmpty else { return (0, 0) }
            if candidates.count > maxCount {
                candidates.sort { $0.priority < $1.priority }
                candidates.removeLast(candidates.count - maxCount)
            }
            let start = obstacles.count
            for c in candidates {
                obstacles.append(c.obs)
            }
            return (start, candidates.count)
        }

        func emitIndexedRibbon(
            nodes: [(pos: SIMD2<Float>, bedY: Float, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float, isHeadwaterTip: Bool, courseD: Float)],
            chainSeed: Float,
            lateralU: [Float],
            bankTuckBase: Float,
            baseEnergy: Float,
            slopeGain: Float,
            waterKind: Float,
            waterfallSlopeThreshold: Float,
            waterfallDropThreshold: Float,
            chunkByCourseSpan: Bool
        ) {
            guard nodes.count >= 2 else { return }

            struct Station {
                let pos: SIMD2<Float>
                let waterY: Float
                let halfW: Float
                let downstreamDist: Float
                let slope: Float
                let isTip: Bool
                let tang: SIMD2<Float>
                let courseD: Float
                let fallIntensity: Float
                let boilIntensity: Float
            }

            var stations: [Station] = []
            stations.reserveCapacity(nodes.count * 2)

            for i in 0..<(nodes.count - 1) {
                let pPrev = nodes[max(0, i - 1)].pos
                let a = nodes[i]
                let b = nodes[i + 1]
                let pNext = nodes[min(nodes.count - 1, i + 2)].pos

                let segDrop = max(0.01, a.waterY - b.waterY)
                let segLen = max(0.5, b.downstreamDist - a.downstreamDist)
                let segSlope = segDrop / segLen
                let dPos = b.pos - a.pos
                let tang = simd_length_squared(dPos) > 1e-6 ? simd_normalize(dPos) : SIMD2<Float>(1, 0)
                let isFinalLeg = (i == nodes.count - 2)

                func evalPos(_ t: Float) -> SIMD2<Float> {
                    if t <= 0.0 { return a.pos }
                    if t >= 1.0 { return b.pos }
                    let t2 = t * t
                    let t3 = t2 * t
                    return 0.5 * (
                        (2.0 * a.pos) +
                        (-pPrev + b.pos) * t +
                        (2.0 * pPrev - 5.0 * a.pos + 4.0 * b.pos - pNext) * t2 +
                        (-pPrev + 3.0 * a.pos - 3.0 * b.pos + pNext) * t3
                    )
                }

                let isMainRiver = (waterKind < 0.25)
                let legAcross = SIMD2<Float>(-tang.y, tang.x)
                func mainRiverLegCrossesWetTributary() -> Bool {
                    guard isMainRiver else { return false }
                    let midP = (a.pos + b.pos) * 0.5
                    let midD = (a.courseD + b.courseD) * 0.5
                    let bankOff = (a.halfW + b.halfW) * 0.5 + bankTuckBase * 0.55
                    let clearL = minWetTributaryBankClearance(at: midP - legAcross * bankOff, nearCourseD: midD)
                    let clearR = minWetTributaryBankClearance(at: midP + legAcross * bankOff, nearCourseD: midD)
                    return min(clearL, clearR) < 3.5
                }
                if segSlope >= waterfallSlopeThreshold && segDrop >= waterfallDropThreshold {
                    // Varied natural alpine cascade geomorphology (NO uniform man-made stair-stepping!):
                    // Each steep leg deterministically chooses among:
                    //   - Tall plunging waterfall at randomized offset t0 inside the leg (~34%)
                    //   - Modest secondary rock-ledge cascade of varied height & run (~26%)
                    //   - Continuous bouldery steep rapids / rocky chute with NO step ledge (~40%)
                    let hType  = hash21(chainSeed * 23.1 + Float(i) * 9.7, 17.3)
                    let hStep  = hash21(chainSeed * 11.3 + Float(i) * 5.7, 7.9)
                    let hShift = hash21(chainSeed * 7.1 + Float(i) * 13.9, 31.1)
                    let triggerCutoff: Float = isMainRiver ? 0.38 : 0.60

                    if hType < triggerCutoff {
                        let isBigFall = (hType < triggerCutoff * 0.56)
                        let t0: Float = (hShift < 0.32) ? 0.0 : (0.10 + (hShift - 0.32) * 0.42) // 0.0 .. 0.38
                        let dropRun: Float = isBigFall ? (0.18 + hStep * 0.11) : (0.26 + hStep * 0.14)
                        let dropEndT: Float = min(0.76, t0 + dropRun)
                        let poolMidT: Float = dropEndT + (1.0 - dropEndT) * 0.52

                        let dropAtLip: Float = t0 * 0.22
                        let dropFracEnd: Float = isBigFall
                            ? min(0.92, dropAtLip + 0.68 + hStep * 0.16)
                            : min(0.78, dropAtLip + 0.38 + hStep * 0.20)
                        let dropFracPool: Float = dropFracEnd + (1.0 - dropFracEnd) * 0.52
                        let nearMouthLeg = !isMainRiver && (i >= nodes.count - 4)
                        let maxSag: Float = nearMouthLeg
                            ? min(0.30, max(0.16, segDrop * 0.42))
                            : min(0.72, max(0.28, segDrop * 0.68))
                        let poolFloorOffset: Float = isMainRiver ? 0.20 : 0.38

                        let fallFaceSlope = ((dropFracEnd - dropAtLip) * segDrop) / max(0.35, (dropEndT - t0) * segLen)
                        let poolSlope = ((1.0 - dropFracEnd) * segDrop) / max(0.5, (1.0 - dropEndT) * segLen)
                        let fallPeak: Float = isBigFall ? 0.96 : 0.68
                        let boilPeak: Float = isBigFall ? 1.00 : 0.72

                        var keys: [(t: Float, dropF: Float, slope: Float, fall: Float, boil: Float)] = []
                        if t0 > 0.05 {
                            keys.append((0.0, 0.0, max(0.02, segSlope * 0.35), 0.00, 0.00)) // Irregular calm approach before lip
                        }
                        keys.append((t0,       dropAtLip,    fallFaceSlope,                   fallPeak, 0.00)) // Diagonal rock crest & waterfall face
                        keys.append((dropEndT, dropFracEnd,  max(poolSlope, segSlope * 0.40), 0.00,     boilPeak)) // Hydraulic plunge boil
                        keys.append((poolMidT, dropFracPool, poolSlope,                       0.00,     0.00)) // Calm swirling emerald plunge pool

                        for (kIdx, key) in keys.enumerated() {
                            let linearY = a.waterY - segDrop * key.t
                            let linearBedY = a.bedY + (b.bedY - a.bedY) * key.t
                            let steppedY = a.waterY - segDrop * key.dropF
                            let waterY = max(steppedY, max(linearY - maxSag, linearBedY + poolFloorOffset))
                            let hw = a.halfW + (b.halfW - a.halfW) * key.t
                            let distD = a.downstreamDist + segLen * key.t
                            let courseD = a.courseD + (b.courseD - a.courseD) * key.t
                            let isTip = (i == 0 && kIdx == 0 && a.isHeadwaterTip)
                            stations.append(Station(pos: evalPos(key.t), waterY: waterY, halfW: hw, downstreamDist: distD, slope: key.slope, isTip: isTip, tang: tang, courseD: courseD, fallIntensity: key.fall, boilIntensity: key.boil))
                        }
                        if isFinalLeg {
                            stations.append(Station(pos: b.pos, waterY: b.waterY, halfW: b.halfW, downstreamDist: b.downstreamDist, slope: poolSlope, isTip: false, tang: tang, courseD: b.courseD, fallIntensity: 0.0, boilIntensity: 0.0))
                        }
                    } else {
                        // Irregular steep boulder rapids / rocky chute (breaks up spacing between real waterfalls!)
                        var subSteps = 2
                        if mainRiverLegCrossesWetTributary() {
                            subSteps = max(subSteps, 3)
                        }
                        let endK = isFinalLeg ? subSteps : (subSteps - 1)
                        for k in 0...endK {
                            let t = Float(k) / Float(subSteps)
                            let waterY = a.waterY - segDrop * t
                            let localSlope = max(a.slope * (1.0 - t) + b.slope * t, segSlope)
                            let hw = a.halfW + (b.halfW - a.halfW) * t
                            let distD = a.downstreamDist + segLen * t
                            let courseD = a.courseD + (b.courseD - a.courseD) * t
                            let isTip = (i == 0 && k == 0 && a.isHeadwaterTip)
                            stations.append(Station(pos: evalPos(t), waterY: waterY, halfW: hw, downstreamDist: distD, slope: localSlope, isTip: isTip, tang: tang, courseD: courseD, fallIntensity: 0.0, boilIntensity: 0.0))
                        }
                    }
                } else {
                    var subSteps = (segSlope >= 0.045 || segLen > 16.0) ? 2 : 1
                    if mainRiverLegCrossesWetTributary() {
                        // Subdivide only the main-river leg crossing a wet tributary mouth (~4m rings) so outer bankUV
                        // opens crisply across the confluence mouth without inflating long-ride vertex budgets.
                        subSteps = max(subSteps, 3)
                    }
                    let endK = isFinalLeg ? subSteps : (subSteps - 1)
                    for k in 0...endK {
                        let t = Float(k) / Float(subSteps)
                        let pos = (subSteps == 1) ? ((k == 0) ? a.pos : b.pos) : evalPos(t)
                        let waterY = a.waterY - segDrop * t
                        let localSlope = max(a.slope * (1.0 - t) + b.slope * t, segSlope)
                        let hw = a.halfW + (b.halfW - a.halfW) * t
                        let distD = a.downstreamDist + segLen * t
                        let courseD = a.courseD + (b.courseD - a.courseD) * t
                        let isTip = (i == 0 && k == 0 && a.isHeadwaterTip)
                        stations.append(Station(pos: pos, waterY: waterY, halfW: hw, downstreamDist: distD, slope: localSlope, isTip: isTip, tang: tang, courseD: courseD, fallIntensity: 0.0, boilIntensity: 0.0))
                    }
                }
            }
            guard stations.count >= 2 else { return }

            let baseVertex = UInt32(vertices.count)
            let vertsPerRing = lateralU.count
            var prevRingMinY: Float = .greatestFiniteMagnitude
            let stationPosAndW = stations.map { (pos: $0.pos, halfW: $0.halfW) }

            for i in 0..<stations.count {
                let st = stations[i]
                let prevP = stations[max(0, i - 1)].pos
                let nextP = stations[min(stations.count - 1, i + 1)].pos
                let tangRaw = nextP - prevP
                let tang = simd_length_squared(tangRaw) > 1e-6 ? simd_normalize(tangRaw) : st.tang
                let across = SIMD2<Float>(-tang.y, tang.x)

                let prevY = stations[max(0, i - 1)].waterY
                let nextY = stations[min(stations.count - 1, i + 1)].waterY
                let spanD = max(0.35, stations[min(stations.count - 1, i + 1)].downstreamDist - stations[max(0, i - 1)].downstreamDist)
                let geomSlope = max(0.0, (prevY - nextY) / spanD)
                let dropSlope = (st.fallIntensity > 0.5) ? max(st.slope, geomSlope) : (st.slope * 0.72 + geomSlope * 0.28)
                let constrictBoost = clamp((3.0 - st.halfW) * 0.08, 0.0, 0.22)
                let energy = clamp(dropSlope * slopeGain + max(st.fallIntensity, st.boilIntensity * 0.65) * 0.30 + constrictBoost + baseEnergy, baseEnergy, 1.0)

                let bankTuck: Float = st.isTip ? 0.55 : bankTuckBase
                let w = st.halfW + bankTuck
                // Scale uv.x so |uv.x| == 1.0 right at the visible carved shoreline (offset == ±halfW)
                let uvScale = w / max(0.25, st.halfW)

                // True downhill-pitched normal (normal.y >= 0.54 > 0.50; min tilt 0.03 encodes exact flow direction in baseN.xz!)
                let tiltSlope = clamp(dropSlope * 1.10, 0.03, 1.55)
                let surfNorm = simd_normalize(SIMD3<Float>(tang.x * tiltSlope, 1.0, tang.y * tiltSlope))
                let extra = SIMD4<Float>(waterMat, energy, st.halfW, waterKind)
                // Orthogonal shader channels: r = waterfall sheet, g = hydraulic plunge boil, a = summary cascade mask
                let vColor = SIMD4<Float>(st.fallIntensity, st.boilIntensity, 0.0, max(st.fallIntensity, st.boilIntensity * 0.5))

                var curRingMinY: Float = .greatestFiniteMagnitude
                let gapPrev2D = i > 0 ? simd_length(st.pos - stations[i - 1].pos) : simd_length(stations[min(stations.count - 1, i + 1)].pos - st.pos)
                let gapNext2D = i < stations.count - 1 ? simd_length(stations[i + 1].pos - st.pos) : gapPrev2D
                let safeSkewCap = min(0.36 * max(0.0, min(gapPrev2D, gapNext2D)), min(0.75, st.halfW * 0.35))
                let diagSkew = (hash21(chainSeed * 19.1 + Float(i) * 7.3, 3.7) - 0.5) * 2.0 * safeSkewCap
                for u in lateralU {
                    let lipBend: Float = (st.fallIntensity > 0.25 || st.boilIntensity > 0.25)
                        ? (u * diagSkew + ((1.0 - u * u) * 0.28 + sin(u * 2.4 + chainSeed * 1.7 + Float(i) * 0.8) * 0.14) * safeSkewCap * 0.55)
                        : 0.0
                    let p2 = st.pos + across * (u * w) + tang * lipBend
                    // Subtle standing-wave center crown on steep cascades, strictly capped below previous ring's min Y
                    let centerProfile = 1.0 - u * u
                    let steepBoost = smoothstep(0.05, 0.25, dropSlope)
                    let pillowY = centerProfile * steepBoost * 0.04
                    var yVal = st.waterY + pillowY
                    if i > 0 {
                        yVal = min(yVal, prevRingMinY - 0.002)
                    }
                    curRingMinY = min(curRingMinY, yVal)
                    let vPos = SIMD3<Float>(p2.x, yVal, p2.y)
                    var bankUV = u * uvScale
                    // At wet tributary confluences, pull outer bankTuck vertices back into open water so
                    // evalMountainStreamWater does not paint opaque shallow mud/cobble strips across the merge.
                    if abs(bankUV) > 0.55 {
                        let mouthOpen: Float
                        if waterKind < 0.25 {
                            let tribClearance = minWetTributaryBankClearance(at: p2, nearCourseD: st.courseD)
                            mouthOpen = 1.0 - smoothstep(0.6, 2.4, tribClearance)
                        } else {
                            let riverClearance = minMainRiverBankClearance(at: p2, nearCourseD: st.courseD)
                            mouthOpen = 1.0 - smoothstep(-0.2, 1.6, riverClearance)
                        }
                        if mouthOpen > 0.001 {
                            let targetU = (bankUV >= 0 ? 1.0 : -1.0) * Float(0.38)
                            bankUV = bankUV + (targetU - bankUV) * mouthOpen
                        }
                    }
                    vertices.append(RideVertex(position: vPos, normal: surfNorm, color: vColor, uv: SIMD2<Float>(bankUV, st.downstreamDist), extra: extra))
                }
                prevRingMinY = curRingMinY
            }

            let stripCount = UInt32(vertsPerRing - 1)
            if chunkByCourseSpan {
                let legsPerChunk = 14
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
                    let cMinD = max(0, minD - 30.0)
                    let cMaxD = maxD + 30.0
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
            } else {
                let chunkIndexStart = indices.count
                var minD = Float.greatestFiniteMagnitude
                var maxD = -Float.greatestFiniteMagnitude
                for i in 0..<(stations.count - 1) {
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
                let obsSlice = collectChunkObstacles(stationsSlice: stationPosAndW[0..<stationPosAndW.count], minD: cMinD, maxD: cMaxD, maxCount: 16)
                chunks.append(WaterMeshChunk(
                    minDist: cMinD,
                    maxDist: cMaxD,
                    indexStart: chunkIndexStart,
                    indexCount: indices.count - chunkIndexStart,
                    obstacleStart: obsSlice.start,
                    obstacleCount: obsSlice.count
                ))
            }
        }

        // 3A. Main Alpine Valley River Reaches (5 shared vertices/ring, adaptive step-pool subdivision, ~120m chunks)
        for (cIdx, chain) in mainRiverChains.enumerated() {
            let mapped = chain.map { (pos: $0.pos, bedY: $0.bedY, waterY: $0.waterY, halfW: $0.halfW, downstreamDist: $0.downstreamDist, slope: $0.slope, isHeadwaterTip: $0.isHeadwaterTip, courseD: $0.courseD) }
            emitIndexedRibbon(
                nodes: mapped,
                chainSeed: Float(cIdx) + 1.0,
                lateralU: [-1.0, -0.5, 0.0, 0.5, 1.0],
                bankTuckBase: 2.35,
                baseEnergy: 0.10,
                slopeGain: 3.6,
                waterKind: 0.0,
                waterfallSlopeThreshold: 0.125,
                waterfallDropThreshold: 0.85,
                chunkByCourseSpan: true
            )
        }

        // 3B. Perennial Order-2 Mountain Tributary Creeks (3 shared vertices/ring, step-pool waterfalls on steep chutes!)
        for (cIdx, chain) in wetTributaryChains.enumerated() {
            let mapped = chain.enumerated().map { idx, n in
                (pos: n.pos, bedY: n.bedY, waterY: n.waterY, halfW: n.halfW, downstreamDist: n.downstreamDist, slope: n.slope, isHeadwaterTip: idx == 0, courseD: n.courseD)
            }
            emitIndexedRibbon(
                nodes: mapped,
                chainSeed: Float(cIdx) + 100.0,
                lateralU: [-1.0, 0.0, 1.0],
                bankTuckBase: 1.00,
                baseEnergy: 0.24,
                slopeGain: 2.8,
                waterKind: 0.5,
                waterfallSlopeThreshold: 0.085,
                waterfallDropThreshold: 0.40,
                chunkByCourseSpan: false
            )
        }

        chunks.sort { $0.minDist < $1.minDist }
        return IndexedWaterMesh(vertices: vertices, indices: indices, chunks: chunks, obstacles: obstacles)
    }

    /// Signed distance from `p` to the nearest wet Order-2 tributary channel edge (`dist - halfWidth`).
    private func minWetTributaryBankClearance(at p: SIMD2<Float>, nearCourseD: Float) -> Float {
        guard bucketCount > 0 else { return .greatestFiniteMagnitude }
        let maxBucket = bucketCount - 1
        let centerB = max(0, min(maxBucket, Int(floor((nearCourseD - bucketOrigin) / bucketSize))))
        let bMin = max(0, centerB - 2)
        let bMax = min(maxBucket, centerB + 2)
        let idxStart = bucketOffsets[bMin]
        let idxEnd = bucketOffsets[bMax + 1]
        guard idxStart < idxEnd else { return .greatestFiniteMagnitude }
        var minClearance = Float.greatestFiniteMagnitude
        for k in idxStart..<idxEnd {
            let seg = segments[bucketIndices[k]]
            guard seg.order == 2 && seg.isWet else { continue }
            let (dist, t) = pointToSegmentDistance(p, seg.p0, seg.p1)
            let hw = seg.halfWidth0 + (seg.halfWidth1 - seg.halfWidth0) * t
            minClearance = min(minClearance, dist - hw)
        }
        return minClearance
    }

    /// Signed distance from `p` to the nearest Order-3 main river channel edge (`dist - halfWidth`).
    private func minMainRiverBankClearance(at p: SIMD2<Float>, nearCourseD: Float) -> Float {
        guard bucketCount > 0 else { return .greatestFiniteMagnitude }
        let maxBucket = bucketCount - 1
        let centerB = max(0, min(maxBucket, Int(floor((nearCourseD - bucketOrigin) / bucketSize))))
        let bMin = max(0, centerB - 2)
        let bMax = min(maxBucket, centerB + 2)
        let idxStart = bucketOffsets[bMin]
        let idxEnd = bucketOffsets[bMax + 1]
        guard idxStart < idxEnd else { return .greatestFiniteMagnitude }
        var minClearance = Float.greatestFiniteMagnitude
        for k in idxStart..<idxEnd {
            let seg = segments[bucketIndices[k]]
            guard seg.order == 3 else { continue }
            let (dist, t) = pointToSegmentDistance(p, seg.p0, seg.p1)
            let hw = seg.halfWidth0 + (seg.halfWidth1 - seg.halfWidth0) * t
            minClearance = min(minClearance, dist - hw)
        }
        return minClearance
    }

    /// Populates weathered 3D river boulders along irregular main riverbanks, steep mountain tributary cascades,
    /// and protruding mid-stream rapids (sorted by `courseDistance`, strictly clear of the road corridor!).
    public func populateRiverBoulders(course: Course, into boulders: inout [NatureInstance]) {
        let totalDist = Float(course.totalDistance)
        guard totalDist > 10 else { return }
        let longCourseScale = max(1, Int(ceil(totalDist / 90_000.0)))

        // 1. Main Valley River irregular shoreline boulders & mid-stream rapid rocks
        for (cIdx, chain) in mainRiverChains.enumerated() {
            guard chain.count >= 3 else { continue }
            for i in stride(from: 1, to: chain.count - 1, by: longCourseScale) {
                let node = chain[i]
                let prev = chain[i - 1].pos
                let next = chain[i + 1].pos
                let tang = simd_length_squared(next - prev) > 1e-6 ? simd_normalize(next - prev) : SIMD2<Float>(0, -1)
                let across = SIMD2<Float>(-tang.y, tang.x)
                let clampedD = clamp(node.courseD, 0, totalDist)
                let s = course.sample(atDistance: Double(clampedD))
                let roadP2 = SIMD2<Float>(s.position.x, s.position.z)
                let roadR2 = SIMD2<Float>(s.right.x, s.right.z)

                for sideIdx in 0..<2 {
                    let bSide: Float = sideIdx == 0 ? -1.0 : 1.0
                    let hSpawn = hash21(Float(cIdx) * 17.3 + Float(i) * 3.7, bSide * 11.9)
                    if hSpawn < 0.26 { continue }

                    let hLat = hash21(Float(cIdx) * 7.1 + Float(i) * 5.3, bSide * 23.1)
                    let hScale = hash21(Float(cIdx) * 13.3 + Float(i) * 9.7, bSide * 31.7)
                    let hYaw = hash21(Float(cIdx) * 29.1 + Float(i) * 4.1, bSide * 41.3)

                    let offset = node.halfW * (0.76 + hLat * 0.50)
                    let bPos2 = node.pos + across * (bSide * offset)
                    let scale = 0.58 + hScale * 1.32
                    let hueShift = (hScale - 0.5) * 1.6
                    let boulderRadius = 1.21 * scale * (1.0 + abs(hueShift) * 0.24)
                    let bLat = abs(simd_dot(bPos2 - roadP2, roadR2))
                    if bLat < 5.6 + boulderRadius { continue }
                    // Keep tributary confluence mouths clear of main-river bank boulder walls
                    if minWetTributaryBankClearance(at: bPos2, nearCourseD: clampedD) < boulderRadius * 0.45 { continue }

                    let yPos = node.waterY - 0.18 + hLat * 0.24
                    boulders.append(NatureInstance(
                        position: SIMD3<Float>(bPos2.x, yPos, bPos2.y),
                        scale: scale,
                        yaw: hYaw * .pi * 2.0,
                        hueShift: hueShift,
                        swayPhase: hLat * 6.28318,
                        courseDistance: clampedD
                    ))
                }

                // Protruding mid-stream boulders on steeper river rapids
                if node.slope > 0.032 && node.halfW >= 2.2 {
                    let hMid = hash21(Float(cIdx) * 37.3 + Float(i) * 6.1, 17.9)
                    if hMid > 0.54 {
                        let hU = (hash21(Float(cIdx) * 21.7 + Float(i) * 8.9, 9.3) - 0.5) * 1.15
                        let midPos2 = node.pos + across * (hU * node.halfW)
                        let scale = 0.52 + hash21(Float(cIdx) * 11.3 + Float(i) * 4.7, 53.1) * 0.90
                        let hueShift = hU * 1.2
                        let boulderRadius = 1.21 * scale * (1.0 + abs(hueShift) * 0.24)
                        let midLat = abs(simd_dot(midPos2 - roadP2, roadR2))
                        if midLat >= 6.0 + boulderRadius {
                            boulders.append(NatureInstance(
                                position: SIMD3<Float>(midPos2.x, node.waterY - 0.22 * scale, midPos2.y),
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

        // 2. Perennial Mountain Tributary Creek cascade boulders (clusters along rocky chutes & pools!)
        for (tIdx, chain) in wetTributaryChains.enumerated() {
            guard chain.count >= 3 else { continue }
            for i in stride(from: 1, to: chain.count - 1, by: longCourseScale) {
                let node = chain[i]
                let prev = chain[i - 1].pos
                let next = chain[i + 1].pos
                let tang = simd_length_squared(next - prev) > 1e-6 ? simd_normalize(next - prev) : SIMD2<Float>(1, 0)
                let across = SIMD2<Float>(-tang.y, tang.x)

                // Approximate course distance from node z (course runs generally along -Z; clamp cleanly)
                let estD = clamp(node.courseD, 0, totalDist)
                let s = course.sample(atDistance: Double(estD))
                let roadP2 = SIMD2<Float>(s.position.x, s.position.z)
                let roadR2 = SIMD2<Float>(s.right.x, s.right.z)

                for sideIdx in 0..<2 {
                    let bSide: Float = sideIdx == 0 ? -1.0 : 1.0
                    let hSpawn = hash21(Float(tIdx) * 19.7 + Float(i) * 4.3, bSide * 13.7)
                    if hSpawn < 0.30 { continue }

                    let hLat = hash21(Float(tIdx) * 8.3 + Float(i) * 6.7, bSide * 29.1)
                    let hScale = hash21(Float(tIdx) * 14.9 + Float(i) * 7.1, bSide * 37.3)
                    let offset = node.halfW * (0.94 + hLat * 0.50)
                    let bPos2 = node.pos + across * (bSide * offset)
                    let widthFit = clamp(node.halfW / 1.40, 0.38, 1.0)
                    let scale = (0.44 + hScale * 0.78) * widthFit
                    let hueShift = (hScale - 0.5) * 1.6
                    let boulderRadius = 1.21 * scale * (1.0 + abs(hueShift) * 0.24)
                    let bLat = abs(simd_dot(bPos2 - roadP2, roadR2))
                    if bLat < 5.6 + boulderRadius { continue }
                    // Keep tributary shoreline boulders out of the open main-river confluence mouth
                    if minMainRiverBankClearance(at: bPos2, nearCourseD: estD) < 0.6 { continue }

                    boulders.append(NatureInstance(
                        position: SIMD3<Float>(bPos2.x, node.waterY - 0.16 + hLat * 0.22, bPos2.y),
                        scale: scale,
                        yaw: hSpawn * .pi * 2.0,
                        hueShift: hueShift,
                        swayPhase: 0.85,
                        courseDistance: estD
                    ))
                }

                // Protruding cascade boulders right in the middle of steep hillside creeks!
                let hMid = hash21(Float(tIdx) * 43.1 + Float(i) * 9.3, 21.7)
                if hMid > 0.42 && node.halfW >= 0.78 {
                    let hU = (hash21(Float(tIdx) * 23.3 + Float(i) * 5.1, 7.9) - 0.5) * 0.85
                    let midPos2 = node.pos + across * (hU * node.halfW)
                    let widthFit = clamp(node.halfW / 1.35, 0.52, 1.0)
                    let scale = (0.38 + hMid * 0.56) * widthFit
                    let hueShift = hU * 1.2
                    let boulderRadius = 1.21 * scale * (1.0 + abs(hueShift) * 0.24)
                    let midLat = abs(simd_dot(midPos2 - roadP2, roadR2))
                    if midLat >= 6.0 + boulderRadius {
                        boulders.append(NatureInstance(
                            position: SIMD3<Float>(midPos2.x, node.waterY - 0.20 * scale, midPos2.y),
                            scale: scale,
                            yaw: hMid * .pi * 2.0,
                            hueShift: hueShift,
                            swayPhase: 1.0,
                            courseDistance: estD
                        ))
                    }
                }
            }
        }

        boulders.sort { $0.params.w < $1.params.w }
    }

    /// Exports the meandering valley river and perennial wet tributary channels for water-centric wildlife placement.
    public func extractWildlifeWaterChannels() -> [WildlifeWaterChannel] {
        var channels: [WildlifeWaterChannel] = []
        channels.reserveCapacity(mainRiverChains.count + wetTributaryChains.count)

        for chain in mainRiverChains where chain.count >= 3 {
            let nodes = chain.map {
                WildlifeWaterNode(
                    position: $0.pos,
                    waterY: $0.waterY,
                    bedY: $0.bedY,
                    halfWidth: $0.halfW,
                    slope: $0.slope,
                    courseDistance: $0.courseD
                )
            }
            channels.append(WildlifeWaterChannel(nodes: nodes, isMainRiver: true))
        }

        for chain in wetTributaryChains where chain.count >= 3 {
            let nodes = chain.map {
                WildlifeWaterNode(
                    position: $0.pos,
                    waterY: $0.waterY,
                    bedY: $0.bedY,
                    halfWidth: $0.halfW,
                    slope: $0.slope,
                    courseDistance: $0.courseD
                )
            }
            channels.append(WildlifeWaterChannel(nodes: nodes, isMainRiver: false))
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

private func computeMacroEnvelopeY(
    roadY: Float,
    side: Float,
    lateralDist: Float,
    drama: Float,
    p: SIMD2<Float>
) -> Float {
    let warpX = (fbm(x: p.x * 0.0075 + 4.2, y: p.y * 0.0075 - 1.7) - 0.5) * 24.0
    let warpZ = (fbm(x: p.x * 0.0075 - 7.3, y: p.y * 0.0075 + 5.9) - 0.5) * 24.0
    let wp = SIMD2<Float>(p.x + warpX, p.y + warpZ)

    let macroRidge = ridgedNoise(x: wp.x * 0.0052, y: wp.y * 0.0052)
    let erodedRidge = macroRidge * (0.42 + 0.58 * smoothstep(0.18, 0.86, macroRidge))
    let detailRidge = ridgedNoise(x: wp.x * 0.013 + 2.1, y: wp.y * 0.013 - 3.4) * (0.35 + 0.65 * macroRidge)
    let rollingFbm = fbm(x: p.x * 0.018, y: p.y * 0.018)
    // Broad valley-pass undulation carves sculpted passes instead of a flat-topped mesa wall while keeping prominent >30m peaks
    let massifMod = 0.64 + 0.44 * smoothstep(0.16, 0.84, fbm(x: p.x * 0.0036 + 11.4, y: p.y * 0.0036 - 5.2))

    if side < 0 {
        let valleyFloorDrop = -smoothstep(7.0, 26.0, lateralDist) * (2.6 + 0.6 * rollingFbm)
        let farSlopeT = smoothstep(46.0, 240.0, lateralDist)
        let farFoothill = smoothstep(38.0, 115.0, lateralDist) * (10.5 + 8.5 * rollingFbm) * drama
        let farAlpineMassif = pow(farSlopeT, 1.48) * (32.0 + 62.0 * erodedRidge + 18.0 * detailRidge) * massifMod * drama
        return roadY + valleyFloorDrop + farFoothill + farAlpineMassif
    } else {
        // Keep near-field meadows & lower foothills identical so terrain-walking wildlife paths stay strictly grounded
        let meadowRoll = smoothstep(6.0, 28.0, lateralDist) * (2.8 + 3.2 * rollingFbm)
        let foothillT = smoothstep(18.0, 115.0, lateralDist)
        let alpineT = smoothstep(55.0, 240.0, lateralDist)
        let foothillLift = pow(foothillT, 1.25) * (22.0 + 12.0 * rollingFbm) * drama
        let alpineMassif = pow(alpineT, 1.44) * (30.0 + 58.0 * erodedRidge + 16.0 * detailRidge) * massifMod * drama
        return roadY + meadowRoll + foothillLift + alpineMassif
    }
}

private func clamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
    max(lo, min(hi, x))
}
