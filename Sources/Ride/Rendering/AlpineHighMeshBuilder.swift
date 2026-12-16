import Foundation
import simd

/// A terrain-driven alpine meltwater stream crossing underneath the pass road via a stone-arch bridge.
public struct AlpineBridgeCrossing: Sendable {
    public let courseDist: Float
    public let halfSpan: Float
    public let archHalfWidth: Float
    public let flowFromSide: Float     // +1 = flows right->left under bridge, -1 = flows left->right
    public let bridgeDeckY: Float
    public let underWaterY: Float
}

/// A glacial alpine tarn (moraine-dammed mountain lake) nestled in a natural lower-flank basin.
public struct AlpineTarn: Sendable {
    public let center: SIMD2<Float>
    public let forward: SIMD2<Float>
    public let right: SIMD2<Float>
    public let radiusAlong: Float
    public let radiusAcross: Float
    public let waterY: Float
    public let bedY: Float
    public let courseDist: Float
    public let side: Float
    public let seed: Float
}

/// Strictly-downhill stream segment used for both ravine carving and water ribbon generation.
public struct AlpineStreamSegment: Sendable {
    public let p0: SIMD2<Float>        // upstream (higher)
    public let p1: SIMD2<Float>        // downstream (lower)
    public let bedY0: Float
    public let bedY1: Float
    public let waterY0: Float
    public let waterY1: Float
    public let halfWidth0: Float
    public let halfWidth1: Float
    public let valleySpan: Float
    public let courseDistMid: Float
    public let downstreamDist0: Float
    public let downstreamDist1: Float
    public let isCrossing: Bool
}

public struct AlpineHighTerrainSample {
    public let position: SIMD3<Float>
    public let relH: Float
    public let wetness: Float
    public let gullyConcavity: Float
    public let sediment: Float
    public let ridgeExposure: Float
    public let isUnderwater: Bool
    public let waterDepth: Float
}

/// High-resolution smooth alpine pass terrain & hydrology model for the `Alpine High` visual style.
/// Preserves the bold, soaring asymmetric snow-peak silhouette of `Low-Poly Alpine` while adding:
/// - Smooth C1 terrain with weathered alpine granite crags and open sunlit mountain meadows
/// - Terrain-driven strictly-downhill glacial meltwater streams & alpine cascades
/// - Moraine-dammed turquoise glacial tarns nestled naturally in lower valley basins
/// - Stone-arch bridge crossings wherever meltwater streams cross the pass road
public struct AlpineHighTerrain {
    public let bridgeCrossings: [AlpineBridgeCrossing]
    public let tarns: [AlpineTarn]
    public let streamSegments: [AlpineStreamSegment]
    public let streamChains: [[(pos: SIMD2<Float>, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float)]]
    /// Target longitudinal terrain ring spacing (meters), shared with `evaluate` for Nyquist band-limiting.
    public let longitudinalSpacing: Float

    private let bucketOrigin: Float
    private let bucketSize: Float = 40.0
    private let bucketCount: Int
    private let streamBucketOffsets: [Int]
    private let streamBucketIndices: [Int]
    private let tarnBucketOffsets: [Int]
    private let tarnBucketIndices: [Int]

    public static func generate(for course: Course) -> AlpineHighTerrain {
        let totalDist = Float(course.totalDistance)
        let baseRingSpacing = max(Float(2.6), totalDist / 6000.0)
        guard totalDist > 40 else {
            return AlpineHighTerrain(
                bridgeCrossings: [],
                tarns: [],
                streamSegments: [],
                streamChains: [],
                longitudinalSpacing: baseRingSpacing,
                bucketOrigin: -120,
                bucketCount: 0,
                streamBucketOffsets: [0],
                streamBucketIndices: [],
                tarnBucketOffsets: [0],
                tarnBucketIndices: []
            )
        }

        // Helper: macro relative height matching Low-Poly Alpine's iconic asymmetric alpine framing
        func macroRelH(sample: CourseSample, side: Float, lat: Float, p2: SIMD2<Float>) -> Float {
            computeAlpineMacroRelH(
                courseDist: Float(sample.distance),
                drama: clamp(sample.mountainScale, 0.72, 1.38),
                side: side,
                lateralDist: lat,
                p: p2
            )
        }

        func isNearGate(_ d: Float, margin: Float = 34.0) -> Bool {
            for g in course.gates {
                if abs(Float(g.distance) - d) < margin { return true }
            }
            return false
        }

        // -------------------------------------------------------------------------
        // 1. Detect Natural Road-Crossing Glacial Streams (Bridges!)
        //    Streams naturally cross the pass road where one flank towers high above
        //    the road and the opposite flank drops into a lower open alpine basin.
        // -------------------------------------------------------------------------
        var crossings: [AlpineBridgeCrossing] = []
        let windowSpan: Float = 310.0
        var winStart: Float = 135.0

        while winStart < totalDist - 120.0 {
            let winEnd = min(totalDist - 90.0, winStart + windowSpan)
            var bestD: Float = -1
            var bestScore: Float = -1e9
            var bestFlowFromSide: Float = 1.0

            var cand = winStart
            while cand <= winEnd {
                if !isNearGate(cand, margin: 36.0) {
                    let s = course.sample(atDistance: Double(cand))
                    let latCheck: Float = 56.0
                    let rDir = alpineTerrainLateralDir(sampleRight: s.right, lat: latCheck)
                    let pL3 = s.position - rDir * latCheck
                    let pR3 = s.position + rDir * latCheck
                    let hL = macroRelH(sample: s, side: -1.0, lat: latCheck, p2: SIMD2<Float>(pL3.x, pL3.z))
                    let hR = macroRelH(sample: s, side:  1.0, lat: latCheck, p2: SIMD2<Float>(pR3.x, pR3.z))

                    // Cross-slope topographic asymmetry (high catchment on one side -> lower valley on the other)
                    let asym = abs(hR - hL)
                    let highSide: Float = hR >= hL ? 1.0 : -1.0
                    let highH = max(hL, hR)
                    let lowH = min(hL, hR)

                    // Check for a natural concave draw on the high side (lower local ridge noise = natural gully)
                    let pHigh3 = s.position + rDir * (highSide * 42.0)
                    let drawConcavity = 1.0 - ridgedNoise(x: pHigh3.x * 0.011, y: pHigh3.z * 0.011)

                    // Prefer moderate road grades so bridges sit gracefully without extreme skew
                    let gradePenalty = abs(Float(s.grade)) * 28.0
                    let score = asym * 0.85 + max(0, highH - 12.0) * 0.45 - max(0, lowH - 18.0) * 0.55 + drawConcavity * 10.0 - gradePenalty

                    if score > bestScore {
                        bestScore = score
                        bestD = cand
                        bestFlowFromSide = highSide
                    }
                }
                cand += 14.0
            }

            if bestD > 0 {
                let s = course.sample(atDistance: Double(bestD))
                let underWaterY = s.position.y - 4.35
                crossings.append(AlpineBridgeCrossing(
                    courseDist: bestD,
                    halfSpan: 12.5,
                    archHalfWidth: 8.2,
                    flowFromSide: bestFlowFromSide,
                    bridgeDeckY: s.position.y,
                    underWaterY: underWaterY
                ))
            }
            winStart += windowSpan
        }

        // -------------------------------------------------------------------------
        // 2. Build Strictly-Downhill Crossing Stream Chains & Segments
        // -------------------------------------------------------------------------
        var segments: [AlpineStreamSegment] = []
        var chains: [[(pos: SIMD2<Float>, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float)]] = []

        for (cIdx, crossing) in crossings.enumerated() {
            let s = course.sample(atDistance: Double(crossing.courseDist))
            let roadCenter2 = SIMD2<Float>(s.position.x, s.position.z)
            let fwd2 = simd_normalize(SIMD2<Float>(s.tangent.x, s.tangent.z))
            let right2 = simd_normalize(SIMD2<Float>(s.right.x, s.right.z))

            // Cross from highSide -> -highSide, angled slightly DOWNHILL along local road grade
            let acrossDown = right2 * (-crossing.flowFromSide)
            let roadDownDir = s.grade >= 0 ? -fwd2 : fwd2
            let hSkew = hash21(Float(cIdx) * 3.71, crossing.courseDist * 0.013)
            let baseDownDir = simd_normalize(acrossDown + roadDownDir * (0.24 + hSkew * 0.20))

            let bridgeWaterY = crossing.underWaterY
            let bridgeBedY = bridgeWaterY - 1.45
            let bridgeHalfW: Float = 3.8 + hash21(Float(cIdx) * 5.3, 1.9) * 0.8

            // 2A. Trace UPSTREAM onto the high mountain flank (strictly rising, sinuous step-pool mountain torrent!)
            let upSteps = 26
            let upStepLen: Float = 5.2
            var upDir = -baseDownDir
            var curP = roadCenter2
            var curWaterY = bridgeWaterY
            var upNodes: [(pos: SIMD2<Float>, bedY: Float, waterY: Float, halfW: Float, slope: Float)] = []
            var upSinuosity: Float = 0.0

            for step in 1...upSteps {
                let frac = Float(step) / Float(upSteps)
                let hM = hash21(Float(cIdx) * 11.3 + Float(step) * 2.7, 7.1) - 0.5
                let sWave = sin(Float(step) * 0.42 + Float(cIdx) * 1.9) * 0.14
                // Stay aligned cleanly under the bridge arch for the first ~10m, then meander gracefully (R >= 24m, zero Voronoi jumps!)
                if step >= 3 {
                    upSinuosity = upSinuosity * 0.55 + (hM * 0.22 + sWave)
                    let bend = clamp(upSinuosity, -0.20, 0.20)
                    let cM = cos(bend), sM = sin(bend)
                    upDir = simd_normalize(SIMD2<Float>(upDir.x * cM - upDir.y * sM, upDir.x * sM + upDir.y * cM))
                    // Keep trending uphill away from the road
                    if simd_dot(upDir, -acrossDown) < 0.62 {
                        upDir = simd_normalize(upDir - acrossDown * 0.48)
                    }
                }
                let nextP = curP + upDir * upStepLen
                let projD = clamp(crossing.courseDist + simd_dot(nextP - roadCenter2, fwd2), 0, totalDist)
                let localS = course.sample(atDistance: Double(projD))
                let lat = max(6.0, abs(simd_dot(nextP - SIMD2<Float>(localS.position.x, localS.position.z), right2)))
                let envY = localS.position.y + macroRelH(sample: localS, side: crossing.flowFromSide, lat: lat, p2: nextP)

                // Smooth C1 ravine profile in terrain-carving nodes (physical step-pool cascade drops are sculpted
                // cleanly into the subdivided water mesh inside this incised gorge so banks stay Nyquist-smooth!)
                let baseRise: Float = step <= 2 ? 0.42 : (0.78 + frac * 1.48)
                let carvedMax = envY - (0.95 + frac * 1.35)
                let minRise: Float = step <= 2 ? 0.16 : 0.14
                let nextWaterY = max(curWaterY + minRise, min(curWaterY + baseRise, carvedMax))

                // Gentle organic fluvial width breathing (narrower rocky reaches vs wider pools)
                let poolSwell: Float = step <= 2 ? 1.0 : (1.0 + 0.16 * sin(Float(step) * 0.52 + Float(cIdx) * 1.7))
                let hw = max(1.25, bridgeHalfW * (1.0 - frac * 0.56) * poolSwell)
                let segSlope = max(0.020, (nextWaterY - curWaterY) / upStepLen)
                let bedDepth: Float = 1.45 - frac * 0.35
                upNodes.append((pos: nextP, bedY: nextWaterY - bedDepth, waterY: nextWaterY, halfW: hw, slope: segSlope))
                curP = nextP
                curWaterY = nextWaterY
            }

            // 2B. Trace DOWNSTREAM onto the lower valley flank (strictly falling, natural meanders & boulder pools!)
            let dnSteps = 26
            let dnStepLen: Float = 5.2
            var dnDir = baseDownDir
            curP = roadCenter2
            curWaterY = bridgeWaterY
            var dnNodes: [(pos: SIMD2<Float>, bedY: Float, waterY: Float, halfW: Float, slope: Float)] = []
            var dnSinuosity: Float = 0.0

            for step in 1...dnSteps {
                let frac = Float(step) / Float(dnSteps)
                let hM = hash21(Float(cIdx) * 13.7 + Float(step) * 3.1, 19.3) - 0.5
                let sWave = sin(Float(step) * 0.40 - Float(cIdx) * 1.4) * 0.14
                if step >= 3 {
                    dnSinuosity = dnSinuosity * 0.55 + (hM * 0.22 + sWave)
                    let bend = clamp(dnSinuosity, -0.21, 0.21)
                    let cM = cos(bend), sM = sin(bend)
                    dnDir = simd_normalize(SIMD2<Float>(dnDir.x * cM - dnDir.y * sM, dnDir.x * sM + dnDir.y * cM))
                    if simd_dot(dnDir, acrossDown) < 0.60 {
                        dnDir = simd_normalize(dnDir + acrossDown * 0.48)
                    }
                }
                let nextP = curP + dnDir * dnStepLen
                let projD = clamp(crossing.courseDist + simd_dot(nextP - roadCenter2, fwd2), 0, totalDist)
                let localS = course.sample(atDistance: Double(projD))
                let lat = max(6.0, abs(simd_dot(nextP - SIMD2<Float>(localS.position.x, localS.position.z), right2)))
                let envY = localS.position.y + macroRelH(sample: localS, side: -crossing.flowFromSide, lat: lat, p2: nextP)

                let targetDrop: Float = 0.28 + frac * 0.44
                let nextWaterY = min(curWaterY - 0.12, min(curWaterY - targetDrop, envY - 0.92))
                let poolSwell: Float = step <= 2 ? 1.0 : (1.0 + 0.16 * sin(Float(step) * 0.48 - Float(cIdx) * 1.3))
                let hw = min(6.2, max(2.2, (bridgeHalfW + frac * 1.65) * poolSwell))
                let segSlope = max(0.015, (curWaterY - nextWaterY) / dnStepLen)
                let bedDepth: Float = 1.50 + frac * 0.28
                dnNodes.append((pos: nextP, bedY: nextWaterY - bedDepth, waterY: nextWaterY, halfW: hw, slope: segSlope))
                curP = nextP
                curWaterY = nextWaterY
            }

            // Combine strictly HIGHEST headwater -> bridge center -> LOWEST valley outlet!
            var fullNodes: [(pos: SIMD2<Float>, bedY: Float, waterY: Float, halfW: Float, slope: Float)] = []
            fullNodes.reserveCapacity(upNodes.count + 1 + dnNodes.count)
            for node in upNodes.reversed() {
                fullNodes.append(node)
            }
            let bridgeSlope = max(0.025, ((upNodes.first?.waterY ?? (bridgeWaterY + 0.8)) - (dnNodes.first?.waterY ?? (bridgeWaterY - 0.8))) / (upStepLen * 2.0))
            fullNodes.append((pos: roadCenter2, bedY: bridgeBedY, waterY: bridgeWaterY, halfW: bridgeHalfW, slope: bridgeSlope))
            for node in dnNodes {
                fullNodes.append(node)
            }

            // Emit strictly downhill chain & segments
            var chain: [(pos: SIMD2<Float>, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float)] = []
            chain.reserveCapacity(fullNodes.count)
            var cumD: Float = 0
            for k in 0..<fullNodes.count {
                let n = fullNodes[k]
                if k > 0 {
                    cumD += simd_length(n.pos - fullNodes[k - 1].pos)
                }
                let prevWY = chain.last?.waterY ?? (n.waterY + 1.0)
                let safeWY = k == 0 ? n.waterY : min(n.waterY, prevWY - 0.14)
                let hw = k == 0 ? min(n.halfW, 0.55) : n.halfW
                chain.append((pos: n.pos, waterY: safeWY, halfW: hw, downstreamDist: cumD, slope: n.slope))
            }

            for k in 0..<(chain.count - 1) {
                let a = chain[k]
                let b = chain[k + 1]
                let bedA = fullNodes[k].bedY
                let bedB = fullNodes[k + 1].bedY
                let midP = 0.5 * (a.pos + b.pos)
                let midCourseD = clamp(crossing.courseDist + simd_dot(midP - roadCenter2, fwd2), 0, totalDist)
                segments.append(AlpineStreamSegment(
                    p0: a.pos, p1: b.pos,
                    bedY0: min(bedA, a.waterY - 0.55),
                    bedY1: min(bedB, b.waterY - 0.55),
                    waterY0: a.waterY, waterY1: b.waterY,
                    halfWidth0: a.halfW, halfWidth1: b.halfW,
                    valleySpan: 34.0,
                    courseDistMid: midCourseD,
                    downstreamDist0: a.downstreamDist,
                    downstreamDist1: b.downstreamDist,
                    isCrossing: true
                ))
            }
            chains.append(chain)
        }

        // -------------------------------------------------------------------------
        // 3. Place Moraine-Dammed Glacial Tarns (Alpine Lakes) in Natural Lower Basins
        // -------------------------------------------------------------------------
        var tarns: [AlpineTarn] = []
        let tarnSpacing: Float = 360.0
        var tarnWin: Float = 210.0
        var tarnSeed: Float = 1.0

        while tarnWin < totalDist - 120.0 {
            let winEnd = min(totalDist - 85.0, tarnWin + tarnSpacing * 0.72)
            var bestTarn: AlpineTarn? = nil
            var bestSuitability: Float = -1e9

            var cand = tarnWin
            while cand <= winEnd {
                // Keep tarns well separated from bridge crossings
                let nearBridge = crossings.contains { abs($0.courseDist - cand) < 74.0 }
                if !nearBridge {
                    let s = course.sample(atDistance: Double(cand))
                    // Real alpine tarns only form in flat/gentle glacial benches & valley basins (<= 4.2% grade),
                    // never perched sideways along a steep 8%+ mountain climb!
                    if abs(s.grade) < 0.042 {
                        let latCheck: Float = 44.0
                        let rDir = alpineTerrainLateralDir(sampleRight: s.right, lat: latCheck)
                        let pL3 = s.position - rDir * latCheck
                        let pR3 = s.position + rDir * latCheck
                        let hL = macroRelH(sample: s, side: -1.0, lat: latCheck, p2: SIMD2<Float>(pL3.x, pL3.z))
                        let hR = macroRelH(sample: s, side:  1.0, lat: latCheck, p2: SIMD2<Float>(pR3.x, pR3.z))

                        // Always place tarn on the LOWER, more open valley flank!
                        let lowSide: Float = hL <= hR ? -1.0 : 1.0
                        let lowH = min(hL, hR)
                        let suit = (14.0 - lowH) - abs(Float(s.grade)) * 120.0

                        if suit > bestSuitability {
                            let hLat = hash21(tarnSeed * 3.1, cand * 0.017)
                            let hRad = hash21(tarnSeed * 5.7, cand * 0.023)
                            let rAcross: Float = 13.5 + hRad * 6.0
                            let rAlong: Float = 26.0 + hLat * 14.0
                            let yA = course.sample(atDistance: Double(max(0, cand - rAlong * 0.85))).position.y
                            let yB = course.sample(atDistance: Double(min(totalDist, cand + rAlong * 0.85))).position.y
                            // Ensure road elevation stays nearly level alongside the flat lake shoreline
                            if abs(yA - yB) < 2.6 {
                                bestSuitability = suit
                                // Nestle tarn closely beside the open alpine meadow so its turquoise surface gleams clearly from the pass!
                                let centerLat: Float = 17.0 + rAcross * 0.92 + hLat * 5.0

                                let cDir = alpineTerrainLateralDir(sampleRight: s.right, lat: centerLat)
                                let c3 = s.position + cDir * (lowSide * centerLat)
                                let center2 = SIMD2<Float>(c3.x, c3.z)
                                let fwd2 = simd_normalize(SIMD2<Float>(s.tangent.x, s.tangent.z))
                                let r2 = simd_normalize(SIMD2<Float>(cDir.x, cDir.z))

                                let waterY = min(s.position.y - 1.65, min(yA, yB) - 1.25)
                                bestTarn = AlpineTarn(
                                    center: center2,
                                    forward: fwd2,
                                    right: r2,
                                    radiusAlong: rAlong,
                                    radiusAcross: rAcross,
                                    waterY: waterY,
                                    bedY: waterY - 2.35,
                                    courseDist: cand,
                                    side: lowSide,
                                    seed: tarnSeed
                                )
                            }
                        }
                    }
                }
                cand += 18.0
            }

            if let tarn = bestTarn {
                tarns.append(tarn)
            }
            tarnWin += tarnSpacing
            tarnSeed += 1.0
        }

        // -------------------------------------------------------------------------
        // 4. Flat CSR Spatial Corridor Buckets for Zero-ARC-Contention Parallel Evaluation
        // -------------------------------------------------------------------------
        let bucketSize: Float = 40.0
        let bucketOrigin: Float = -120.0
        let bucketCount = max(4, Int(ceil((totalDist + 320.0) / bucketSize)) + 2)
        var sBuckets = [[Int]](repeating: [], count: bucketCount)
        var tBuckets = [[Int]](repeating: [], count: bucketCount)

        for (idx, seg) in segments.enumerated() {
            let b = max(0, min(bucketCount - 1, Int(floor((seg.courseDistMid - bucketOrigin) / bucketSize))))
            sBuckets[b].append(idx)
        }
        for (idx, tarn) in tarns.enumerated() {
            let b = max(0, min(bucketCount - 1, Int(floor((tarn.courseDist - bucketOrigin) / bucketSize))))
            tBuckets[b].append(idx)
        }

        var sOffsets = [Int](repeating: 0, count: bucketCount + 1)
        var sIndices: [Int] = []
        sIndices.reserveCapacity(segments.count)
        for b in 0..<bucketCount {
            sOffsets[b] = sIndices.count
            sIndices.append(contentsOf: sBuckets[b])
        }
        sOffsets[bucketCount] = sIndices.count

        var tOffsets = [Int](repeating: 0, count: bucketCount + 1)
        var tIndices: [Int] = []
        tIndices.reserveCapacity(tarns.count)
        for b in 0..<bucketCount {
            tOffsets[b] = tIndices.count
            tIndices.append(contentsOf: tBuckets[b])
        }
        tOffsets[bucketCount] = tIndices.count

        return AlpineHighTerrain(
            bridgeCrossings: crossings,
            tarns: tarns,
            streamSegments: segments,
            streamChains: chains,
            longitudinalSpacing: baseRingSpacing,
            bucketOrigin: bucketOrigin,
            bucketCount: bucketCount,
            streamBucketOffsets: sOffsets,
            streamBucketIndices: sIndices,
            tarnBucketOffsets: tOffsets,
            tarnBucketIndices: tIndices
        )
    }

