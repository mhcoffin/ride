import Foundation
import simd

/// Thermal draft direction in the Sky Islands world.
public enum SkyThermalKind: Int, Codable, Sendable, Equatable {
    case updraft = 1
    case downdraft = -1
}

/// A floating sky island suspended in the cloudscape with craggy underside, lush top meadow, trees & optional waterfall.
public struct SkyIsland: Identifiable, Sendable {
    public let id: Int
    public let courseDistance: Float
    public let lateralOffset: Float
    /// World-space center of the grassy plateau top surface.
    public let worldPosition: SIMD3<Float>
    /// Horizontal radius of the lush grass rim (meters).
    public let topRadius: Float
    /// Vertical depth of the tapered craggy underside below `worldPosition.y` (meters).
    public let depth: Float
    /// Deterministic uniform scale of the crowning hero broadleaf tree (shared with `SkyIslandsMeshBuilder`).
    public let heroTreeScale: Float
    /// Height of the crowning hero tree canopy above `worldPosition.y` (meters).
    public let canopyHeight: Float
    public let hasWaterfall: Bool
    /// Local azimuth angle (radians) around the rim where the waterfall plunges.
    public let waterfallAngle: Float
    public let waterfallWidth: Float
    /// Vertical drop length (meters) of the plunging mist-curtain waterfall.
    public let waterfallDrop: Float
    /// True for outer panoramic vista islands beyond the playable steering corridor.
    public let isOuterVista: Bool
    public let seed: UInt64

    /// Conservative broadleaf archetype bounds at scale 1.0 (derived from `NatureMeshBuilder.buildBroadleafTreeMesh`).
    public static let broadleafUnitHeight: Float = 13.6
    public static let broadleafUnitCrownRadius: Float = 6.2
    public static let maxCompanionScaleRatio: Float = 0.56
    public static let maxCompanionRadialFrac: Float = 0.48
    public static let maxHeroOffsetFrac: Float = 0.14

    /// Shared tapered craggy cliff profile used by both `SkyIslandsMeshBuilder` and `hullRadius(atLocalY:)`.
    public static let cliffProfile: [(df: Float, rScale: Float, moss: Float)] = [
        (0.00, 1.04, 1.00), // overhanging lush turf lip
        (0.07, 1.05, 0.96), // rounded draping emerald moss cushion
        (0.15, 0.96, 0.80), // mossy earthen overhang skirt
        (0.26, 0.87, 0.44), // upper rock shoulder ledge with hanging moss
        (0.42, 0.73, 0.20), // craggy mid-upper cliff buttress
        (0.60, 0.53, 0.08), // stepped mid-lower granite crag
        (0.78, 0.31, 0.03), // lower tapered crag
        (0.92, 0.13, 0.00), // spire neck
        (1.00, 0.00, 0.00)  // rocky tip point
    ]

    private static func interpolatedCliffScale(atDepthFrac df: Float) -> Float {
        let clamped = max(0.0, min(1.0, df))
        for i in 0..<(cliffProfile.count - 1) {
            let a = cliffProfile[i]
            let b = cliffProfile[i + 1]
            if clamped <= b.df {
                let span = max(1e-5, b.df - a.df)
                let t = (clamped - a.df) / span
                return a.rScale + (b.rScale - a.rScale) * t
            }
        }
        return 0.0
    }

    /// Exact aerodynamic hull radius enclosing 100% of the island's rendered grass rim, cliff rock, hanging spires,
    /// shrubs, and transformed hero + companion tree crowns/branches. Smoothly tapers to 0 at vertical bounds.
    public func hullRadius(atLocalY localY: Float) -> Float {
        let topLimit = canopyHeight + 3.5
        let botLimit = -depth - 1.5
        if localY > topLimit || localY < botLimit {
            return 0
        }
        if localY >= 0 {
            let domePeak = min(2.8, topRadius * 0.19)
            // 1. Overhanging lush turf dome + perimeter shrubs (tapers smoothly above shrub height)
            let domeTop = domePeak + 4.2
            let domeR = topRadius * 1.44 * (1.0 - smoothstepFloat(domePeak * 0.4, domeTop, localY))

            // 2. Hero broadleaf crown & woody branch envelope (stays full width through canopy, tapers cleanly at apex)
            let heroFullR = topRadius * Self.maxHeroOffsetFrac + heroTreeScale * Self.broadleafUnitCrownRadius
            let heroR = heroFullR * (1.0 - smoothstepFloat(canopyHeight - 1.0, topLimit, localY))

            // 3. Companion broadleaf crown envelope (present on medium & large islands, R > 10.5m)
            let compTop = domePeak + heroTreeScale * Self.maxCompanionScaleRatio * Self.broadleafUnitHeight
            let compFullR = topRadius * Self.maxCompanionRadialFrac
                + heroTreeScale * Self.maxCompanionScaleRatio * Self.broadleafUnitCrownRadius
            let compR = (topRadius > 10.5)
                ? compFullR * (1.0 - smoothstepFloat(compTop - 1.0, compTop + 2.5, localY))
                : 0.0

            return max(domeR, max(heroR, compR))
        } else {
            let df = max(0.0, min(1.0, -localY / max(1.0, depth)))
            // Account for ±0.032*D vertical ledge jitter by evaluating the wider upper neighbor df-0.05
            let rawScale = max(Self.interpolatedCliffScale(atDepthFrac: max(0.0, df - 0.05)),
                               Self.interpolatedCliffScale(atDepthFrac: df))
            // 1.42 strictly encloses radialNoise (<=1.27) * facet (<=1.075) = 1.365 plus tip offset
            let rockBodyR = topRadius * rawScale * 1.42 + (df > 0.80 ? topRadius * 0.12 : 0.0)
            // Enclose hanging rocky root-spires tucked beneath the upper cliff (radFrac <= 0.52, spireR <= 0.11, df <= 0.56)
            let spireFloor = (topRadius * 0.68 + 0.5) * (1.0 - smoothstepFloat(0.56, 0.72, df))
            let botTaper = smoothstepFloat(botLimit, -depth + 0.4, localY)
            return max(rockBodyR, spireFloor) * botTaper
        }
    }
}

/// A rising warm updraft or sinking cool downdraft column that moves the rider vertically without changing required ERG power.
public struct SkyThermalZone: Identifiable, Sendable {
    public let id: Int
    public let kind: SkyThermalKind
    public let courseDistance: Float
    public let lateralOffset: Float
    /// World-space base position on the cloud surface.
    public let basePosition: SIMD3<Float>
    public let baseY: Float
    public let topY: Float
    public let radius: Float
    /// Peak vertical air velocity at the column core (positive = updraft, negative = downdraft) in m/s.
    public let peakVerticalSpeedMS: Float

    /// Evaluates smooth vertical draft velocity (m/s) at a 3D world position.
    public func verticalVelocity(at worldPos: SIMD3<Float>) -> Float {
        guard worldPos.y >= baseY - 4.0 && worldPos.y <= topY + 4.0 else { return 0 }
        let dx = worldPos.x - basePosition.x
        let dz = worldPos.z - basePosition.z
        let rSq = dx * dx + dz * dz
        let maxR = radius
        guard rSq < maxR * maxR else { return 0 }
        let rFrac = sqrt(rSq) / max(0.1, maxR)
        let radial = 1.0 - rFrac * rFrac * (3.0 - 2.0 * rFrac)
        let bottomFade = smoothstepFloat(baseY - 4.0, baseY + 5.0, worldPos.y)
        let topFade = 1.0 - smoothstepFloat(topY - 8.0, topY + 4.0, worldPos.y)
        return peakVerticalSpeedMS * radial * bottomFade * topFade
    }
}

