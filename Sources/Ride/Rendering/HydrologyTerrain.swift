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
    private let wetTributaryChains: [[(pos: SIMD2<Float>, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float)]]

    private init(
        segments: [HydrologyChannelSegment],
        mainRiverSegmentCount: Int,
        tributaryCount: Int,
        watershedReachCount: Int,
        longitudinalSpacing: Float,
        bucketOrigin: Float,
        bucketCount: Int,
        bucketOffsets: [Int],
        bucketIndices: [Int],
        mainRiverChains: [[RiverNode]],
        wetTributaryChains: [[(pos: SIMD2<Float>, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float)]]
    ) {
        self.segments = segments
        self.mainRiverSegmentCount = mainRiverSegmentCount
        self.tributaryCount = tributaryCount
        self.watershedReachCount = watershedReachCount
        self.longitudinalSpacing = longitudinalSpacing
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
        var wetChains: [[(pos: SIMD2<Float>, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float)]] = []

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
            isLeftValley: Bool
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
            var uphillNodes: [(pos: SIMD2<Float>, bedY: Float, waterY: Float, halfW: Float, isWet: Bool, slope: Float)] = [
                (pos: startPos, bedY: startY, waterY: startY + 0.34, halfW: 2.2, isWet: true, slope: 0.12)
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
                let carvedCeiling = envAtNext - (1.8 + t1 * 2.8)
                // Strictly rising uphill (so reverse flow is strictly downhill!)
                let nextY = max(curY + 0.35, min(targetFluvialY, carvedCeiling))

                let w0 = max(0.85, (2.25 - t0 * 1.45))
                let w1 = max(0.65, (2.25 - t1 * 1.45))
                let isDeeplyIncised = (envAtNext - nextY) > 1.4
                let isPerennial = (isLeftValley ? (sIdx < 3) : (sIdx < 2 && isDeeplyIncised))
                let waterOff0: Float = isPerennial ? (0.34 * (1.0 - t0 * 0.38)) : -0.5
                let waterOff1: Float = isPerennial ? (0.34 * (1.0 - t1 * 0.38)) : -0.5
                let segSlope = max(0.01, (nextY - curY) / max(1.0, segLen))

                if isPerennial {
                    uphillNodes.append((pos: nextP, bedY: nextY, waterY: nextY + waterOff1, halfW: w1, isWet: true, slope: segSlope))
                }

                // Store segment oriented STRICTLY DOWNHILL (p0 = higher nextP -> p1 = lower curP)!
                let projD = courseD + simd_dot(0.5 * (curP + nextP) - startPos, fwdDir)
                let dDown0 = totalReach - Float(sIdx + 1) * segLen
                let dDown1 = totalReach - Float(sIdx) * segLen
                segments.append(HydrologyChannelSegment(
                    p0: nextP, p1: curP,
                    y0: nextY, y1: curY,
                    waterY0: nextY + waterOff1, waterY1: curY + waterOff0,
                    halfWidth0: w1, halfWidth1: w0,
                    valleySpan: 42.0 - t0 * 10.0,
                    courseDistMid: projD,
                    branchID: branchID,
                    order: 2,
                    isWet: isPerennial,
                    downstreamDist0: dDown0,
                    downstreamDist1: dDown1
                ))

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
                var wetChain: [(pos: SIMD2<Float>, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float)] = []
                wetChain.reserveCapacity(downhill.count)
                var distDown: Float = 0
                for k in 0..<downhill.count {
                    if k > 0 {
                        distDown += simd_length(downhill[k].pos - downhill[k - 1].pos)
                    }
                    // Ensure strictly decreasing waterY downhill along wetChain
                    let prevY = wetChain.last?.waterY ?? (downhill[k].waterY + 0.5)
                    let wY = k == 0 ? downhill[k].waterY : min(downhill[k].waterY, prevY - 0.08)
                    let hw = k == 0 ? min(downhill[k].halfW, 0.55) : downhill[k].halfW
                    wetChain.append((pos: downhill[k].pos, waterY: wY, halfW: hw, downstreamDist: distDown, slope: downhill[k].slope))
                }
                wetChains.append(wetChain)
            }
        }

        // Spawn Left-side tributaries branching uphill off active Main River reaches (skipping dry mountain passes!)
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
                    spawnTributary(
                        startPos: startPos,
                        startY: riverNode.waterY - 0.38,
                        startLat: startLat,
                        outwardDir: outward,
                        upstreamBiasDir: -downhillTang,
                        fwdDir: fwd,
                        courseD: dLeft,
                        drama: s.mountainScale,
                        seed: leftSeed,
                        isLeftValley: true
                    )
                }
            }
            let jitter = hash21(leftSeed * 2.3, 4.1) * 30.0
            dLeft += 58.0 + jitter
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

        let ringSpacing = max(Float(2.8), Float(course.totalDistance) / 6200.0)
        return HydrologyTerrain(
            segments: segments,
            mainRiverSegmentCount: mainSegCount,
            tributaryCount: tributaryCount,
            watershedReachCount: mainChains.count,
            longitudinalSpacing: ringSpacing,
            bucketOrigin: bucketOrigin,
            bucketCount: bucketCount,
            bucketOffsets: bucketOffsets,
            bucketIndices: bucketIndices,
            mainRiverChains: mainChains,
            wetTributaryChains: wetChains
        )
    }

    // MARK: - Step 2: C1-Continuous Hydrology-First Terrain Evaluation (Smooth-Min Fluvial Field)

    /// Evaluates terrain elevation and hydrological/geomorphological attributes at any point off the road.
    /// Uses C1-continuous polynomial smooth-minimum (`smin`) over river & tributary valley profiles so
    /// dendritic ravines and interfluve watershed divides blend seamlessly with zero Voronoi cliff discontinuities.
    public func evaluate(
        sample: CourseSample,
        side: Float,
        lateralDist: Float,
        lateralDir: SIMD3<Float>? = nil
    ) -> HydrologyTerrainSample {
        let dir = lateralDir ?? sample.right
        let base = sample.position + dir * (side * lateralDist)
        if lateralDist <= 5.55 {
            return HydrologyTerrainSample(
                position: base + SIMD3<Float>(0, -0.32, 0),
                relH: -0.32,
                wetness: 0.0,
                gullyConcavity: 0.0,
                sediment: 0.35,
                ridgeExposure: 0.0,
                isUnderwater: false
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

                            // Order 2 & Order 1 fluvial ravine funnel surface
                            let dBank = max(0, dist - chHalfW)
                            let valleyWallSlope: Float = seg.order == 2 ? 0.42 : 0.54
                            let segSurfaceY: Float
                            if dist < chHalfW {
                                let u = dist / max(0.25, chHalfW)
                                let bankRise = max(0.42, (chWaterY - chBedY) + 0.32)
                                segSurfaceY = chBedY + bankRise * pow(u, 2.0)
                            } else {
                                let bankY = seg.isWet ? (chWaterY + 0.32) : (chBedY + 0.28)
                                segSurfaceY = bankY + pow(dBank, 0.94) * valleyWallSlope
                            }

                            // Crisp smooth-min ravine incision faded smoothly to zero at maxDist (zero C0 cliff pops!)
                            let kSmooth: Float = seg.order == 2 ? 4.2 : 3.2
                            let carveWeight = 1.0 - smoothstep(seg.valleySpan * 1.15, maxDist, dist)
                            let carvedCand = smoothMin(carvedY, segSurfaceY, k: kSmooth)
                            carvedY = carvedY + (carvedCand - carvedY) * carveWeight

                            // Hydrological attributes for biome shading & riparian vegetation
                            if seg.isWet {
                                let w = max(0, 1.0 - smoothstep(0.0, 4.0, dBank))
                                maxWetness = max(maxWetness, w)
                                if dist < chHalfW * 0.96 && carvedY < chWaterY - 0.02 {
                                    isUnderwater = true
                                }
                            }
                            let g = exp(-pow(dBank / max(5.5, seg.valleySpan * 0.34), 1.5)) * (seg.order == 2 ? 0.92 : 0.78) * carveWeight
                            maxGully = max(maxGully, g)
                            maxSediment = max(maxSediment, g * 0.62)
                        }
                    }
                }
            }
        }

        // 2C. Carve the Main Valley River (Order 3) with a Broad Sunlit Floodplain Terrace & U-Shaped Cobble Bed!
        if riverDist < 85.0 {
            let dBank = max(0, riverDist - riverHalfW)
            let terraceW: Float = 14.0 + rollingFbm * 7.0
            let riverSurfaceY: Float
            if riverDist <= riverHalfW {
                let u = riverDist / max(0.25, riverHalfW)
                let bankRise = (riverWaterY - riverBedY) + 0.52
                riverSurfaceY = riverBedY + bankRise * pow(u, 2.25)
                maxWetness = max(maxWetness, 1.0 - smoothstep(0.75, 1.0, u) * 0.22)
                maxSediment = max(maxSediment, 0.92)
                maxGully = max(maxGully, 0.70)
            } else {
                let bankY = riverWaterY + 0.52
                let hillD = max(0, dBank - terraceW)
                let terraceRise = smoothstep(0, terraceW, dBank) * 1.45
                // Gentle valley walls opening up out of the river floodplain (no tight vertical gorge!)
                riverSurfaceY = bankY + terraceRise + pow(hillD, 0.96) * 0.34
                let bankWet = 1.0 - smoothstep(0.0, 7.5, dBank)
                maxWetness = max(maxWetness, bankWet)
                maxSediment = max(maxSediment, (1.0 - smoothstep(0.0, terraceW + 8.0, dBank)) * 0.85)
                maxGully = max(maxGully, exp(-pow(dBank / 18.0, 1.5)) * 0.55)
            }

            // Inside & close to main river, blend cleanly toward the U-shaped riverbed + floodplain;
            // fade outer smin smoothly to zero at 85m so there is never a step discontinuity on far ridges!
            let riverInfluence = 1.0 - smoothstep(riverHalfW + 1.5, riverHalfW + 18.0, riverDist)
            let riverOuterFade = 1.0 - smoothstep(52.0, 85.0, riverDist)
            let sminRiver = smoothMin(carvedY, riverSurfaceY, k: 7.5)
            let targetRiverY = sminRiver + (riverSurfaceY - sminRiver) * riverInfluence
            carvedY = carvedY + (targetRiverY - carvedY) * riverOuterFade

            if riverDist <= riverHalfW * 0.98 && carvedY < riverWaterY - 0.02 {
                isUnderwater = true
            }
        }

        // 2D. Interfluve Watershed Divides, Stratified Rock Ledges & Multi-Scale Geomorphological Detail
        // Between adjacent tributaries (tribD1 ≈ tribD2), lift gentle natural alpine spurs
        let divide = tribD2 < 220.0 ? clamp(1.0 - (tribD2 - tribD1) / max(18.0, tribD2 * 0.72), 0.0, 1.0) : 0.35
        let divideCrest = pow(divide, 1.45) * smoothstep(28.0, 95.0, lateralDist) * (1.0 - maxGully * 0.85)
        let spurLift = divideCrest * (6.5 + 16.0 * farLatNorm) * (0.45 + 0.55 * macroRidge) * drama

        // Subtle horizontal rock strata bands on exposed high peaks
        let preStrataY = carvedY + spurLift
        let strataMask = smoothstep(18.0, 48.0, preStrataY - roadY) * smoothstep(0.25, 0.75, divideCrest + farLatNorm * 0.45)
        let strataLedge = sin(preStrataY * 0.42 + macroRidge * 2.4) * 0.75 * strataMask

        // Layer small- & medium-scale ground slope detail (meadow hummocks, hillside outcrops,
        // and sharp crags/couloirs/arêtes on bare distant mountain peaks) while keeping riverbeds smooth
        let riverDryMask = smoothstep(riverHalfW + 1.2, riverHalfW + 7.5, riverDist)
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

        return HydrologyTerrainSample(
            position: SIMD3<Float>(base.x, finalY, base.z),
            relH: finalY - roadY,
            wetness: maxWetness * roadBlend,
            gullyConcavity: maxGully * roadBlend,
            sediment: max(maxSediment * roadBlend, (1.0 - roadBlend) * 0.35),
            ridgeExposure: ridgeExposure * roadBlend,
            isUnderwater: finalUnderwater
        )
    }

    // MARK: - Step 3: Build Flowing Alpine River & Mountain Creek Water Ribbons

    public func buildWaterMeshes(into out: inout [RideVertex]) {
        let up = SIMD3<Float>(0, 1, 0)
        let waterMat = RideMaterialID.water.rawValue

        // 3A. Main Alpine Valley River Reaches (each chain is strictly ordered HIGHEST headwater -> LOWEST outlet!)
        let waterColor = SIMD4<Float>(0.10, 0.34, 0.42, 1.0)
        for chain in mainRiverChains {
            guard chain.count >= 2 else { continue }
            var leftPts: [SIMD3<Float>] = []
            var rightPts: [SIMD3<Float>] = []
            leftPts.reserveCapacity(chain.count)
            rightPts.reserveCapacity(chain.count)

            for i in 0..<chain.count {
                let node = chain[i]
                let prev = chain[max(0, i - 1)].pos
                let next = chain[min(chain.count - 1, i + 1)].pos
                let tang = simd_normalize(next - prev)
                // Perpendicular across river
                let across = SIMD2<Float>(-tang.y, tang.x)
                // Extend under carved terrain banks so water shoreline meets pebbles seamlessly (tapered at headwater tip)
                let bankTuck: Float = node.isHeadwaterTip ? 0.45 : 1.35
                let w = node.halfW + bankTuck
                let l2 = node.pos - across * w
                let r2 = node.pos + across * w
                leftPts.append(SIMD3<Float>(l2.x, node.waterY, l2.y))
                rightPts.append(SIMD3<Float>(r2.x, node.waterY, r2.y))
            }

            for i in 0..<(chain.count - 1) {
                let a = chain[i]
                let b = chain[i + 1]
                let segDrop = max(0.0, a.waterY - b.waterY)
                let segLen = max(1.0, b.downstreamDist - a.downstreamDist)
                let slope = segDrop / segLen
                // Steep mountain stretches produce lively whitewater rapids; gentle valley stretches stay glassy & calm!
                let riffleA = clamp(a.slope * 7.5 + 0.14, 0.14, 1.0)
                let riffleB = clamp(b.slope * 7.5 + 0.14, 0.14, 1.0)
                let riffleMid = max(riffleA, clamp(slope * 7.5 + 0.14, 0.14, 1.0))

                let e0 = SIMD4<Float>(waterMat, riffleMid, 1.0, 0.0)
                let e1 = SIMD4<Float>(waterMat, riffleB, 1.0, 0.0)

                // uv.y = downstreamDist increases STRICTLY DOWNHILL so shader animation ALWAYS flows downhill!
                let v0 = RideVertex(position: leftPts[i], normal: up, color: waterColor, uv: SIMD2<Float>(-1, a.downstreamDist), extra: e0)
                let v1 = RideVertex(position: rightPts[i], normal: up, color: waterColor, uv: SIMD2<Float>(1, a.downstreamDist), extra: e0)
                let v2 = RideVertex(position: rightPts[i + 1], normal: up, color: waterColor, uv: SIMD2<Float>(1, b.downstreamDist), extra: e1)
                let v3 = RideVertex(position: leftPts[i + 1], normal: up, color: waterColor, uv: SIMD2<Float>(-1, b.downstreamDist), extra: e1)

                out.append(v0); out.append(v1); out.append(v2)
                out.append(v0); out.append(v2); out.append(v3)
            }
        }

        // 3B. Perennial Order-2 Mountain Tributary Creeks (strictly ordered HIGHEST headwater -> LOWEST confluence!)
        let creekColor = SIMD4<Float>(0.14, 0.40, 0.48, 1.0)
        for chain in wetTributaryChains {
            guard chain.count >= 2 else { continue }
            var lPts: [SIMD3<Float>] = []
            var rPts: [SIMD3<Float>] = []
            for i in 0..<chain.count {
                let node = chain[i]
                let prev = chain[max(0, i - 1)].pos
                let next = chain[min(chain.count - 1, i + 1)].pos
                let tang = simd_normalize(next - prev)
                let across = SIMD2<Float>(-tang.y, tang.x)
                let w = node.halfW + (i == 0 ? 0.35 : 0.85)
                let l2 = node.pos - across * w
                let r2 = node.pos + across * w
                lPts.append(SIMD3<Float>(l2.x, node.waterY, l2.y))
                rPts.append(SIMD3<Float>(r2.x, node.waterY, r2.y))
            }

            for i in 0..<(chain.count - 1) {
                let a = chain[i]
                let b = chain[i + 1]
                let riffle = clamp(a.slope * 5.8 + 0.38, 0.38, 1.0)
                let ex = SIMD4<Float>(waterMat, riffle, 0.6, 1.0)
                // uv.y = downstreamDist increases STRICTLY DOWNHILL toward the main river confluence!
                let v0 = RideVertex(position: lPts[i], normal: up, color: creekColor, uv: SIMD2<Float>(-1, a.downstreamDist), extra: ex)
                let v1 = RideVertex(position: rPts[i], normal: up, color: creekColor, uv: SIMD2<Float>(1, a.downstreamDist), extra: ex)
                let v2 = RideVertex(position: rPts[i + 1], normal: up, color: creekColor, uv: SIMD2<Float>(1, b.downstreamDist), extra: ex)
                let v3 = RideVertex(position: lPts[i + 1], normal: up, color: creekColor, uv: SIMD2<Float>(-1, b.downstreamDist), extra: ex)

                out.append(v0); out.append(v1); out.append(v2)
                out.append(v0); out.append(v2); out.append(v3)
            }
        }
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
    let detailRidge = ridgedNoise(x: wp.x * 0.013 + 2.1, y: wp.y * 0.013 - 3.4)
    let rollingFbm = fbm(x: p.x * 0.018, y: p.y * 0.018)

    if side < 0 {
        let valleyFloorDrop = -smoothstep(7.0, 26.0, lateralDist) * (2.6 + 0.6 * rollingFbm)
        let farSlopeT = smoothstep(46.0, 240.0, lateralDist)
        let farFoothill = smoothstep(38.0, 115.0, lateralDist) * (10.5 + 8.5 * rollingFbm) * drama
        let farAlpineMassif = pow(farSlopeT, 1.48) * (58.0 + 44.0 * macroRidge + 14.0 * detailRidge) * drama
        return roadY + valleyFloorDrop + farFoothill + farAlpineMassif
    } else {
        let meadowRoll = smoothstep(6.0, 28.0, lateralDist) * (2.8 + 3.2 * rollingFbm)
        let foothillT = smoothstep(18.0, 115.0, lateralDist)
        let alpineT = smoothstep(55.0, 240.0, lateralDist)
        let foothillLift = pow(foothillT, 1.25) * (22.0 + 12.0 * rollingFbm) * drama
        let alpineMassif = pow(alpineT, 1.42) * (54.0 + 42.0 * macroRidge + 13.0 * detailRidge) * drama
        return roadY + meadowRoll + foothillLift + alpineMassif
    }
}

private func clamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
    max(lo, min(hi, x))
}