    /// Returns the active bridge crossing if `courseDist` lies within its structural deck/parapet span.
    public func bridgeCrossing(at courseDist: Float, extraMargin: Float = 0.0) -> AlpineBridgeCrossing? {
        for c in bridgeCrossings {
            if abs(courseDist - c.courseDist) <= c.halfSpan + extraMargin {
                return c
            }
        }
        return nil
    }

    /// Smooth [0..1] mask indicating how open the creek gorge is beneath a bridge arch at `courseDist`.
    public func bridgeArchOpenMask(at courseDist: Float) -> Float {
        var mask: Float = 0.0
        for c in bridgeCrossings {
            let d = abs(courseDist - c.courseDist)
            if d < c.halfSpan {
                let m = 1.0 - smoothstep(c.archHalfWidth * 0.72, c.halfSpan - 0.8, d)
                mask = max(mask, m)
            }
        }
        return mask
    }

    // MARK: - Smooth C1 Terrain Evaluation

    public func evaluate(
        sample: CourseSample,
        side: Float,
        lateralDist: Float,
        lateralDir: SIMD3<Float>? = nil,
        allowUnderBridge: Bool = false
    ) -> AlpineHighTerrainSample {
        let dir = lateralDir ?? alpineTerrainLateralDir(sampleRight: sample.right, lat: lateralDist)
        let base = sample.position + dir * (side * lateralDist)
        let courseD = Float(sample.distance)
        let roadY = sample.position.y
        let archOpen = bridgeArchOpenMask(at: courseD)

        if !allowUnderBridge && lateralDist <= 4.95 && archOpen < 0.001 {
            return AlpineHighTerrainSample(
                position: base + SIMD3<Float>(0, -0.26, 0),
                relH: -0.26,
                wetness: 0.0,
                gullyConcavity: 0.0,
                sediment: 0.30,
                ridgeExposure: 0.0,
                isUnderwater: false,
                waterDepth: 0.0
            )
        }

        let p = SIMD2<Float>(base.x, base.z)
        let drama = clamp(sample.mountainScale, 0.72, 1.38)
        let absLat = abs(lateralDist)

        // 1. Macro High-Alpine Terrain Envelope (evolved smoothly from Low-Poly Alpine!)
        let macroRel = computeAlpineMacroRelH(
            courseDist: courseD,
            drama: drama,
            side: side,
            lateralDist: max(4.9, absLat),
            p: p
        )
        var carvedY = roadY + macroRel

        // 2. Query nearby crossing meltwater stream segments for smooth-min ravine & gorge carving
        let maxBucket = max(0, bucketCount - 1)
        let centerB = max(0, min(maxBucket, Int(floor((courseD - bucketOrigin) / bucketSize))))
        let bMin = max(0, centerB - 5)
        let bMax = min(maxBucket, centerB + 5)

        var maxWetness: Float = 0.0
        var maxGully: Float = 0.0
        var maxSediment: Float = 0.0
        var isUnderwater = false
        var waterSurfaceY: Float = -Float.greatestFiniteMagnitude

        // Track nearest stream segment so adjacent segments along a stream never fight or lift the riverbed!
        var bestStreamDist: Float = 1e6
        var bestStreamBedY: Float = 0
        var bestStreamWaterY: Float = 0
        var bestStreamHalfW: Float = 3.0
        var bestStreamSpan: Float = 34.0

        if bucketCount > 0 && bMin <= bMax {
            let sStart = streamBucketOffsets[bMin]
            let sEnd = streamBucketOffsets[bMax + 1]
            if sStart < sEnd {
                streamBucketIndices.withUnsafeBufferPointer { bPtr in
                    streamSegments.withUnsafeBufferPointer { sPtr in
                        for k in sStart..<sEnd {
                            let seg = sPtr[bPtr[k]]
                            let (dist, t) = pointToSegmentDistance(p, seg.p0, seg.p1)
                            if dist < bestStreamDist {
                                bestStreamDist = dist
                                bestStreamBedY = seg.bedY0 + (seg.bedY1 - seg.bedY0) * t
                                bestStreamWaterY = seg.waterY0 + (seg.waterY1 - seg.waterY0) * t
                                bestStreamHalfW = seg.halfWidth0 + (seg.halfWidth1 - seg.halfWidth0) * t
                                bestStreamSpan = seg.valleySpan
                            }
                        }
                    }
                }
            }
        }

        let maxStreamDist = bestStreamSpan * 2.15
        var effStreamHalfW = bestStreamHalfW
        if bestStreamDist < maxStreamDist {
            // Smooth organic irregular mountain stream banks (width pinch-swell & asymmetric gravel point-bars;
            // fine <5m shoreline indentations happen cleanly in the fragment shader!)
            let bridgeTame = 1.0 - archOpen * 0.88
            let bankN1 = (fbm(x: p.x * 0.055 + 2.7, y: p.y * 0.055 - 4.1) - 0.5)
            let widthMod = 1.0 + (bankN1 * 0.36) * bridgeTame
            let effHalfW = max(0.75, bestStreamHalfW * widthMod)
            effStreamHalfW = effHalfW
            let barAsym = fbm(x: p.x * 0.044 - 11.4, y: p.y * 0.044 + 3.9) // 0 = steep mossy bank, 1 = wide pebble bar

            let dBank = max(0, bestStreamDist - effHalfW)
            let segSurfaceY: Float
            if bestStreamDist <= effHalfW {
                let u = bestStreamDist / max(0.25, effHalfW)
                let edgeLift: Float = 0.28 + (1.0 - barAsym) * 0.30
                let bankRise = (bestStreamWaterY - bestStreamBedY) + edgeLift
                segSurfaceY = bestStreamBedY + bankRise * pow(u, 1.95 + (1.0 - barAsym) * 0.50)
                maxWetness = max(maxWetness, 1.0 - smoothstep(0.76, 1.0, u) * 0.16)
                maxSediment = max(maxSediment, 0.92)
            } else {
                let edgeLift: Float = 0.28 + (1.0 - barAsym) * 0.30
                let bankY = bestStreamWaterY + edgeLift
                // Broad gently sloping cobble point-bars on one side, steeper rocky/grassy cut-banks on the other!
                let bankSlope: Float = 0.30 + (1.0 - barAsym) * 0.24
                segSurfaceY = bankY + pow(dBank, 0.96) * bankSlope
                // Irregular broken-up wet pebble margin (wide on gravel bars, narrow on grassy cut-banks!)
                let wetReach: Float = (1.6 + barAsym * 3.8 + bankN1 * 1.4)
                let bankWet = (1.0 - smoothstep(0.0, max(0.9, wetReach), dBank)) * (0.72 + 0.28 * barAsym)
                maxWetness = max(maxWetness, bankWet)
            }

            let carveWeight = 1.0 - smoothstep(bestStreamSpan * 1.15, maxStreamDist, bestStreamDist)
            let channelLock = 1.0 - smoothstep(effHalfW + 1.2, effHalfW + 10.5, bestStreamDist)
            let sminY = smoothMin(carvedY, segSurfaceY, k: 5.0)
            let targetY = sminY + (segSurfaceY - sminY) * channelLock
            carvedY = carvedY + (targetY - carvedY) * carveWeight

            let g = exp(-pow(dBank / max(5.0, bestStreamSpan * 0.34), 1.5)) * carveWeight
            maxGully = max(maxGully, g)
            maxSediment = max(maxSediment, g * 0.72)

            if bestStreamDist <= effHalfW * 0.98 && carvedY < bestStreamWaterY - 0.02 {
                isUnderwater = true
            }
            if bestStreamDist <= effHalfW * 1.08 {
                waterSurfaceY = max(waterSurfaceY, bestStreamWaterY)
            }
        }

        // 3. Carve Moraine-Dammed Glacial Tarns (Lakes) with Indented Rocky Coves & Natural Pebble Beaches
        var tarnDryMask: Float = 1.0
        if bucketCount > 0 && bMin <= bMax {
            let tStart = tarnBucketOffsets[bMin]
            let tEnd = tarnBucketOffsets[bMax + 1]
            if tStart < tEnd {
                tarnBucketIndices.withUnsafeBufferPointer { bPtr in
                    tarns.withUnsafeBufferPointer { tPtr in
                        for k in tStart..<tEnd {
                            let tarn = tPtr[bPtr[k]]
                            let rel = p - tarn.center
                            let u = simd_dot(rel, tarn.forward) / max(1.0, tarn.radiusAlong)
                            let v = simd_dot(rel, tarn.right) / max(1.0, tarn.radiusAcross)
                            let baseR = sqrt(u * u + v * v)
                            if baseR > 1.85 { continue }

                            // Multi-harmonic organic cove & rocky promontory shoreline (shared identically with lake mesh!)
                            let ang = atan2(v, u)
                            let shoreScale = Self.tarnShoreScale(tarn: tarn, angle: ang)
                            let r = baseR / shoreScale

                            if r < 1.95 {
                                tarnDryMask = min(tarnDryMask, smoothstep(1.02, 1.40, r))
                                let beachVar = fbm(x: p.x * 0.075 + tarn.seed * 3.1, y: p.y * 0.075 - tarn.seed * 2.3)
                                let bowlT = clamp(r, 0.0, 1.0)
                                let lakeSurfaceProfile: Float
                                if r <= 1.0 {
                                    let shoreLip: Float = 0.18 + (1.0 - beachVar) * 0.22
                                    lakeSurfaceProfile = tarn.bedY + (tarn.waterY + shoreLip - tarn.bedY) * pow(bowlT, 2.0 + (1.0 - beachVar) * 0.5)
                                    maxWetness = max(maxWetness, 1.0 - smoothstep(0.84, 1.0, r) * 0.20)
                                    maxSediment = max(maxSediment, 0.90)
                                    if r < 0.97 {
                                        isUnderwater = true
                                    }
                                    waterSurfaceY = max(waterSurfaceY, tarn.waterY)
                                } else {
                                    let shoreLip: Float = 0.18 + (1.0 - beachVar) * 0.22
                                    let bankDist = (r - 1.0) * min(tarn.radiusAlong, tarn.radiusAcross)
                                    let shoreSlope: Float = 0.14 + (1.0 - beachVar) * 0.24
                                    lakeSurfaceProfile = tarn.waterY + shoreLip + pow(bankDist, 1.04) * shoreSlope
                                    let wetBand: Float = 0.08 + beachVar * 0.18
                                    let shoreWet = (1.0 - smoothstep(1.0, 1.0 + wetBand, r)) * (0.65 + 0.35 * beachVar)
                                    maxWetness = max(maxWetness, shoreWet)
                                    maxSediment = max(maxSediment, shoreWet * 0.65)
                                }

                                let insideLock = 1.0 - smoothstep(0.82, 1.18, r)
                                let outerFade = 1.0 - smoothstep(1.15, 1.92, r)
                                let sminLake = smoothMin(carvedY, lakeSurfaceProfile, k: 4.0)
                                var targetY = sminLake + (lakeSurfaceProfile - sminLake) * insideLock
                                if r > 0.98 {
                                    let gentleLip = tarn.waterY + 0.24 + (1.0 - beachVar) * 0.18
                                    let lipWeight = (1.0 - smoothstep(1.02, 1.48, r)) * 0.68
                                    targetY = max(targetY, targetY + (gentleLip - targetY) * lipWeight)
                                }
                                carvedY = carvedY + (targetY - carvedY) * outerFade
                            }
                        }
                    }
                }
            }
        }

        // 4. Multi-Scale Geomorphological Small- & Medium-Level Slope Detail
        //    (Near-field meadow swells/hummocks + mid-slope outcrops + bare-peak arêtes, couloirs, crags & strata!)
        let streamDryMask = bestStreamDist < 1e5
            ? smoothstep(effStreamHalfW + 0.9, effStreamHalfW + 6.8, bestStreamDist)
            : 1.0
        let wetSafety = 1.0 - smoothstep(0.10, 0.52, maxWetness)
        let bridgeSafety: Float = allowUnderBridge ? 0.0 : (1.0 - archOpen)
        let dryChannelMask = min(tarnDryMask, streamDryMask) * wetSafety * bridgeSafety
        let detailRoadBlend = smoothstep(5.25, 10.6, absLat)

        let slopeDetail = TerrainDetailNoise.evaluateSlopeDetail(
            worldXZ: p,
            baseRelH: carvedY - roadY,
            absLat: absLat,
            drama: drama,
            dryChannelMask: dryChannelMask,
            roadBlendMask: detailRoadBlend,
            longitudinalSpacing: longitudinalSpacing,
            alpineStrength: 1.0
        )
        carvedY += slopeDetail.heightOffset
        maxGully = clamp(max(maxGully, slopeDetail.couloirBoost * 0.88), 0.0, 1.0)
        maxSediment = clamp(max(maxSediment, slopeDetail.screeBoost), 0.0, 1.0)

        // 5. Stratified Alpine Ridge Exposure (drives granite/snow biome shading)
        let latNorm = clamp((absLat - 4.9) / 185.0, 0.0, 1.0)
        let ridgeNoise = ridgedNoise(x: p.x * 0.0085 - side * 3.1, y: p.y * 0.0085)
        let baseRidgeExposure = clamp(smoothstep(0.24, 0.85, latNorm) * ridgeNoise * 1.15 * (1.0 - maxGully * 0.65), 0.0, 1.0)
        let ridgeExposure = clamp(max(baseRidgeExposure, slopeDetail.ridgeBoost), 0.0, 1.0)

        // 6. Road Corridor Embankment Blend — automatically suppressed under Bridge Arches!
        let vergeEdgeY = roadY - 0.26
        let baseRoadBlend = smoothstep(4.85, 11.4, absLat)
        let effectiveRoadBlend = allowUnderBridge ? 1.0 : max(baseRoadBlend, archOpen)
        let finalY = vergeEdgeY + (carvedY - vergeEdgeY) * effectiveRoadBlend

        let allowWater = (allowUnderBridge || absLat > 7.5 || archOpen > 0.35)
        let finalUnderwater = isUnderwater && allowWater
        let finalWaterDepth: Float = (allowWater && waterSurfaceY > finalY) ? (waterSurfaceY - finalY) : 0.0

        return AlpineHighTerrainSample(
            position: SIMD3<Float>(base.x, finalY, base.z),
            relH: finalY - roadY,
            wetness: maxWetness * effectiveRoadBlend,
            gullyConcavity: maxGully * effectiveRoadBlend,
            sediment: max(maxSediment * effectiveRoadBlend, (1.0 - effectiveRoadBlend) * 0.25),
            ridgeExposure: ridgeExposure * effectiveRoadBlend,
            isUnderwater: finalUnderwater,
            waterDepth: finalWaterDepth
        )
    }