/// A sweeping horizontal wind-shear jet stream that accelerates visual flight speed through the islands.
public struct SkyJetStream: Identifiable, Sendable {
    public let id: Int
    public let startDistance: Float
    public let endDistance: Float
    public let baseLateral: Float
    public let lateralSwayAmp: Float
    public let lateralSwayPhase: Float
    public let altitudeAboveCourse: Float
    public let tubeRadius: Float
    /// Fractional visual cruise speed boost at stream centerline (e.g., 0.75 => 1.75x visual speed).
    public let speedBoost: Float

    public var length: Float { max(1.0, endDistance - startDistance) }

    public func lateralCenter(atDistance s: Float) -> Float {
        let u = (s - startDistance) / length
        return baseLateral + sin(u * .pi * 2.0 + lateralSwayPhase) * lateralSwayAmp
    }

    public func centerPosition(in field: SkyIslandsField, atDistance s: Float) -> SIMD3<Float> {
        let sample = field.course.sample(atDistance: Double(s))
        let hRight = SkyIslandsField.horizontalRight(from: sample)
        let lat = lateralCenter(atDistance: s)
        let cloudY = field.cloudSurfaceHeight(sample: sample, lateral: lat)
        let y = max(sample.position.y + altitudeAboveCourse, cloudY + 11.0)
        return SIMD3<Float>(
            sample.position.x + hRight.x * lat,
            y,
            sample.position.z + hRight.z * lat
        )
    }

    /// Evaluates smooth normalized intensity `[0...1]` and speed boost at `(s, lateral, worldY)`.
    public func evaluateBoost(in field: SkyIslandsField, distance s: Float, lateral: Float, worldY: Float) -> (intensity: Float, boost: Float) {
        guard s >= startDistance && s <= endDistance else { return (0, 0) }
        let u = (s - startDistance) / length
        let entryExit = smoothstepFloat(0.0, 0.14, u) * (1.0 - smoothstepFloat(0.86, 1.0, u))
        guard entryExit > 0.001 else { return (0, 0) }

        let sample = field.course.sample(atDistance: Double(s))
        let centerLat = lateralCenter(atDistance: s)
        let cloudY = field.cloudSurfaceHeight(sample: sample, lateral: centerLat)
        let centerY = max(sample.position.y + altitudeAboveCourse, cloudY + 11.0)
        let dLat = lateral - centerLat
        let dY = (worldY - centerY) * 1.15 // slightly flatter elliptical ribbon cross-section
        let rDist = hypot(dLat, dY)
        guard rDist < tubeRadius else { return (0, 0) }

        let t = rDist / max(0.1, tubeRadius)
        let radial = 1.0 - t * t * (3.0 - 2.0 * t)
        let intensity = radial * entryExit
        return (intensity, speedBoost * intensity)
    }
}

/// Complete deterministic Sky Islands field generated from a workout's `Course`.
public struct SkyIslandsField: Sendable {
    public static let maxSteerLateralMeters: Float = 98.0
    public static let minCloudClearanceMeters: Float = 3.2
    public static let maxAltitudeAboveCloudMeters: Float = 104.0
    /// Shared longitudinal ring spacing (meters) between the rendered cloudscape mesh and flight clearance query.
    public static let cloudRingStep: Float = 7.5
    /// Shared lateral ring offsets (meters) between the rendered cloudscape mesh and flight clearance query.
    public static let cloudLatOffsets: [Float] = [
        -420, -320, -240, -180, -135, -100, -76, -56, -40, -30, -20, -10, 0,
         10, 20, 30, 40, 56, 76, 100, 135, 180, 240, 320, 420
    ]

    public let course: Course
    public let seed: UInt64
    public let islands: [SkyIsland]
    public let thermals: [SkyThermalZone]
    public let jetStreams: [SkyJetStream]

    public static func horizontalRight(from sample: CourseSample) -> SIMD3<Float> {
        let raw = SIMD3<Float>(sample.right.x, 0, sample.right.z)
        let lenSq = simd_length_squared(raw)
        return lenSq > 1e-6 ? (raw / sqrt(lenSq)) : SIMD3<Float>(1, 0, 0)
    }

    public static func horizontalForward(from sample: CourseSample) -> SIMD3<Float> {
        let raw = SIMD3<Float>(sample.tangent.x, 0, sample.tangent.z)
        let lenSq = simd_length_squared(raw)
        return lenSq > 1e-6 ? (raw / sqrt(lenSq)) : SIMD3<Float>(0, 0, -1)
    }

    /// Evaluates the primary lateral cloud gap center (meters) along the course so riders can steer through passes.
    public func primaryCloudGapLateral(atDistance s: Float) -> Float {
        let phase = Float(seed & 0xFFFF) * 0.0003
        return sin(s * 0.0052 + phase) * 56.0 + cos(s * 0.0021 - phase * 1.7) * 26.0
    }

    /// Evaluates the secondary cloud gap center (meters) smoothly out of phase with the primary gap (C-infinity continuous).
    public func secondaryCloudGapLateral(atDistance s: Float) -> Float {
        let phase = Float((seed >> 16) & 0xFFFF) * 0.0003
        return sin(s * 0.0044 + phase + 2.45) * 62.0 + cos(s * 0.0027 - phase * 1.3) * 24.0
    }

    /// Evaluates workout-driven sculpted cloudscape surface elevation (world Y meters) at `(distance, lateral)`.
    /// Uses `sample.mountainScale` (distance-smoothed effort drama from `CourseGenerator`) so cloud mountains swell smoothly
    /// across interval transitions without step discontinuities, while carving smooth navigable lateral cloud gaps.
    public func cloudSurfaceHeight(atDistance s: Float, lateral x: Float) -> Float {
        let wrappedS = Float(course.rideCourseDistance(forDistance: Double(max(0, s))))
        let sample = course.sample(atDistance: Double(wrappedS))
        return cloudSurfaceHeight(sample: sample, lateral: x)
    }

    public func cloudSurfaceHeight(sample: CourseSample, lateral x: Float) -> Float {
        let s = Float(sample.distance)
        // Smooth effort factor derived from CourseGenerator's distance-smoothed mountainScale (0.55..2.20)
        let smoothEffort = max(0.0, min(1.5, (sample.mountainScale - 0.68) * 0.92))
        let effortLift = smoothEffort * 21.0
        let ridgeWave = 0.55 + 0.45 * sin(s * 0.0085 + 0.7) * cos(s * 0.0039 - 0.4)
        let baseDeck = sample.position.y - 5.0 + effortLift * (0.58 + 0.42 * ridgeWave)

        // Billowing multi-scale cumulus lobes across (s, x)
        let b1 = sin(s * 0.017 + x * 0.023 + 0.6) * cos(x * 0.019 - s * 0.011)
        let b2 = sin(s * 0.041 - x * 0.037 + 2.1) * 0.50
        let b3 = cos(s * 0.078 + x * 0.064 - 1.3) * 0.24
        let billowHeight = (b1 * 6.5 + b2 * 3.8 + b3 * 1.9) * (0.65 + 0.55 * smoothEffort)

        // Sculpted flanking cumulus massifs outside the central corridor + navigable gaps inside the corridor
        let gap1 = primaryCloudGapLateral(atDistance: s)
        let gap2 = secondaryCloudGapLateral(atDistance: s)
        let dGap1 = abs(x - gap1)
        let dGap2 = abs(x - gap2)
        // Smooth U-shaped cloud canyon carved cleanly through cloud mountains
        let gapCarve1 = exp(-pow(dGap1 / 24.0, 2.0)) * (8.5 + effortLift * 0.62)
        let gapCarve2 = exp(-pow(dGap2 / 19.0, 2.0)) * (5.5 + effortLift * 0.40)
        let gapCarve = max(gapCarve1, gapCarve2)

        // Flanking cloud ridges swell taller beside the gaps and along outer horizons for dramatic framing
        let corridorWall = smoothstepFloat(32.0, 125.0, abs(x)) * (9.0 + effortLift * 0.70)
        let farBillow = smoothstepFloat(110.0, 280.0, abs(x)) * (14.0 + 12.0 * abs(sin(s * 0.006 + x * 0.009)))

        return baseDeck + billowHeight + corridorWall + farBillow - gapCarve
    }

