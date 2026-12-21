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

    /// Conservative tree archetype bounds at scale 1.0 covering broadleaf, birch, and conifer variants.
    public static let broadleafUnitHeight: Float = 14.8
    public static let broadleafUnitCrownRadius: Float = 6.2
    public static let maxCompanionScaleRatio: Float = 0.70
    public static let maxCompanionRadialFrac: Float = 0.64
    public static let maxHeroOffsetFrac: Float = 0.24

    /// Deterministic radial outline noise shared by island plateau contours, cliff rock, waterfalls & flora.
    public static func radialNoise(angle: Float, ringFrac: Float, seed: UInt64) -> Float {
        let s1 = Float(seed & 0x3FF) * 0.013
        let s2 = Float((seed >> 10) & 0x3FF) * 0.017
        let s3 = Float((seed >> 20) & 0x3FF) * 0.019
        let lobe1 = sin(angle * 3.0 + s1 + ringFrac * 1.4) * 0.13
        let lobe2 = cos(angle * 5.0 - s2 + ringFrac * 2.2) * 0.075
        let lobe3 = sin(angle * 7.0 + s3 - ringFrac * 3.1) * 0.038
        return 1.0 + lobe1 + lobe2 + lobe3
    }

    /// Deterministic highland pond center (island-local XZ), radius (meters) & water elevation feeding the island's brook/waterfall.
    public var pondSpec: (center: SIMD2<Float>, radius: Float, waterY: Float) {
        let s0 = Float((seed >> 5) & 0xFF) / 255.0
        let s1 = Float((seed >> 13) & 0xFF) / 255.0
        let s2 = Float((seed >> 21) & 0xFF) / 255.0
        // Offset the spring pond opposite the waterfall lip so a meandering stream winds gracefully across the meadow!
        let baseAng: Float = hasWaterfall
            ? (waterfallAngle + .pi + (s0 - 0.5) * 0.85)
            : (s0 * .pi * 2.0)
        let offsetFrac: Float = hasWaterfall ? (0.16 + s1 * 0.14) : (0.06 + s1 * 0.14)
        let c = SIMD2<Float>(cos(baseAng) * topRadius * offsetFrac, sin(baseAng) * topRadius * offsetFrac)
        let r = topRadius * (0.20 + s2 * 0.08)
        let baseDome = max(0.0, 1.0 - offsetFrac * offsetFrac) * min(6.2, topRadius * 0.15)
        let waterY = max(0.55, baseDome - 0.50)
        return (c, r, waterY)
    }

    /// Shared meandering brook path geometry from the highland spring pond to the waterfall rim spillway.
    /// Used identically by terrain carving (`topSurfaceSample`) and water mesh generation (`SkyIslandsMeshBuilder`).
    public func brookPathSpec() -> (origin: SIMD2<Float>, dir: SIMD2<Float>, perp: SIMD2<Float>, length: Float, pondWaterY: Float, s2: Float, meanderSign: Float) {
        let pond = pondSpec
        let dir = SIMD2<Float>(cos(waterfallAngle), sin(waterfallAngle))
        let lipRim = topRadius * Self.radialNoise(angle: waterfallAngle, ringFrac: 0.0, seed: seed) * 1.03
        let lipPt = dir * lipRim
        let seg = lipPt - pond.center
        let segLen = max(2.0, simd_length(seg))
        let segDir = seg / segLen
        let segPerp = SIMD2<Float>(-segDir.y, segDir.x)
        let s2 = Float((seed >> 10) & 0x3FF) * 0.029
        let meanderSign: Float = ((seed & 1) == 0) ? 1.0 : -1.0
        return (pond.center, segDir, segPerp, segLen, pond.waterY, s2, meanderSign)
    }

    /// Deterministic lobed shoreline radius of the highland spring pond at angle `ang` (radians) around `pondSpec.center`.
    /// Shared by terrain carving, pond water disc generation, and the meandering brook outlet start `brookOutletU`.
    public func pondBoundaryRadius(atAngle ang: Float) -> Float {
        let s1 = Float(seed & 0x3FF) * 0.023
        let s2 = Float((seed >> 10) & 0x3FF) * 0.029
        let lobe = 1.0 + sin(ang * 2.0 + s1) * 0.14 + cos(ang * 3.0 - s2) * 0.09
        return max(2.2, pondSpec.radius * lobe)
    }

    /// Normalized brook coordinate `u` where the meandering brook leaves the actual lobed pond shoreline.
    public func brookOutletU() -> Float {
        let spec = brookPathSpec()
        let outletAng = atan2(spec.dir.y, spec.dir.x)
        let lobedR = pondBoundaryRadius(atAngle: outletAng)
        return max(0.05, min(0.62, (lobedR * 0.94) / max(2.0, spec.length)))
    }

    /// Evaluates the shared brook centerline point, surface water elevation, and half-width at normalized `u in [0...1]`.
    public func brookSample(atU uRaw: Float) -> (centerXZ: SIMD2<Float>, waterY: Float, halfWidth: Float, perp: SIMD2<Float>) {
        let u = max(0.0, min(1.0, uRaw))
        let spec = brookPathSpec()
        let uStart = brookOutletU()
        let tDown = max(0.0, min(1.0, (u - uStart) / max(0.1, 1.0 - uStart)))
        let meanderAmp = topRadius * 0.085 * sin(tDown * .pi)
        let meander = sin(tDown * .pi * 2.0 + spec.s2 * 0.5) * meanderAmp * spec.meanderSign
        let centerXZ = spec.origin + spec.dir * (u * spec.length) + spec.perp * meander
        // Stay level with the spring pond across the outlet (`u <= uStart`), then slope smoothly down to the waterfall lip!
        let waterY = spec.pondWaterY * (1.0 - tDown * tDown) + (-0.28) * (tDown * tDown)
        let halfWidth = max(2.8, waterfallWidth * (0.46 + 0.12 * tDown))
        return (centerXZ, waterY, halfWidth, spec.perp)
    }

    /// Conservative analytical upper bound of the smoothly contoured top ground elevation above `worldPosition.y`.
    public var maxTopSurfaceHeight: Float {
        min(6.2, topRadius * 0.15) + min(3.2, topRadius * 0.085) + min(1.3, topRadius * 0.036) + 0.65
    }

    /// Strict conservative maximum horizontal hull radius across all vertical levels `localY` of this island.
    public var maxHullRadius: Float {
        let rockPeak = topRadius * 1.48 // strictly >= 1.05 * 1.40 = 1.47 cliff overhang bulge
        let heroPeak = topRadius * Self.maxHeroOffsetFrac + heroTreeScale * Self.broadleafUnitCrownRadius
        let compPeak = topRadius * Self.maxCompanionRadialFrac + heroTreeScale * Self.maxCompanionScaleRatio * Self.broadleafUnitCrownRadius
        return max(rockPeak, max(heroPeak, compPeak)) + 0.15
    }

    private var hullTopLimit: Float { canopyHeight + 5.0 }
    private var hullBotLimit: Float { -depth - 4.5 }

    /// Evaluates the conservative maximum hull radius across a vertical interval `[minLocalY, maxLocalY]`
    /// (e.g., spanning a banked 10m Gossamer airplane's fuselage & raised wingtips).
    public func maxHullRadius(inLocalYRange minLocalY: Float, _ maxLocalY: Float) -> Float {
        let lo = min(minLocalY, maxLocalY)
        let hi = max(minLocalY, maxLocalY)
        if hi < hullBotLimit || lo > hullTopLimit { return 0 }
        var best = max(hullRadius(atLocalY: lo), hullRadius(atLocalY: hi))
        let mid = 0.5 * (lo + hi)
        best = max(best, hullRadius(atLocalY: mid))
        // Always check critical cliff/rim inflection heights if they lie inside [lo, hi]
        let rimLipY: Float = 0.0
        let mossBulgeY: Float = -0.07 * depth
        if rimLipY >= lo && rimLipY <= hi {
            best = max(best, hullRadius(atLocalY: rimLipY))
        }
        if mossBulgeY >= lo && mossBulgeY <= hi {
            best = max(best, hullRadius(atLocalY: mossBulgeY))
        }
        return best
    }

    /// Evaluates the smoothly contoured grassy plateau height, bank moisture `[0...1]`, and water depth (`>0` inside pond/stream)
    /// at island-local `(localX, localZ)`. Shared 1:1 between terrain mesh, water mesh, waterfall lip, and flora placement!
    public func topSurfaceSample(localX: Float, localZ: Float) -> (y: Float, moisture: Float, waterDepth: Float) {
        let r = hypot(localX, localZ)
        let ang = atan2(localZ, localX)
        let rimScale = max(0.70, Self.radialNoise(angle: ang, ringFrac: 0.0, seed: seed))
        let rNorm = min(1.06, r / max(1.0, topRadius * rimScale))

        let s1 = Float(seed & 0x3FF) * 0.023
        let s2 = Float((seed >> 10) & 0x3FF) * 0.029
        let s3 = Float((seed >> 20) & 0x3FF) * 0.031

        // 1. Pond & brook proximity masks computed first so surrounding hills calm smoothly into water banks (zero floating water!)
        let pond = pondSpec
        let dp = SIMD2<Float>(localX - pond.center.x, localZ - pond.center.y)
        let pondAng = atan2(dp.y, dp.x)
        let pondR = pondBoundaryRadius(atAngle: pondAng)
        let dPond = hypot(dp.x, dp.y)
        let pondBedMask = 1.0 - smoothstepFloat(pondR * 0.72, pondR * 0.96, dPond)
        let pondEmbankMask = 1.0 - smoothstepFloat(pondR * 1.16, pondR * 1.78, dPond)
        let pondWaterMask = 1.0 - smoothstepFloat(pondR * 0.92, pondR * 1.06, dPond)

        var chBedMask: Float = 0.0
        var chEmbankMask: Float = 0.0
        var chWaterMask: Float = 0.0
        var chWaterY: Float = pond.waterY
        if hasWaterfall {
            let spec = brookPathSpec()
            let rel = SIMD2<Float>(localX, localZ) - spec.origin
            let u = simd_dot(rel, spec.dir) / spec.length
            if u >= -0.06 && u <= 1.08 {
                let uClamped = max(0.0, min(1.0, u))
                let bs = brookSample(atU: uClamped)
                let across = abs(simd_dot(SIMD2<Float>(localX, localZ) - bs.centerXZ, bs.perp))
                let endEnv = smoothstepFloat(-0.04, 0.08, u) * (1.0 - smoothstepFloat(1.03, 1.08, u))
                chBedMask = (1.0 - smoothstepFloat(bs.halfWidth * 0.62, bs.halfWidth * 0.96, across)) * endEnv
                chEmbankMask = (1.0 - smoothstepFloat(bs.halfWidth * 1.16, bs.halfWidth * 2.30, across)) * endEnv
                chWaterMask = (1.0 - smoothstepFloat(bs.halfWidth * 0.88, bs.halfWidth * 1.08, across)) * endEnv
                chWaterY = bs.waterY
            }
        }

        // 2. Gently domed highland meadow plateau with smooth terraced rolling hills (faded cleanly near water banks)
        let waterCalm = max(pondEmbankMask, chEmbankMask)
        let domeAmp = min(6.2, topRadius * 0.15)
        let dome = max(0.0, 1.0 - rNorm * rNorm) * domeAmp
        let hillEnv = (1.0 - smoothstepFloat(0.58, 1.00, rNorm)) * (1.0 - waterCalm * 0.92)
        let freq1 = 2.6 / max(12.0, topRadius)
        let freq2 = 5.4 / max(12.0, topRadius)
        let hill1 = sin(localX * freq1 + s1) * cos(localZ * freq1 - s2) * min(3.2, topRadius * 0.085)
        let hill2 = sin((localX * 0.74 + localZ * 0.67) * freq2 + s3) * min(1.3, topRadius * 0.036)
        let terraceWave = sin(rNorm * .pi * 2.5 + s1 * 0.4) * 0.30 * hillEnv
        var y = dome + (hill1 + hill2) * hillEnv + terraceWave

        // Frame pond & brook shorelines cleanly above their water surfaces so water NEVER floats above the meadow!
        let pondBankFloor = pond.waterY + 0.34
        y = y * (1.0 - pondEmbankMask) + max(y, pondBankFloor) * pondEmbankMask
        if chEmbankMask > 0.001 {
            let brookBankFloor = chWaterY + 0.32
            y = y * (1.0 - chEmbankMask) + max(y, brookBankFloor) * chEmbankMask
        }

        // Carve smooth deep pond basin & meandering brook trough cleanly below their water levels
        let pondBedTarget = pond.waterY - (0.55 + 0.85 * (1.0 - smoothstepFloat(0.0, pondR * 0.82, dPond)))
        y = y * (1.0 - pondBedMask) + min(y, pondBedTarget) * pondBedMask
        if chBedMask > 0.001 {
            let brookBedTarget = chWaterY - 1.10
            y = y * (1.0 - chBedMask) + min(y, brookBedTarget) * chBedMask
        }

        // Gentle overhang roll-off right at the outer dry turf lip (skip inside brook spillway so channel banks stay crisp)
        let rimRoll = smoothstepFloat(0.92, 1.05, rNorm) * (1.0 - chEmbankMask * 0.85)
        y -= rimRoll * min(1.1, topRadius * 0.032)

        let moisture = min(1.0, max(pondEmbankMask * 0.92, chEmbankMask * 0.90))
        let pondDepth = max(0.0, pond.waterY - y) * pondWaterMask
        let brookDepth = hasWaterfall ? (max(0.0, chWaterY - y) * chWaterMask) : 0.0
        let waterDepth = max(pondDepth, brookDepth)

        return (y, moisture, waterDepth)
    }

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

    /// Exact aerodynamic hull radius enclosing 100% of the island's rendered grass terrain, cliff rock, hanging spires,
    /// boulders, shrubs, and transformed hero + companion tree groves. Smoothly tapers to 0 at vertical bounds without steps.
    public func hullRadius(atLocalY localY: Float) -> Float {
        let topLimit = hullTopLimit
        let botLimit = hullBotLimit
        if localY > topLimit || localY < botLimit {
            return 0
        }
        if localY >= 0 {
            let domePeak = maxTopSurfaceHeight
            // 1. Overhanging contoured lush meadow + perimeter boulders & shrubs (matches 1.47R cliff lip at y=0 for C0 continuity!)
            let domeTop = domePeak + 5.2
            let domeR = topRadius * 1.47 * (1.0 - smoothstepFloat(domePeak * 0.45, domeTop, localY))

            // 2. Hero crowning tree grove envelope (stays full width through canopy, tapers cleanly at apex)
            let heroFullR = topRadius * Self.maxHeroOffsetFrac + heroTreeScale * Self.broadleafUnitCrownRadius
            let heroR = heroFullR * (1.0 - smoothstepFloat(canopyHeight - 1.0, topLimit, localY))

            // 3. Companion broadleaf / birch / conifer grove envelope across the rolling plateau
            let compTop = domePeak + heroTreeScale * Self.maxCompanionScaleRatio * Self.broadleafUnitHeight
            let compFullR = topRadius * Self.maxCompanionRadialFrac
                + heroTreeScale * Self.maxCompanionScaleRatio * Self.broadleafUnitCrownRadius
            let compR = (topRadius > 10.5)
                ? compFullR * (1.0 - smoothstepFloat(compTop - 1.0, compTop + 2.8, localY))
                : 0.0

            return max(domeR, max(heroR, compR))
        } else {
            let df = max(0.0, min(1.0, -localY / max(1.0, depth)))
            // Account for ±0.032*D vertical ledge jitter by evaluating the wider upper neighbor df-0.05
            let rawScale = max(Self.interpolatedCliffScale(atDepthFrac: max(0.0, df - 0.05)),
                               Self.interpolatedCliffScale(atDepthFrac: df))
            // Smooth continuous tip-offset margin (zero step discontinuity at df=0.80!)
            let tipOffset = smoothstepFloat(0.70, 0.90, df) * (topRadius * 0.12)
            // 1.40 strictly encloses radialNoise (<=1.243) * facet (<=1.075) = 1.336 plus smooth tip offset
            let rockBodyR = topRadius * rawScale * 1.40 + tipOffset
            // Enclose hanging rocky root-spires tucked beneath the upper cliff (radFrac <= 0.52, spireR <= 0.11, df <= 0.56)
            let spireFloor = (topRadius * 0.68 + 0.5) * (1.0 - smoothstepFloat(0.56, 0.72, df))
            let botTaper = smoothstepFloat(botLimit, -depth + 0.5, localY)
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
    public static let maxSteerLateralMeters: Float = 185.0
    public static let minCloudClearanceMeters: Float = 3.8
    public static let maxAltitudeAboveCloudMeters: Float = 155.0
    /// Shared longitudinal ring spacing (meters) between the rendered cloudscape mesh and flight clearance query.
    public static let cloudRingStep: Float = 9.0
    /// Shared lateral ring offsets (meters) between the rendered cloudscape mesh and flight clearance query.
    public static let cloudLatOffsets: [Float] = [
        -760, -580, -440, -330, -245, -185, -145, -110, -82, -58, -38, -20, 0,
          20,   38,   58,   82,  110,  145,  185,  245,  330, 440, 580, 760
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

    /// Evaluates the primary lateral cloud gap center (meters) along the course so pilots can steer through passes.
    public func primaryCloudGapLateral(atDistance s: Float) -> Float {
        let phase = Float(seed & 0xFFFF) * 0.0003
        return sin(s * 0.0036 + phase) * 92.0 + cos(s * 0.0016 - phase * 1.7) * 42.0
    }

    /// Evaluates the secondary cloud gap center (meters) smoothly out of phase with the primary gap (C-infinity continuous).
    public func secondaryCloudGapLateral(atDistance s: Float) -> Float {
        let phase = Float((seed >> 16) & 0xFFFF) * 0.0003
        return sin(s * 0.0031 + phase + 2.45) * 98.0 + cos(s * 0.0020 - phase * 1.3) * 38.0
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
        let effortLift = smoothEffort * 24.0
        let ridgeWave = 0.55 + 0.45 * sin(s * 0.0072 + 0.7) * cos(s * 0.0033 - 0.4)
        let baseDeck = sample.position.y - 6.0 + effortLift * (0.58 + 0.42 * ridgeWave)

        // Billowing multi-scale cumulus lobes across (s, x)
        let b1 = sin(s * 0.013 + x * 0.016 + 0.6) * cos(x * 0.014 - s * 0.009)
        let b2 = sin(s * 0.031 - x * 0.026 + 2.1) * 0.50
        let b3 = cos(s * 0.058 + x * 0.048 - 1.3) * 0.24
        let billowHeight = (b1 * 7.5 + b2 * 4.2 + b3 * 2.1) * (0.65 + 0.55 * smoothEffort)

        // Sculpted flanking cumulus massifs outside the central corridor + navigable gaps inside the corridor
        let gap1 = primaryCloudGapLateral(atDistance: s)
        let gap2 = secondaryCloudGapLateral(atDistance: s)
        let dGap1 = abs(x - gap1)
        let dGap2 = abs(x - gap2)
        // Smooth U-shaped cloud canyon carved cleanly through cloud mountains
        let gapCarve1 = exp(-pow(dGap1 / 38.0, 2.0)) * (10.5 + effortLift * 0.64)
        let gapCarve2 = exp(-pow(dGap2 / 30.0, 2.0)) * (7.0 + effortLift * 0.42)
        let gapCarve = max(gapCarve1, gapCarve2)

        // Flanking cloud ridges swell taller beside the gaps and along outer horizons for dramatic framing
        let corridorWall = smoothstepFloat(70.0, 225.0, abs(x)) * (11.0 + effortLift * 0.72)
        let farBillow = smoothstepFloat(210.0, 520.0, abs(x)) * (18.0 + 14.0 * abs(sin(s * 0.0045 + x * 0.0065)))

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

        // 1. Floating Sky Islands — grand scale: 5x-10x the 10m Gossamer wingspan (50m-100m diameter!)
        let wingspan = RiderMeshBuilder.gossamerWingspanMeters
        func maxTopDome(radius r: Float) -> Float {
            min(6.2, r * 0.15) + min(3.2, r * 0.085) + min(1.3, r * 0.036) + 0.65
        }
        var nextIslandID = 0
        var s: Float = 88.0
        var sideFlip: Float = 1.0
        while s < maxDist - 60.0 {
            let sample = course.sample(atDistance: Double(s))
            let hRight = horizontalRight(from: sample)
            let gapCenter = tempField.primaryCloudGapLateral(atDistance: s)

            // 1A. Primary corridor hero island (5.6x - 9.0x wingspan diameter => topRadius 28..45m)
            let heroSide: Float = (rng.nextUnit() < 0.65) ? sideFlip : -sideFlip
            sideFlip = -sideFlip
            var heroLat = heroSide * rng.nextRange(44.0, 118.0)
            // Avoid blocking dead center of the primary cloud gap so gaps remain inviting flight paths
            if abs(heroLat - gapCenter) < 34.0 {
                heroLat += (heroLat >= gapCenter ? 36.0 : -36.0)
            }
            heroLat = max(-124.0, min(124.0, heroLat))
            let heroCloudY = tempField.cloudSurfaceHeight(sample: sample, lateral: heroLat)
            let heroRadius = rng.nextRange(wingspan * 2.8, wingspan * 4.5) // 56m - 90m diameter!
            let heroDepth = heroRadius * rng.nextRange(0.78, 1.04)
            let heroTreeScale = max(1.65, min(2.75, heroRadius * rng.nextRange(0.056, 0.072)))
            let heroCanopyH = maxTopDome(radius: heroRadius) + heroTreeScale * SkyIsland.broadleafUnitHeight
            // Stagger hero heights so low-to-mid islands showcase their contoured meadows, ponds, streams & groves from eye level!
            let isLowMeadow = (nextIslandID % 2 == 0)
            let heroAltAboveCloud = isLowMeadow
                ? rng.nextRange(8.0, 18.0) + heroDepth * 0.36
                : rng.nextRange(20.0, 40.0) + heroDepth * 0.48
            let heroTopPos = sample.position + hRight * heroLat + SIMD3<Float>(0, (heroCloudY - sample.position.y) + heroAltAboveCloud, 0)
            let heroHasFall = rng.nextUnit() < 0.82
            // Orient waterfall toward the pilot's viewing corridor so cascading mist curtains shine in view!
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
                waterfallWidth: heroRadius * rng.nextRange(0.18, 0.28),
                waterfallDrop: max(28.0, min(92.0, heroAltAboveCloud + 10.0)),
                isOuterVista: false,
                seed: rng.next()
            )
            if isIslandClear(hero, of: islands, padding: 34.0) {
                islands.append(hero)
                nextIslandID += 1
            }

            // 1B. Companion grand island or high panoramic sky-sanctuary on the opposite flank (5.0x - 9.6x wingspan)
            if rng.nextUnit() < 0.85 {
                let compS = min(maxDist - 50.0, s + rng.nextRange(52.0, 105.0))
                let compSample = course.sample(atDistance: Double(compS))
                let compRight = horizontalRight(from: compSample)
                let isHighSanctuary = rng.nextUnit() < 0.48
                let compLat = -heroSide * rng.nextRange(48.0, isHighSanctuary ? 128.0 : 120.0)
                let compCloudY = tempField.cloudSurfaceHeight(sample: compSample, lateral: compLat)
                let compRadius = isHighSanctuary
                    ? rng.nextRange(wingspan * 3.0, wingspan * 4.8) // 60m - 96m diameter
                    : rng.nextRange(wingspan * 2.5, wingspan * 3.6) // 50m - 72m diameter
                let compDepth = compRadius * rng.nextRange(0.85, 1.12)
                let compTreeScale = max(1.55, min(2.75, compRadius * rng.nextRange(0.056, 0.072)))
                let compCanopyH = maxTopDome(radius: compRadius) + compTreeScale * SkyIsland.broadleafUnitHeight
                let compAlt = isHighSanctuary
                    ? rng.nextRange(72.0, 122.0)
                    : rng.nextRange(16.0, 38.0) + compDepth * 0.54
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
                    hasWaterfall: rng.nextUnit() < 0.68,
                    waterfallAngle: compFallAngle,
                    waterfallWidth: compRadius * rng.nextRange(0.16, 0.26),
                    waterfallDrop: max(26.0, min(98.0, compAlt * 0.90)),
                    isOuterVista: false,
                    seed: rng.next()
                )
                if isIslandClear(comp, of: islands, padding: 34.0) {
                    islands.append(comp)
                    nextIslandID += 1
                }
            }

            // 1C. Outer grand panoramic horizon island framing the golden cloud sea (7.6x - 12.4x wingspan)
            if rng.nextUnit() < 0.80 {
                let outerSide: Float = rng.nextUnit() < 0.5 ? -1.0 : 1.0
                let outerLat = outerSide * rng.nextRange(285.0, 470.0)
                let outerCloudY = tempField.cloudSurfaceHeight(sample: sample, lateral: outerLat)
                let outerRadius = rng.nextRange(wingspan * 3.8, wingspan * 6.2) // 76m - 124m diameter
                let outerDepth = outerRadius * rng.nextRange(0.90, 1.22)
                let outerTreeScale = max(1.85, min(2.95, outerRadius * rng.nextRange(0.052, 0.068)))
                let outerCanopyH = maxTopDome(radius: outerRadius) + outerTreeScale * SkyIsland.broadleafUnitHeight
                let outerAlt = rng.nextRange(42.0, 142.0)
                let outerTopPos = sample.position + hRight * outerLat + SIMD3<Float>(0, (outerCloudY - sample.position.y) + outerAlt, 0)
                let outerFallAngle: Float = outerLat >= 0 ? Float.pi + rng.nextRange(-0.4, 0.4) : rng.nextRange(-0.4, 0.4)

                let outer = SkyIsland(
                    id: nextIslandID,
                    courseDistance: s + rng.nextRange(-25.0, 35.0),
                    lateralOffset: outerLat,
                    worldPosition: outerTopPos,
                    topRadius: outerRadius,
                    depth: outerDepth,
                    heroTreeScale: outerTreeScale,
                    canopyHeight: outerCanopyH,
                    hasWaterfall: rng.nextUnit() < 0.58,
                    waterfallAngle: outerFallAngle,
                    waterfallWidth: outerRadius * rng.nextRange(0.18, 0.28),
                    waterfallDrop: max(36.0, min(115.0, outerAlt * 0.85)),
                    isOuterVista: true,
                    seed: rng.next()
                )
                if isIslandClear(outer, of: islands, padding: 42.0) {
                    islands.append(outer)
                    nextIslandID += 1
                }
            }

            s += rng.nextRange(155.0, 220.0)
        }
        islands.sort { $0.courseDistance < $1.courseDistance }

        // 2. Updraft & Downdraft Thermal Columns (placed clear of grand islands, reaching panoramic heights!)
        var nextThermalID = 0
        var ts: Float = 95.0
        var placeUpdraft = true
        while ts < maxDist - 70.0 {
            let sample = course.sample(atDistance: Double(ts))
            let hRight = horizontalRight(from: sample)
            let kind: SkyThermalKind = placeUpdraft ? .updraft : .downdraft
            placeUpdraft.toggle()

            // Try up to 8 candidate lateral offsets to keep the thermal column cleanly separated from massive islands
            var chosenLat: Float? = nil
            for attempt in 0..<8 {
                let candidateLat: Float
                if attempt == 0 {
                    candidateLat = rng.nextRange(-115.0, 115.0)
                } else {
                    let sign: Float = (attempt % 2 == 0) ? 1.0 : -1.0
                    candidateLat = sign * rng.nextRange(18.0, 145.0)
                }
                let baseCloudY = tempField.cloudSurfaceHeight(sample: sample, lateral: candidateLat)
                let basePos = sample.position + hRight * candidateLat + SIMD3<Float>(0, baseCloudY - sample.position.y, 0)
                let radius: Float = rng.nextRange(20.0, 27.0)
                let clearOfIslands = !islands.contains { isl in
                    guard abs(isl.courseDistance - ts) < isl.topRadius * 1.4 + radius + 16.0 else { return false }
                    let dx = isl.worldPosition.x - basePos.x
                    let dz = isl.worldPosition.z - basePos.z
                    return hypot(dx, dz) < isl.topRadius * 1.32 + radius * 0.78 + 6.0
                }
                if clearOfIslands {
                    chosenLat = candidateLat
                    let topY = baseCloudY + (kind == .updraft ? rng.nextRange(126.0, 154.0) : rng.nextRange(138.0, 162.0))
                    let peakRate: Float = kind == .updraft ? rng.nextRange(9.4, 12.6) : -rng.nextRange(8.2, 10.8)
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
            ts += rng.nextRange(125.0, 170.0)
        }
        thermals.sort { $0.courseDistance < $1.courseDistance }

        // 3. Sweeping Jet Streams (long curving horizontal wind lanes at varied mid & panoramic altitudes)
        var nextJetID = 0
        var js: Float = 125.0
        var jetSide: Float = -1.0
        while js < maxDist - 190.0 {
            let length = rng.nextRange(220.0, 355.0)
            let baseLat = jetSide * rng.nextRange(24.0, 112.0)
            jetSide = -jetSide
            let isHighJet = (nextJetID % 3 == 1)
            let altAboveCourse: Float = isHighJet ? rng.nextRange(68.0, 110.0) : rng.nextRange(18.0, 42.0)
            jetStreams.append(SkyJetStream(
                id: nextJetID,
                startDistance: js,
                endDistance: min(maxDist - 25.0, js + length),
                baseLateral: baseLat,
                lateralSwayAmp: rng.nextRange(16.0, 34.0),
                lateralSwayPhase: rng.nextRange(0.0, .pi * 2.0),
                altitudeAboveCourse: altAboveCourse,
                tubeRadius: rng.nextRange(16.0, 21.0),
                speedBoost: rng.nextRange(0.70, 0.90)
            ))
            nextJetID += 1
            js += length + rng.nextRange(85.0, 145.0)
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
        let wingspanGap = RiderMeshBuilder.gossamerWingspanMeters + 2.4 // >= 2x hardWingMargin clear channel
        for other in existing {
            let maxSpan = (candidate.topRadius + other.topRadius) * 1.48 + wingspanGap + padding
            if abs(other.courseDistance - candidate.courseDistance) > maxSpan + 12.0 {
                continue
            }
            let dXZ = hypot(candidate.worldPosition.x - other.worldPosition.x, candidate.worldPosition.z - other.worldPosition.z)
            if dXZ < maxSpan {
                // Allow vertical stacking only if cleanly separated vertically (including aircraft vertical clearance)
                let vertGap = abs(candidate.worldPosition.y - other.worldPosition.y)
                if vertGap < max(candidate.depth + other.canopyHeight, other.depth + candidate.canopyHeight) + 18.0 {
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
    /// Aerodynamically eased steering command (`-1` left, `0` neutral, `+1` right) synchronized with wing bank onset/exit.
    public var smoothedSteer: Float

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
        steerInput: 0,
        smoothedSteer: 0
    )
}

/// Stateful, pure aerodynamic flight controller for Sky Islands:
/// handles lateral steering, thermal updrafts/downdrafts, cadence-controlled climb/descent,
/// bounded jet-stream visual speed boost, exact rendered-cloud-mesh skimming, and analytical
/// non-penetrating shear deflection around sky islands.
public struct SkyFlightController: Sendable {
    /// Maximum visual lead (meters) accumulated by jet streams ahead of workout progress so the cloudscape stays aligned with current effort.
    public static let maxJetVisualLeadMeters: Double = 120.0
    /// Exponential smoothing time constant (seconds) for live cadence input so single-packet jitter and seated/standing shifts feel smooth.
    public static let cadenceSmoothingTauSeconds: Double = 0.40
    public private(set) var visualDistance: Double = 0
    /// Bounded visual lead ahead of baseline workout progress accumulated during jet streams.
    public private(set) var visualDistanceLead: Double = 0
    public private(set) var lateralOffset: Float = 0
    public private(set) var lateralVelocity: Float = 0
    /// Aerodynamically eased pilot steering command `[-1...1]` for smooth roll & lateral-acceleration onset.
    public private(set) var smoothedSteer: Float = 0
    /// Exponentially filtered cadence climb-rate drive (m/s) so single-packet cadence jitter and
    /// seated/standing transitions feel smooth without sweeping across non-monotonic curve bands.
    public private(set) var smoothedCadenceClimbMS: Float = 0.0
    /// Rider altitude offset relative to course spline Y (allows smooth flight over cloud gaps).
    public private(set) var altitudeOffsetFromCourse: Float = 14.0
    public private(set) var verticalVelocity: Float = 0
    public private(set) var jetStreamMultiplier: Float = 1.0
    public private(set) var jetStreamIntensity: Float = 0.0
    public private(set) var bankAngle: Float = 0.0
    /// Current wing roll angular velocity (rad/s) for critically-damped 2nd-order banking inertia.
    public private(set) var bankVelocity: Float = 0.0
    public private(set) var pitchAngle: Float = 0.0
    public private(set) var shearIntensity: Float = 0.0
    public private(set) var shearDirection: Float = 0.0
    public private(set) var activeThermal: SkyThermalKind? = nil
    public private(set) var lastAltitudeAboveClouds: Float = 14.0
    public private(set) var lastWorldY: Float = 34.0

    public init() {}

    /// Pure cadence-to-climb-rate curve (m/s) for Sky Islands flight control.
    /// Always anchored to the rider's `preferredCadenceRPM` (never workout interval `targetCadence`),
    /// with a C1-smooth ±2.5 RPM deadband, coasting roll-off to level glide, and a power-gated
    /// +10.5 m/s standing climb boost when actively pedaling below `standEdge`.
    public static func cadenceClimbRateMS(
        cadenceRPM: Double,
        powerWatts: Double,
        ftpWatts: Double,
        preferredCadenceRPM: Double,
        standingThresholdRPM: Double
    ) -> Float {
        guard cadenceRPM.isFinite, preferredCadenceRPM.isFinite, standingThresholdRPM.isFinite else {
            return 0.0
        }
        let safePower = powerWatts.isFinite ? max(0.0, powerWatts) : 0.0
        let safeFTP = (ftpWatts.isFinite && ftpWatts > 0.0) ? ftpWatts : 260.0

        let standEdge = min(standingThresholdRPM, preferredCadenceRPM - 10.0)

        // 1. C1-smooth seated climb / descent with ±2.5 RPM deadband around preferredCadenceRPM
        let delta = cadenceRPM - preferredCadenceRPM
        let u = max(0.0, abs(delta) - 2.5)
        let eff = u * (u / (u + 1.5))
        let vSeated = delta >= 0.0
            ? 10.0 * tanh(eff / 8.5)
            : -8.5 * tanh(eff / 9.0)

        // 2. Coasting roll-off so stopping / coasting at 0 RPM glides level instead of climbing or diving
        let activePedal = smoothstepDouble(12.0, 28.0, cadenceRPM)

        // 3. Standing climb boost (+10.5 m/s plateau below standEdge, gated on real power)
        let transW = max(4.0, min(8.0, 0.42 * (preferredCadenceRPM - standEdge - 2.5)))
        let inStanding = 1.0 - smoothstepDouble(standEdge, standEdge + transW, cadenceRPM)
        let powerGate = smoothstepDouble(max(25.0, safeFTP * 0.15), max(45.0, safeFTP * 0.25), safePower)
        let standWeight = activePedal * inStanding * powerGate

        let seatedScaled = vSeated * activePedal
        let v = seatedScaled + (10.5 - seatedScaled) * standWeight
        return Float(v)
    }

    /// Clears cached cadence filter state (called on pause so resuming never carries stale pre-pause cadence drive).
    public mutating func resetCadenceSmoothing() {
        smoothedCadenceClimbMS = 0.0
    }

    public mutating func reset(toCourseDistance distance: Double, field: SkyIslandsField) {
        visualDistance = max(0, distance)
        visualDistanceLead = 0
        lateralOffset = 0
        lateralVelocity = 0
        smoothedSteer = 0
        smoothedCadenceClimbMS = 0.0
        verticalVelocity = 0
        jetStreamMultiplier = 1.0
        jetStreamIntensity = 0
        bankAngle = 0
        bankVelocity = 0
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

        // Ensure seeking/switching worlds never spawns the 10m Gossamer airplane inside any floating island or below clouds!
        // Evaluates the aircraft's full occupied vertical range [-1.5, +5.2]m and iterates cloud+island constraints together.
        let hardWingMargin: Float = RiderMeshBuilder.gossamerWingspanMeters * 0.5 + 0.8 // 5.8m protects full 10m wingspan
        let feasibilityBuffer: Float = 8.0
        for _ in 0..<4 {
            var changed = false
            let curXZ = SIMD2<Float>(sample.position.x + hRight.x * spawnLat, sample.position.z + hRight.z * spawnLat)
            let curCloudY = field.renderedCloudSurfaceHeight(atDistance: wrappedS, lateral: spawnLat, worldXZ: curXZ)
            if spawnY < curCloudY + SkyIslandsField.minCloudClearanceMeters {
                spawnY = curCloudY + SkyIslandsField.minCloudClearanceMeters
                changed = true
            }
            for island in field.islands {
                if island.courseDistance < wrappedS - island.topRadius * 1.8 - 65.0 { continue }
                if island.courseDistance > wrappedS + island.topRadius * 1.8 + 65.0 { break }
                let localY = spawnY - island.worldPosition.y
                let hullR = island.maxHullRadius(inLocalYRange: localY - 1.5, localY + 5.2)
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
                let exitLeft = latCenter - halfSpan - 0.6
                let exitRight = latCenter + halfSpan + 0.6
                let maxHardR = island.maxHullRadius + hardWingMargin
                let leftOK = (min(latCenter, island.lateralOffset) - max(hardR, maxHardR) - feasibilityBuffer) >= -maxLatBound && exitLeft >= -maxLatBound
                let rightOK = (max(latCenter, island.lateralOffset) + max(hardR, maxHardR) + feasibilityBuffer) <= maxLatBound && exitRight <= maxLatBound
                if leftOK && rightOK {
                    spawnLat = abs(exitLeft - spawnLat) <= abs(exitRight - spawnLat) ? exitLeft : exitRight
                } else if leftOK {
                    spawnLat = exitLeft
                } else if rightOK {
                    spawnLat = exitRight
                } else {
                    spawnY = max(spawnY, island.worldPosition.y + island.canopyHeight + 5.5)
                }
                changed = true
            }
            if !changed { break }
        }
        let spawnXZ = SIMD2<Float>(sample.position.x + hRight.x * spawnLat, sample.position.z + hRight.z * spawnLat)
        let finalCloudY = field.renderedCloudSurfaceHeight(atDistance: wrappedS, lateral: spawnLat, worldXZ: spawnXZ)
        if spawnY < finalCloudY + SkyIslandsField.minCloudClearanceMeters {
            spawnY = finalCloudY + SkyIslandsField.minCloudClearanceMeters
            // Bounded vertical fallback if raising for cloud clearance entered a wider island lip
            for island in field.islands {
                if island.courseDistance < wrappedS - island.topRadius * 1.8 - 65.0 { continue }
                if island.courseDistance > wrappedS + island.topRadius * 1.8 + 65.0 { break }
                let localY = spawnY - island.worldPosition.y
                let hullR = island.maxHullRadius(inLocalYRange: localY - 1.5, localY + 5.2)
                guard hullR > 0.1 else { continue }
                let hardR = hullR + hardWingMargin
                let dXZ = hypot(spawnXZ.x - island.worldPosition.x, spawnXZ.y - island.worldPosition.z)
                if dXZ < hardR {
                    spawnY = max(spawnY, island.worldPosition.y + island.canopyHeight + 5.5)
                }
            }
        }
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
            steerInput: steerInput,
            smoothedSteer: smoothedSteer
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
        anchorCourseDistance: Double? = nil,
        cadenceRPM: Double? = nil,
        powerWatts: Double = 0.0,
        ftpWatts: Double = 260.0,
        preferredCadenceRPM: Double = RideEngine.defaultPreferredCadenceRPM,
        standingThresholdRPM: Double = RideEngine.defaultStandingCadenceThresholdRPM
    ) {
        var remaining = max(0.0, min(4.0, dt))
        if isPaused {
            smoothedCadenceClimbMS = 0.0
            guard remaining > 0 else { return }
            stepSubstep(
                dt: min(0.05, remaining),
                baseForwardSpeedMS: 0,
                steerInput: steerInput,
                isPaused: true,
                field: field
            )
            return
        }
        guard remaining > 0 else { return }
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
                anchorCourseDistance: stepAnchor,
                cadenceRPM: cadenceRPM,
                powerWatts: powerWatts,
                ftpWatts: ftpWatts,
                preferredCadenceRPM: preferredCadenceRPM,
                standingThresholdRPM: standingThresholdRPM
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
        anchorCourseDistance: Double? = nil,
        cadenceRPM: Double? = nil,
        powerWatts: Double = 0.0,
        ftpWatts: Double = 260.0,
        preferredCadenceRPM: Double = RideEngine.defaultPreferredCadenceRPM,
        standingThresholdRPM: Double = RideEngine.defaultStandingCadenceThresholdRPM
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
            smoothedCadenceClimbMS = 0.0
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

        // 2. Lateral steering with eased Gossamer aerodynamic onset & gentle corridor edge cushion
        let clampedSteer: Float = steerInput.isFinite ? max(-1.0, min(1.0, steerInput)) : 0.0
        let steerSmoothRate: Float = abs(clampedSteer) > 0.05 ? 6.5 : 12.0
        smoothedSteer += (clampedSteer - smoothedSteer) * (1.0 - exp(-clampedDt * steerSmoothRate))
        if abs(clampedSteer) < 1e-5 && abs(smoothedSteer) < 1e-5 {
            smoothedSteer = 0.0
        }
        let maxLatSpeed: Float = 24.0 + max(0, (jetStreamMultiplier - 1.0) * 8.0)
        let targetSteerVel = smoothedSteer * maxLatSpeed
        let steerAccelRate: Float = abs(clampedSteer) > 0.05 ? 3.8 : 2.8
        lateralVelocity += (targetSteerVel - lateralVelocity) * (1.0 - exp(-clampedDt * steerAccelRate))

        let maxLatBound = SkyIslandsField.maxSteerLateralMeters
        let edgeMargin: Float = maxLatBound - 18.0
        if abs(lateralOffset) > edgeMargin {
            let excess = (abs(lateralOffset) - edgeMargin) / 18.0
            let inwardSign: Float = lateralOffset > 0 ? -1.0 : 1.0
            lateralVelocity += inwardSign * excess * 30.0 * clampedDt
        }

        lateralOffset += lateralVelocity * clampedDt
        lateralOffset = max(-maxLatBound, min(maxLatBound, lateralOffset))

        // 3. Updrafts & Downdrafts + cadence-controlled climb/descent + buoyant cloud-mountain skimming
        let thermalEval = field.evaluateThermal(atDistance: nextWrappedS, worldPos: curWorldPos)
        activeThermal = thermalEval.activeKind

        let cadenceClimbMS: Float
        if let rawCadence = cadenceRPM, rawCadence.isFinite {
            let clampedCadence = max(0.0, min(200.0, rawCadence))
            let rawCadenceClimbMS = Self.cadenceClimbRateMS(
                cadenceRPM: clampedCadence,
                powerWatts: powerWatts,
                ftpWatts: ftpWatts,
                preferredCadenceRPM: preferredCadenceRPM,
                standingThresholdRPM: standingThresholdRPM
            )
            let alpha = Float(1.0 - exp(-Double(clampedDt) / Self.cadenceSmoothingTauSeconds))
            smoothedCadenceClimbMS += (rawCadenceClimbMS - smoothedCadenceClimbMS) * alpha
            if abs(rawCadenceClimbMS) < 1e-4 && abs(smoothedCadenceClimbMS) < 1e-4 {
                smoothedCadenceClimbMS = 0.0
            }
            cadenceClimbMS = smoothedCadenceClimbMS
        } else {
            smoothedCadenceClimbMS = 0.0
            cadenceClimbMS = 0.0
        }

        var targetVertVel: Float = thermalEval.verticalSpeedMS + cadenceClimbMS
        if abs(targetVertVel) < 0.05 {
            targetVertVel = 0.0
        }
        let hasVerticalDrive = abs(thermalEval.verticalSpeedMS) > 0.1 || abs(cadenceClimbMS) > 0.1
        let vertResponse: Float = hasVerticalDrive ? 3.2 : 2.1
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
            let terrainLift = max(0.0, liftNeeded + min(0.0, verticalVelocity) * clampedDt)
            verticalVelocity = max(0.0, max(verticalVelocity, min(8.0, terrainLift / max(0.05, clampedDt) * 0.45)))
        } else if nextWorldY > maxAllowedY {
            nextWorldY = maxAllowedY
            verticalVelocity = min(verticalVelocity, 0.0)
        }

        // 4. Analytical Aerodynamic Shear Forces around grand Sky Islands with lookahead & full-diameter feasibility!
        //    Protects the full 10m Gossamer wingspan (`hardWingMargin = 5.6m`) across its banked vertical span [-1.5, +5.2]m.
        var shearPeak: Float = 0.0
        var shearSigned: Float = 0.0
        var forcedCanopyLift = false
        let boundaryThickness: Float = 24.0
        let hardWingMargin: Float = RiderMeshBuilder.gossamerWingspanMeters * 0.5 + 0.6 // 5.6m > 5.0m half-wingspan!
        let feasibilityBuffer: Float = 8.0

        func resolveIslandShearPass(pass: Int) {
            for island in field.islands {
                if island.courseDistance < nextWrappedS - island.topRadius * 1.8 - 110.0 { continue }
                if island.courseDistance > nextWrappedS + island.topRadius * 1.8 + 195.0 { break }

                let localY = nextWorldY - island.worldPosition.y
                let hullR = island.maxHullRadius(inLocalYRange: localY - 1.5, localY + 5.2)
                // Anticipatory vertical window accounting for climb/sink velocity + cloud mountain rise so a
                // climbing aircraft near a corridor edge starts peeling inward well before grazing the underside!
                let predLo = min(localY, localY + min(0, verticalVelocity) * 4.5) - 22.0
                let predHi = max(localY, localY + max(0, verticalVelocity) * 4.5) + 34.0
                let approachHullR = island.maxHullRadius(inLocalYRange: predLo, predHi)
                guard approachHullR > 0.1 else { continue }

                let relX = nextSample.position.x - island.worldPosition.x
                let relZ = nextSample.position.z - island.worldPosition.z
                let latCenter = -(relX * nextRight.x + relZ * nextRight.z)
                let perpSq = max(0.0, (relX * relX + relZ * relZ) - latCenter * latCenter)

                // Conservative full-island feasibility using `island.maxHullRadius` (covering 1.47x cliff overhang!)
                // plus an 8m curve-projection buffer so feasibility NEVER flips mid-passage on curved courses!
                let maxHardR = island.maxHullRadius + hardWingMargin
                let fullLeftFeasible = (min(latCenter, island.lateralOffset) - maxHardR - feasibilityBuffer) >= -maxLatBound
                let fullRightFeasible = (max(latCenter, island.lateralOffset) + maxHardR + feasibilityBuffer) <= maxLatBound
                let edgeInwardOnly = (fullLeftFeasible != fullRightFeasible)

                // Extend longitudinal lookahead strictly for edge-pinned islands AHEAD of the pilot
                let isAheadOfRider = island.courseDistance >= nextWrappedS - maxHardR
                let bowLookahead: Float = (edgeInwardOnly && isAheadOfRider) ? max(85.0, maxHardR * 1.75) : 0.0
                let effectiveOuterR = max(hullR + boundaryThickness, maxHardR + boundaryThickness) + bowLookahead
                guard perpSq < effectiveOuterR * effectiveOuterR else { continue }

                if edgeInwardOnly && isAheadOfRider && pass == 0 {
                    // Only one side fits past this island's full width: smoothly peel toward the feasible inward side
                    // well before arrival (even while still climbing toward the underside!) so there is never a snap!
                    let inwardDir: Float = fullLeftFeasible ? -1.0 : 1.0
                    let safeMarginR = maxHardR + 2.4
                    let targetSafeLat = fullLeftFeasible
                        ? (min(latCenter, island.lateralOffset) - safeMarginR)
                        : (max(latCenter, island.lateralOffset) + safeMarginR)
                    let onBlockedSide = (inwardDir < 0) ? (lateralOffset > targetSafeLat) : (lateralOffset < targetSafeLat)
                    let longitudinalDist = sqrt(perpSq)
                    let aheadFactor = 1.0 - smoothstepFloat(safeMarginR, safeMarginR + bowLookahead + 16.0, longitudinalDist)
                    if onBlockedSide && aheadFactor > 0.01 {
                        let needDelta = abs(targetSafeLat - lateralOffset)
                        let urgency = min(1.0, aheadFactor * (0.60 + needDelta / 22.0))
                        shearPeak = max(shearPeak, urgency)
                        shearSigned = inwardDir * urgency
                        let desiredVel = inwardDir * min(38.0, 16.0 + needDelta * 1.35)
                        lateralVelocity += (desiredVel - lateralVelocity) * (1.0 - exp(-clampedDt * (6.0 + 10.0 * aheadFactor)))
                        let stepMove = max(-2.4, min(2.4, lateralVelocity * clampedDt * 0.78))
                        lateralOffset = max(-maxLatBound, min(maxLatBound, lateralOffset + stepMove))
                    }
                }

                guard hullR > 0.1 else { continue }
                let outerR = hullR + boundaryThickness
                let hardR = hullR + hardWingMargin

                let curDLat = lateralOffset - latCenter
                let curDistXZ = sqrt(perpSq + curDLat * curDLat)
                guard curDistXZ < outerR else { continue }

                let hardHalfSpan = (perpSq < hardR * hardR) ? sqrt(max(0.0, hardR * hardR - perpSq)) : 0.0
                let exitLeft = latCenter - hardHalfSpan - 0.25
                let exitRight = latCenter + hardHalfSpan + 0.25
                let localLeftOK = exitLeft >= -maxLatBound
                let localRightOK = exitRight <= maxLatBound
                let leftFeasible = fullLeftFeasible && localLeftOK
                let rightFeasible = fullRightFeasible && localRightOK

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
                    let shearAccel = (36.0 + safeBaseSpeed * 2.4) * smoothT
                    lateralVelocity += radialLat * shearAccel * clampedDt
                    lateralOffset += radialLat * shearAccel * clampedDt * 0.65
                    lateralOffset = max(-maxLatBound, min(maxLatBound, lateralOffset))
                }

                // Exact analytical non-penetration safety floor (never teleports across an island when a nearby local exit fits!)
                let postDLat = lateralOffset - latCenter
                let postDistSq = perpSq + postDLat * postDLat
                if postDistSq < hardR * hardR {
                    var targetLat: Float
                    if radialLat < 0 && leftFeasible {
                        targetLat = exitLeft
                    } else if radialLat > 0 && rightFeasible {
                        targetLat = exitRight
                    } else if leftFeasible {
                        targetLat = exitLeft
                    } else if rightFeasible {
                        targetLat = exitRight
                    } else if localLeftOK || localRightOK {
                        if localLeftOK && localRightOK {
                            targetLat = abs(exitLeft - lateralOffset) <= abs(exitRight - lateralOffset) ? exitLeft : exitRight
                        } else {
                            targetLat = localLeftOK ? exitLeft : exitRight
                        }
                    } else {
                        nextWorldY = max(nextWorldY, island.worldPosition.y + island.canopyHeight + 5.5)
                        forcedCanopyLift = true
                        targetLat = lateralOffset
                    }
                    // If the chosen full-width exit would require jumping across the island (> 3.5m) while the opposite
                    // local exit at this tapered cross-section is right next to us and inside ±maxLatBound, take the smooth local exit!
                    let oppositeExit = (targetLat == exitLeft) ? exitRight : exitLeft
                    let oppositeLocalOK = (targetLat == exitLeft) ? localRightOK : localLeftOK
                    if oppositeLocalOK && abs(targetLat - lateralOffset) > 3.5 && abs(oppositeExit - lateralOffset) < abs(targetLat - lateralOffset) * 0.5 {
                        targetLat = oppositeExit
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

        resolveIslandShearPass(pass: 0)
        resolveIslandShearPass(pass: 1)

        // Re-clamp both floor and ceiling against exact rendered cloud mesh triangles at final post-shear world XZ;
        // if adjusting altitude expands a tapered island hull, run a bounded coupled re-check!
        var finalXZ = SIMD2<Float>(
            nextSample.position.x + nextRight.x * lateralOffset,
            nextSample.position.z + nextRight.z * lateralOffset
        )
        var finalCloudY = field.renderedCloudSurfaceHeight(atDistance: nextWrappedS, lateral: lateralOffset, worldXZ: finalXZ)
        for _ in 0..<2 {
            let finalMinY = finalCloudY + SkyIslandsField.minCloudClearanceMeters
            let finalMaxY = finalCloudY + SkyIslandsField.maxAltitudeAboveCloudMeters
            if nextWorldY < finalMinY {
                nextWorldY = finalMinY
            } else if !forcedCanopyLift && nextWorldY > finalMaxY {
                nextWorldY = finalMaxY
                verticalVelocity = min(verticalVelocity, 0.0)
            } else {
                break
            }
            resolveIslandShearPass(pass: 1)
            finalXZ = SIMD2<Float>(
                nextSample.position.x + nextRight.x * lateralOffset,
                nextSample.position.z + nextRight.z * lateralOffset
            )
            finalCloudY = field.renderedCloudSurfaceHeight(atDistance: nextWrappedS, lateral: lateralOffset, worldXZ: finalXZ)
        }
        if nextWorldY < finalCloudY + SkyIslandsField.minCloudClearanceMeters {
            nextWorldY = finalCloudY + SkyIslandsField.minCloudClearanceMeters
        } else if !forcedCanopyLift && nextWorldY > finalCloudY + SkyIslandsField.maxAltitudeAboveCloudMeters {
            nextWorldY = finalCloudY + SkyIslandsField.maxAltitudeAboveCloudMeters
            verticalVelocity = min(verticalVelocity, 0.0)
        }
        altitudeOffsetFromCourse = nextWorldY - nextSample.position.y
        lastWorldY = nextWorldY
        lastAltitudeAboveClouds = max(0, nextWorldY - finalCloudY)

        // 5. Smooth aerodynamic wing bank (exact critically-damped 2nd-order roll inertia) & pitch angles
        let steerBank = max(-0.44, min(0.44, lateralVelocity * 0.024 + shearSigned * 0.16))
        let bankOmega: Float = 10.0
        let bankX0 = bankAngle - steerBank
        let bankDecay = exp(-clampedDt * bankOmega)
        let bankB = bankVelocity + bankOmega * bankX0
        let unclampedBank = steerBank + (bankX0 + bankB * clampedDt) * bankDecay
        bankVelocity = (bankVelocity - bankOmega * bankB * clampedDt) * bankDecay
        if unclampedBank > 0.44 {
            bankAngle = 0.44
            if bankVelocity > 0 { bankVelocity = 0.0 }
        } else if unclampedBank < -0.44 {
            bankAngle = -0.44
            if bankVelocity < 0 { bankVelocity = 0.0 }
        } else {
            bankAngle = unclampedBank
        }
        if abs(steerBank) < 1e-5 && abs(bankAngle) < 1e-5 && abs(bankVelocity) < 1e-5 {
            bankAngle = 0.0
            bankVelocity = 0.0
        }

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

@inline(__always)
private func smoothstepDouble(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
    let denom = max(1e-9, edge1 - edge0)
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