    // MARK: - Organic Tarn Shoreline & Subdivided Step-Pool Water Ribbons

    /// Shared organic cove & rocky promontory shoreline scale used identically by terrain carving & lake mesh!
    static func tarnShoreScale(tarn: AlpineTarn, angle: Float) -> Float {
        let warp = 0.14 * sin(angle * 2.0 + tarn.seed * 2.1)
                 + 0.08 * cos(angle * 3.0 - tarn.seed * 1.3)
                 + 0.045 * sin(angle * 5.0 + tarn.seed * 3.7)
        return max(0.68, 1.0 + warp)
    }

    public func buildWaterMeshes(into out: inout [RideVertex]) {
        let mesh = buildIndexedWaterMesh()
        out.reserveCapacity(out.count + mesh.indices.count)
        for idx in mesh.indices {
            out.append(mesh.vertices[Int(idx)])
        }
    }

    public func buildIndexedWaterMesh(boulders: [NatureInstance] = []) -> IndexedWaterMesh {
        let up = SIMD3<Float>(0, 1, 0)
        let waterMat = RideMaterialID.water.rawValue
        var vertices: [RideVertex] = []
        var indices: [UInt32] = []
        var chunks: [WaterMeshChunk] = []
        var obstacles: [SIMD4<Float>] = []

        // Helper: find up to 24 real 3D boulders touching/protruding into a stream chunk (sorted boulders binary search)
        func collectStreamObstacles(
            chainNodes: [(pos: SIMD2<Float>, waterY: Float, halfW: Float, downstreamDist: Float, slope: Float)],
            minD: Float,
            maxD: Float
        ) -> (start: Int, count: Int) {
            guard !boulders.isEmpty, !chainNodes.isEmpty else { return (0, 0) }
            // Binary search lower bound for minD - 24
            let loD = minD - 24.0
            let hiD = maxD + 24.0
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
                for node in chainNodes {
                    let d = simd_length(bp - node.pos)
                    let margin = d - (node.halfW + effR + 0.85)
                    if margin < bestMargin {
                        bestMargin = margin
                    }
                }
                if bestMargin < 0.0 {
                    // Prioritize boulders closest to the stream center (mid-stream & lip weir boulders first!)
                    candidates.append((SIMD4<Float>(bp.x, b.positionAndScale.y, bp.y, effR), bestMargin))
                }
                idx += 1
            }
            guard !candidates.isEmpty else { return (0, 0) }
            if candidates.count > 24 {
                candidates.sort { $0.priority < $1.priority }
                candidates.removeLast(candidates.count - 24)
            }
            let start = obstacles.count
            for c in candidates {
                obstacles.append(c.obs)
            }
            return (start, candidates.count)
        }

        // 1. Subdivided indexed 4-strip strictly-downhill step-pool glacial meltwater cascades (5 shared vertices/ring!)
        let lateralU: [Float] = [-1.0, -0.5, 0.0, 0.5, 1.0]