    /// Evaluates the exact world-space rendered cloud mesh triangle height at `(worldX, worldZ)` near `(distance, lateral)`,
    /// returning `max(continuousHeight, renderedTriangleHeight)` so the winged bike never clips a single rendered cloud triangle.
    public func renderedCloudSurfaceHeight(atDistance s: Float, lateral x: Float, worldXZ: SIMD2<Float>) -> Float {
        let totalDist = Float(course.totalDistance)
        let wrappedS = Float(course.rideCourseDistance(forDistance: Double(max(0, s))))
        let continuousY = cloudSurfaceHeight(sample: course.sample(atDistance: Double(wrappedS)), lateral: x)
        guard totalDist > 1.0 else { return continuousY }

        let ringStep = Self.cloudRingStep
        let latOffsets = Self.cloudLatOffsets
        let cols = latOffsets.count
        let ringCount = max(2, Int(ceil(totalDist / ringStep)) + 1)

        let rCenter = max(0, min(ringCount - 2, Int(floor(wrappedS / ringStep))))
        let rMin = max(0, rCenter - 3)
        let rMax = min(ringCount - 2, rCenter + 3)

        var cCenter = cols / 2
        for c in 0..<(cols - 1) {
            if x >= latOffsets[c] && x <= latOffsets[c + 1] {
                cCenter = c
                break
            }
        }
        let cMin = max(0, cCenter - 1)
        let cMax = min(cols - 2, cCenter + 1)

        // Cache ring samples across the tiny local search patch (<= 8 samples)
        let ringSpan = (rMax + 1) - rMin + 1
        var ringSamples: [CourseSample] = []
        ringSamples.reserveCapacity(ringSpan)
        var ringRights: [SIMD3<Float>] = []
        ringRights.reserveCapacity(ringSpan)
        for r in rMin...(rMax + 1) {
            let d = min(totalDist, Float(r) * ringStep)
            let samp = course.sample(atDistance: Double(d))
            ringSamples.append(samp)
            ringRights.append(Self.horizontalRight(from: samp))
        }

        @inline(__always)
        func gridPt(_ rIdx: Int, _ c: Int) -> SIMD3<Float> {
            let samp = ringSamples[rIdx]
            let hr = ringRights[rIdx]
            let lat = latOffsets[c]
            let y = cloudSurfaceHeight(sample: samp, lateral: lat)
            return SIMD3<Float>(samp.position.x + hr.x * lat, y, samp.position.z + hr.z * lat)
        }

        @inline(__always)
        func sampleTriY(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, p: SIMD2<Float>) -> Float? {
            let v0x = b.x - a.x, v0z = b.z - a.z
            let v1x = c.x - a.x, v1z = c.z - a.z
            let v2x = p.x - a.x, v2z = p.y - a.z
            let denom = v0x * v1z - v1x * v0z
            guard abs(denom) > 1e-6 else { return nil }
            let inv = 1.0 / denom
            let u = (v2x * v1z - v1x * v2z) * inv
            let v = (v0x * v2z - v2x * v0z) * inv
            let eps: Float = -0.002
            guard u >= eps && v >= eps && (u + v) <= 1.0 - eps else { return nil }
            return a.y + (b.y - a.y) * u + (c.y - a.y) * v
        }

        var maxHitY = continuousY
        for r in rMin...rMax {
            let ri = r - rMin
            for c in cMin...cMax {
                let p00 = gridPt(ri, c)
                let p10 = gridPt(ri, c + 1)
                let p01 = gridPt(ri + 1, c)
                let p11 = gridPt(ri + 1, c + 1)
                // Exact same diagonal split as SkyIslandsMeshBuilder.buildCloudscapeTerrainMesh: [i00, i01, i10] & [i10, i01, i11]
                if let y0 = sampleTriY(p00, p01, p10, p: worldXZ) {
                    maxHitY = max(maxHitY, y0)
                }
                if let y1 = sampleTriY(p10, p01, p11, p: worldXZ) {
                    maxHitY = max(maxHitY, y1)
                }
            }
        }
        return maxHitY
    }

