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

    private let bucketOrigin: Float
    private let bucketSize: Float = 40.0
    private let streamBuckets: [[Int]]
    private let tarnBuckets: [[Int]]

    public static func generate(for course: Course) -> AlpineHighTerrain {
        let totalDist = Float(course.totalDistance)
        guard totalDist > 40 else {
            return AlpineHighTerrain(
                bridgeCrossings: [],
                tarns: [],
                streamSegments: [],
                streamChains: [],
                bucketOrigin: -120,
                streamBuckets: [],
                tarnBuckets: []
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

            // 2A. Trace UPSTREAM onto the high mountain flank (strictly rising!)
            let upSteps = 11
            let upStepLen: Float = 12.5
            var upDir = -baseDownDir
            var curP = roadCenter2
            var curWaterY = bridgeWaterY
            var upNodes: [(pos: SIMD2<Float>, bedY: Float, waterY: Float, halfW: Float, slope: Float)] = []

            for step in 1...upSteps {
                let frac = Float(step) / Float(upSteps)
                let meander = (hash21(Float(cIdx) * 11.3 + Float(step) * 2.7, 7.1) - 0.5) * 0.28
                let cM = cos(meander), sM = sin(meander)
                if step >= 2 {
                    upDir = simd_normalize(SIMD2<Float>(upDir.x * cM - upDir.y * sM, upDir.x * sM + upDir.y * cM))
                    // Keep trending uphill away from the road
                    if simd_dot(upDir, -acrossDown) < 0.56 {
                        upDir = simd_normalize(upDir - acrossDown * 0.52)
                    }
                }
                let nextP = curP + upDir * upStepLen
                let projD = clamp(crossing.courseDist + simd_dot(nextP - roadCenter2, fwd2), 0, totalDist)
                let localS = course.sample(atDistance: Double(projD))
                let lat = max(6.0, abs(simd_dot(nextP - SIMD2<Float>(localS.position.x, localS.position.z), right2)))
                let envY = localS.position.y + macroRelH(sample: localS, side: crossing.flowFromSide, lat: lat, p2: nextP)

                // Incise deeply into the high flank while rising strictly uphill (so flow is strictly downhill!)
                let targetRise: Float = step == 1 ? 0.95 : (1.85 + frac * 3.6)
                let carvedMax = envY - (0.95 + frac * 1.4)
                let nextWaterY = max(curWaterY + 0.45, min(curWaterY + targetRise, carvedMax))
                let hw = max(1.45, bridgeHalfW * (1.0 - frac * 0.56))
                let segSlope = max(0.025, (nextWaterY - curWaterY) / upStepLen)
                let bedDepth: Float = 1.40 - frac * 0.45
                upNodes.append((pos: nextP, bedY: nextWaterY - bedDepth, waterY: nextWaterY, halfW: hw, slope: segSlope))
                curP = nextP
                curWaterY = nextWaterY
            }

            // 2B. Trace DOWNSTREAM onto the lower valley flank (strictly falling!)
            let dnSteps = 11
            let dnStepLen: Float = 12.5
            var dnDir = baseDownDir
            curP = roadCenter2
            curWaterY = bridgeWaterY
            var dnNodes: [(pos: SIMD2<Float>, bedY: Float, waterY: Float, halfW: Float, slope: Float)] = []

            for step in 1...dnSteps {
                let frac = Float(step) / Float(dnSteps)
                let meander = (hash21(Float(cIdx) * 13.7 + Float(step) * 3.1, 19.3) - 0.5) * 0.28
                let cM = cos(meander), sM = sin(meander)
                if step >= 2 {
                    dnDir = simd_normalize(SIMD2<Float>(dnDir.x * cM - dnDir.y * sM, dnDir.x * sM + dnDir.y * cM))
                    if simd_dot(dnDir, acrossDown) < 0.52 {
                        dnDir = simd_normalize(dnDir + acrossDown * 0.50)
                    }
                }
                let nextP = curP + dnDir * dnStepLen
                let projD = clamp(crossing.courseDist + simd_dot(nextP - roadCenter2, fwd2), 0, totalDist)
                let localS = course.sample(atDistance: Double(projD))
                let lat = max(6.0, abs(simd_dot(nextP - SIMD2<Float>(localS.position.x, localS.position.z), right2)))
                let envY = localS.position.y + macroRelH(sample: localS, side: -crossing.flowFromSide, lat: lat, p2: nextP)

                let targetDrop: Float = 0.65 + frac * 1.05
                let nextWaterY = min(curWaterY - 0.28, min(curWaterY - targetDrop, envY - 0.95))
                let hw = min(5.6, bridgeHalfW + frac * 1.45)
                let segSlope = max(0.018, (curWaterY - nextWaterY) / dnStepLen)
                let bedDepth: Float = 1.45 + frac * 0.30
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
        // 4. Spatial Corridor Buckets for O(1) Local Evaluation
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

        return AlpineHighTerrain(
            bridgeCrossings: crossings,
            tarns: tarns,
            streamSegments: segments,
            streamChains: chains,
            bucketOrigin: bucketOrigin,
            streamBuckets: sBuckets,
            tarnBuckets: tBuckets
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
                isUnderwater: false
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
        let maxBucket = max(0, streamBuckets.count - 1)
        let centerB = max(0, min(maxBucket, Int(floor((courseD - bucketOrigin) / bucketSize))))
        let bMin = max(0, centerB - 5)
        let bMax = min(maxBucket, centerB + 5)

        var maxWetness: Float = 0.0
        var maxGully: Float = 0.0
        var maxSediment: Float = 0.0
        var isUnderwater = false

        // Track nearest stream segment so adjacent segments along a stream never fight or lift the riverbed!
        var bestStreamDist: Float = 1e6
        var bestStreamBedY: Float = 0
        var bestStreamWaterY: Float = 0
        var bestStreamHalfW: Float = 3.0
        var bestStreamSpan: Float = 34.0

        if !streamBuckets.isEmpty && bMin <= bMax {
            for b in bMin...bMax {
                for segIdx in streamBuckets[b] {
                    let seg = streamSegments[segIdx]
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

        let maxStreamDist = bestStreamSpan * 2.15
        if bestStreamDist < maxStreamDist {
            let dBank = max(0, bestStreamDist - bestStreamHalfW)
            let segSurfaceY: Float
            if bestStreamDist <= bestStreamHalfW {
                let u = bestStreamDist / max(0.25, bestStreamHalfW)
                let bankRise = (bestStreamWaterY - bestStreamBedY) + 0.48
                segSurfaceY = bestStreamBedY + bankRise * pow(u, 2.2)
                maxWetness = max(maxWetness, 1.0 - smoothstep(0.76, 1.0, u) * 0.18)
                maxSediment = max(maxSediment, 0.92)
            } else {
                let bankY = bestStreamWaterY + 0.48
                segSurfaceY = bankY + pow(dBank, 0.96) * 0.54
                let bankWet = 1.0 - smoothstep(0.0, 4.8, dBank)
                maxWetness = max(maxWetness, bankWet)
            }

            let carveWeight = 1.0 - smoothstep(bestStreamSpan * 1.15, maxStreamDist, bestStreamDist)
            let channelLock = 1.0 - smoothstep(bestStreamHalfW + 1.2, bestStreamHalfW + 10.5, bestStreamDist)
            let sminY = smoothMin(carvedY, segSurfaceY, k: 5.0)
            let targetY = sminY + (segSurfaceY - sminY) * channelLock
            carvedY = carvedY + (targetY - carvedY) * carveWeight

            let g = exp(-pow(dBank / max(5.0, bestStreamSpan * 0.34), 1.5)) * carveWeight
            maxGully = max(maxGully, g)
            maxSediment = max(maxSediment, g * 0.72)

            if bestStreamDist <= bestStreamHalfW * 0.98 && carvedY < bestStreamWaterY - 0.02 {
                isUnderwater = true
            }
        }

        // 3. Carve Moraine-Dammed Glacial Tarns (Lakes) with Raised Natural Meadow Rim
        if !tarnBuckets.isEmpty && bMin <= bMax {
            for b in bMin...bMax {
                for tIdx in tarnBuckets[b] {
                    let tarn = tarns[tIdx]
                    let rel = p - tarn.center
                    let u = simd_dot(rel, tarn.forward) / max(1.0, tarn.radiusAlong)
                    let v = simd_dot(rel, tarn.right) / max(1.0, tarn.radiusAcross)
                    let baseR = sqrt(u * u + v * v)
                    if baseR > 1.85 { continue }

                    // Organic kidney-shaped glacial shoreline perturbation
                    let ang = atan2(v, u)
                    let shoreWarp = 0.12 * sin(ang * 2.0 + tarn.seed * 2.1)
                                  + 0.07 * cos(ang * 3.0 - tarn.seed * 1.3)
                                  + 0.04 * sin(ang * 5.0 + tarn.seed * 3.7)
                    let r = baseR / max(0.72, 1.0 + shoreWarp)

                    if r < 1.95 {
                        // Gentle, sweeping alpine tarn bowl + soft grassy shoreline (zero abrupt walls or cliff steps!)
                        let bowlT = clamp(r, 0.0, 1.0)
                        let lakeSurfaceProfile: Float
                        if r <= 1.0 {
                            lakeSurfaceProfile = tarn.bedY + (tarn.waterY + 0.28 - tarn.bedY) * pow(bowlT, 2.2)
                            maxWetness = max(maxWetness, 1.0 - smoothstep(0.84, 1.0, r) * 0.22)
                            maxSediment = max(maxSediment, 0.90)
                            if r < 0.97 {
                                isUnderwater = true
                            }
                        } else {
                            let bankDist = (r - 1.0) * min(tarn.radiusAlong, tarn.radiusAcross)
                            lakeSurfaceProfile = tarn.waterY + 0.28 + pow(bankDist, 1.05) * 0.24
                            let shoreWet = 1.0 - smoothstep(1.0, 1.24, r)
                            maxWetness = max(maxWetness, shoreWet * 0.82)
                            maxSediment = max(maxSediment, shoreWet * 0.65)
                        }

                        let insideLock = 1.0 - smoothstep(0.82, 1.18, r)
                        let outerFade = 1.0 - smoothstep(1.15, 1.92, r)
                        // Inside lake, force bed cleanly below water; along outer shore, smoothly blend a gentle meadow rim
                        let sminLake = smoothMin(carvedY, lakeSurfaceProfile, k: 4.0)
                        var targetY = sminLake + (lakeSurfaceProfile - sminLake) * insideLock
                        if r > 0.98 {
                            let gentleLip = tarn.waterY + 0.34
                            let lipWeight = (1.0 - smoothstep(1.02, 1.48, r)) * 0.72
                            targetY = max(targetY, targetY + (gentleLip - targetY) * lipWeight)
                        }
                        carvedY = carvedY + (targetY - carvedY) * outerFade
                    }
                }
            }
        }

        // 4. Stratified Alpine Ridge Exposure (drives granite/snow biome shading)
        let latNorm = clamp((absLat - 4.9) / 185.0, 0.0, 1.0)
        let ridgeNoise = ridgedNoise(x: p.x * 0.0085 - side * 3.1, y: p.y * 0.0085)
        let ridgeExposure = clamp(smoothstep(0.24, 0.85, latNorm) * ridgeNoise * 1.15 * (1.0 - maxGully * 0.75), 0.0, 1.0)

        // 5. Road Corridor Embankment Blend — automatically suppressed under Bridge Arches!
        let vergeEdgeY = roadY - 0.26
        let baseRoadBlend = smoothstep(4.85, 11.4, absLat)
        let effectiveRoadBlend = allowUnderBridge ? 1.0 : max(baseRoadBlend, archOpen)
        let finalY = vergeEdgeY + (carvedY - vergeEdgeY) * effectiveRoadBlend

        let finalUnderwater = isUnderwater && (allowUnderBridge || absLat > 7.5 || archOpen > 0.35)

        return AlpineHighTerrainSample(
            position: SIMD3<Float>(base.x, finalY, base.z),
            relH: finalY - roadY,
            wetness: maxWetness * effectiveRoadBlend,
            gullyConcavity: maxGully * effectiveRoadBlend,
            sediment: max(maxSediment * effectiveRoadBlend, (1.0 - effectiveRoadBlend) * 0.25),
            ridgeExposure: ridgeExposure * effectiveRoadBlend,
            isUnderwater: finalUnderwater
        )
    }

    // MARK: - Emit Strictly-Downhill Stream Water Ribbons & Flat Alpine Tarn Water Surfaces

    public func buildWaterMeshes(into out: inout [RideVertex]) {
        let up = SIMD3<Float>(0, 1, 0)
        let waterMat = RideMaterialID.water.rawValue

        // 1. Strictly-downhill glacial meltwater streams (including under stone bridges!)
        let streamColor = SIMD4<Float>(0.12, 0.42, 0.54, 1.0)
        for chain in streamChains {
            guard chain.count >= 2 else { continue }
            var lPts: [SIMD3<Float>] = []
            var rPts: [SIMD3<Float>] = []
            lPts.reserveCapacity(chain.count)
            rPts.reserveCapacity(chain.count)

            for i in 0..<chain.count {
                let node = chain[i]
                let prev = chain[max(0, i - 1)].pos
                let next = chain[min(chain.count - 1, i + 1)].pos
                let tang = simd_normalize(next - prev)
                let across = SIMD2<Float>(-tang.y, tang.x)
                let w = node.halfW + (i == 0 ? 0.35 : 0.95)
                let l2 = node.pos - across * w
                let r2 = node.pos + across * w
                lPts.append(SIMD3<Float>(l2.x, node.waterY, l2.y))
                rPts.append(SIMD3<Float>(r2.x, node.waterY, r2.y))
            }

            for i in 0..<(chain.count - 1) {
                let a = chain[i]
                let b = chain[i + 1]
                let segDrop = max(0.0, a.waterY - b.waterY)
                let segLen = max(1.0, b.downstreamDist - a.downstreamDist)
                let slope = segDrop / segLen
                let riffleA = clamp(max(a.slope, slope) * 6.5 + 0.26, 0.26, 1.0)
                let riffleB = clamp(max(b.slope, slope) * 6.5 + 0.26, 0.26, 1.0)

                let e0 = SIMD4<Float>(waterMat, riffleA, 1.0, 0.0)
                let e1 = SIMD4<Float>(waterMat, riffleB, 1.0, 0.0)

                let v0 = RideVertex(position: lPts[i], normal: up, color: streamColor, uv: SIMD2<Float>(-1, a.downstreamDist), extra: e0)
                let v1 = RideVertex(position: rPts[i], normal: up, color: streamColor, uv: SIMD2<Float>(1, a.downstreamDist), extra: e0)
                let v2 = RideVertex(position: rPts[i + 1], normal: up, color: streamColor, uv: SIMD2<Float>(1, b.downstreamDist), extra: e1)
                let v3 = RideVertex(position: lPts[i + 1], normal: up, color: streamColor, uv: SIMD2<Float>(-1, b.downstreamDist), extra: e1)

                out.append(v0); out.append(v1); out.append(v2)
                out.append(v0); out.append(v2); out.append(v3)
            }
        }

        // 2. Mirror-calm turquoise glacial alpine tarns (flat water surface, riffle = 0.04, extra.w = 1.0 marks lake mode!)
        let tarnColor = SIMD4<Float>(0.09, 0.38, 0.52, 1.0)
        let lakeExtra = SIMD4<Float>(waterMat, 0.04, 1.0, 1.0)
        let spokes = 28
        let rings = 3

        for tarn in tarns {
            let center3 = SIMD3<Float>(tarn.center.x, tarn.waterY, tarn.center.y)
            let vCenter = RideVertex(position: center3, normal: up, color: tarnColor, uv: SIMD2<Float>(0, 0), extra: lakeExtra)

            func ringPoint(ringFrac: Float, spokeIdx: Int) -> RideVertex {
                let ang = Float(spokeIdx % spokes) / Float(spokes) * (.pi * 2.0)
                let shoreWarp = 0.12 * sin(ang * 2.0 + tarn.seed * 2.1)
                              + 0.07 * cos(ang * 3.0 - tarn.seed * 1.3)
                              + 0.04 * sin(ang * 5.0 + tarn.seed * 3.7)
                // Extend slightly (1.08) under carved shoreline banks so shoreline meets pebbles seamlessly
                let scaleR = ringFrac * 1.08 * max(0.72, 1.0 + shoreWarp)
                let p2 = tarn.center
                    + tarn.forward * (cos(ang) * tarn.radiusAlong * scaleR)
                    + tarn.right * (sin(ang) * tarn.radiusAcross * scaleR)
                return RideVertex(
                    position: SIMD3<Float>(p2.x, tarn.waterY, p2.y),
                    normal: up,
                    color: tarnColor,
                    uv: SIMD2<Float>(ringFrac, ang * 8.0),
                    extra: lakeExtra
                )
            }

            let ringFracs: [Float] = [0.42, 0.78, 1.0]
            for s in 0..<spokes {
                let v1 = ringPoint(ringFrac: ringFracs[0], spokeIdx: s)
                let v2 = ringPoint(ringFrac: ringFracs[0], spokeIdx: s + 1)
                out.append(vCenter); out.append(v1); out.append(v2)

                for rIdx in 0..<(rings - 1) {
                    let a0 = ringPoint(ringFrac: ringFracs[rIdx], spokeIdx: s)
                    let a1 = ringPoint(ringFrac: ringFracs[rIdx], spokeIdx: s + 1)
                    let b0 = ringPoint(ringFrac: ringFracs[rIdx + 1], spokeIdx: s)
                    let b1 = ringPoint(ringFrac: ringFracs[rIdx + 1], spokeIdx: s + 1)
                    out.append(a0); out.append(b0); out.append(b1)
                    out.append(a0); out.append(b1); out.append(a1)
                }
            }
        }
    }
}

// MARK: - Alpine High World Mesh & Foliage Builder

public enum AlpineHighMeshBuilder {

    public static func buildCourseData(course: Course) -> NatureCourseData {
        let terrain = AlpineHighTerrain.generate(for: course)

        var worldVerts: [RideVertex] = []
        worldVerts.reserveCapacity(course.samples.count * 260)

        let samples = course.samples
        buildAlpineRoad(samples: samples, terrain: terrain, into: &worldVerts)
        buildSmoothAlpineTerrain(samples: samples, terrain: terrain, into: &worldVerts)
        buildUnderBridgeCreekBeds(course: course, terrain: terrain, into: &worldVerts)
        buildStoneArchBridges(course: course, terrain: terrain, into: &worldVerts)
        terrain.buildWaterMeshes(into: &worldVerts)
        buildAlpineGates(gates: course.gates, into: &worldVerts)

        var conifers: [NatureInstance] = []
        var broadleaves: [NatureInstance] = []
        var birches: [NatureInstance] = []
        var ferns: [NatureInstance] = []
        var grass: [NatureInstance] = []
        var lupines: [NatureInstance] = []
        var wildflowers: [NatureInstance] = []

        populateAlpineInstances(
            course: course,
            terrain: terrain,
            conifers: &conifers,
            broadleaves: &broadleaves,
            birches: &birches,
            ferns: &ferns,
            grass: &grass
        )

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

        let wildlifeQuery = WildlifeTerrainQuery(
            evaluate: { s, side, lat in
                let dir = alpineTerrainLateralDir(sampleRight: s.right, lat: lat)
                let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: dir)
                let ptUp = terrain.evaluate(sample: s, side: side, lateralDist: lat + 2.5, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: lat + 2.5))
                let slope = abs(ptUp.position.y - pt.position.y) / 2.5
                return (pt.position, pt.relH, pt.isUnderwater || pt.wetness > 0.34, slope)
            },
            bridgeCrossings: terrain.bridgeCrossings,
            tarns: terrain.tarns,
            hasRoadsidePosts: false
        )
        let wildlife = WildlifeSystem.populate(course: course, query: wildlifeQuery)

        return NatureCourseData(
            worldVertices: worldVerts,
            coniferInstances: conifers,
            broadleafInstances: broadleaves,
            birchInstances: birches,
            fernInstances: ferns,
            grassInstances: grass,
            lupineInstances: lupines,
            wildflowerInstances: wildflowers,
            wildlife: wildlife
        )
    }

    // MARK: - Realistic Mountain-Pass Road (No Border Blocks, No Center Striping)

    private static func buildAlpineRoad(
        samples: [CourseSample],
        terrain: AlpineHighTerrain,
        into out: inout [RideVertex]
    ) {
        guard samples.count >= 2 else { return }
        let halfRoad: Float = 4.35
        let shoulderOuter: Float = 5.35

        for i in 0..<(samples.count - 1) {
            let a = samples[i]
            let b = samples[i + 1]
            let distA = Float(a.distance)
            let distB = Float(b.distance)
            let midD = 0.5 * (distA + distB)
            let pA = Float(a.powerFraction)
            let pB = Float(b.powerFraction)
            let zoneA = SIMD4<Float>(a.zone.rgb, 1.0)
            let zoneB = SIMD4<Float>(b.zone.rgb, 1.0)

            let onBridge = terrain.bridgeCrossing(at: midD, extraMargin: 0.4) != nil
            // extra.w == 1.0 signals clean bridge deck edge (no dirt/grass encroachment on bridge deck)
            let bridgeFlag: Float = onBridge ? 1.0 : 0.0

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
                e0: SIMD4<Float>(RideMaterialID.road.rawValue, 0, pA, bridgeFlag),
                e1: SIMD4<Float>(RideMaterialID.road.rawValue, 0, pB, bridgeFlag),
                into: &out
            )

            // Soft crushed-granite roadside verge shoulder everywhere EXCEPT across bridge decks
            if !onBridge {
                let drop = SIMD3<Float>(0, -0.28, 0)
                let aSL = a.position - a.right * shoulderOuter + drop
                let bSL = b.position - b.right * shoulderOuter + drop
                let nSL = simd_normalize(a.up - a.right * 0.24)
                addSmoothQuad(
                    aSL, aL, bL, bSL,
                    n0: nSL, n1: a.up, n2: b.up, n3: nSL,
                    c0: zoneA, c1: zoneA, c2: zoneB, c3: zoneB,
                    uv0: SIMD2<Float>(-1.32, distA), uv1: SIMD2<Float>(-1.0, distA),
                    uv2: SIMD2<Float>(-1.0, distB), uv3: SIMD2<Float>(-1.32, distB),
                    e0: SIMD4<Float>(RideMaterialID.road.rawValue, -0.28, pA, 0),
                    e1: SIMD4<Float>(RideMaterialID.road.rawValue, -0.28, pB, 0),
                    into: &out
                )

                let aSR = a.position + a.right * shoulderOuter + drop
                let bSR = b.position + b.right * shoulderOuter + drop
                let nSR = simd_normalize(a.up + a.right * 0.24)
                addSmoothQuad(
                    aR, aSR, bSR, bR,
                    n0: a.up, n1: nSR, n2: nSR, n3: b.up,
                    c0: zoneA, c1: zoneA, c2: zoneB, c3: zoneB,
                    uv0: SIMD2<Float>(1.0, distA), uv1: SIMD2<Float>(1.32, distA),
                    uv2: SIMD2<Float>(1.32, distB), uv3: SIMD2<Float>(1.0, distB),
                    e0: SIMD4<Float>(RideMaterialID.road.rawValue, -0.28, pA, 0),
                    e1: SIMD4<Float>(RideMaterialID.road.rawValue, -0.28, pB, 0),
                    into: &out
                )
            }
        }
    }

    // MARK: - High-Resolution Smooth Alpine Terrain (Zero Blockiness, Crisp Bridge Gorges)

    private static func buildSmoothAlpineTerrain(
        samples: [CourseSample],
        terrain: AlpineHighTerrain,
        into out: inout [RideVertex]
    ) {
        guard samples.count >= 2 else { return }

        // Adaptive longitudinal resolution: ~5–8m on open mountain stretches, tightened to every single
        // sample near every stone-arch bridge crossing so creek gorges carve crisply under the arches!
        let baseStep = max(1, samples.count / 950)
        var ringSamples: [CourseSample] = []
        var idx = 0
        while idx < samples.count {
            let s = samples[idx]
            ringSamples.append(s)
            let nearBridge = terrain.bridgeCrossing(at: Float(s.distance), extraMargin: 22.0) != nil
            idx += nearBridge ? 1 : baseStep
        }
        if ringSamples.last?.distance != samples.last?.distance, let last = samples.last {
            ringSamples.append(last)
        }

        // 28 dense non-uniform lateral bands from road verge (4.9m) up to soaring 215m alpine peaks
        // Extra dense between 12m..58m so alpine streams, cascades, and glacial tarn shores carve cleanly!
        let offsets: [Float] = [
            4.9, 6.2, 7.8, 9.6, 11.8, 14.2, 16.8, 19.6, 22.8, 26.2,
            30.0, 34.2, 38.8, 43.8, 49.5, 56.0, 63.5, 72.0, 82.0, 93.0,
            106.0, 120.0, 136.0, 153.0, 172.0, 193.0, 215.0
        ]
        let ringCount = ringSamples.count
        let bandCount = offsets.count

        for side: Float in [-1, 1] {
            var gridPos = [SIMD3<Float>](repeating: .zero, count: ringCount * bandCount)
            var gridRelH = [Float](repeating: 0, count: ringCount * bandCount)
            var gridHydro = [SIMD4<Float>](repeating: .zero, count: ringCount * bandCount)

            for r in 0..<ringCount {
                let s = ringSamples[r]
                for b in 0..<bandCount {
                    let lat = offsets[b]
                    let effRight = alpineTerrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
                    let i = r * bandCount + b
                    gridPos[i] = pt.position
                    gridRelH[i] = pt.relH
                    gridHydro[i] = SIMD4<Float>(pt.wetness, pt.gullyConcavity, pt.sediment, pt.ridgeExposure)
                }
            }

            // Smooth central-difference vertex normals (eliminates Low-Poly Alpine's flat blocky facets!)
            var gridNorm = [SIMD3<Float>](repeating: SIMD3<Float>(0, 1, 0), count: ringCount * bandCount)
            for r in 0..<ringCount {
                let rPrev = max(0, r - 1)
                let rNext = min(ringCount - 1, r + 1)
                for b in 0..<bandCount {
                    let bPrev = max(0, b - 1)
                    let bNext = min(bandCount - 1, b + 1)

                    let pFwd = gridPos[rNext * bandCount + b] - gridPos[rPrev * bandCount + b]
                    let pLat = gridPos[r * bandCount + bNext] - gridPos[r * bandCount + bPrev]
                    var n = side > 0 ? simd_cross(pLat, pFwd) : simd_cross(pFwd, pLat)
                    let len2 = simd_length_squared(n)
                    if len2 > 1e-10 {
                        n /= sqrt(len2)
                        if n.y < 0 { n = -n }
                    } else {
                        n = SIMD3<Float>(0, 1, 0)
                    }
                    gridNorm[r * bandCount + b] = n
                }
            }

            for r in 0..<(ringCount - 1) {
                let sA = ringSamples[r]
                let sB = ringSamples[r + 1]
                let distA = Float(sA.distance)
                let distB = Float(sB.distance)
                let pA = Float(sA.powerFraction)
                let pB = Float(sB.powerFraction)

                for b in 0..<(bandCount - 1) {
                    let i00 = r * bandCount + b
                    let i01 = r * bandCount + (b + 1)
                    let i10 = (r + 1) * bandCount + b
                    let i11 = (r + 1) * bandCount + (b + 1)

                    let u0 = side * offsets[b]
                    let u1 = side * offsets[b + 1]

                    let v00 = RideVertex(position: gridPos[i00], normal: gridNorm[i00], color: gridHydro[i00], uv: SIMD2<Float>(u0, distA), extra: SIMD4<Float>(RideMaterialID.terrain.rawValue, gridRelH[i00], pA, 0))
                    let v01 = RideVertex(position: gridPos[i01], normal: gridNorm[i01], color: gridHydro[i01], uv: SIMD2<Float>(u1, distA), extra: SIMD4<Float>(RideMaterialID.terrain.rawValue, gridRelH[i01], pA, 0))
                    let v10 = RideVertex(position: gridPos[i10], normal: gridNorm[i10], color: gridHydro[i10], uv: SIMD2<Float>(u0, distB), extra: SIMD4<Float>(RideMaterialID.terrain.rawValue, gridRelH[i10], pB, 0))
                    let v11 = RideVertex(position: gridPos[i11], normal: gridNorm[i11], color: gridHydro[i11], uv: SIMD2<Float>(u1, distB), extra: SIMD4<Float>(RideMaterialID.terrain.rawValue, gridRelH[i11], pB, 0))

                    if side > 0 {
                        out.append(v00); out.append(v01); out.append(v11)
                        out.append(v00); out.append(v11); out.append(v10)
                    } else {
                        out.append(v01); out.append(v00); out.append(v10)
                        out.append(v01); out.append(v10); out.append(v11)
                    }
                }
            }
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
        grass: inout [NatureInstance]
    ) {
        let totalDist = course.totalDistance
        guard totalDist > 5 else { return }

        // 1. Lush Wind-Swaying Alpine Meadow Grass & Wildflowers (respects bridge decks, streams, tarns & cliffs!)
        let grassStep: Double = 1.55
        var d: Double = 1.5
        var gSeed: Float = 1.0
        while d < totalDist - 2.0 {
            let baseSample = course.sample(atDistance: d)
            let nearBridge = terrain.bridgeCrossing(at: Float(d), extraMargin: 2.2) != nil
            for side: Float in [-1, 1] {
                for slot in 0..<7 {
                    let h1 = hash21(gSeed * 1.13 + Float(slot) * 7.3, side * 19.1)
                    let h2 = hash21(gSeed * 2.71 + Float(slot) * 3.7, side * 11.3)
                    let h3 = hash21(gSeed * 4.19 + Float(slot) * 5.1, side * 29.7)

                    let lat: Float
                    if slot < 2 {
                        lat = 5.15 + h1 * 2.6
                    } else if slot < 5 {
                        lat = 7.2 + pow(h1, 1.12) * 8.5
                    } else {
                        lat = 14.5 + h1 * 18.5
                    }

                    // Keep bridge parapets and stone wing-walls clear of clipping grass
                    if nearBridge && lat < 7.2 { continue }

                    let dJitter = d + Double((h2 - 0.5) * 1.4)
                    let s = abs(dJitter - d) > 0.35 ? course.sample(atDistance: max(0, min(totalDist, dJitter))) : baseSample
                    let effRight = alpineTerrainLateralDir(sampleRight: s.right, lat: lat)
                    let pt = terrain.evaluate(sample: s, side: side, lateralDist: lat, lateralDir: effRight)
                    if pt.isUnderwater || pt.wetness > 0.35 || pt.relH > 19.0 { continue }

                    let ptSlope = terrain.evaluate(sample: s, side: side, lateralDist: lat + 1.8, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: lat + 1.8))
                    let slope = abs(ptSlope.position.y - pt.position.y) / 1.8
                    if slope > 0.44 { continue }

                    let vergeScale: Float = lat < 6.2 ? 0.72 : 1.0
                    let scale = (0.74 + h3 * 0.62) * vergeScale
                    grass.append(NatureInstance(
                        position: pt.position + SIMD3<Float>(0, -0.07 - slope * 0.12, 0),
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

        // 2. Alpine Ferns & Hardy Mountain Shrubs (clustered along moist creek draws & rocky edges)
        let fernStep: Double = 7.0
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
                    (37.5, 64.0),
                    (66.0, 98.0)
                ]
                for (bandIdx, range) in bandRanges.enumerated() {
                    let hSkip = hash21(tSeed * 1.9 + Float(bandIdx) * 11.3, side * 7.1)
                    // Open sunlit alpine pass aesthetic: airy groves, clearings for lakes & snow-peak vistas
                    let skipThreshold: Float
                    switch bandIdx {
                    case 0: skipThreshold = 0.56 - 0.14 * groveWave
                    case 1: skipThreshold = 0.46 - 0.14 * groveWave
                    case 2: skipThreshold = 0.44 - 0.12 * groveWave
                    default: skipThreshold = 0.52 - 0.12 * groveWave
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

                    // Respect alpine treeline (~36m above pass road), water, and sheer granite cliffs
                    if pt.isUnderwater || pt.wetness > 0.34 || pt.relH > 36.0 { continue }

                    let latUp = lat + 2.5
                    let latDn = max(5.2, lat - 2.5)
                    let ptUp = terrain.evaluate(sample: s, side: side, lateralDist: latUp, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: latUp))
                    let ptDn = terrain.evaluate(sample: s, side: side, lateralDist: latDn, lateralDir: alpineTerrainLateralDir(sampleRight: s.right, lat: latDn))
                    let localSlope = abs(ptUp.position.y - ptDn.position.y) / max(1.0, latUp - latDn)
                    if localSlope > 0.54 { continue }

                    // True alpine ecology: ~76% alpine spruce/fir conifers, ~14% hardy silver birch near streams/tarns, ~10% alpine larch/broadleaf
                    let treelineTaper: Float = 1.0 - smoothstep(20.0, 36.0, pt.relH) * 0.38
                    let depthBoost: Float = bandIdx >= 2 ? 1.12 : 1.0
                    let scale = (0.78 + hScale * 0.56) * depthBoost * treelineTaper

                    let inst = NatureInstance(
                        position: pt.position + SIMD3<Float>(0, -0.45 - localSlope * 0.65, 0),
                        scale: scale,
                        yaw: hJit * .pi * 2.0,
                        hueShift: (hHue - 0.5) * 2.0,
                        swayPhase: hLat * 6.28318,
                        courseDistance: Float(d)
                    )

                    let nearWater = pt.wetness > 0.08 || pt.gullyConcavity > 0.30
                    if nearWater && hSpecies > 0.52 {
                        birches.append(inst)
                    } else if hSpecies < 0.78 || pt.relH > 14.0 {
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

/// Smooth continuous evolution of `CourseMeshBuilder.buildTerrain`'s iconic Low-Poly Alpine terrain!
private func computeAlpineMacroRelH(
    courseDist: Float,
    drama: Float,
    side: Float,
    lateralDist: Float,
    p: SIMD2<Float>
) -> Float {
    let latNorm = clamp((lateralDist - 4.9) / 185.0, 0.0, 1.0)
    // Non-linear band curve matching Low-Poly Alpine's bold framing close to the pass
    let t = pow(latNorm, 0.62)

    // Subtle organic domain warp on upper granite peaks so ridges feel eroded and natural
    let warpAmt = smoothstep(0.18, 0.80, latNorm) * 16.0
    let wx = p.x + (fbm(x: p.x * 0.008 + 3.1, y: p.y * 0.008 - 2.4) - 0.5) * warpAmt
    let wz = p.y + (fbm(x: p.x * 0.008 - 5.7, y: p.y * 0.008 + 4.3) - 0.5) * warpAmt

    let n1 = fbm(x: p.x * 0.016 + side * 7.3, y: p.y * 0.016)
    let n2 = ridgedNoise(x: wx * 0.0085 - side * 3.1, y: wz * 0.0085)
    let cragDetail = ridgedNoise(x: wx * 0.021 + 4.9, y: wz * 0.021 - 6.2)

    let valleyBowl: Float = -1.75 * (1.0 - t)
    let ridgeEnvelope: Float = pow(t, 1.48) * 72.0 * drama
    let rollingFoothills: Float = pow(t, 0.90) * 14.5 * drama
    let cragLift: Float = smoothstep(0.28, 0.92, latNorm) * cragDetail * 11.5 * drama

    // Preserve Low-Poly Alpine's signature sweeping asymmetric valley corridor
    let sideMod: Float = 0.78 + 0.38 * sin(courseDist * 0.0028 + (side > 0 ? 0.0 : 2.3))

    return valleyBowl + (n2 * ridgeEnvelope + n1 * rollingFoothills + cragLift) * sideMod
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