        for (cIdx, chain) in streamChains.enumerated() {
            guard chain.count >= 2 else { continue }

            struct WaterStation {
                let pos: SIMD2<Float>
                let waterY: Float
                let halfW: Float
                let downstreamDist: Float
                let slope: Float
                let tang: SIMD2<Float>
                let fallIntensity: Float // 1.0 on active vertical waterfall sheets, 0.0 in pools/boils
                let boilIntensity: Float // 1.0 right at waterfall plunge foot, 0.0 on pool approach & lips (no phantom pre-lip boil!)
            }
            var stations: [WaterStation] = []
            stations.reserveCapacity(chain.count * 3)

            for i in 0..<(chain.count - 1) {
                let pPrev = chain[max(0, i - 1)].pos
                let a = chain[i]
                let b = chain[i + 1]
                let pNext = chain[min(chain.count - 1, i + 2)].pos

                let segDrop = max(0.02, a.waterY - b.waterY)
                let segLen = max(0.5, b.downstreamDist - a.downstreamDist)
                let segSlope = segDrop / segLen
                let dPos = b.pos - a.pos
                let tang = simd_length_squared(dPos) > 1e-6 ? simd_normalize(dPos) : SIMD2<Float>(1, 0)

                func evalCatmull(_ t: Float) -> SIMD2<Float> {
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

                let isFinalLeg = (i == chain.count - 2)
                let bridgeNodeIdx = chain.count / 2
                let nearRoadCorridor = abs(i - bridgeNodeIdx) <= 14 // full 4-station waterfall+pool detail within ±75m of road!
                if segSlope >= 0.065 && segDrop >= 0.34 {
                    // Wildly varied natural mountain cascade geomorphology (NO uniform man-made steps!):
                    //   - Tall dramatic plunging waterfall at randomized t0 (~36%)
                    //   - Modest secondary rock-ledge step of varied height (~26%)
                    //   - Continuous bouldery steep rapids / rocky chute with NO step ledge (~38%)
                    let hType  = hash21(Float(cIdx) * 23.1 + Float(i) * 9.7, 17.3)
                    let hStep  = hash21(Float(cIdx) * 13.7 + Float(i) * 5.3, 9.1)
                    let hShift = hash21(Float(cIdx) * 7.1 + Float(i) * 13.9, 31.1)

                    if hType < 0.62 {
                        let isBigFall = (hType < 0.36)
                        let t0: Float = (hShift < 0.34) ? 0.0 : (0.10 + (hShift - 0.34) * 0.40) // 0.0 .. 0.36
                        let dropRun: Float = isBigFall ? (0.18 + hStep * 0.10) : (0.26 + hStep * 0.14)
                        let dropEndT: Float = min(0.76, t0 + dropRun)
                        let dropMidT: Float = t0 + (dropEndT - t0) * 0.48
                        let poolMidT: Float = dropEndT + (1.0 - dropEndT) * 0.52

                        let dropAtLip: Float = t0 * 0.22
                        let dropFracEnd: Float = isBigFall
                            ? min(0.92, dropAtLip + 0.68 + hStep * 0.16)
                            : min(0.78, dropAtLip + 0.38 + hStep * 0.20)
                        let dropFracMid: Float = dropAtLip + (dropFracEnd - dropAtLip) * 0.48
                        let dropFracPool: Float = dropFracEnd + (1.0 - dropFracEnd) * 0.52
                        let maxSag: Float = min(0.76, max(0.32, segDrop * 0.72))

                        let fallFaceSlope = ((dropFracEnd - dropAtLip) * segDrop) / max(0.35, (dropEndT - t0) * segLen)
                        let poolSlope = ((1.0 - dropFracEnd) * segDrop) / max(0.5, (1.0 - dropEndT) * segLen)
                        let fallPeak: Float = isBigFall ? 1.00 : 0.70
                        let boilPeak: Float = isBigFall ? 1.00 : 0.72

                        var keys: [(t: Float, dropF: Float, slope: Float, fall: Float, boil: Float)] = []
                        if nearRoadCorridor {
                            if t0 > 0.05 {
                                keys.append((0.0, 0.0, max(0.02, segSlope * 0.35), 0.00, 0.00))
                            }
                            keys.append((t0,       dropAtLip,    max(segSlope, fallFaceSlope * 0.55), fallPeak * 0.80, 0.00))
                            keys.append((dropMidT, dropFracMid,  fallFaceSlope,                       fallPeak,        0.00))
                            keys.append((dropEndT, dropFracEnd,  max(poolSlope, segSlope * 0.55),     0.00,            boilPeak))
                            keys.append((poolMidT, dropFracPool, poolSlope,                           0.00,            0.00))
                        } else {
                            keys.append((t0,       dropAtLip,    fallFaceSlope,                       fallPeak * 0.90, 0.00))
                            keys.append((dropEndT, dropFracEnd,  poolSlope,                           0.00,            0.00))
                        }
                        for key in keys {
                            let linearY = a.waterY - segDrop * key.t
                            let steppedY = a.waterY - segDrop * key.dropF
                            let waterY = max(steppedY, linearY - maxSag)
                            let hw = a.halfW + (b.halfW - a.halfW) * key.t
                            let distD = a.downstreamDist + segLen * key.t
                            stations.append(WaterStation(pos: evalCatmull(key.t), waterY: waterY, halfW: hw, downstreamDist: distD, slope: key.slope, tang: tang, fallIntensity: key.fall, boilIntensity: key.boil))
                        }
                        if isFinalLeg {
                            stations.append(WaterStation(pos: b.pos, waterY: b.waterY, halfW: b.halfW, downstreamDist: b.downstreamDist, slope: poolSlope, tang: tang, fallIntensity: 0.0, boilIntensity: 0.0))
                        }
                    } else {
                        // Irregular bouldery steep rapids / rocky chute (natural spacing between waterfalls!)
                        let endK = isFinalLeg ? 2 : 1
                        for k in 0...endK {
                            let t = Float(k) * 0.5
                            let waterY = a.waterY - segDrop * t
                            let hw = a.halfW + (b.halfW - a.halfW) * t
                            let distD = a.downstreamDist + segLen * t
                            stations.append(WaterStation(pos: evalCatmull(t), waterY: waterY, halfW: hw, downstreamDist: distD, slope: segSlope, tang: tang, fallIntensity: 0.0, boilIntensity: 0.0))
                        }
                    }
                } else if segSlope >= 0.040 {
                    // Moderate rocky riffle: 2 sub-steps
                    let endK = isFinalLeg ? 2 : 1
                    for k in 0...endK {
                        let t = Float(k) * 0.5
                        let waterY = a.waterY - segDrop * t
                        let hw = a.halfW + (b.halfW - a.halfW) * t
                        let distD = a.downstreamDist + segLen * t
                        stations.append(WaterStation(pos: evalCatmull(t), waterY: waterY, halfW: hw, downstreamDist: distD, slope: segSlope, tang: tang, fallIntensity: 0.0, boilIntensity: 0.0))
                    }
                } else {
                    // Gentle valley glide or under-bridge reach: 1 step per leg (saves vertices on 3h rides!)
                    stations.append(WaterStation(pos: a.pos, waterY: a.waterY, halfW: a.halfW, downstreamDist: a.downstreamDist, slope: segSlope, tang: tang, fallIntensity: 0.0, boilIntensity: 0.0))
                    if isFinalLeg {
                        stations.append(WaterStation(pos: b.pos, waterY: b.waterY, halfW: b.halfW, downstreamDist: b.downstreamDist, slope: segSlope, tang: tang, fallIntensity: 0.0, boilIntensity: 0.0))
                    }
                }
            }
            guard stations.count >= 2 else { continue }

            let baseVertex = UInt32(vertices.count)
            let chunkIndexStart = indices.count
            let vertsPerRing = lateralU.count
            var prevRingMinY: Float = .greatestFiniteMagnitude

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
                // Preserve crisp contrast between steep waterfall drop faces (st.slope high) and calmer plunge pools (st.slope low)!
                let dropSlope = (st.fallIntensity > 0.5) ? max(st.slope, geomSlope) : (st.slope * 0.72 + geomSlope * 0.28)
                let constrictBoost = clamp((3.2 - st.halfW) * 0.08, 0.0, 0.22)
                let energy = clamp(dropSlope * 2.8 + max(st.fallIntensity, st.boilIntensity * 0.65) * 0.34 + constrictBoost + 0.14, 0.14, 1.0)

                let bankTuck: Float = i == 0 ? 0.55 : 2.15
                let w = st.halfW + bankTuck
                // Scale uv.x so |uv.x| == 1.0 right at the visible carved shoreline (offset == ±halfW)
                let uvScale = w / max(0.25, st.halfW)

                // True downhill-pitched surface normal: up to ~57 deg on active waterfall drops (normal.y >= 0.54 > 0.50!),
                // with min 0.03 so normalize(baseN.xz) always provides the exact horizontal flow direction to the shader!
                let tiltSlope = clamp(dropSlope * 1.15, 0.03, 1.55)
                let surfNorm = simd_normalize(SIMD3<Float>(tang.x * tiltSlope, 1.0, tang.y * tiltSlope))
                let extra = SIMD4<Float>(waterMat, energy, st.halfW, 0.0)
                // Orthogonal shader channels: r = waterfall sheet, g = hydraulic plunge boil, a = summary cascade mask
                let vColor = SIMD4<Float>(st.fallIntensity, st.boilIntensity, 0.0, max(st.fallIntensity, st.boilIntensity * 0.5))

                var curRingMinY: Float = .greatestFiniteMagnitude
                let gapPrev2D = i > 0 ? simd_length(st.pos - stations[i - 1].pos) : simd_length(stations[min(stations.count - 1, i + 1)].pos - st.pos)
                let gapNext2D = i < stations.count - 1 ? simd_length(stations[i + 1].pos - st.pos) : gapPrev2D
                let safeSkewCap = min(0.36 * max(0.0, min(gapPrev2D, gapNext2D)), min(0.80, st.halfW * 0.35))
                let diagSkew = (hash21(Float(cIdx) * 19.1 + Float(i) * 7.3, 3.7) - 0.5) * 2.0 * safeSkewCap
                for u in lateralU {
                    // Diagonal rock-strata skew + organic horseshoe spillway bend across waterfall lips!
                    let lipBend: Float = (st.fallIntensity > 0.25 || st.boilIntensity > 0.25)
                        ? (u * diagSkew + ((1.0 - u * u) * 0.30 + sin(u * 2.4 + Float(cIdx) * 1.9 + Float(i) * 0.7) * 0.14) * safeSkewCap * 0.55)
                        : 0.0
                    let p2 = st.pos + across * (u * w) + tang * lipBend
                    let centerProfile = 1.0 - u * u
                    let steepBoost = smoothstep(0.05, 0.25, dropSlope)
                    let pillowY = centerProfile * steepBoost * 0.04
                    var yVal = st.waterY + pillowY
                    if i > 0 {
                        // Clamp every vertex strictly below previous ring's minimum Y so every triangle & diagonal slopes downhill
                        yVal = min(yVal, prevRingMinY - 0.002)
                    }
                    curRingMinY = min(curRingMinY, yVal)
                    let vPos = SIMD3<Float>(p2.x, yVal, p2.y)
                    vertices.append(RideVertex(position: vPos, normal: surfNorm, color: vColor, uv: SIMD2<Float>(u * uvScale, st.downstreamDist), extra: extra))
                }
                prevRingMinY = curRingMinY
            }

            for i in 0..<(stations.count - 1) {
                let r0 = baseVertex + UInt32(i * vertsPerRing)
                let r1 = baseVertex + UInt32((i + 1) * vertsPerRing)
                for sIdx in 0..<UInt32(vertsPerRing - 1) {
                    indices.append(r0 + sIdx); indices.append(r0 + sIdx + 1); indices.append(r1 + sIdx + 1)
                    indices.append(r0 + sIdx); indices.append(r1 + sIdx + 1); indices.append(r1 + sIdx)
                }
            }

            let centerD = cIdx < bridgeCrossings.count ? bridgeCrossings[cIdx].courseDist : 0
            let chunkMinD = max(0, centerD - 150.0)
            let chunkMaxD = centerD + 150.0
            let obsSlice = collectStreamObstacles(chainNodes: chain, minD: chunkMinD, maxD: chunkMaxD)
            chunks.append(WaterMeshChunk(
                minDist: chunkMinD,
                maxDist: chunkMaxD,
                indexStart: chunkIndexStart,
                indexCount: indices.count - chunkIndexStart,
                obstacleStart: obsSlice.start,
                obstacleCount: obsSlice.count
            ))
        }

        // 2. Indexed mirror-calm turquoise glacial tarns (36 spokes x 4 rings with ring at visible beach 0.877!)
        let tarnColor = SIMD4<Float>(0.09, 0.38, 0.52, 1.0)
        let spokes = 36
        let ringFracs: [Float] = [0.32, 0.64, 0.877, 1.0]

        for tarn in tarns {
            let minRad = min(tarn.radiusAlong, tarn.radiusAcross)
            let lakeExtra = SIMD4<Float>(waterMat, 0.04, minRad, 1.0)
            let centerIdx = UInt32(vertices.count)
            let chunkIndexStart = indices.count
            vertices.append(RideVertex(position: SIMD3<Float>(tarn.center.x, tarn.waterY, tarn.center.y), normal: up, color: tarnColor, uv: SIMD2<Float>(0, 0), extra: lakeExtra))

            // Emit shared vertices per ring (spokes vertices per ring)
            for rFrac in ringFracs {
                for s in 0..<spokes {
                    let ang = Float(s) / Float(spokes) * (.pi * 2.0)
                    let shoreScale = Self.tarnShoreScale(tarn: tarn, angle: ang)
                    // Extend 1.14x under carved cove banks; scale uv.x by 1.14 so uv.x == 1.0 right at the visible beach!
                    let scaleR = rFrac * 1.14 * shoreScale
                    let p2 = tarn.center
                        + tarn.forward * (cos(ang) * tarn.radiusAlong * scaleR)
                        + tarn.right * (sin(ang) * tarn.radiusAcross * scaleR)
                    vertices.append(RideVertex(
                        position: SIMD3<Float>(p2.x, tarn.waterY, p2.y),
                        normal: up,
                        color: tarnColor,
                        uv: SIMD2<Float>(rFrac * 1.14, ang * 8.0),
                        extra: lakeExtra
                    ))
                }
            }

            let ring0Base = centerIdx + 1
            for s in 0..<spokes {
                let sNext = (s + 1) % spokes
                indices.append(centerIdx)
                indices.append(ring0Base + UInt32(s))
                indices.append(ring0Base + UInt32(sNext))

                for rIdx in 0..<(ringFracs.count - 1) {
                    let b0 = ring0Base + UInt32(rIdx * spokes)
                    let b1 = ring0Base + UInt32((rIdx + 1) * spokes)
                    let a0 = b0 + UInt32(s)
                    let a1 = b0 + UInt32(sNext)
                    let c0 = b1 + UInt32(s)
                    let c1 = b1 + UInt32(sNext)
                    indices.append(a0); indices.append(c0); indices.append(c1)
                    indices.append(a0); indices.append(c1); indices.append(a1)
                }
            }

            let margin = tarn.radiusAlong * 1.45 + 15.0
            chunks.append(WaterMeshChunk(
                minDist: max(0, tarn.courseDist - margin),
                maxDist: tarn.courseDist + margin,
                indexStart: chunkIndexStart,
                indexCount: indices.count - chunkIndexStart
            ))
        }