    /// Generates the complete deterministic archipelago, thermal columns, and jet streams for a `Course`.
    public static func generate(for course: Course) -> SkyIslandsField {
        var seedVal: UInt64 = 0x51C0_4B91_77A3_2E19
        for b in course.workout.id.uuidString.utf8 {
            seedVal ^= UInt64(b)
            seedVal &*= 1099511628211
        }
        var rng = SkySplitMix64(seed: seedVal)

        let tempField = SkyIslandsField(course: course, seed: seedVal, islands: [], thermals: [], jetStreams: [])

        let maxDist = Float(course.totalDistance)
        var islands: [SkyIsland] = []
        var thermals: [SkyThermalZone] = []
        var jetStreams: [SkyJetStream] = []

        // 1. Floating Sky Islands (staggered hero, mid-corridor, high panoramic & outer vista islands)
        var nextIslandID = 0
        var s: Float = 55.0
        var sideFlip: Float = 1.0
        while s < maxDist - 40.0 {
            let sample = course.sample(atDistance: Double(s))
            let hRight = horizontalRight(from: sample)
            let gapCenter = tempField.primaryCloudGapLateral(atDistance: s)

            // 1A. Primary corridor hero island (close enough to drift past and feel aerodynamic shear!)
            let heroSide: Float = (rng.nextUnit() < 0.65) ? sideFlip : -sideFlip
            sideFlip = -sideFlip
            var heroLat = heroSide * rng.nextRange(20.0, 68.0)
            // Avoid blocking dead center of the primary cloud gap so gaps remain inviting flight paths
            if abs(heroLat - gapCenter) < 16.0 {
                heroLat += (heroLat >= gapCenter ? 18.0 : -18.0)
            }
            heroLat = max(-76.0, min(76.0, heroLat))
            let heroCloudY = tempField.cloudSurfaceHeight(sample: sample, lateral: heroLat)
            let heroRadius = rng.nextRange(10.0, 17.5)
            let heroDepth = heroRadius * rng.nextRange(1.25, 1.65)
            let heroTreeScale = max(0.85, min(2.25, heroRadius * rng.nextRange(0.115, 0.140)))
            let heroCanopyH = min(2.8, heroRadius * 0.19) + heroTreeScale * SkyIsland.broadleafUnitHeight
            let heroAltAboveCloud = rng.nextRange(18.0, 44.0) + heroDepth * 0.45
            let heroTopPos = sample.position + hRight * heroLat + SIMD3<Float>(0, (heroCloudY - sample.position.y) + heroAltAboveCloud, 0)
            let heroHasFall = rng.nextUnit() < 0.78
            // Orient waterfall toward the rider's viewing corridor so cascading mist curtains shine in view!
            let fallFacingAngle: Float = heroLat >= 0 ? Float.pi + rng.nextRange(-0.55, 0.55) : rng.nextRange(-0.55, 0.55)

            let hero = SkyIsland(
                id: nextIslandID,
                courseDistance: s,
                lateralOffset: heroLat,
                worldPosition: heroTopPos,
                topRadius: heroRadius,
                depth: heroDepth,
                heroTreeScale: heroTreeScale,
                canopyHeight: heroCanopyH,
                hasWaterfall: heroHasFall,
                waterfallAngle: fallFacingAngle,
                waterfallWidth: heroRadius * rng.nextRange(0.24, 0.42),
                waterfallDrop: max(22.0, heroAltAboveCloud + 8.0),
                isOuterVista: false,
                seed: rng.next()
            )
            if isIslandClear(hero, of: islands, padding: 14.0) {
                islands.append(hero)
                nextIslandID += 1
            }

            // 1B. Companion floating islet or high panoramic sanctuary on the opposite flank
            if rng.nextUnit() < 0.85 {
                let compS = min(maxDist - 30.0, s + rng.nextRange(18.0, 42.0))
                let compSample = course.sample(atDistance: Double(compS))
                let compRight = horizontalRight(from: compSample)
                let isHighSanctuary = rng.nextUnit() < 0.48
                let compLat = -heroSide * rng.nextRange(22.0, isHighSanctuary ? 78.0 : 72.0)
                let compCloudY = tempField.cloudSurfaceHeight(sample: compSample, lateral: compLat)
                let compRadius = isHighSanctuary ? rng.nextRange(11.0, 19.0) : rng.nextRange(7.5, 13.0)
                let compDepth = compRadius * rng.nextRange(1.20, 1.55)
                let compTreeScale = max(0.85, min(2.25, compRadius * rng.nextRange(0.115, 0.140)))
                let compCanopyH = min(2.8, compRadius * 0.19) + compTreeScale * SkyIsland.broadleafUnitHeight
                let compAlt = isHighSanctuary
                    ? rng.nextRange(52.0, 88.0)
                    : rng.nextRange(14.0, 34.0) + compDepth * 0.42
                let compTopPos = compSample.position + compRight * compLat + SIMD3<Float>(0, (compCloudY - compSample.position.y) + compAlt, 0)
                let compFallAngle: Float = compLat >= 0 ? Float.pi + rng.nextRange(-0.6, 0.6) : rng.nextRange(-0.6, 0.6)

                let comp = SkyIsland(
                    id: nextIslandID,
                    courseDistance: compS,
                    lateralOffset: compLat,
                    worldPosition: compTopPos,
                    topRadius: compRadius,
                    depth: compDepth,
                    heroTreeScale: compTreeScale,
                    canopyHeight: compCanopyH,
                    hasWaterfall: rng.nextUnit() < 0.62,
                    waterfallAngle: compFallAngle,
                    waterfallWidth: compRadius * rng.nextRange(0.22, 0.36),
                    waterfallDrop: max(20.0, min(68.0, compAlt * 0.92)),
                    isOuterVista: false,
                    seed: rng.next()
                )
                if isIslandClear(comp, of: islands, padding: 14.0) {
                    islands.append(comp)
                    nextIslandID += 1
                }
            }

            // 1C. Outer grand panoramic island framing the deep golden-hour horizon
            if rng.nextUnit() < 0.75 {
                let outerSide: Float = rng.nextUnit() < 0.5 ? -1.0 : 1.0
                let outerLat = outerSide * rng.nextRange(148.0, 245.0)
                let outerCloudY = tempField.cloudSurfaceHeight(sample: sample, lateral: outerLat)
                let outerRadius = rng.nextRange(16.0, 28.0)
                let outerDepth = outerRadius * rng.nextRange(1.30, 1.75)
                let outerTreeScale = max(0.85, min(2.45, outerRadius * rng.nextRange(0.115, 0.140)))
                let outerCanopyH = min(2.8, outerRadius * 0.19) + outerTreeScale * SkyIsland.broadleafUnitHeight
                let outerAlt = rng.nextRange(30.0, 108.0)
                let outerTopPos = sample.position + hRight * outerLat + SIMD3<Float>(0, (outerCloudY - sample.position.y) + outerAlt, 0)
                let outerFallAngle: Float = outerLat >= 0 ? Float.pi + rng.nextRange(-0.4, 0.4) : rng.nextRange(-0.4, 0.4)

                let outer = SkyIsland(
                    id: nextIslandID,
                    courseDistance: s + rng.nextRange(-15.0, 20.0),
                    lateralOffset: outerLat,
                    worldPosition: outerTopPos,
                    topRadius: outerRadius,
                    depth: outerDepth,
                    heroTreeScale: outerTreeScale,
                    canopyHeight: outerCanopyH,
                    hasWaterfall: rng.nextUnit() < 0.55,
                    waterfallAngle: outerFallAngle,
                    waterfallWidth: outerRadius * rng.nextRange(0.24, 0.38),
                    waterfallDrop: max(26.0, min(78.0, outerAlt * 0.85)),
                    isOuterVista: true,
                    seed: rng.next()
                )
                if isIslandClear(outer, of: islands, padding: 18.0) {
                    islands.append(outer)
                    nextIslandID += 1
                }
            }

            s += rng.nextRange(68.0, 96.0)
        }
        islands.sort { $0.courseDistance < $1.courseDistance }

        // 2. Updraft & Downdraft Thermal Columns (placed clear of island cores, alternating invitingly!)
        var nextThermalID = 0
        var ts: Float = 85.0
        var placeUpdraft = true
        while ts < maxDist - 60.0 {
            let sample = course.sample(atDistance: Double(ts))
            let hRight = horizontalRight(from: sample)
            let kind: SkyThermalKind = placeUpdraft ? .updraft : .downdraft
            placeUpdraft.toggle()

            // Try up to 6 candidate lateral offsets to keep the thermal column cleanly separated from islands
            var chosenLat: Float? = nil
            for attempt in 0..<6 {
                let candidateLat: Float
                if attempt == 0 {
                    candidateLat = rng.nextRange(-66.0, 66.0)
                } else {
                    let sign: Float = (attempt % 2 == 0) ? 1.0 : -1.0
                    candidateLat = sign * rng.nextRange(12.0, 78.0)
                }
                let baseCloudY = tempField.cloudSurfaceHeight(sample: sample, lateral: candidateLat)
                let basePos = sample.position + hRight * candidateLat + SIMD3<Float>(0, baseCloudY - sample.position.y, 0)
                let radius: Float = rng.nextRange(14.0, 18.5)
                let clearOfIslands = !islands.contains { isl in
                    guard abs(isl.courseDistance - ts) < isl.topRadius + radius + 14.0 else { return false }
                    let dx = isl.worldPosition.x - basePos.x
                    let dz = isl.worldPosition.z - basePos.z
                    return hypot(dx, dz) < isl.topRadius + radius * 0.72 + 4.0
                }
                if clearOfIslands {
                    chosenLat = candidateLat
                    let topY = baseCloudY + (kind == .updraft ? rng.nextRange(86.0, 106.0) : rng.nextRange(98.0, 114.0))
                    let peakRate: Float = kind == .updraft ? rng.nextRange(7.8, 10.4) : -rng.nextRange(6.8, 9.2)
                    thermals.append(SkyThermalZone(
                        id: nextThermalID,
                        kind: kind,
                        courseDistance: ts,
                        lateralOffset: candidateLat,
                        basePosition: basePos,
                        baseY: baseCloudY,
                        topY: topY,
                        radius: radius,
                        peakVerticalSpeedMS: peakRate
                    ))
                    nextThermalID += 1
                    break
                }
            }
            _ = chosenLat
            ts += rng.nextRange(96.0, 134.0)
        }
        thermals.sort { $0.courseDistance < $1.courseDistance }

        // 3. Sweeping Jet Streams (long curving horizontal wind lanes at varied mid & panoramic altitudes)
        var nextJetID = 0
        var js: Float = 115.0
        var jetSide: Float = -1.0
        while js < maxDist - 170.0 {
            let length = rng.nextRange(170.0, 275.0)
            let baseLat = jetSide * rng.nextRange(14.0, 62.0)
            jetSide = -jetSide
            let isHighJet = (nextJetID % 3 == 1)
            let altAboveCourse: Float = isHighJet ? rng.nextRange(46.0, 74.0) : rng.nextRange(15.0, 32.0)
            jetStreams.append(SkyJetStream(
                id: nextJetID,
                startDistance: js,
                endDistance: min(maxDist - 25.0, js + length),
                baseLateral: baseLat,
                lateralSwayAmp: rng.nextRange(10.0, 22.0),
                lateralSwayPhase: rng.nextRange(0.0, .pi * 2.0),
                altitudeAboveCourse: altAboveCourse,
                tubeRadius: rng.nextRange(12.0, 15.5),
                speedBoost: rng.nextRange(0.68, 0.88)
            ))
            nextJetID += 1
            js += length + rng.nextRange(70.0, 125.0)
        }

        return SkyIslandsField(
            course: course,
            seed: seedVal,
            islands: islands,
            thermals: thermals,
            jetStreams: jetStreams
        )
    }