        chunks.sort { $0.minDist < $1.minDist }
        return IndexedWaterMesh(vertices: vertices, indices: indices, chunks: chunks, obstacles: obstacles)
    }

    /// Populates weathered 3D alpine granite river boulders along irregular stream banks, protruding mid-stream
    /// in rocky cascades (outside stone bridge arches), and framing glacial tarn coves.
    public func populateRiverBoulders(course: Course, into boulders: inout [NatureInstance]) {
        let totalDist = Float(course.totalDistance)
        guard totalDist > 10 else { return }

        // 1. Stream bank & protruding mid-stream cascade boulders
        for (cIdx, chain) in streamChains.enumerated() {
            guard chain.count >= 3 else { continue }
            let crossing = cIdx < bridgeCrossings.count ? bridgeCrossings[cIdx] : nil
            let baseCourseD = crossing?.courseDist ?? 0
            let roadS = course.sample(atDistance: Double(clamp(baseCourseD, 0, totalDist)))
            let roadCenter2 = SIMD2<Float>(roadS.position.x, roadS.position.z)
            let fwd2 = simd_normalize(SIMD2<Float>(roadS.tangent.x, roadS.tangent.z))

            for i in 1..<(chain.count - 1) {
                let node = chain[i]
                let prev = chain[i - 1].pos
                let next = chain[i + 1].pos
                let tang = simd_length_squared(next - prev) > 1e-6 ? simd_normalize(next - prev) : SIMD2<Float>(1, 0)
                let across = SIMD2<Float>(-tang.y, tang.x)

                // Keep road corridor & stone bridge piers completely clear of boulders
                let relRoad = node.pos - roadCenter2
                let projD = clamp(baseCourseD + simd_dot(relRoad, fwd2), 0, totalDist)
                let localS = course.sample(atDistance: Double(projD))
                let localLat = abs(simd_dot(node.pos - SIMD2<Float>(localS.position.x, localS.position.z), SIMD2<Float>(localS.right.x, localS.right.z)))
                let onBridge = bridgeCrossing(at: projD, extraMargin: 1.5) != nil
                if localLat < 6.8 || (onBridge && localLat < 7.8) { continue }

                // Bank boulders on both sides (irregular clusters breaking up the waterline!)
                for sideIdx in 0..<2 {
                    let bSide: Float = sideIdx == 0 ? -1.0 : 1.0
                    let hSpawn = hash21(Float(cIdx) * 17.3 + Float(i) * 3.7, bSide * 11.9)
                    if hSpawn < 0.34 { continue }

                    let hLat = hash21(Float(cIdx) * 7.1 + Float(i) * 5.3, bSide * 23.1)
                    let hScale = hash21(Float(cIdx) * 13.3 + Float(i) * 9.7, bSide * 31.7)
                    let hYaw = hash21(Float(cIdx) * 29.1 + Float(i) * 4.1, bSide * 41.3)

                    let offset = node.halfW * (0.78 + hLat * 0.56)
                    let bPos2 = node.pos + across * (bSide * offset)
                    let scale = 0.55 + hScale * 1.15
                    let hueShift = (hScale - 0.5) * 1.6
                    let boulderRadius = 1.21 * scale * (1.0 + abs(hueShift) * 0.24)
                    let bLat = abs(simd_dot(bPos2 - SIMD2<Float>(localS.position.x, localS.position.z), SIMD2<Float>(localS.right.x, localS.right.z)))
                    if bLat < (onBridge ? 6.2 : 5.2) + boulderRadius { continue }

                    let yPos = node.waterY - 0.18 + hLat * 0.28
                    boulders.append(NatureInstance(
                        position: SIMD3<Float>(bPos2.x, yPos, bPos2.y),
                        scale: scale,
                        yaw: hYaw * .pi * 2.0,
                        hueShift: hueShift,
                        swayPhase: hLat * 6.28318,
                        courseDistance: projD
                    ))
                }

                // Protruding mid-stream boulders & waterfall-lip granite weir boulders on steep step-pool cascades!
                if node.slope > 0.045 && node.halfW >= 1.55 && localLat > 9.0 {
                    let hMid = hash21(Float(cIdx) * 41.7 + Float(i) * 6.9, 13.3)
                    if hMid > 0.36 {
                        let hU = (hash21(Float(cIdx) * 19.1 + Float(i) * 8.3, 5.7) - 0.5) * 1.10
                        let midPos2 = node.pos + across * (hU * node.halfW)
                        let scale = 0.50 + hash21(Float(cIdx) * 23.9 + Float(i) * 2.3, 47.1) * 0.80
                        let hueShift = hU * 1.2
                        let boulderRadius = 1.21 * scale * (1.0 + abs(hueShift) * 0.24)
                        let midLat = abs(simd_dot(midPos2 - SIMD2<Float>(localS.position.x, localS.position.z), SIMD2<Float>(localS.right.x, localS.right.z)))
                        if midLat >= 5.6 + boulderRadius {
                            boulders.append(NatureInstance(
                                position: SIMD3<Float>(midPos2.x, node.waterY - 0.22 * scale, midPos2.y),
                                scale: scale,
                                yaw: hMid * .pi * 2.0,
                                hueShift: hueShift,
                                swayPhase: 1.0, // > 0.5 hints extra splash wetness in boulder shader
                                courseDistance: projD
                            ))
                        }
                    }
                    // On steep waterfall crests (matching buildIndexedWaterMesh outgoing-leg threshold & irregular type hash),
                    // frame the spillway lip with a rocky weir shoulder boulder so falling water visibly dams behind rocks!
                    let outDrop = node.waterY - chain[i + 1].waterY
                    let outSlope = outDrop / max(0.5, chain[i + 1].downstreamDist - node.downstreamDist)
                    let hWeirType = hash21(Float(cIdx) * 23.1 + Float(i) * 9.7, 17.3)
                    if outSlope >= 0.065 && outDrop >= 0.34 && hWeirType < 0.62 {
                        let hWeir = hash21(Float(cIdx) * 53.3 + Float(i) * 11.1, 27.9)
                        if hWeir > 0.42 {
                            let hWeirShift = hash21(Float(cIdx) * 7.1 + Float(i) * 13.9, 31.1)
                            let lipT: Float = (hWeirShift < 0.34) ? 0.0 : (0.10 + (hWeirShift - 0.34) * 0.40)
                            let lipPos2 = node.pos + (chain[i + 1].pos - node.pos) * lipT
                            let lipWaterY = node.waterY - outDrop * (lipT * 0.22)
                            let wSide: Float = (hWeir > 0.71) ? 1.0 : -1.0
                            let wOff = node.halfW * (0.38 + (hWeir - 0.42) * 0.72)
                            let weirPos2 = lipPos2 + across * (wSide * wOff)
                            let scale = 0.54 + hash21(Float(cIdx) * 31.1 + Float(i) * 4.7, 61.3) * 0.72
                            let hueShift = (hWeir - 0.7) * 1.4
                            let boulderRadius = 1.21 * scale * (1.0 + abs(hueShift) * 0.24)
                            let weirLat = abs(simd_dot(weirPos2 - SIMD2<Float>(localS.position.x, localS.position.z), SIMD2<Float>(localS.right.x, localS.right.z)))
                            if weirLat >= 5.6 + boulderRadius {
                                boulders.append(NatureInstance(
                                    position: SIMD3<Float>(weirPos2.x, lipWaterY - 0.24 * scale, weirPos2.y),
                                    scale: scale,
                                    yaw: hWeir * .pi * 2.0,
                                    hueShift: hueShift,
                                    swayPhase: 1.0,
                                    courseDistance: projD
                                ))
                            }
                        }
                    }
                }
            }
        }

        // 2. Glacial tarn shoreline granite boulders & semi-submerged cove rocks
        for (tIdx, tarn) in tarns.enumerated() {
            let count = 22
            for k in 0..<count {
                let hSkip = hash21(Float(tIdx) * 11.7 + Float(k) * 5.1, 7.3)
                if hSkip < 0.30 { continue }
                let ang = (Float(k) / Float(count)) * .pi * 2.0 + (hSkip - 0.5) * 0.25
                let shoreScale = Self.tarnShoreScale(tarn: tarn, angle: ang)
                let radialJitter: Float = 0.94 + hash21(Float(tIdx) * 3.7 + Float(k) * 8.9, 19.1) * 0.16
                let rEff = shoreScale * radialJitter
                let p2 = tarn.center
                    + tarn.forward * (cos(ang) * tarn.radiusAlong * rEff)
                    + tarn.right * (sin(ang) * tarn.radiusAcross * rEff)

                let projD = clamp(tarn.courseDist + cos(ang) * tarn.radiusAlong * rEff, 0, totalDist)
                let s = course.sample(atDistance: Double(projD))
                let hScale = hash21(Float(tIdx) * 19.3 + Float(k) * 3.1, 41.7)
                let scale = 0.58 + hScale * 1.25
                let hueShift = (hScale - 0.5) * 1.6
                let boulderRadius = 1.21 * scale * (1.0 + abs(hueShift) * 0.24)
                let lat = abs(simd_dot(p2 - SIMD2<Float>(s.position.x, s.position.z), SIMD2<Float>(s.right.x, s.right.z)))
                if lat < 5.2 + boulderRadius { continue }

                let yOff: Float = radialJitter < 1.0 ? (-0.20 * scale) : (0.04 + (radialJitter - 1.0) * 1.2)
                boulders.append(NatureInstance(
                    position: SIMD3<Float>(p2.x, tarn.waterY + yOff, p2.y),
                    scale: scale,
                    yaw: hSkip * .pi * 2.0,
                    hueShift: hueShift,
                    swayPhase: radialJitter < 1.0 ? 1.0 : 0.0,
                    courseDistance: projD
                ))
            }
        }

        boulders.sort { $0.params.w < $1.params.w }
    }

    /// Exports glacial meltwater stream chains (strictly downhill) for water-centric wildlife placement.
    public func extractWildlifeWaterChannels(course: Course) -> [WildlifeWaterChannel] {
        let totalDist = Float(course.totalDistance)
        guard totalDist > 10 else { return [] }
        var channels: [WildlifeWaterChannel] = []
        channels.reserveCapacity(streamChains.count)

        for (cIdx, chain) in streamChains.enumerated() where chain.count >= 3 {
            guard cIdx < bridgeCrossings.count else { continue }
            let crossing = bridgeCrossings[cIdx]
            let s0 = course.sample(atDistance: Double(crossing.courseDist))
            let roadCenter2 = SIMD2<Float>(s0.position.x, s0.position.z)
            let fwd2 = simd_normalize(SIMD2<Float>(s0.tangent.x, s0.tangent.z))

            let nodes = chain.map { n -> WildlifeWaterNode in
                let projD = clamp(crossing.courseDist + simd_dot(n.pos - roadCenter2, fwd2), 0, totalDist)
                return WildlifeWaterNode(
                    position: n.pos,
                    waterY: n.waterY,
                    bedY: n.waterY - 1.35,
                    halfWidth: n.halfW,
                    slope: n.slope,
                    courseDistance: projD
                )
            }
            channels.append(WildlifeWaterChannel(nodes: nodes, isMainRiver: false))
        }
        return channels
    }
}

// MARK: - Alpine High World Mesh & Foliage Builder

public enum AlpineHighMeshBuilder {

    public static func buildCourseData(course: Course) -> NatureCourseData {
        let terrain = AlpineHighTerrain.generate(for: course)

        var worldVerts: [RideVertex] = []
        worldVerts.reserveCapacity(course.samples.count * 24)

        let samples = course.samples
        let roadMesh = buildAlpineRoad(samples: samples, terrain: terrain)
        let terrainMesh = buildSmoothAlpineTerrain(course: course, terrain: terrain)
        buildUnderBridgeCreekBeds(course: course, terrain: terrain, into: &worldVerts)
        buildStoneArchBridges(course: course, terrain: terrain, into: &worldVerts)
        buildAlpineGates(gates: course.gates, into: &worldVerts)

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

        populateAlpineInstances(
            course: course,
            terrain: terrain,
            conifers: &conifers,
            broadleaves: &broadleaves,
            birches: &birches,
            ferns: &ferns,
            grass: &grass,
            shrubs: &shrubs,
            groundCover: &groundCover
        )
        terrain.populateRiverBoulders(course: course, into: &boulders)
        let waterMesh = terrain.buildIndexedWaterMesh(boulders: boulders)

        NatureMeshBuilder.populateWildflowerAndLupinePatches(
            course: course,
            isAlpine: true,
            evaluate: { s, side, lat in
                let dir = alpineTerrainLateralDir(sampleRight: s.right, lat: lat)
                let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: dir)
                let ptUp = terrain.evaluate(sample: s, side: side, lateralDist: lat + 1.8, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: lat + 1.8))
                let slope = abs(ptUp.position.y - pt.position.y) / 1.8
                let nearBridge = terrain.bridgeCrossing(at: Float(s.distance), extraMargin: 2.5) != nil
                return (pt.position, pt.relH, pt.isUnderwater || pt.wetness > 0.34, slope, nearBridge)
            },
            lupines: &lupines,
            wildflowers: &wildflowers
        )

        // Bonus scenic lupine & alpine wildflower drifts framing the sunny banks of every glacial tarn!
        for (tIdx, tarn) in terrain.tarns.enumerated() {
            let tarnRoadSample = course.sample(atDistance: Double(tarn.courseDist))
            let tarnCenterLat = abs(simd_dot(tarn.center - SIMD2<Float>(tarnRoadSample.position.x, tarnRoadSample.position.z), tarn.right))
            for k in 0..<24 {
                let fk = Float(k)
                let ang = fk / 24.0 * .pi * 2.0 + Float(tIdx) * 0.7
                let dOff = Double(cos(ang) * (tarn.radiusAlong * 0.95 + 4.5))
                let latOff = tarnCenterLat + sin(ang) * (tarn.radiusAcross + 2.8 + hash21(fk * 3.1, Float(tIdx)) * 3.8)
                guard latOff >= 5.6 else { continue }
                let sampleDist = max(4.0, min(course.totalDistance - 4.0, Double(tarn.courseDist) + dOff))
                let s = course.sample(atDistance: sampleDist)
                let dir = alpineTerrainLateralDir(sampleRight: s.right, lat: latOff)
                let pt = terrain.evaluate(sample: s, side: tarn.side, lateralDist: latOff, lateralDir: dir)
                if pt.isUnderwater || pt.wetness > 0.30 || pt.relH > 18.0 { continue }
                let h = hash21(fk * 5.7, Float(tIdx) * 13.1)
                let inst = NatureInstance(
                    position: pt.position + SIMD3<Float>(0, -0.05, 0),
                    scale: 0.90 + h * 0.45,
                    yaw: hash21(fk * 9.3, 4.1) * .pi * 2.0,
                    hueShift: (h - 0.5) * 1.4,
                    swayPhase: h * 6.28318,
                    courseDistance: Float(sampleDist)
                )
                if k % 3 != 2 {
                    lupines.append(inst)
                } else {
                    wildflowers.append(inst)
                }
            }
        }
        lupines.sort { $0.params.w < $1.params.w }
        wildflowers.sort { $0.params.w < $1.params.w }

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
                let dir = alpineTerrainLateralDir(sampleRight: s.right, lat: lat)
                let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: dir)
                let ptUp = terrain.evaluate(sample: s, side: side, lateralDist: lat + 2.5, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: lat + 2.5))
                let slope = abs(ptUp.position.y - pt.position.y) / 2.5
                return (pt.position, pt.relH, pt.isUnderwater || pt.wetness > 0.34, slope, pt.waterDepth)
            },
            evaluateWorldPoint: { s, worldXZ in
                let delta = SIMD3<Float>(worldXZ.x - s.position.x, 0, worldXZ.y - s.position.z)
                let dist = simd_length(delta)
                let side: Float = simd_dot(delta, s.right) >= 0 ? 1.0 : -1.0
                let unitOut = dist > 1e-4 ? (delta / dist) : (s.right * side)
                let latDir = unitOut * side
                let pt = terrain.evaluate(sample: s, side: side, lateralDist: dist, lateralDir: latDir)
                let ptOut = terrain.evaluate(sample: s, side: side, lateralDist: dist + 2.0, lateralDir: latDir)
                let perpDelta = delta + SIMD3<Float>(-unitOut.z, 0, unitOut.x) * 2.0
                let perpDist = simd_length(perpDelta)
                let perpDir = (perpDist > 1e-4 ? (perpDelta / perpDist) : unitOut) * side
                let ptPerp = terrain.evaluate(sample: s, side: side, lateralDist: perpDist, lateralDir: perpDir)
                let slope = hypot(ptOut.position.y - pt.position.y, ptPerp.position.y - pt.position.y) / 2.0
                return (pt.position, pt.relH, pt.isUnderwater || pt.wetness > 0.34, slope, pt.waterDepth)
            },
            bridgeCrossings: terrain.bridgeCrossings,
            tarns: terrain.tarns,
            hasRoadsidePosts: false,
            perchSites: perchSites,
            waterChannels: terrain.extractWildlifeWaterChannels(course: course),
            obstacleFootprints: obstacleFootprints,
            treeFootprints: treeFootprints
        )
        let wildlife = WildlifeSystem.populate(course: course, query: wildlifeQuery, terrainMesh: terrainMesh)

        return NatureCourseData(
            worldVertices: worldVerts,
            terrainMesh: terrainMesh,
            roadMesh: roadMesh,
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

    // MARK: - Indexed Crowned Mountain-Pass Road (Compact Memory, Seamless Shoulders & Bridge Decks)

    static func buildAlpineRoad(
        samples: [CourseSample],
        terrain: AlpineHighTerrain
    ) -> IndexedTerrainMesh {
        let ringCount = samples.count
        guard ringCount >= 2 else { return .empty }

        let halfRoad: Float = 4.35
        let shoulderOuter: Float = 5.35
        // Realistic ~1.3% parabolic drainage crown: 0.0m at centerline (tires & planted shoe flush),
        // curving smoothly to -0.055m at outer tarmac edge (stays cleanly above bridge parapet base -0.08m).
        // 4 crowned deck strips ([-1, -0.5, 0, 0.5, 1]) + 2 shared-edge shoulder strips = 7 vertices/ring (~14.4 MB verts + ~3.7 MB indices for 3h).
        let crownHeight: Float = 0.055
        let vertsPerRing = 7 // 0: shoulderL, 1: -1.0, 2: -0.5, 3: 0.0, 4: +0.5, 5: +1.0, 6: shoulderR
        let deckU: [Float] = [-1.0, -0.5, 0.0, 0.5, 1.0]
        let roadMat = RideMaterialID.road.rawValue
        let shoulderDrop = SIMD3<Float>(0, -0.28, 0)

        var vertices: [RideVertex] = []
        vertices.reserveCapacity(ringCount * vertsPerRing)
        var ringDistances: [Float] = []
        ringDistances.reserveCapacity(ringCount)

        for i in 0..<ringCount {
            let s = samples[i]
            let dist = Float(s.distance)
            let p = Float(s.powerFraction)
            let zone = SIMD4<Float>(s.zone.rgb, 1.0)
            // Per-sample bridge flag allows smooth transition at bridge abutments without abrupt mid-segment cuts
            let bridgeFlag: Float = terrain.bridgeCrossing(at: dist, extraMargin: 0.4) != nil ? 1.0 : 0.0
            let deckExtra = SIMD4<Float>(roadMat, 0.0, p, bridgeFlag)
            let shoulderExtra = SIMD4<Float>(roadMat, -0.28, p, 0.0)
            ringDistances.append(dist)

            // 0: Left outer gravel shoulder
            let posSL = s.position - s.right * shoulderOuter + shoulderDrop
            let normSL = simd_normalize(s.up - s.right * 0.24)
            vertices.append(RideVertex(position: posSL, normal: normSL, color: zone, uv: SIMD2<Float>(-1.32, dist), extra: shoulderExtra))

            // 1..5: Crowned asphalt deck vertices (sharing edges 1 and 5 seamlessly with the shoulders!)
            for u in deckU {
                let yOff = -crownHeight * u * u
                let pos = s.position + s.right * (u * halfRoad) + s.up * yOff
                let slope = (2.0 * crownHeight * u) / halfRoad
                let norm = simd_normalize(s.up + s.right * slope)
                vertices.append(RideVertex(position: pos, normal: norm, color: zone, uv: SIMD2<Float>(u, dist), extra: deckExtra))
            }

            // 6: Right outer gravel shoulder
            let posSR = s.position + s.right * shoulderOuter + shoulderDrop
            let normSR = simd_normalize(s.up + s.right * 0.24)
            vertices.append(RideVertex(position: posSR, normal: normSR, color: zone, uv: SIMD2<Float>(1.32, dist), extra: shoulderExtra))
        }

        // Fixed 36 indices per ring strip (4 deck quads + 2 shoulder quads = 6 quads * 6 indices)
        // On bridge segments, shoulder quads collapse to degenerate triangles so strip stride stays constant for O(log N) windowing!
        let indicesPerRingStrip = 36
        var indices: [UInt32] = []
        indices.reserveCapacity((ringCount - 1) * indicesPerRingStrip)

        for i in 0..<(ringCount - 1) {
            let midD = 0.5 * (ringDistances[i] + ringDistances[i + 1])
            let onBridge = terrain.bridgeCrossing(at: midD, extraMargin: 0.4) != nil
            let r0 = UInt32(i * vertsPerRing)
            let r1 = UInt32((i + 1) * vertsPerRing)

            // 4 crowned asphalt deck quads (local vertex indices 1->2, 2->3, 3->4, 4->5)
            for sIdx: UInt32 in 1...4 {
                let a0 = r0 + sIdx
                let a1 = r0 + sIdx + 1
                let b0 = r1 + sIdx
                let b1 = r1 + sIdx + 1
                indices.append(a0); indices.append(a1); indices.append(b1)
                indices.append(a0); indices.append(b1); indices.append(b0)
            }

            // 2 roadside gravel shoulder quads (0->1 left, 5->6 right) omitted cleanly on bridge decks
            if !onBridge {
                let aSL = r0 + 0, aL = r0 + 1, bL = r1 + 1, bSL = r1 + 0
                indices.append(aSL); indices.append(aL); indices.append(bL)
                indices.append(aSL); indices.append(bL); indices.append(bSL)

                let aR = r0 + 5, aSR = r0 + 6, bSR = r1 + 6, bR = r1 + 5
                indices.append(aR); indices.append(aSR); indices.append(bSR)
                indices.append(aR); indices.append(bSR); indices.append(bR)
            } else {
                // Degenerate zero-area placeholders preserve fixed indicesPerRingStrip stride
                let deg = r0 + 1
                for _ in 0..<12 {
                    indices.append(deg)
                }
            }
        }

        return IndexedTerrainMesh(
            vertices: vertices,
            indices: indices,
            ringDistances: ringDistances,
            indicesPerRingStrip: indicesPerRingStrip,
            bandCount: vertsPerRing
        )
    }

    // MARK: - High-Resolution Indexed Smooth Alpine Terrain (Near-Field & Distant Peak Detail)

    static func buildSmoothAlpineTerrain(
        course: Course,
        terrain: AlpineHighTerrain
    ) -> IndexedTerrainMesh {
        let totalDist = course.totalDistance
        guard course.samples.count >= 2, totalDist > 1.0 else { return .empty }

        // Uniform physical distance resampling: 2.6m longitudinal rings up to ~15.6 km, scaling smoothly
        // on multi-hour rides to cap total rings (~6,000–6,400) and keep GPU buffers under ~75 MB total.
        let baseSpacing: Double = Double(terrain.longitudinalSpacing)
        // Tighten near stone-arch bridges only when base spacing is fine enough and within ring budget
        let bridgeSpacing: Double = max(1.8, baseSpacing * 0.65)
        let bridgeMargin: Float = 16.0
        var ringSamples: [CourseSample] = []
        ringSamples.reserveCapacity(min(6800, Int(totalDist / baseSpacing) + 256))

        var d: Double = 0.0
        while d < totalDist {
            let s = course.sample(atDistance: d)
            ringSamples.append(s)
            let canRefineBridge = ringSamples.count < 6400 && baseSpacing < 6.0
            let nearBridge = canRefineBridge && terrain.bridgeCrossing(at: Float(d), extraMargin: bridgeMargin) != nil
            d += nearBridge ? bridgeSpacing : baseSpacing
        }
        if let last = course.samples.last, (ringSamples.last?.distance ?? -1) < last.distance - 0.1 {
            ringSamples.append(last)
        }
        guard ringSamples.count >= 2 else { return .empty }

        // 58 high-resolution lateral bands from road verge (4.9m) up to 226m alpine peaks:
        // - Near field (4.9..23.8m): 0.7..2.0m spacing for tactile meadow undulations & banks
        // - Mid field (26..74m): 2.2..4.7m spacing for streams, tarn shores & hillside outcrops
        // - Distant peaks (79..226m): ~5.2m spacing all the way to the summit skyline
        let offsets: [Float] = [
            4.9, 5.6, 6.4, 7.3, 8.3, 9.4, 10.6, 11.9, 13.3, 14.8,
            16.4, 18.1, 19.9, 21.8, 23.8, 26.0, 28.3, 30.8, 33.4, 36.2,
            39.1, 42.2, 45.5, 49.0, 52.7, 56.6, 60.7, 65.0, 69.5, 74.2,
            79.0, 84.0, 89.0, 94.0, 99.0, 104.5, 110.0, 115.5, 121.0, 126.5,
            132.0, 137.5, 143.0, 148.5, 154.0, 159.5, 165.0, 170.5, 176.0, 181.5,
            187.0, 192.5, 198.0, 203.5, 209.0, 214.5, 220.0, 226.0
        ]

        return IndexedTerrainMesh.build(ringSamples: ringSamples, offsets: offsets) { s, side, lat in
            let effRight = alpineTerrainLateralDir(sampleRight: s.right, lat: lat)
            let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
            return (
                position: pt.position,
                relH: pt.relH,
                hydro: SIMD4<Float>(pt.wetness, pt.gullyConcavity, pt.sediment, pt.ridgeExposure)
            )
        }
    }

    // MARK: - Under-Bridge Rocky Creek Bed Floor (Continuous Gorge Floor Beneath Every Stone Arch)

    private static func buildUnderBridgeCreekBeds(
        course: Course,
        terrain: AlpineHighTerrain,
        into out: inout [RideVertex]
    ) {
        let totalDist = Float(course.totalDistance)
        let latGrid: [Float] = [-5.4, -3.6, -1.8, 0.0, 1.8, 3.6, 5.4]
        let longSteps = 12

        for crossing in terrain.bridgeCrossings {
            let dStart = max(0, crossing.courseDist - crossing.halfSpan + 1.0)
            let dEnd = min(totalDist, crossing.courseDist + crossing.halfSpan - 1.0)
            guard dEnd > dStart + 1.0 else { continue }

            let rCount = longSteps + 1
            let cCount = latGrid.count
            var pts = [SIMD3<Float>](repeating: .zero, count: rCount * cCount)
            var relHs = [Float](repeating: 0, count: rCount * cCount)
            var hydros = [SIMD4<Float>](repeating: .zero, count: rCount * cCount)
            var dists = [Float](repeating: 0, count: rCount)

            for r in 0..<rCount {
                let frac = Float(r) / Float(longSteps)
                let d = dStart + (dEnd - dStart) * frac
                dists[r] = d
                let s = course.sample(atDistance: Double(d))
                for c in 0..<cCount {
                    let signedLat = latGrid[c]
                    let side: Float = signedLat >= 0 ? 1.0 : -1.0
                    let pt = terrain.evaluate(
                        sample: s,
                        side: side,
                        lateralDist: abs(signedLat),
                        lateralDir: s.right,
                        allowUnderBridge: true
                    )
                    // Keep the under-bridge gorge floor cleanly below the bridge deck & arch vault
                    let clampedY = min(pt.position.y, s.position.y - 1.2)
                    pts[r * cCount + c] = SIMD3<Float>(pt.position.x, clampedY, pt.position.z)
                    relHs[r * cCount + c] = clampedY - s.position.y
                    hydros[r * cCount + c] = SIMD4<Float>(max(pt.wetness, 0.55), max(pt.gullyConcavity, 0.70), max(pt.sediment, 0.75), 0.1)
                }
            }

            let up = SIMD3<Float>(0, 1, 0)
            for r in 0..<(rCount - 1) {
                for c in 0..<(cCount - 1) {
                    let i00 = r * cCount + c
                    let i01 = r * cCount + (c + 1)
                    let i10 = (r + 1) * cCount + c
                    let i11 = (r + 1) * cCount + (c + 1)

                    let v00 = RideVertex(position: pts[i00], normal: up, color: hydros[i00], uv: SIMD2<Float>(latGrid[c], dists[r]), extra: SIMD4<Float>(RideMaterialID.terrain.rawValue, relHs[i00], 0.5, 0))
                    let v01 = RideVertex(position: pts[i01], normal: up, color: hydros[i01], uv: SIMD2<Float>(latGrid[c + 1], dists[r]), extra: SIMD4<Float>(RideMaterialID.terrain.rawValue, relHs[i01], 0.5, 0))
                    let v10 = RideVertex(position: pts[i10], normal: up, color: hydros[i10], uv: SIMD2<Float>(latGrid[c], dists[r + 1]), extra: SIMD4<Float>(RideMaterialID.terrain.rawValue, relHs[i10], 0.5, 0))
                    let v11 = RideVertex(position: pts[i11], normal: up, color: hydros[i11], uv: SIMD2<Float>(latGrid[c + 1], dists[r + 1]), extra: SIMD4<Float>(RideMaterialID.terrain.rawValue, relHs[i11], 0.5, 0))

                    out.append(v00); out.append(v01); out.append(v11)
                    out.append(v00); out.append(v11); out.append(v10)
                }
            }
        }
    }

    // MARK: - European / Swiss Alpine Stone-Arch Bridges

    private static func buildStoneArchBridges(
        course: Course,
        terrain: AlpineHighTerrain,
        into out: inout [RideVertex]
    ) {
        let totalDist = Float(course.totalDistance)
        let bridgeMat = RideMaterialID.bridge.rawValue
        let stoneCol = SIMD4<Float>(0.62, 0.61, 0.58, 1.0)
        let copingCol = SIMD4<Float>(0.74, 0.73, 0.70, 1.0)
        let voussoirCol = SIMD4<Float>(0.68, 0.66, 0.62, 1.0)
        let up = SIMD3<Float>(0, 1, 0)

        for crossing in terrain.bridgeCrossings {
            let wingExtra: Float = 3.2
            let totalHalf = crossing.halfSpan + wingExtra
            let dStart = max(0, crossing.courseDist - totalHalf)
            let dEnd = min(totalDist, crossing.courseDist + totalHalf)
            guard dEnd > dStart + 4.0 else { continue }

            let steps = 26
            struct BridgeStation {
                let s: CourseSample
                let localD: Float
                let soffitRelY: Float
                let parapetH: Float
                let parapetInX: Float
                let parapetOutX: Float
                let isArch: Bool
            }

            var stations: [BridgeStation] = []
            stations.reserveCapacity(steps + 1)

            for i in 0...steps {
                let frac = Float(i) / Float(steps)
                let d = dStart + (dEnd - dStart) * frac
                let localD = d - crossing.courseDist
                let absD = abs(localD)
                let sample = course.sample(atDistance: Double(d))

                // Graceful segmental alpine stone arch spanning ±archHalfWidth, solid stone abutments beyond
                let isArch = absD < crossing.archHalfWidth
                let soffitRelY: Float
                if isArch {
                    let t = localD / crossing.archHalfWidth
                    soffitRelY = -4.25 + sqrt(max(0.0, 1.0 - t * t)) * 3.55
                } else {
                    soffitRelY = -7.0
                }

                // Low dressed-stone parapet wall across main span, tapering smoothly along flared wing-walls
                let wingT = smoothstep(crossing.halfSpan, totalHalf, absD)
                let parapetH: Float = 0.90 * (1.0 - wingT * 0.72)
                let flareOut: Float = wingT * 0.55
                let parapetInX: Float = 4.35 + flareOut
                let parapetOutX: Float = 4.92 + flareOut

                stations.append(BridgeStation(
                    s: sample,
                    localD: localD,
                    soffitRelY: soffitRelY,
                    parapetH: parapetH,
                    parapetInX: parapetInX,
                    parapetOutX: parapetOutX,
                    isArch: isArch
                ))
            }

            let wallExtra = SIMD4<Float>(bridgeMat, 0.0, 1.0, 0.0)
            let voussoirExtra = SIMD4<Float>(bridgeMat, 0.5, 1.0, 0.0)
            let copingExtra = SIMD4<Float>(bridgeMat, 1.0, 1.0, 0.0)

            for i in 0..<steps {
                let a = stations[i]
                let b = stations[i + 1]

                // 1. Twin Stone Parapet Walls + Overhanging Granite Coping Caps + Spandrel Walls
                for side: Float in [-1, 1] {
                    let aInBot  = a.s.position + a.s.right * (side * a.parapetInX)  + SIMD3<Float>(0, -0.08, 0)
                    let aInTop  = a.s.position + a.s.right * (side * a.parapetInX)  + SIMD3<Float>(0, a.parapetH, 0)
                    let aOutTop = a.s.position + a.s.right * (side * a.parapetOutX) + SIMD3<Float>(0, a.parapetH, 0)
                    let aOutBot = a.s.position + a.s.right * (side * a.parapetOutX) + SIMD3<Float>(0, a.soffitRelY, 0)

                    let bInBot  = b.s.position + b.s.right * (side * b.parapetInX)  + SIMD3<Float>(0, -0.08, 0)
                    let bInTop  = b.s.position + b.s.right * (side * b.parapetInX)  + SIMD3<Float>(0, b.parapetH, 0)
                    let bOutTop = b.s.position + b.s.right * (side * b.parapetOutX) + SIMD3<Float>(0, b.parapetH, 0)
                    let bOutBot = b.s.position + b.s.right * (side * b.parapetOutX) + SIMD3<Float>(0, b.soffitRelY, 0)

                    // Inner parapet face (facing cyclist on the road!)
                    let nIn = -a.s.right * side
                    addSmoothQuad(
                        aInBot, aInTop, bInTop, bInBot,
                        n0: nIn, n1: nIn, n2: nIn, n3: nIn,
                        c0: stoneCol, c1: stoneCol, c2: stoneCol, c3: stoneCol,
                        uv0: SIMD2<Float>(a.localD, 0.0), uv1: SIMD2<Float>(a.localD, a.parapetH),
                        uv2: SIMD2<Float>(b.localD, b.parapetH), uv3: SIMD2<Float>(b.localD, 0.0),
                        e0: wallExtra, e1: wallExtra,
                        into: &out
                    )

                    // Outer parapet + stone spandrel wall descending smoothly to the arch ring / creek bank!
                    let nOut = a.s.right * side
                    addSmoothQuad(
                        aOutTop, aOutBot, bOutBot, bOutTop,
                        n0: nOut, n1: nOut, n2: nOut, n3: nOut,
                        c0: stoneCol, c1: stoneCol, c2: stoneCol, c3: stoneCol,
                        uv0: SIMD2<Float>(a.localD, a.parapetH), uv1: SIMD2<Float>(a.localD, a.soffitRelY),
                        uv2: SIMD2<Float>(b.localD, b.soffitRelY), uv3: SIMD2<Float>(b.localD, b.parapetH),
                        e0: wallExtra, e1: wallExtra,
                        into: &out
                    )

                    // Slightly overhanging dressed-granite coping slab capping the parapet
                    let cInX_a = a.parapetInX - 0.05
                    let cOutX_a = a.parapetOutX + 0.06
                    let cInX_b = b.parapetInX - 0.05
                    let cOutX_b = b.parapetOutX + 0.06
                    let copeThick: Float = 0.13

                    let acIL = a.s.position + a.s.right * (side * cInX_a) + SIMD3<Float>(0, a.parapetH, 0)
                    let acOL = a.s.position + a.s.right * (side * cOutX_a) + SIMD3<Float>(0, a.parapetH, 0)
                    let acIT = acIL + SIMD3<Float>(0, copeThick, 0)
                    let acOT = acOL + SIMD3<Float>(0, copeThick, 0)

                    let bcIL = b.s.position + b.s.right * (side * cInX_b) + SIMD3<Float>(0, b.parapetH, 0)
                    let bcOL = b.s.position + b.s.right * (side * cOutX_b) + SIMD3<Float>(0, b.parapetH, 0)
                    let bcIT = bcIL + SIMD3<Float>(0, copeThick, 0)
                    let bcOT = bcOL + SIMD3<Float>(0, copeThick, 0)

                    // Coping top surface
                    addSmoothQuad(
                        acIT, acOT, bcOT, bcIT,
                        n0: up, n1: up, n2: up, n3: up,
                        c0: copingCol, c1: copingCol, c2: copingCol, c3: copingCol,
                        uv0: SIMD2<Float>(a.localD, 0), uv1: SIMD2<Float>(a.localD, 0.7),
                        uv2: SIMD2<Float>(b.localD, 0.7), uv3: SIMD2<Float>(b.localD, 0),
                        e0: copingExtra, e1: copingExtra,
                        into: &out
                    )
                    // Coping inner & outer edges
                    addSmoothQuad(
                        acIL, acIT, bcIT, bcIL,
                        n0: nIn, n1: nIn, n2: nIn, n3: nIn,
                        c0: copingCol, c1: copingCol, c2: copingCol, c3: copingCol,
                        uv0: SIMD2<Float>(a.localD, 0), uv1: SIMD2<Float>(a.localD, copeThick),
                        uv2: SIMD2<Float>(b.localD, copeThick), uv3: SIMD2<Float>(b.localD, 0),
                        e0: copingExtra, e1: copingExtra,
                        into: &out
                    )
                    addSmoothQuad(
                        acOT, acOL, bcOL, bcOT,
                        n0: nOut, n1: nOut, n2: nOut, n3: nOut,
                        c0: copingCol, c1: copingCol, c2: copingCol, c3: copingCol,
                        uv0: SIMD2<Float>(a.localD, copeThick), uv1: SIMD2<Float>(a.localD, 0),
                        uv2: SIMD2<Float>(b.localD, 0), uv3: SIMD2<Float>(b.localD, copeThick),
                        e0: copingExtra, e1: copingExtra,
                        into: &out
                    )

                    // Proud carved stone voussoir arch ring framing the arch opening on both bridge faces
                    if a.isArch && b.isArch {
                        let ringOutX = max(a.parapetOutX, b.parapetOutX) + 0.11
                        let vThick: Float = 0.44
                        let vaBot = a.s.position + a.s.right * (side * ringOutX) + SIMD3<Float>(0, a.soffitRelY, 0)
                        let vaTop = a.s.position + a.s.right * (side * ringOutX) + SIMD3<Float>(0, min(-0.15, a.soffitRelY + vThick), 0)
                        let vbBot = b.s.position + b.s.right * (side * ringOutX) + SIMD3<Float>(0, b.soffitRelY, 0)
                        let vbTop = b.s.position + b.s.right * (side * ringOutX) + SIMD3<Float>(0, min(-0.15, b.soffitRelY + vThick), 0)

                        addSmoothQuad(
                            vaTop, vaBot, vbBot, vbTop,
                            n0: nOut, n1: nOut, n2: nOut, n3: nOut,
                            c0: voussoirCol, c1: voussoirCol, c2: voussoirCol, c3: voussoirCol,
                            uv0: SIMD2<Float>(a.localD * 1.4, 1.0), uv1: SIMD2<Float>(a.localD * 1.4, 0.0),
                            uv2: SIMD2<Float>(b.localD * 1.4, 0.0), uv3: SIMD2<Float>(b.localD * 1.4, 1.0),
                            e0: voussoirExtra, e1: voussoirExtra,
                            into: &out
                        )
                    }
                }

                // 2. Curved Stone Arch Vault Underside (Barrel Soffit spanning -parapetOutX .. +parapetOutX)
                if a.isArch || b.isArch {
                    let vaL = a.s.position - a.s.right * a.parapetOutX + SIMD3<Float>(0, a.soffitRelY, 0)
                    let vaR = a.s.position + a.s.right * a.parapetOutX + SIMD3<Float>(0, a.soffitRelY, 0)
                    let vbL = b.s.position - b.s.right * b.parapetOutX + SIMD3<Float>(0, b.soffitRelY, 0)
                    let vbR = b.s.position + b.s.right * b.parapetOutX + SIMD3<Float>(0, b.soffitRelY, 0)
                    let downN = SIMD3<Float>(0, -1, 0)
                    addSmoothQuad(
                        vaL, vbL, vbR, vaR,
                        n0: downN, n1: downN, n2: downN, n3: downN,
                        c0: stoneCol, c1: stoneCol, c2: stoneCol, c3: stoneCol,
                        uv0: SIMD2<Float>(-4.9, a.localD), uv1: SIMD2<Float>(-4.9, b.localD),
                        uv2: SIMD2<Float>(4.9, b.localD), uv3: SIMD2<Float>(4.9, a.localD),
                        e0: wallExtra, e1: wallExtra,
                        into: &out
                    )
                }
            }

            // 3. Four Dressed-Granite Corner End Piers framing the Bridge Entrance & Exit
            for endSign: Float in [-1, 1] {
                let pierD = clamp(crossing.courseDist + endSign * crossing.halfSpan, 0, totalDist)
                let ps = course.sample(atDistance: Double(pierD))
                for side: Float in [-1, 1] {
                    let center = ps.position + ps.right * (side * 4.66) + SIMD3<Float>(0, -0.20, 0)
                    addStonePier(
                        base: center,
                        right: ps.right,
                        forward: ps.tangent,
                        halfW: 0.38,
                        halfD: 0.42,
                        height: 1.32,
                        color: copingCol,
                        extra: copingExtra,
                        into: &out
                    )
                }
            }
        }
    }

    // MARK: - Alpine Interval Gates (Clean Weathered Timber & Banner Arches)

    private static func buildAlpineGates(gates: [CourseGate], into out: inout [RideVertex]) {
        let up = SIMD3<Float>(0, 1, 0)
        for gate in gates {
            let col = SIMD4<Float>(gate.zone.rgb, 1.0)
            let halfSpan: Float = 5.25
            let archHeight: Float = gate.isSummit ? 7.4 : 6.2
            let dist = Float(gate.distance)
            let p = Float(gate.targetPowerFraction)
            let timberExtra = SIMD4<Float>(RideMaterialID.gate.rawValue, 1.5, p, 0.0)
            let bannerExtra = SIMD4<Float>(RideMaterialID.gate.rawValue, archHeight, p, 1.0)

            for side: Float in [-1, 1] {
                let pBase = gate.position + gate.right * (side * halfSpan) + SIMD3<Float>(0, -0.35, 0)
                let pTop = gate.position + gate.right * (side * (halfSpan - 0.35)) + up * archHeight
                addBeam(from: pBase, to: pTop, right: gate.right, forward: gate.tangent, width: 0.38, depth: 0.44, color: col, dist: dist, extra: timberExtra, into: &out)
            }

            let topL = gate.position - gate.right * (halfSpan - 0.15) + up * archHeight
            let topR = gate.position + gate.right * (halfSpan - 0.15) + up * archHeight
            addBoxBeam(a: topL, b: topR, up: up, forward: gate.tangent, height: 0.82, depth: 0.48, color: col, dist: dist, extra: bannerExtra, into: &out)
        }
    }

    // MARK: - High-Altitude Alpine Grass, Wildflowers, Shrubs & Conifers

    private static func populateAlpineInstances(
        course: Course,
        terrain: AlpineHighTerrain,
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

        // 1. Dense Layered Fine Alpine Meadow Grass Carpet (respects bridge decks, streams, tarns & cliffs!)
        let grassStep: Double = 1.26 * longCourseScale
        var d: Double = 1.2
        var gSeed: Float = 1.0
        while d < totalDist - 2.0 {
            let baseSample = course.sample(atDistance: d)
            for side: Float in [-1, 1] {
                for slot in 0..<9 {
                    let h1 = hash21(gSeed * 1.13 + Float(slot) * 7.3, side * 19.1)
                    let h2 = hash21(gSeed * 2.71 + Float(slot) * 3.7, side * 11.3)
                    let h3 = hash21(gSeed * 4.19 + Float(slot) * 5.1, side * 29.7)

                    // Dense roadside carpet (5.05..8.8m) -> rich meadow (8.4..21.5m) -> feathered mid-slope drifts (20.5..42m)
                    let lat: Float
                    let bandScale: Float
                    if slot < 3 {
                        lat = 5.05 + h1 * 3.7
                        bandScale = 0.84
                    } else if slot < 7 {
                        lat = 8.4 + pow(h1, 1.12) * 13.0
                        bandScale = 1.02
                    } else {
                        lat = 20.5 + h1 * 21.5
                        bandScale = 1.20
                    }

                    let dJitter = max(0, min(totalDist, d + Double(h2 - 0.5) * grassStep * 0.95))
                    // Keep bridge parapets and stone wing-walls clear of clipping grass
                    let nearBridge = terrain.bridgeCrossing(at: Float(dJitter), extraMargin: 2.5) != nil
                    if nearBridge && lat < 7.5 { continue }

                    let s = abs(dJitter - d) > 0.35 ? course.sample(atDistance: dJitter) : baseSample
                    let effRight = alpineTerrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
                    if pt.isUnderwater || pt.wetness > 0.35 || pt.relH > 20.5 { continue }

                    let ptSlope = terrain.evaluate(sample: s, side: side, lateralDist: lat + 1.8, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: lat + 1.8))
                    let slope = abs(ptSlope.position.y - pt.position.y) / 1.8
                    if slope > 0.48 { continue }

                    let vergeScale: Float = lat < 6.2 ? 0.78 : 1.0
                    let scale = (0.76 + h3 * 0.54) * vergeScale * bandScale
                    grass.append(NatureInstance(
                        position: pt.position + SIMD3<Float>(0, -0.05 - slope * 0.12, 0),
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

        // 1b. Low Spreading Alpine Ground Cover: Mountain Heath, Creeping Juniper & Sedge Tussocks
        //     Hugs road embankments, steeper cut-banks (up to slope 0.62) & sub-alpine meadows out to 54m!
        let coverStep: Double = 2.95 * longCourseScale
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
                        lat = 5.45 + h1 * 4.8
                    } else if slot < 3 {
                        lat = 9.5 + pow(h1, 1.15) * 19.5
                    } else {
                        lat = 27.0 + h1 * 27.0
                    }

                    let dJitter = max(0, min(totalDist, d + Double(h2 - 0.5) * coverStep * 0.85))
                    let nearBridge = terrain.bridgeCrossing(at: Float(dJitter), extraMargin: 3.0) != nil
                    if nearBridge && lat < 8.4 { continue }

                    let s = abs(dJitter - d) > 0.4 ? course.sample(atDistance: dJitter) : baseSample
                    let effRight = alpineTerrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
                    if pt.isUnderwater || pt.wetness > 0.38 || pt.relH > 24.0 { continue }

                    let ptSlope = terrain.evaluate(sample: s, side: side, lateralDist: lat + 1.8, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: lat + 1.8))
                    let slope = abs(ptSlope.position.y - pt.position.y) / 1.8
                    if slope > 0.68 { continue }

                    let bankBoost: Float = slope > 0.24 ? 1.14 : 1.0
                    let scale = (0.74 + h3 * 0.62) * bankBoost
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

        // 1c. Multi-Stemmed Woody Alpine Shrubs (Dwarf Juniper, Bilberry & Alpenrose clusters across hills & verges!)
        let shrubStep: Double = 5.2 * longCourseScale
        d = 4.0
        var sSeed: Float = 317.0
        while d < totalDist - 4.0 {
            for side: Float in [-1, 1] {
                let clusterWave = 0.5 + 0.5 * sin(Float(d) * 0.029 + (side > 0 ? 1.1 : 3.7))
                for slot in 0..<4 {
                    let hSkip = hash21(sSeed * 1.9 + Float(slot) * 7.7, side * 13.3)
                    if hSkip < (0.36 - 0.14 * clusterWave) { continue }

                    let h1 = hash21(sSeed * 2.3 + Float(slot) * 11.1, side * 17.9)
                    let h2 = hash21(sSeed * 3.7 + Float(slot) * 5.3, side * 23.1)
                    let h3 = hash21(sSeed * 6.1 + Float(slot) * 9.7, side * 37.3)

                    let lat: Float
                    if slot == 0 {
                        lat = 7.3 + h1 * 5.6
                    } else if slot < 3 {
                        lat = 11.8 + pow(h1, 1.15) * 24.0
                    } else {
                        lat = 34.0 + h1 * 34.0
                    }

                    let dJitter = max(0, min(totalDist, d + Double(h2 - 0.5) * shrubStep * 0.8))
                    let nearBridge = terrain.bridgeCrossing(at: Float(dJitter), extraMargin: 3.8) != nil
                    if nearBridge && lat < 9.5 { continue }

                    let s = course.sample(atDistance: dJitter)
                    let effRight = alpineTerrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
                    if pt.isUnderwater || pt.wetness > 0.36 || pt.relH > 24.5 { continue }

                    let ptSlope = terrain.evaluate(sample: s, side: side, lateralDist: lat + 2.0, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: lat + 2.0))
                    let slope = abs(ptSlope.position.y - pt.position.y) / 2.0
                    if slope > 0.64 { continue }

                    let roadsideCap: Float = lat < 9.0 ? 0.92 : 1.0
                    let scale = min(1.35, (0.64 + h3 * 0.58) * (lat > 30.0 ? 1.18 : roadsideCap))
                    let hueShift = (hash21(sSeed * 5.3, Float(slot) * 27.1) - 0.5) * 2.0
                    shrubs.append(NatureInstance(
                        position: pt.position + SIMD3<Float>(0, -0.08 - slope * 0.20, 0),
                        scale: scale,
                        yaw: h2 * .pi * 2.0,
                        hueShift: hueShift,
                        swayPhase: h1 * 6.28318,
                        courseDistance: Float(d)
                    ))

                    // Often tuck a smaller companion bush right beside the primary shrub for organic alpine thickets
                    if h3 > 0.58 && slot < 3 {
                        let compLat = lat + (h1 > 0.5 ? 1.15 : -1.05)
                        let compD = max(0, min(totalDist, dJitter + Double((h3 - 0.72) * 3.0)))
                        let compBridge = terrain.bridgeCrossing(at: Float(compD), extraMargin: 3.8) != nil
                        if compLat >= 7.2 && !(compBridge && compLat < 9.5) {
                            let cs = course.sample(atDistance: compD)
                            let cpt = terrain.evaluate(sample: cs, side: side, lateralDist: compLat, lateralDir: alpineTerrainLateralDir(sampleRight: cs.right, lat: compLat))
                            if !cpt.isUnderwater && cpt.wetness <= 0.36 && cpt.relH <= 24.5 {
                                let cptUp = terrain.evaluate(sample: cs, side: side, lateralDist: compLat + 2.0, lateralDir: alpineTerrainLateralDir(sampleRight: cs.right, lat: compLat + 2.0))
                                let compSlope = abs(cptUp.position.y - cpt.position.y) / 2.0
                                if compSlope <= 0.64 {
                                    shrubs.append(NatureInstance(
                                        position: cpt.position + SIMD3<Float>(0, -0.08 - compSlope * 0.20, 0),
                                        scale: scale * (0.56 + h1 * 0.24),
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

        // 2. Alpine Ferns (clustered along moist creek draws & shaded hollows)
        let fernStep: Double = 7.0 * longCourseScale
        d = 4.5
        var fSeed: Float = 101.0
        while d < totalDist - 4.0 {
            let s = course.sample(atDistance: d)
            let nearBridge = terrain.bridgeCrossing(at: Float(d), extraMargin: 2.5) != nil
            for side: Float in [-1, 1] {
                for slot in 0..<2 {
                    let h1 = hash21(fSeed * 1.7 + Float(slot) * 9.1, side * 17.3)
                    let h2 = hash21(fSeed * 3.1 + Float(slot) * 5.9, side * 23.7)
                    let lat: Float = 6.2 + pow(h1, 1.15) * 22.0
                    if nearBridge && lat < 8.5 { continue }

                    let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: lat))
                    if pt.isUnderwater || pt.wetness > 0.52 || pt.relH > 20.0 { continue }

                    let ptSlope = terrain.evaluate(sample: s, side: side, lateralDist: lat + 2.0, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: lat + 2.0))
                    let slope = abs(ptSlope.position.y - pt.position.y) / 2.0
                    if slope > 0.50 { continue }

                    let isMoist = pt.gullyConcavity > 0.22 || pt.wetness > 0.10
                    if slot == 1 && !isMoist && h1 < 0.45 { continue }

                    let scale = (0.72 + h2 * 0.56) * (isMoist ? 1.15 : 0.95)
                    ferns.append(NatureInstance(
                        position: pt.position + SIMD3<Float>(0, -0.10 - slope * 0.16, 0),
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

        // 3. High-Quality Alpine Conifers (Spruce / Larch) & Occasional Sub-Alpine Birches
        //    Spaced to frame the grand open alpine meadows & snow-capped granite peaks naturally!
        let treeStep: Double = 13.5
        d = 7.0
        var tSeed: Float = 500.0
        while d < totalDist - 6.0 {
            let nearBridge = terrain.bridgeCrossing(at: Float(d), extraMargin: 5.0) != nil
            for side: Float in [-1, 1] {
                let groveWave: Float = 0.5 + 0.5 * sin(Float(d) * 0.016 + (side > 0 ? 0.6 : 2.9))
                let bandRanges: [(Float, Float)] = [
                    (9.2, 18.5),
                    (19.5, 36.0),
                    (37.5, 68.0),
                    (70.0, 108.0),
                    (108.0, 146.0)
                ]
                for (bandIdx, range) in bandRanges.enumerated() {
                    let hSkip = hash21(tSeed * 1.9 + Float(bandIdx) * 11.3, side * 7.1)
                    // Open sunlit alpine pass aesthetic: airy foreground clearings with richer wooded mid-slopes
                    let skipThreshold: Float
                    switch bandIdx {
                    case 0: skipThreshold = 0.56 - 0.14 * groveWave
                    case 1: skipThreshold = 0.44 - 0.14 * groveWave
                    case 2: skipThreshold = 0.36 - 0.14 * groveWave
                    case 3: skipThreshold = 0.38 - 0.12 * groveWave
                    default: skipThreshold = 0.44 - 0.10 * groveWave
                    }
                    if hSkip < skipThreshold { continue }

                    let hLat = hash21(tSeed * 2.3 + Float(bandIdx) * 5.7, side * 13.9)
                    let hJit = hash21(tSeed * 3.7 + Float(bandIdx) * 8.3, side * 17.1)
                    let hSpecies = hash21(tSeed * 5.1 + Float(bandIdx) * 14.9, side * 29.3)
                    let hScale = hash21(tSeed * 7.3 + Float(bandIdx) * 3.1, side * 41.7)
                    let hHue = hash21(tSeed * 9.7 + Float(bandIdx) * 6.3, side * 53.1)

                    let lat = range.0 + hLat * (range.1 - range.0)
                    if nearBridge && lat < 13.0 { continue }

                    let dJit = max(0, min(totalDist, d + Double((hJit - 0.5) * 10.0)))
                    let s = course.sample(atDistance: dJit)
                    let effRight = alpineTerrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)

                    // Respect alpine treeline (~30m above pass road), water, exposed snow/granite ridges & sheer cliffs
                    if pt.isUnderwater || pt.wetness > 0.34 || pt.relH > 30.0 { continue }

                    let latUp = lat + 2.5
                    let latDn = max(5.2, lat - 2.5)
                    let ptUp = terrain.evaluate(sample: s, side: side, lateralDist: latUp, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: latUp))
                    let ptDn = terrain.evaluate(sample: s, side: side, lateralDist: latDn, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: latDn))
                    let localSlope = abs(ptUp.position.y - ptDn.position.y) / max(1.0, latUp - latDn)
                    if localSlope > 0.48 { continue }
                    if pt.relH > 19.0 && (localSlope > 0.38 || pt.ridgeExposure > 0.42) { continue }

                    // True alpine ecology: hardy conifers up to treeline; birches & broadleaves strictly in lower sheltered meadows!
                    let treelineTaper: Float = 1.0 - smoothstep(18.0, 30.0, pt.relH) * 0.40
                    let depthBoost: Float = bandIdx >= 2 ? 1.14 : 1.0
                    let scale = (0.78 + hScale * 0.58) * depthBoost * treelineTaper

                    let inst = NatureInstance(
                        position: pt.position + SIMD3<Float>(0, -0.45 - localSlope * 0.65, 0),
                        scale: scale,
                        yaw: hJit * .pi * 2.0,
                        hueShift: (hHue - 0.5) * 2.0,
                        swayPhase: hLat * 6.28318,
                        courseDistance: Float(d)
                    )

                    let allowDeciduous = pt.relH <= 13.5 && localSlope <= 0.38 && pt.ridgeExposure < 0.30
                    let nearWater = pt.wetness > 0.08 || pt.gullyConcavity > 0.30
                    if allowDeciduous && nearWater && hSpecies > 0.52 {
                        birches.append(inst)
                    } else if !allowDeciduous || hSpecies < 0.78 {
                        conifers.append(inst)
                    } else if hSpecies < 0.90 {
                        birches.append(inst)
                    } else {
                        broadleaves.append(inst)
                    }
                }
            }
            d += treeStep
            tSeed += 1.0
        }
    }

    // MARK: - Local Geometry Primitives

    private static func addStonePier(
        base: SIMD3<Float>,
        right: SIMD3<Float>,
        forward: SIMD3<Float>,
        halfW: Float,
        halfD: Float,
        height: Float,
        color: SIMD4<Float>,
        extra: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let up = SIMD3<Float>(0, 1, 0)
        let top = base + up * height
        let b0 = base - right * halfW - forward * halfD
        let b1 = base + right * halfW - forward * halfD
        let b2 = base + right * halfW + forward * halfD
        let b3 = base - right * halfW + forward * halfD
        let t0 = top - right * halfW - forward * halfD
        let t1 = top + right * halfW - forward * halfD
        let t2 = top + right * halfW + forward * halfD
        let t3 = top - right * halfW + forward * halfD

        addSmoothQuad(b0, b1, t1, t0, n0: -forward, n1: -forward, n2: -forward, n3: -forward, c0: color, c1: color, c2: color, c3: color, uv0: SIMD2<Float>(0, 0), uv1: SIMD2<Float>(1, 0), uv2: SIMD2<Float>(1, height), uv3: SIMD2<Float>(0, height), e0: extra, e1: extra, into: &out)
        addSmoothQuad(b1, b2, t2, t1, n0: right, n1: right, n2: right, n3: right, c0: color, c1: color, c2: color, c3: color, uv0: SIMD2<Float>(0, 0), uv1: SIMD2<Float>(1, 0), uv2: SIMD2<Float>(1, height), uv3: SIMD2<Float>(0, height), e0: extra, e1: extra, into: &out)
        addSmoothQuad(b2, b3, t3, t2, n0: forward, n1: forward, n2: forward, n3: forward, c0: color, c1: color, c2: color, c3: color, uv0: SIMD2<Float>(0, 0), uv1: SIMD2<Float>(1, 0), uv2: SIMD2<Float>(1, height), uv3: SIMD2<Float>(0, height), e0: extra, e1: extra, into: &out)
        addSmoothQuad(b3, b0, t0, t3, n0: -right, n1: -right, n2: -right, n3: -right, c0: color, c1: color, c2: color, c3: color, uv0: SIMD2<Float>(0, 0), uv1: SIMD2<Float>(1, 0), uv2: SIMD2<Float>(1, height), uv3: SIMD2<Float>(0, height), e0: extra, e1: extra, into: &out)
        addSmoothQuad(t0, t1, t2, t3, n0: up, n1: up, n2: up, n3: up, c0: color, c1: color, c2: color, c3: color, uv0: SIMD2<Float>(0, 0), uv1: SIMD2<Float>(1, 0), uv2: SIMD2<Float>(1, 1), uv3: SIMD2<Float>(0, 1), e0: extra, e1: extra, into: &out)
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
        let hw = width * 0.5
        let hd = depth * 0.5
        let a0 = a - right * hw - forward * hd
        let a1 = a + right * hw - forward * hd
        let a2 = a + right * hw + forward * hd
        let a3 = a - right * hw + forward * hd
        let b0 = b - right * hw - forward * hd
        let b1 = b + right * hw - forward * hd
        let b2 = b + right * hw + forward * hd
        let b3 = b - right * hw + forward * hd

        addFlatQuad(a0, a1, b1, b0, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extra, e1: extra, into: &out)
        addFlatQuad(a1, a2, b2, b1, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extra, e1: extra, into: &out)
        addFlatQuad(a2, a3, b3, b2, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extra, e1: extra, into: &out)
        addFlatQuad(a3, a0, b0, b3, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extra, e1: extra, into: &out)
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
        let hh = height * 0.5
        let hd = depth * 0.5
        let a0 = a - up * hh - forward * hd
        let a1 = a + up * hh - forward * hd
        let a2 = a + up * hh + forward * hd
        let a3 = a - up * hh + forward * hd
        let b0 = b - up * hh - forward * hd
        let b1 = b + up * hh - forward * hd
        let b2 = b + up * hh + forward * hd
        let b3 = b - up * hh + forward * hd

        addFlatQuad(a0, b0, b1, a1, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extra, e1: extra, into: &out)
        addFlatQuad(a1, b1, b2, a2, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extra, e1: extra, into: &out)
        addFlatQuad(a2, b2, b3, a3, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extra, e1: extra, into: &out)
        addFlatQuad(a3, b3, b0, a0, color: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), e0: extra, e1: extra, into: &out)
    }

    private static func addSmoothQuad(
        _ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>,
        n0: SIMD3<Float>, n1: SIMD3<Float>, n2: SIMD3<Float>, n3: SIMD3<Float>,
        c0: SIMD4<Float>, c1: SIMD4<Float>, c2: SIMD4<Float>, c3: SIMD4<Float>,
        uv0: SIMD2<Float>, uv1: SIMD2<Float>, uv2: SIMD2<Float>, uv3: SIMD2<Float>,
        e0: SIMD4<Float>, e1: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let v0 = RideVertex(position: p0, normal: n0, color: c0, uv: uv0, extra: e0)
        let v1 = RideVertex(position: p1, normal: n1, color: c1, uv: uv1, extra: e0)
        let v2 = RideVertex(position: p2, normal: n2, color: c2, uv: uv2, extra: e1)
        let v3 = RideVertex(position: p3, normal: n3, color: c3, uv: uv3, extra: e1)
        out.append(v0); out.append(v1); out.append(v2)
        out.append(v0); out.append(v2); out.append(v3)
    }

    private static func addFlatQuad(
        _ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>,
        color: SIMD4<Float>,
        uv0: SIMD2<Float>, uv1: SIMD2<Float>,
        e0: SIMD4<Float>, e1: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        var n = simd_cross(p1 - p0, p2 - p0)
        let len = simd_length(n)
        n = len > 1e-6 ? (n / len) : SIMD3<Float>(0, 1, 0)
        addSmoothQuad(
            p0, p1, p2, p3,
            n0: n, n1: n, n2: n, n3: n,
            c0: color, c1: color, c2: color, c3: color,
            uv0: uv0, uv1: uv1, uv2: uv1, uv3: uv0,
            e0: e0, e1: e1,
            into: &out
        )
    }
}

// MARK: - File-Private Math, Noise & Low-Poly-Alpine-Derived Macro Field

private func alpineTerrainLateralDir(sampleRight: SIMD3<Float>, lat: Float) -> SIMD3<Float> {
    let bendBlend = smoothstep(14.0, 50.0, lat)
    return simd_normalize(sampleRight * (1.0 - bendBlend) + SIMD3<Float>(1, 0, 0) * bendBlend)
}

/// Smooth continuous macro alpine terrain envelope with erosion-sculpted glacial cirques and natural ridge aprons.
private func computeAlpineMacroRelH(
    courseDist: Float,
    drama: Float,
    side: Float,
    lateralDist: Float,
    p: SIMD2<Float>
) -> Float {
    let latNorm = clamp((lateralDist - 4.9) / 185.0, 0.0, 1.0)
    // Concave glacial valley curve: gentle broad alpine meadows opening cleanly into sweeping ridges
    let t = pow(latNorm, 0.72)

    // Multi-scale domain warp carves realistic eroded alpine shoulders rather than sharp geometric spikes
    let warpAmt = smoothstep(0.16, 0.82, latNorm) * 20.0
    let wx = p.x + (fbm(x: p.x * 0.0072 + 3.1, y: p.y * 0.0072 - 2.4) - 0.5) * warpAmt
    let wz = p.y + (fbm(x: p.x * 0.0072 - 5.7, y: p.y * 0.0072 + 4.3) - 0.5) * warpAmt

    let n1 = fbm(x: p.x * 0.015 + side * 7.3, y: p.y * 0.015)
    let rawRidge = ridgedNoise(x: wx * 0.0072 - side * 3.1, y: wz * 0.0072)
    // Slope-weighted erosion: smooth broad cirques below, crisp chiseled granite shoulders aloft
    let erodedRidge = rawRidge * (0.38 + 0.62 * smoothstep(0.15, 0.88, rawRidge))
    let cragDetail = ridgedNoise(x: wx * 0.0175 + 4.9, y: wz * 0.0175 - 6.2) * (0.30 + 0.70 * rawRidge)

    let valleyBowl: Float = -1.75 * (1.0 - t)
    let ridgeEnvelope: Float = pow(t, 1.54) * 64.0 * drama
    let rollingFoothills: Float = pow(t, 0.96) * 14.0 * drama
    let cragLift: Float = smoothstep(0.32, 0.94, latNorm) * cragDetail * 9.5 * drama

    // Sweeping asymmetric valley corridor with open alpine passes framing the multi-km skyline
    let sideMod: Float = 0.76 + 0.36 * sin(courseDist * 0.0026 + (side > 0 ? 0.0 : 2.3))

    return valleyBowl + (erodedRidge * ridgeEnvelope + n1 * rollingFoothills + cragLift) * sideMod
}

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