    private static func isIslandClear(_ candidate: SkyIsland, of existing: [SkyIsland], padding: Float) -> Bool {
        for other in existing {
            if abs(other.courseDistance - candidate.courseDistance) > candidate.topRadius + other.topRadius + padding + 10.0 {
                continue
            }
            let dXZ = hypot(candidate.worldPosition.x - other.worldPosition.x, candidate.worldPosition.z - other.worldPosition.z)
            let minR = candidate.topRadius + other.topRadius + padding
            if dXZ < minR {
                // Allow vertical stacking only if cleanly separated vertically
                let vertGap = abs(candidate.worldPosition.y - other.worldPosition.y)
                if vertGap < max(candidate.depth + other.canopyHeight, other.depth + candidate.canopyHeight) + 12.0 {
                    return false
                }
            }
        }
        return true
    }

    /// Evaluates combined vertical thermal velocity (m/s) and normalized thermal signal at a 3D world position.
    public func evaluateThermal(atDistance s: Float, worldPos: SIMD3<Float>) -> (verticalSpeedMS: Float, activeKind: SkyThermalKind?) {
        var totalV: Float = 0
        var strongestAbs: Float = 0
        var strongestKind: SkyThermalKind? = nil
        for thermal in thermals {
            if thermal.courseDistance < s - thermal.radius - 28.0 { continue }
            if thermal.courseDistance > s + thermal.radius + 28.0 { break }
            let v = thermal.verticalVelocity(at: worldPos)
            if abs(v) > 0.01 {
                totalV += v
                if abs(v) > strongestAbs {
                    strongestAbs = abs(v)
                    strongestKind = thermal.kind
                }
            }
        }
        return (totalV, strongestAbs > 0.35 ? strongestKind : nil)
    }

    /// Evaluates active jet stream speed boost multiplier `(1.0 ... ~1.9)` at `(s, lateral, worldY)`.
    public func evaluateJetStream(atDistance s: Float, lateral: Float, worldY: Float) -> (intensity: Float, speedMultiplier: Float) {
        var maxIntensity: Float = 0
        var maxBoost: Float = 0
        for jet in jetStreams {
            if jet.endDistance < s - 10.0 { continue }
            if jet.startDistance > s + 10.0 { break }
            let res = jet.evaluateBoost(in: self, distance: s, lateral: lateral, worldY: worldY)
            if res.intensity > maxIntensity { maxIntensity = res.intensity }
            if res.boost > maxBoost { maxBoost = res.boost }
        }
        return (maxIntensity, 1.0 + maxBoost)
    }
}

/// Immutable per-frame flight telemetry snapshot passed to the Metal renderer and HUD.
public struct SkyFlightRenderState: Sendable, Equatable {
    /// True when populated by a live `SkyFlightController` or explicit flight test state.
    public var isInitialized: Bool
    /// Visual world distance along the Sky Islands corridor (may glide ahead of workout distance in jet streams).
    public var visualDistance: Double
    /// Lateral offset from course centerline in meters (`-` left, `+` right).
    public var lateralOffset: Float
    /// Rider world altitude above local cloud surface (meters).
    public var altitudeAboveClouds: Float
    /// Rider world Y position (meters).
    public var worldY: Float
    /// Current vertical climb/sink rate (m/s; positive = climbing in updraft, negative = sinking).
    public var verticalSpeedMS: Float
    /// Active visual speed multiplier from jet streams (`1.0` nominal, up to `~1.88` in jet streams).
    public var jetStreamMultiplier: Float
    /// Normalized jet stream slipstream immersion `[0...1]`.
    public var jetStreamIntensity: Float
    /// Active thermal draft (`updraft`, `downdraft`, or `nil`).
    public var activeThermal: SkyThermalKind?
    /// Wing bank/roll angle in radians (`+` bank right, `-` bank left).
    public var bankAngle: Float
    /// Flight pitch angle in radians (`+` nose up, `-` nose down).
    public var pitchAngle: Float
    /// Aerodynamic shear deflection intensity `[0...1]` when sliding past a sky island.
    public var shearIntensity: Float
    /// Direction of shear push (`-1` pushed left, `+1` pushed right, `0` none).
    public var shearDirection: Float
    /// Current user steering input (`-1` left, `0` neutral, `+1` right).
    public var steerInput: Float

    public static let `default` = SkyFlightRenderState(
        isInitialized: false,
        visualDistance: 0,
        lateralOffset: 0,
        altitudeAboveClouds: 12.0,
        worldY: 32.0,
        verticalSpeedMS: 0,
        jetStreamMultiplier: 1.0,
        jetStreamIntensity: 0,
        activeThermal: nil,
        bankAngle: 0,
        pitchAngle: 0,
        shearIntensity: 0,
        shearDirection: 0,
        steerInput: 0
    )
}

/// Stateful, pure aerodynamic flight controller for Sky Islands:
/// handles lateral steering, thermal updrafts/downdrafts, bounded jet-stream visual speed boost,
/// exact rendered-cloud-mesh skimming, and analytical non-penetrating shear deflection around sky islands.
public struct SkyFlightController: Sendable {
    /// Maximum visual lead (meters) accumulated by jet streams ahead of workout progress so the cloudscape stays aligned with current effort.
    public static let maxJetVisualLeadMeters: Double = 120.0
    public private(set) var visualDistance: Double = 0
    /// Bounded visual lead ahead of baseline workout progress accumulated during jet streams.
    public private(set) var visualDistanceLead: Double = 0
    public private(set) var lateralOffset: Float = 0
    public private(set) var lateralVelocity: Float = 0
    /// Rider altitude offset relative to course spline Y (allows smooth flight over cloud gaps).
    public private(set) var altitudeOffsetFromCourse: Float = 14.0
    public private(set) var verticalVelocity: Float = 0
    public private(set) var jetStreamMultiplier: Float = 1.0
    public private(set) var jetStreamIntensity: Float = 0.0
    public private(set) var bankAngle: Float = 0.0
    public private(set) var pitchAngle: Float = 0.0
    public private(set) var shearIntensity: Float = 0.0
    public private(set) var shearDirection: Float = 0.0
    public private(set) var activeThermal: SkyThermalKind? = nil
    public private(set) var lastAltitudeAboveClouds: Float = 14.0
    public private(set) var lastWorldY: Float = 34.0

    public init() {}

    public mutating func reset(toCourseDistance distance: Double, field: SkyIslandsField) {
        visualDistance = max(0, distance)
        visualDistanceLead = 0
        lateralOffset = 0
        lateralVelocity = 0
        verticalVelocity = 0
        jetStreamMultiplier = 1.0
        jetStreamIntensity = 0
        bankAngle = 0
        pitchAngle = 0
        shearIntensity = 0
        shearDirection = 0
        activeThermal = nil

        let wrappedS = Float(field.course.rideCourseDistance(forDistance: visualDistance))
        let sample = field.course.sample(atDistance: Double(wrappedS))
        let hRight = SkyIslandsField.horizontalRight(from: sample)
        let maxLatBound = SkyIslandsField.maxSteerLateralMeters
        var spawnLat: Float = 0.0
        var spawnY = max(
            sample.position.y + 14.0,
            field.renderedCloudSurfaceHeight(
                atDistance: wrappedS,
                lateral: 0,
                worldXZ: SIMD2<Float>(sample.position.x, sample.position.z)
            ) + 12.0
        )

        // Ensure seeking/switching worlds never spawns the winged bike inside a floating island's rock or canopy
        let hardWingMargin: Float = 2.8
        for _ in 0..<2 {
            for island in field.islands {
                if island.courseDistance < wrappedS - island.topRadius * 1.8 - 40.0 { continue }
                if island.courseDistance > wrappedS + island.topRadius * 1.8 + 40.0 { break }
                let hullR = island.hullRadius(atLocalY: spawnY - island.worldPosition.y)
                guard hullR > 0.1 else { continue }
                let hardR = hullR + hardWingMargin
                let relX = sample.position.x - island.worldPosition.x
                let relZ = sample.position.z - island.worldPosition.z
                let latCenter = -(relX * hRight.x + relZ * hRight.z)
                let perpSq = max(0.0, (relX * relX + relZ * relZ) - latCenter * latCenter)
                guard perpSq < hardR * hardR else { continue }
                let dLat = spawnLat - latCenter
                guard perpSq + dLat * dLat < hardR * hardR else { continue }

                let halfSpan = sqrt(max(0.0, hardR * hardR - perpSq))
                let exitLeft = latCenter - halfSpan - 0.5
                let exitRight = latCenter + halfSpan + 0.5
                let maxHardR = island.topRadius * 1.44 + hardWingMargin
                let leftOK = (min(latCenter, island.lateralOffset) - max(hardR, maxHardR) - 0.5) >= -maxLatBound && exitLeft >= -maxLatBound
                let rightOK = (max(latCenter, island.lateralOffset) + max(hardR, maxHardR) + 0.5) <= maxLatBound && exitRight <= maxLatBound
                if leftOK && rightOK {
                    spawnLat = abs(exitLeft - spawnLat) <= abs(exitRight - spawnLat) ? exitLeft : exitRight
                } else if leftOK {
                    spawnLat = exitLeft
                } else if rightOK {
                    spawnLat = exitRight
                } else {
                    spawnY = max(spawnY, island.worldPosition.y + island.canopyHeight + 4.0)
                }
            }
        }
        let spawnXZ = SIMD2<Float>(sample.position.x + hRight.x * spawnLat, sample.position.z + hRight.z * spawnLat)
        let finalCloudY = field.renderedCloudSurfaceHeight(atDistance: wrappedS, lateral: spawnLat, worldXZ: spawnXZ)
        spawnY = max(spawnY, finalCloudY + SkyIslandsField.minCloudClearanceMeters)
        lateralOffset = max(-maxLatBound, min(maxLatBound, spawnLat))
        altitudeOffsetFromCourse = spawnY - sample.position.y
        lastWorldY = spawnY
        lastAltitudeAboveClouds = max(0, spawnY - finalCloudY)
    }

    public func makeRenderState(steerInput: Float) -> SkyFlightRenderState {
        SkyFlightRenderState(
            isInitialized: true,
            visualDistance: visualDistance,
            lateralOffset: lateralOffset,
            altitudeAboveClouds: lastAltitudeAboveClouds,
            worldY: lastWorldY,
            verticalSpeedMS: verticalVelocity,
            jetStreamMultiplier: jetStreamMultiplier,
            jetStreamIntensity: jetStreamIntensity,
            activeThermal: activeThermal,
            bankAngle: bankAngle,
            pitchAngle: pitchAngle,
            shearIntensity: shearIntensity,
            shearDirection: shearDirection,
            steerInput: steerInput
        )
    }

    /// Advances Sky Islands flight physics by `dt` seconds using bounded substeps so 4x/12x playback
    /// and temporary frame hitches never discard simulation time or tunnel through islands.
    /// When `anchorCourseDistance` is supplied, `visualDistance` stays strictly anchored to `anchorCourseDistance + visualDistanceLead`.
    public mutating func step(
        dt: Float,
        baseForwardSpeedMS: Float,
        steerInput: Float,
        isPaused: Bool,
        field: SkyIslandsField,
        anchorCourseDistance: Double? = nil
    ) {
        var remaining = max(0.0, min(4.0, dt))
        guard remaining > 0 else { return }
        if isPaused {
            stepSubstep(dt: min(0.05, remaining), baseForwardSpeedMS: 0, steerInput: steerInput, isPaused: true, field: field)
            return
        }
        let maxSubstep: Float = 0.05
        let totalTime = remaining
        let startAnchor = anchorCourseDistance.map { max(0.0, $0 - Double(max(0.0, baseForwardSpeedMS) * totalTime)) }
        var elapsedSub: Float = 0
        while remaining > 1e-6 {
            let h = min(maxSubstep, remaining)
            elapsedSub += h
            let stepAnchor: Double?
            if let anchorCourseDistance, let startAnchor, totalTime > 1e-6 {
                let frac = Double(elapsedSub / totalTime)
                stepAnchor = startAnchor + (anchorCourseDistance - startAnchor) * frac
            } else {
                stepAnchor = nil
            }
            stepSubstep(
                dt: h,
                baseForwardSpeedMS: baseForwardSpeedMS,
                steerInput: steerInput,
                isPaused: false,
                field: field,
                anchorCourseDistance: stepAnchor
            )
            remaining -= h
        }
    }

    private mutating func stepSubstep(
        dt clampedDt: Float,
        baseForwardSpeedMS: Float,
        steerInput: Float,
        isPaused: Bool,
        field: SkyIslandsField,
        anchorCourseDistance: Double? = nil
    ) {
        let safeBaseSpeed = isPaused ? 0.0 : max(0.0, baseForwardSpeedMS)
        let wrappedS = Float(field.course.rideCourseDistance(forDistance: visualDistance))
        let curSample = field.course.sample(atDistance: Double(wrappedS))
        let hRight = SkyIslandsField.horizontalRight(from: curSample)
        let curWorldY = curSample.position.y + altitudeOffsetFromCourse
        let curWorldPos = SIMD3<Float>(
            curSample.position.x + hRight.x * lateralOffset,
            curWorldY,
            curSample.position.z + hRight.z * lateralOffset
        )

        if isPaused {
            let cloudY = field.renderedCloudSurfaceHeight(
                atDistance: wrappedS,
                lateral: lateralOffset,
                worldXZ: SIMD2<Float>(curWorldPos.x, curWorldPos.z)
            )
            lastWorldY = curWorldY
            lastAltitudeAboveClouds = max(0, curWorldY - cloudY)
            return
        }

        // 1. Jet Stream evaluation: boosts visual flight speed smoothly without altering ERG or workout timers.
        //    Every boost delta (including the decay tail outside jets!) is accounted in `visualDistanceLead`,
        //    strictly capped at `maxJetVisualLeadMeters` and gently reconciled outside jets.
        let jetEval = field.evaluateJetStream(atDistance: wrappedS, lateral: lateralOffset, worldY: curWorldY)
        let jetRate: Float = jetEval.speedMultiplier > jetStreamMultiplier ? 2.8 : 1.35
        let jetBlend = 1.0 - exp(-clampedDt * jetRate)
        jetStreamMultiplier += (jetEval.speedMultiplier - jetStreamMultiplier) * jetBlend
        jetStreamIntensity += (jetEval.intensity - jetStreamIntensity) * (1.0 - exp(-clampedDt * 4.0))

        let baseAdvance = Double(safeBaseSpeed * clampedDt)
        let rawBoostDelta = Double(safeBaseSpeed * max(0.0, jetStreamMultiplier - 1.0) * clampedDt)
        let bleed: Double
        if jetEval.intensity <= 0.05 && visualDistanceLead > 0.0 {
            bleed = min(visualDistanceLead + rawBoostDelta, Double(min(1.5, safeBaseSpeed * 0.12)) * Double(clampedDt))
        } else {
            bleed = 0.0
        }
        let nextLead = max(0.0, min(Self.maxJetVisualLeadMeters, visualDistanceLead + rawBoostDelta - bleed))
        let actualLeadDelta = nextLead - visualDistanceLead
        visualDistanceLead = nextLead
        if let anchorCourseDistance {
            visualDistance = anchorCourseDistance + visualDistanceLead
        } else {
            visualDistance += max(0.0, baseAdvance + actualLeadDelta)
        }

        let nextWrappedS = Float(field.course.rideCourseDistance(forDistance: visualDistance))
        let nextSample = field.course.sample(atDistance: Double(nextWrappedS))
        let nextRight = SkyIslandsField.horizontalRight(from: nextSample)

        // 2. Lateral steering with crisp aerodynamic authority & gentle corridor edge cushion
        let maxLatSpeed: Float = 17.5 + max(0, (jetStreamMultiplier - 1.0) * 6.0)
        let targetSteerVel = max(-1.0, min(1.0, steerInput)) * maxLatSpeed
        let steerAccelRate: Float = abs(steerInput) > 0.05 ? 4.2 : 3.0
        lateralVelocity += (targetSteerVel - lateralVelocity) * (1.0 - exp(-clampedDt * steerAccelRate))

        let maxLatBound = SkyIslandsField.maxSteerLateralMeters
        let edgeMargin: Float = maxLatBound - 12.0
        if abs(lateralOffset) > edgeMargin {
            let excess = (abs(lateralOffset) - edgeMargin) / 12.0
            let inwardSign: Float = lateralOffset > 0 ? -1.0 : 1.0
            lateralVelocity += inwardSign * excess * 26.0 * clampedDt
        }

        lateralOffset += lateralVelocity * clampedDt
        lateralOffset = max(-maxLatBound, min(maxLatBound, lateralOffset))

        // 3. Updrafts & Downdrafts + buoyant cloud-mountain skimming against exact rendered cloud triangles
        let thermalEval = field.evaluateThermal(atDistance: nextWrappedS, worldPos: curWorldPos)
        activeThermal = thermalEval.activeKind

        var targetVertVel: Float = thermalEval.verticalSpeedMS
        if abs(targetVertVel) < 0.05 {
            targetVertVel = 0.0
        }
        let vertResponse: Float = abs(thermalEval.verticalSpeedMS) > 0.1 ? 3.2 : 2.1
        verticalVelocity += (targetVertVel - verticalVelocity) * (1.0 - exp(-clampedDt * vertResponse))

        var nextWorldY = nextSample.position.y + altitudeOffsetFromCourse + verticalVelocity * clampedDt

        let initialXZ = SIMD2<Float>(
            nextSample.position.x + nextRight.x * lateralOffset,
            nextSample.position.z + nextRight.z * lateralOffset
        )
        let nextCloudY = field.renderedCloudSurfaceHeight(atDistance: nextWrappedS, lateral: lateralOffset, worldXZ: initialXZ)
        let minAllowedY = nextCloudY + SkyIslandsField.minCloudClearanceMeters
        let maxAllowedY = nextCloudY + SkyIslandsField.maxAltitudeAboveCloudMeters
        if nextWorldY < minAllowedY {
            let liftNeeded = minAllowedY - nextWorldY
            nextWorldY = minAllowedY
            verticalVelocity = max(verticalVelocity, min(8.0, liftNeeded / max(0.05, clampedDt) * 0.45))
        } else if nextWorldY > maxAllowedY {
            nextWorldY = maxAllowedY
            if verticalVelocity > 0 { verticalVelocity *= 0.5 }
        }

        // 4. Analytical Aerodynamic Shear Forces around Sky Islands with lookahead & full-diameter feasibility!
        //    Checking full-diameter corridor feasibility (`latCenter ± hardR`) early prevents mid-passage side flips/teleports.
        var shearPeak: Float = 0.0
        var shearSigned: Float = 0.0
        let boundaryThickness: Float = 10.5
        let hardWingMargin: Float = 2.6

        for pass in 0..<2 {
            for island in field.islands {
                if island.courseDistance < nextWrappedS - island.topRadius * 1.8 - 65.0 { continue }
                if island.courseDistance > nextWrappedS + island.topRadius * 1.8 + 85.0 { break }

                let localY = nextWorldY - island.worldPosition.y
                let hullR = island.hullRadius(atLocalY: localY)
                guard hullR > 0.1 else { continue }

                let outerR = hullR + boundaryThickness
                let hardR = hullR + hardWingMargin

                // Solve exact horizontal distance along lateral line p(lat) = nextSample.position + nextRight * lat
                let relX = nextSample.position.x - island.worldPosition.x
                let relZ = nextSample.position.z - island.worldPosition.z
                let latCenter = -(relX * nextRight.x + relZ * nextRight.z)
                let perpSq = max(0.0, (relX * relX + relZ * relZ) - latCenter * latCenter)

                // Check conservative full-island feasibility using static max radius & canonical island offset
                // so feasibility NEVER flips mid-passage due to curve rotation or altitude climb!
                let maxHardR = island.topRadius * 1.44 + hardWingMargin
                let fullLeftFeasible = (min(latCenter, island.lateralOffset) - max(hardR, maxHardR) - 0.5) >= -maxLatBound
                let fullRightFeasible = (max(latCenter, island.lateralOffset) + max(hardR, maxHardR) + 0.5) <= maxLatBound
                let edgeInwardOnly = (fullLeftFeasible != fullRightFeasible)

                // Extend longitudinal lookahead strictly for edge-pinned islands AHEAD of the rider (~48m bow wave)
                let isAheadOfRider = island.courseDistance >= nextWrappedS - hardR
                let bowLookahead: Float = (edgeInwardOnly && isAheadOfRider) ? 48.0 : 0.0
                let effectiveOuterR = max(outerR, maxHardR + boundaryThickness) + bowLookahead
                guard perpSq < effectiveOuterR * effectiveOuterR else { continue }

                if edgeInwardOnly && isAheadOfRider && pass == 0 {
                    // Only one side fits past this island's full width: smoothly peel toward the feasible inward side
                    // well before arrival so the rider glides around smoothly without any sudden lateral snap!
                    let inwardDir: Float = fullLeftFeasible ? -1.0 : 1.0
                    let safeMarginR = max(hardR, maxHardR) + 1.4
                    let targetSafeLat = fullLeftFeasible
                        ? (min(latCenter, island.lateralOffset) - safeMarginR)
                        : (max(latCenter, island.lateralOffset) + safeMarginR)
                    let onBlockedSide = (inwardDir < 0) ? (lateralOffset > targetSafeLat) : (lateralOffset < targetSafeLat)
                    let longitudinalDist = sqrt(perpSq)
                    let aheadFactor = 1.0 - smoothstepFloat(safeMarginR, safeMarginR + bowLookahead + 10.0, longitudinalDist)
                    if onBlockedSide && aheadFactor > 0.01 {
                        let needDelta = abs(targetSafeLat - lateralOffset)
                        let urgency = min(1.0, aheadFactor * (0.55 + needDelta / 16.0))
                        shearPeak = max(shearPeak, urgency)
                        shearSigned = inwardDir * urgency
                        let desiredVel = inwardDir * min(28.0, 12.0 + needDelta * 1.25)
                        lateralVelocity += (desiredVel - lateralVelocity) * (1.0 - exp(-clampedDt * (5.5 + 9.0 * aheadFactor)))
                        let stepMove = max(-1.8, min(1.8, lateralVelocity * clampedDt * 0.65))
                        lateralOffset = max(-maxLatBound, min(maxLatBound, lateralOffset + stepMove))
                    }
                }

                let curDLat = lateralOffset - latCenter
                let curDistXZ = sqrt(perpSq + curDLat * curDLat)
                guard curDistXZ < outerR else { continue }

                let hardHalfSpan = (perpSq < hardR * hardR) ? sqrt(max(0.0, hardR * hardR - perpSq)) : 0.0
                let exitLeft = latCenter - hardHalfSpan - 0.25
                let exitRight = latCenter + hardHalfSpan + 0.25
                let leftFeasible = fullLeftFeasible && (exitLeft >= -maxLatBound)
                let rightFeasible = fullRightFeasible && (exitRight <= maxLatBound)

                let radialLat: Float
                if leftFeasible && !rightFeasible {
                    radialLat = -1.0
                } else if rightFeasible && !leftFeasible {
                    radialLat = 1.0
                } else if abs(curDLat) > 0.35 {
                    radialLat = curDLat >= 0 ? 1.0 : -1.0
                } else if abs(lateralVelocity) > 0.6 {
                    radialLat = lateralVelocity >= 0 ? 1.0 : -1.0
                } else {
                    radialLat = (latCenter >= 0) ? -1.0 : 1.0
                }

                let t = max(0.0, min(1.0, (outerR - curDistXZ) / max(0.5, outerR - hardR)))
                let smoothT = t * t * (3.0 - 2.0 * t)
                if smoothT > shearPeak {
                    shearPeak = smoothT
                    shearSigned = radialLat * smoothT
                }

                if pass == 0 {
                    let shearAccel = (22.0 + safeBaseSpeed * 1.6) * smoothT
                    lateralVelocity += radialLat * shearAccel * clampedDt
                    lateralOffset += radialLat * shearAccel * clampedDt * 0.55
                    lateralOffset = max(-maxLatBound, min(maxLatBound, lateralOffset))
                }

                // Exact analytical non-penetration safety floor
                let postDLat = lateralOffset - latCenter
                let postDistSq = perpSq + postDLat * postDLat
                if postDistSq < hardR * hardR {
                    let targetLat: Float
                    if radialLat < 0 && leftFeasible {
                        targetLat = exitLeft
                    } else if radialLat > 0 && rightFeasible {
                        targetLat = exitRight
                    } else if leftFeasible {
                        targetLat = exitLeft
                    } else if rightFeasible {
                        targetLat = exitRight
                    } else {
                        nextWorldY = max(nextWorldY, island.worldPosition.y + island.canopyHeight + 3.8)
                        targetLat = lateralOffset
                    }
                    lateralOffset = max(-maxLatBound, min(maxLatBound, targetLat))
                    let pushDir: Float = targetLat >= latCenter ? 1.0 : -1.0
                    if lateralVelocity * pushDir < 3.0 {
                        lateralVelocity = pushDir * 3.0
                    }
                    shearPeak = 1.0
                    shearSigned = pushDir
                }
            }
        }

        // Re-clamp vertical clearance against exact rendered cloud mesh triangles at final post-shear world XZ
        let finalXZ = SIMD2<Float>(
            nextSample.position.x + nextRight.x * lateralOffset,
            nextSample.position.z + nextRight.z * lateralOffset
        )
        let finalCloudY = field.renderedCloudSurfaceHeight(atDistance: nextWrappedS, lateral: lateralOffset, worldXZ: finalXZ)
        if nextWorldY < finalCloudY + SkyIslandsField.minCloudClearanceMeters {
            nextWorldY = finalCloudY + SkyIslandsField.minCloudClearanceMeters
        }
        altitudeOffsetFromCourse = nextWorldY - nextSample.position.y
        lastWorldY = nextWorldY
        lastAltitudeAboveClouds = max(0, nextWorldY - finalCloudY)

        // 5. Smooth aerodynamic wing bank & pitch angles
        let steerBank = max(-0.44, min(0.44, lateralVelocity * 0.024 + shearSigned * 0.16))
        bankAngle += (steerBank - bankAngle) * (1.0 - exp(-clampedDt * 7.5))

        let slopePitch = atan(Float(nextSample.grade)) * 0.65
        let climbPitch = max(-0.30, min(0.32, verticalVelocity * 0.030))
        let targetPitch = max(-0.34, min(0.36, slopePitch + climbPitch))
        pitchAngle += (targetPitch - pitchAngle) * (1.0 - exp(-clampedDt * 5.5))

        let shearBlend = 1.0 - exp(-clampedDt * (shearPeak > shearIntensity ? 10.0 : 4.5))
        shearIntensity += (shearPeak - shearIntensity) * shearBlend
        shearDirection += (shearSigned - shearDirection) * shearBlend
    }
}

@inline(__always)
private func smoothstepFloat(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
    let denom = max(1e-6, edge1 - edge0)
    let t = max(0.0, min(1.0, (x - edge0) / denom))
    return t * t * (3.0 - 2.0 * t)
}

/// Fast deterministic SplitMix64 PRNG for reproducible sky-island archipelagos.
private struct SkySplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func nextUnit() -> Float {
        Float(next() >> 40) / Float(1 << 24)
    }

    mutating func nextRange(_ lo: Float, _ hi: Float) -> Float {
        lo + (hi - lo) * nextUnit()
    }
}
