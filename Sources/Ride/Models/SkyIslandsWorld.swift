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
    /// Canonical world-space center of the grassy plateau top surface (X and Z wrapped into `[-halfWorldExtent, +halfWorldExtent)`).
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
    /// True for simplified far-vista islands (false for full-detail playable islands).
    public let isOuterVista: Bool
    public let seed: UInt64

    public init(
        id: Int,
        worldPosition: SIMD3<Float>,
        topRadius: Float,
        depth: Float,
        heroTreeScale: Float,
        canopyHeight: Float,
        hasWaterfall: Bool,
        waterfallAngle: Float,
        waterfallWidth: Float,
        waterfallDrop: Float,
        isOuterVista: Bool,
        seed: UInt64
    ) {
        self.id = id
        self.worldPosition = SkyIslandsField.wrapPosition(worldPosition)
        self.topRadius = topRadius
        self.depth = depth
        self.heroTreeScale = heroTreeScale
        self.canopyHeight = canopyHeight
        self.hasWaterfall = hasWaterfall
        self.waterfallAngle = waterfallAngle
        self.waterfallWidth = waterfallWidth
        self.waterfallDrop = waterfallDrop
        self.isOuterVista = isOuterVista
        self.seed = seed
    }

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

    /// Conservative 3D bounding sphere enclosing the island cliff, plateau, and tree canopy (for frustum/distance culling).
    public var boundingSphere: (center: SIMD3<Float>, radius: Float) {
        let midY = worldPosition.y + (canopyHeight - depth) * 0.5
        let halfH = (canopyHeight + depth) * 0.5 + 4.0
        let r = hypot(maxHullRadius + 4.0, halfH)
        return (SIMD3<Float>(worldPosition.x, midY, worldPosition.z), r)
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

/// A rising warm updraft or sinking cool downdraft column in 3D toroidal space.
public struct SkyThermalZone: Identifiable, Sendable {
    public let id: Int
    public let kind: SkyThermalKind
    /// Canonical toroidal world-space base position on the cloud surface.
    public let basePosition: SIMD3<Float>
    public let baseY: Float
    public let topY: Float
    public let radius: Float
    /// Peak vertical air velocity at the column core (positive = updraft, negative = downdraft) in m/s.
    public let peakVerticalSpeedMS: Float

    public init(
        id: Int,
        kind: SkyThermalKind,
        basePosition: SIMD3<Float>,
        baseY: Float,
        topY: Float,
        radius: Float,
        peakVerticalSpeedMS: Float
    ) {
        self.id = id
        self.kind = kind
        self.basePosition = SkyIslandsField.wrapPosition(basePosition)
        self.baseY = baseY
        self.topY = topY
        self.radius = radius
        self.peakVerticalSpeedMS = peakVerticalSpeedMS
    }

    /// Evaluates smooth vertical draft velocity (m/s) at a 3D world position using toroidal shortest-delta XZ.
    public func verticalVelocity(at worldPos: SIMD3<Float>) -> Float {
        guard worldPos.y >= baseY - 4.0 && worldPos.y <= topY + 4.0 else { return 0 }
        let dx = SkyIslandsField.wrapDelta(worldPos.x - basePosition.x)
        let dz = SkyIslandsField.wrapDelta(worldPos.z - basePosition.z)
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

/// A sweeping 3D horizontal wind-shear jet stream in the toroidal sky basin that accelerates visual flight speed.
public struct SkyJetStream: Identifiable, Sendable {
    public let id: Int
    /// Canonical wrapped starting anchor in world XZ (meters).
    public let originXZ: SIMD2<Float>
    /// Unit horizontal travel direction in XZ.
    public let directionXZ: SIMD2<Float>
    /// Arc length along the wind lane (meters).
    public let length: Float
    public let lateralSwayAmp: Float
    public let lateralSwayPhase: Float
    /// Altitude offset above the local cloud surface along the jet lane (meters).
    public let altitudeAboveClouds: Float
    public let tubeRadius: Float
    /// Fractional visual cruise speed boost at stream centerline (e.g., 0.80 => 1.80x visual speed).
    public let speedBoost: Float

    public init(
        id: Int,
        originXZ: SIMD2<Float>,
        directionXZ: SIMD2<Float>,
        length: Float,
        lateralSwayAmp: Float,
        lateralSwayPhase: Float,
        altitudeAboveClouds: Float,
        tubeRadius: Float,
        speedBoost: Float
    ) {
        self.id = id
        self.originXZ = SkyIslandsField.wrapXZ(originXZ)
        let lenSq = simd_length_squared(directionXZ)
        self.directionXZ = lenSq > 1e-6 ? (directionXZ / sqrt(lenSq)) : SIMD2<Float>(0, -1)
        self.length = max(1.0, length)
        self.lateralSwayAmp = lateralSwayAmp
        self.lateralSwayPhase = lateralSwayPhase
        self.altitudeAboveClouds = altitudeAboveClouds
        self.tubeRadius = tubeRadius
        self.speedBoost = speedBoost
    }

    /// Horizontal perpendicular right vector in XZ (`(-dir.y, dir.x)`).
    public var perpXZ: SIMD2<Float> {
        SIMD2<Float>(-directionXZ.y, directionXZ.x)
    }

    /// Canonical wrapped midpoint of the jet stream in world XZ.
    public var wrappedMidpointXZ: SIMD2<Float> {
        SkyIslandsField.wrapXZ(originXZ + directionXZ * (length * 0.5))
    }

    /// Evaluates continuous (unwrapped relative to `originXZ`) 3D centerline point at `u in [0...1]`.
    /// Suitable for emitting continuous ribbon mesh geometry that the renderer shifts toroidally as a chunk.
    public func continuousCenterPosition(in field: SkyIslandsField, atU uRaw: Float) -> SIMD3<Float> {
        let u = max(0.0, min(1.0, uRaw))
        let sway = sin(u * .pi * 2.0 + lateralSwayPhase) * lateralSwayAmp
        let xz = originXZ + directionXZ * (u * length) + perpXZ * sway
        let cloudY = field.cloudSurfaceHeight(atWorldXZ: xz)
        let y = cloudY + max(11.0, altitudeAboveClouds)
        return SIMD3<Float>(xz.x, y, xz.y)
    }

    /// Evaluates continuous midpoint 3D position matching `continuousCenterPosition(in:atU: 0.5)`.
    public func continuousMidpoint(in field: SkyIslandsField) -> SIMD3<Float> {
        continuousCenterPosition(in: field, atU: 0.5)
    }

    /// Evaluates smooth normalized intensity `[0...1]` and speed boost at a 3D toroidal world position.
    public func evaluateBoost(in field: SkyIslandsField, at worldPos: SIMD3<Float>) -> (intensity: Float, boost: Float) {
        // Measure relative to midpoint so even a 400m jet straddling ±3200m has exact shortest delta along its full span.
        let posXZ = SIMD2<Float>(worldPos.x, worldPos.z)
        let relMid = SkyIslandsField.wrapDeltaXZ(from: wrappedMidpointXZ, to: posXZ)
        let alongFromMid = simd_dot(relMid, directionXZ)
        let u = (alongFromMid + length * 0.5) / length
        guard u >= 0.0 && u <= 1.0 else { return (0, 0) }

        let entryExit = smoothstepFloat(0.0, 0.14, u) * (1.0 - smoothstepFloat(0.86, 1.0, u))
        guard entryExit > 0.001 else { return (0, 0) }

        let sway = sin(u * .pi * 2.0 + lateralSwayPhase) * lateralSwayAmp
        let dLat = simd_dot(relMid, perpXZ) - sway
        guard abs(dLat) < tubeRadius else { return (0, 0) }

        let centerXZ = wrappedMidpointXZ + directionXZ * alongFromMid + perpXZ * sway
        let cloudY = field.cloudSurfaceHeight(atWorldXZ: centerXZ)
        let centerY = cloudY + max(11.0, altitudeAboveClouds)
        let dY = (worldPos.y - centerY) * 1.15 // slightly flatter elliptical ribbon cross-section
        let rDist = hypot(dLat, dY)
        guard rDist < tubeRadius else { return (0, 0) }

        let t = rDist / max(0.1, tubeRadius)
        let radial = 1.0 - t * t * (3.0 - 2.0 * t)
        let intensity = radial * entryExit
        return (intensity, speedBoost * intensity)
    }
}

/// Point sample of the deterministic 6400×6400 m periodic 3D volumetric cloudscape.
/// Mirrors the GPU macro cloud field (`evalSkyCloudMacro` in `RideShaders.swift`) 1:1.
public struct SkyCloudVolumeSample: Sendable, Equatable {
    /// Macro volumetric cloud density in `[0...1]` (`0` = clear air, `1` = dense cumulus core).
    public let density: Float
    /// Convective upward air velocity inside rising cumulus towers / domes in m/s (`0...~9.0`).
    public let towerUpdraftMS: Float
    /// True when the sample lies inside visible volumetric cloud mist (`density >= SkyIslandsField.cloudInsideDensityThreshold`).
    public let isInsideCloud: Bool
    /// Local normalized height inside the active cloud structure `[0...1]` (`0` = shadowed base, `1` = sunlit crown).
    public let heightFraction: Float
    /// Signed macro boundary margin (positive inside macro cloud volume, negative in clear air).
    public let macroMargin: Float

    public init(
        density: Float,
        towerUpdraftMS: Float,
        isInsideCloud: Bool,
        heightFraction: Float,
        macroMargin: Float
    ) {
        self.density = density
        self.towerUpdraftMS = towerUpdraftMS
        self.isInsideCloud = isInsideCloud
        self.heightFraction = heightFraction
        self.macroMargin = macroMargin
    }
}

/// Complete deterministic open-3D toroidal Sky Islands archipelago, thermal columns, and jet streams.
/// Wraps seamlessly across `[-halfWorldExtent, +halfWorldExtent)` in both X and Z with zero edges or corridor walls.
public struct SkyIslandsField: Sendable {
    /// Total periodic world extent along X and Z (meters).
    public static let worldExtent: Float = 6400.0
    /// Half world extent (`±3200.0 m`).
    public static let halfWorldExtent: Float = 3200.0
    /// Baseline elevation of the lower undulating cloud deck (world Y meters).
    public static let baseCloudDeckY: Float = 20.0
    /// Soft generous lower abyssal flight floor well below the deep plunging cloud rift bottoms (world Y meters).
    public static let abyssFloorY: Float = -180.0
    /// Generous upper sky altitude ceiling above the tallest cumulus congestus tower crowns (world Y meters).
    public static let skyCeilingY: Float = 460.0
    /// Vertical bounds of the 3D volumetric cloud field (world Y meters).
    public static let cloudVolumeMinY: Float = -195.0
    public static let cloudVolumeMaxY: Float = 435.0
    /// Density threshold at which the aircraft is considered inside volumetric cloud mist.
    public static let cloudInsideDensityThreshold: Float = 0.15
    /// Default spawn clearance above the baseline cloud deck (places spawn in crisp sunny air overlooking the rift & towers).
    public static let defaultSpawnAltitudeAboveDeck: Float = 26.0
    /// Rational unit horizontal cloud drift vector `(4/5, -3/5)` preserving exact 6400 m toroidal periodicity.
    public static let cloudWindDirXZ = SIMD2<Float>(0.80, -0.60)
    /// Slow majestic drift speed of the lower cloud deck and cumulus castles (m/s).
    public static let cloudDeckWindSpeedMS: Float = 1.6
    /// Gentle mid-air drift speed of isolated cumulus puffs (m/s).
    public static let cloudPuffWindSpeedMS: Float = 4.5

    public let seed: UInt64
    public let islands: [SkyIsland]
    public let thermals: [SkyThermalZone]
    public let jetStreams: [SkyJetStream]

    public init(
        seed: UInt64,
        islands: [SkyIsland],
        thermals: [SkyThermalZone],
        jetStreams: [SkyJetStream]
    ) {
        self.seed = seed
        self.islands = islands
        self.thermals = thermals
        self.jetStreams = jetStreams
    }

    // MARK: - Toroidal Wrapping Helpers

    /// Wraps a 1D world coordinate into `[-halfWorldExtent, +halfWorldExtent)`.
    @inline(__always)
    public static func wrapCoord(_ v: Float) -> Float {
        guard v.isFinite else { return 0.0 }
        let e = worldExtent
        let half = halfWorldExtent
        var r = (v + half).truncatingRemainder(dividingBy: e)
        if r < 0.0 { r += e }
        if r >= e { r -= e }
        return r - half
    }

    /// Wraps a 2D XZ coordinate into `[-halfWorldExtent, +halfWorldExtent)^2`.
    @inline(__always)
    public static func wrapXZ(_ xz: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2<Float>(wrapCoord(xz.x), wrapCoord(xz.y))
    }

    /// Wraps X and Z of a 3D position into `[-halfWorldExtent, +halfWorldExtent)` while keeping Y untouched.
    @inline(__always)
    public static func wrapPosition(_ p: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(wrapCoord(p.x), p.y, wrapCoord(p.z))
    }

    /// Shortest signed delta on the 1D toroidal axis in `[-halfWorldExtent, +halfWorldExtent)`.
    @inline(__always)
    public static func wrapDelta(_ delta: Float) -> Float {
        wrapCoord(delta)
    }

    /// Shortest signed 2D XZ vector from `origin` to `target` across the toroidal wrap boundary.
    @inline(__always)
    public static func wrapDeltaXZ(from origin: SIMD2<Float>, to target: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2<Float>(wrapDelta(target.x - origin.x), wrapDelta(target.y - origin.y))
    }

    /// Shortest signed 3D vector from `origin` to `target` (toroidally wrapped in X and Z, linear in Y).
    @inline(__always)
    public static func wrapDelta3D(from origin: SIMD3<Float>, to target: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(
            wrapDelta(target.x - origin.x),
            target.y - origin.y,
            wrapDelta(target.z - origin.z)
        )
    }

    /// Exact integer-multiple-of-`worldExtent` XZ translation that moves `worldPoint` to its
    /// shortest toroidal representative relative to `reference` (zero floating-point drift across ±3200 m!).
    @inline(__always)
    public static func toroidalShiftXZ(for worldPoint: SIMD3<Float>, near reference: SIMD3<Float>) -> SIMD2<Float> {
        guard worldPoint.x.isFinite, worldPoint.z.isFinite, reference.x.isFinite, reference.z.isFinite else {
            return .zero
        }
        let sx = ((reference.x - worldPoint.x) / worldExtent).rounded() * worldExtent
        let sz = ((reference.z - worldPoint.z) / worldExtent).rounded() * worldExtent
        return SIMD2<Float>(sx, sz)
    }

    // MARK: - Seamless Periodic Cloud Sea Heightfield

    /// Smooth deterministic strictly-periodic cloud-sea elevation (world Y meters) over 2D `(X, Z)`.
    /// Every spatial frequency is an exact integer multiple of `2π / worldExtent`, guaranteeing
    /// C-infinity continuity across the `±3200 m` toroidal wrap seam in all 360° directions.
    public func cloudSurfaceHeight(atWorldXZ xz: SIMD2<Float>) -> Float {
        let wx = Self.wrapCoord(xz.x)
        let wz = Self.wrapCoord(xz.y)
        let k0: Float = (.pi * 2.0) / Self.worldExtent

        let p1 = Float(seed & 0xFFFF) * 0.0001
        let p2 = Float((seed >> 16) & 0xFFFF) * 0.0001
        let p3 = Float((seed >> 32) & 0xFFFF) * 0.0001

        let ax = wx * k0
        let az = wz * k0

        // Broad sunlit cumulus massifs & open cloud basins (wavelengths ~1600m, ~914m, ~582m)
        let m1 = sin(ax * 4.0 + az * 3.0 + p1) * cos(ax * 3.0 - az * 5.0 - p2)
        let m2 = sin(ax * 7.0 - az * 6.0 + p2 * 1.7) * 0.55
        let m3 = cos(ax * 11.0 + az * 9.0 - p3) * 0.35

        // Rolling multi-scale cumulus ridges & cloud domes (wavelengths ~278m, ~164m, ~95m)
        let b1 = sin(ax * 23.0 + az * 19.0 + p3) * cos(az * 21.0 - ax * 17.0 + p1)
        let b2 = sin(ax * 39.0 - az * 33.0 + 1.4 + p2) * 0.52
        let b3 = cos(ax * 67.0 + az * 59.0 - 0.9 + p1) * 0.22

        let massifRaw = 0.5 + 0.5 * (m1 * 0.58 + m2 * 0.28 + m3 * 0.14)
        let massifLift = pow(max(0.0, massifRaw), 1.65) * 26.0
        let billow = b1 * 7.2 + b2 * 3.6 + b3 * 1.5

        return Self.baseCloudDeckY + massifLift + billow
    }

    // MARK: - Periodic 3D Volumetric Cloud Field (1:1 CPU / GPU Macro Volume Evaluator)

    @inline(__always)
    private static func wrap6400(_ v: Float) -> Float {
        guard v.isFinite else { return 0.0 }
        return v - floor(v * (1.0 / 6400.0)) * 6400.0
    }

    /// Deterministic 32-bit PCG integer hash (100% bit-for-bit identical to Metal `skyCloudHashU32` — zero float FMA/fract drift!).
    @inline(__always)
    private static func cloudHashU32(_ v: UInt32) -> UInt32 {
        let x = v &* 747_796_405 &+ 2_891_336_453
        let word = ((x >> ((x >> 28) &+ 4)) ^ x) &* 277_803_737
        return (word >> 22) ^ word
    }

    /// Exact bit-for-bit parity with Metal `skyCloudCellHash3(uint, uint, uint)` in `RideShaders.swift`.
    @inline(__always)
    private static func cloudCellHash3(_ icx: Int, _ icz: Int, salt: UInt32) -> SIMD3<Float> {
        let base = UInt32(bitPattern: Int32(icx)) &* 374_761_393
            &+ UInt32(bitPattern: Int32(icz)) &* 668_265_263
            &+ salt &* 1_442_695_041
        let h0 = cloudHashU32(base)
        let h1 = cloudHashU32(base &+ 0x9E37_79B9)
        let h2 = cloudHashU32(base &+ 0x3C6E_F372)
        let inv24: Float = 1.0 / 16_777_216.0
        return SIMD3<Float>(
            Float(h0 >> 8) * inv24,
            Float(h1 >> 8) * inv24,
            Float(h2 >> 8) * inv24
        )
    }

    @inline(__always)
    private static func sminCloud(_ a: Float, _ b: Float, _ k: Float) -> Float {
        let h = max(0.0, min(1.0, 0.5 + 0.5 * (b - a) / k))
        return b + (a - b) * h - k * h * (1.0 - h)
    }

    /// Evaluates the deterministic 100% `6400×6400 m` toroidally periodic 3D volumetric cloudscape at `worldPos` & `time`:
    /// 1. Lower billowing cumulus-stratus deck (`Y ≈ -155…+38 m`) carved by deep plunging canyon rifts (`140–185 m` deep) + lower rift-floor shreds.
    /// 2. Towering multi-lobed cumulus castles (`cumulus congestus`, `Y ≈ +25…+415 m`) with buoyant convective updraft cores (`+5.6…+9.0 m/s`).
    /// 3. Detached mid-altitude drifting cumulus puffs (`Y ≈ +55…+270 m`, `50–115 m` across) gently sailing with the wind.
    /// Mirrors GPU `evalSkyCloudMacro(worldPos, t)` 1:1 in float32.
    public static func sampleCloudVolume(at worldPos: SIMD3<Float>, time: Float = 0.0) -> SkyCloudVolumeSample {
        guard worldPos.x.isFinite, worldPos.y.isFinite, worldPos.z.isFinite else {
            return SkyCloudVolumeSample(density: 0, towerUpdraftMS: 0, isInsideCloud: false, heightFraction: 0.5, macroMargin: -1.0)
        }
        let y = worldPos.y
        if y < -200.0 || y > 440.0 {
            return SkyCloudVolumeSample(density: 0, towerUpdraftMS: 0, isInsideCloud: false, heightFraction: y > 0 ? 1.0 : 0.0, macroMargin: -1.0)
        }
        let safeTime = time.isFinite ? time : 0.0
        let k0: Float = (.pi * 2.0) / 6400.0

        let deckOffX = wrap6400(cloudWindDirXZ.x * (safeTime * cloudDeckWindSpeedMS))
        let deckOffZ = wrap6400(cloudWindDirXZ.y * (safeTime * cloudDeckWindSpeedMS))
        let pxDeck = wrap6400(worldPos.x + deckOffX)
        let pzDeck = wrap6400(worldPos.z + deckOffZ)

        var deckDens: Float = 0.0
        var deckMargin: Float = -1.0
        var deckH: Float = 0.5
        var shredDens: Float = 0.0
        var shredMargin: Float = -1.0

        // 1. Lower Billowing Cloud Deck with Deep Plunging Canyon Rifts + Abyssal Floor Shreds
        if y < 68.0 {
            let ax = pxDeck * k0
            let az = pzDeck * k0

            let warpX = 0.34 * sin(ax * 3.0 - az * 2.0 + 0.70) + 0.15 * cos(ax * 5.0 + az * 4.0 - 1.20)
            let warpZ = 0.34 * cos(ax * 2.0 + az * 3.0 - 0.50) + 0.15 * sin(ax * 4.0 - az * 5.0 + 1.80)
            let qx = ax + warpX
            let qz = az + warpZ

            let canyonA = abs(sin(qx * 3.0 + qz * 2.0 + 0.088))
            let canyonB = abs(sin(qx * 2.0 - qz * 3.0 - 1.75))
            let riftRaw = min(canyonA, canyonB)

            // Organic billowing canyon wall terraces & overhanging ledges along the 170 m vertical cloud cliffs
            let wallShelf = sin(y * 0.025 + qx * 7.0 - qz * 5.0) * 0.068
                          + cos(y * 0.044 - qx * 5.0 + qz * 8.0) * 0.042
            let riftHalfW = 0.18 + smoothstepFloat(-150.0, 22.0, y) * 0.15
            let wallDist = (riftRaw + wallShelf) - riftHalfW
            let deckWallMask = smoothstepFloat(-0.09, 0.15, wallDist)

            let baseWave = sin(ax * 5.0 + az * 4.0 + 0.4) * cos(ax * 4.0 - az * 6.0 - 0.8)
            let medWave = sin(ax * 11.0 - az * 9.0 + 1.3) * 0.55 + cos(ax * 17.0 + az * 13.0 - 0.6) * 0.30
            let deckTopY = 18.0 + baseWave * 15.0 + medWave * 8.5
            let deckBotY = -152.0 + sin(ax * 4.0 - az * 3.0 + 0.9) * 14.0

            let topFade = 1.0 - smoothstepFloat(deckTopY - 14.0, deckTopY + 5.0, y)
            let botFade = smoothstepFloat(deckBotY - 12.0, deckBotY + 22.0, y)
            deckDens = topFade * botFade * deckWallMask * 0.92

            let vertMargin = min((deckTopY + 6.0 - y) / 26.0, (y - (deckBotY - 12.0)) / 30.0)
            let horizMargin = wallDist / 0.14
            deckMargin = min(vertMargin, horizMargin)
            let upperBandH = max(0.0, min(1.0, (y - (deckTopY - 95.0)) / 95.0))
            let fullSpanH = max(0.0, min(1.0, (y - deckBotY) / max(1.0, deckTopY - deckBotY)))
            deckH = upperBandH * 0.72 + fullSpanH * 0.28

            // Ethereal misty lower stratus shreds drifting across the deep rift floor (Y ~ -192..-126 m)
            if y < -120.0 {
                let shredWave = 0.5 + 0.5 * sin(ax * 13.0 + az * 11.0 + 1.1) * cos(ax * 19.0 - az * 15.0 - 0.7)
                let shredEnv = smoothstepFloat(-192.0, -168.0, y) * (1.0 - smoothstepFloat(-152.0, -126.0, y))
                shredDens = smoothstepFloat(0.38, 0.84, shredWave) * shredEnv * 0.44
                shredMargin = shredEnv > 0.001 ? ((shredWave - 0.38) * 1.4 - (1.0 - shredEnv) * 0.8) : -1.0
            }
        }

        // 2. Towering Multi-Lobed Cumulus Castles (periodic 8x8 grid of 800 m cells -> exact 6400 m period!)
        var towerDens: Float = 0.0
        var towerMargin: Float = -1.0
        var towerH: Float = 0.5
        var updraftMS: Float = 0.0

        if y > -20.0 && y < 435.0 {
            let cellSize: Float = 800.0
            let invCellSize: Float = 1.0 / 800.0
            let baseCX = floor(pxDeck * invCellSize - 0.5)
            let baseCZ = floor(pzDeck * invCellSize - 0.5)

            for oz in 0...1 {
                for ox in 0...1 {
                    let cx = baseCX + Float(ox)
                    let cz = baseCZ + Float(oz)
                    let wcx = cx - floor(cx * 0.125) * 8.0
                    let wcz = cz - floor(cz * 0.125) * 8.0
                    let icx = Int((wcx + 0.5).rounded(.towardZero)) & 7
                    let icz = Int((wcz + 0.5).rounded(.towardZero)) & 7

                    let h0 = cloudCellHash3(icx, icz, salt: 17)

                    var active = h0.x < 0.72
                    var fx = 0.24 + 0.52 * h0.y
                    var fz = 0.24 + 0.52 * h0.z
                    var isHero = false
                    var rBase: Float = 0.0
                    var yTop: Float = 0.0
                    var ang: Float = 0.0

                    // Periodic hero cumulus castles framing the opening vista while keeping spawn (0, 50, 0) in crisp clear air
                    if icx == 7 && icz == 7 {
                        active = true; isHero = true; fx = 0.55; fz = 0.3875; rBase = 170.0; yTop = 345.0; ang = 0.85
                    } else if icx == 0 && icz == 7 {
                        active = true; isHero = true; fx = 0.5375; fz = 0.2375; rBase = 185.0; yTop = 385.0; ang = 2.35
                    } else if icx == 7 && icz == 6 {
                        active = true; isHero = true; fx = 0.7375; fz = 0.525; rBase = 195.0; yTop = 415.0; ang = 4.10
                    } else if icx == 0 && icz == 6 {
                        active = true; isHero = true; fx = 0.35; fz = 0.3125; rBase = 175.0; yTop = 360.0; ang = 5.20
                    } else if (icx == 0 || icx == 7) && icz == 0 {
                        fz = max(fz, 0.44)
                    }

                    guard active else { continue }

                    let dx = pxDeck - (cx + fx) * cellSize
                    let dz = pzDeck - (cz + fz) * cellSize
                    let d2XZ = dx * dx + dz * dz
                    if d2XZ > 104_000.0 { continue }

                    if !isHero {
                        let h1 = cloudCellHash3(icx, icz, salt: 43)
                        rBase = 115.0 + 75.0 * h1.x
                        yTop = 215.0 + 185.0 * h1.y
                        ang = h1.z * 6.2831853
                    }

                    let maxR = rBase * 1.65
                    if d2XZ > maxR * maxR { continue }

                    let ca = cos(ang)
                    let sa = sin(ang)

                    // Lobe 0: broad flat-bottomed cumulus shelf pedestal emerging organically from the lower cloud deck
                    let r0xz = rBase * 1.18
                    let dy0Raw = y - 48.0
                    let dy0 = (dy0Raw < 0.0 ? dy0Raw * 1.45 : dy0Raw) / 50.0
                    let d0 = sqrt((dx * dx + dz * dz) / (r0xz * r0xz) + dy0 * dy0)

                    // Lobe 1: leaning main convective column (broken off-axis so towers read craggy, never stacked spheres!)
                    let lean1 = max(0.0, (y - 40.0) / max(1.0, yTop)) * rBase * 0.26
                    let ox1 = dx - ca * (rBase * 0.18 + lean1) + sa * rBase * 0.10
                    let oz1 = dz - sa * (rBase * 0.18 + lean1) - ca * rBase * 0.10
                    let r1xz = rBase * 0.72
                    let dy1 = (y - yTop * 0.44) / (yTop * 0.32)
                    let d1 = sqrt((ox1 * ox1 + oz1 * oz1) / (r1xz * r1xz) + dy1 * dy1)

                    // Lobe 2: stepped asymmetric lower-flank cauliflower shoulder turret
                    let ox2 = dx + ca * rBase * 0.44 - sa * rBase * 0.22
                    let oz2 = dz + sa * rBase * 0.44 + ca * rBase * 0.22
                    let r2xz = rBase * 0.60
                    let dy2 = (y - yTop * 0.48) / (yTop * 0.24)
                    let d2 = sqrt((ox2 * ox2 + oz2 * oz2) / (r2xz * r2xz) + dy2 * dy2)

                    // Lobe 3: dramatic overhanging asymmetric cumulus congestus summit crown
                    let ox3 = dx - (ca * 0.26 - sa * 0.24) * rBase
                    let oz3 = dz - (sa * 0.26 + ca * 0.24) * rBase
                    let r3xz = rBase * 0.56
                    let dy3 = (y - yTop * 0.80) / (yTop * 0.23)
                    let d3 = sqrt((ox3 * ox3 + oz3 * oz3) / (r3xz * r3xz) + dy3 * dy3)

                    let dUnion = sminCloud(sminCloud(d0, d1, 0.26), sminCloud(d2, d3, 0.26), 0.26)
                    let m = 1.0 - dUnion
                    if m > towerMargin {
                        towerMargin = m
                        towerH = max(0.0, min(1.0, (y - 18.0) / max(1.0, yTop - 18.0)))
                    }
                    let dens = smoothstepFloat(-0.08, 0.36, m) * 0.96
                    if dens > towerDens {
                        towerDens = dens
                    }
                    if m > -0.04 {
                        let coreFactor = smoothstepFloat(-0.04, 0.45, m)
                        let vertBuoy = smoothstepFloat(8.0, 52.0, y) * (1.0 - smoothstepFloat(yTop * 0.80, yTop + 8.0, y))
                        let peakUp = 5.6 + 3.4 * max(0.0, min(1.0, (yTop - 210.0) / 190.0))
                        updraftMS = max(updraftMS, peakUp * coreFactor * vertBuoy)
                    }
                }
            }
        }

        // 3. Isolated Drifting Mid-Altitude Cumulus Puffs (periodic 16x16 grid of 400 m cells -> exact 6400 m period!)
        var puffDens: Float = 0.0
        var puffMargin: Float = -1.0
        var puffH: Float = 0.5

        if y > 38.0 && y < 305.0 {
            let puffOffX = wrap6400(cloudWindDirXZ.x * (safeTime * cloudPuffWindSpeedMS))
            let puffOffZ = wrap6400(cloudWindDirXZ.y * (safeTime * cloudPuffWindSpeedMS))
            let pxPuff = wrap6400(worldPos.x + puffOffX)
            let pzPuff = wrap6400(worldPos.z + puffOffZ)

            let cellSize: Float = 400.0
            let invCellSize: Float = 1.0 / 400.0
            let baseCX = floor(pxPuff * invCellSize - 0.5)
            let baseCZ = floor(pzPuff * invCellSize - 0.5)

            for oz in 0...1 {
                for ox in 0...1 {
                    let cx = baseCX + Float(ox)
                    let cz = baseCZ + Float(oz)
                    let wcx = cx - floor(cx * 0.0625) * 16.0
                    let wcz = cz - floor(cz * 0.0625) * 16.0
                    let icx = Int((wcx + 0.5).rounded(.towardZero)) & 15
                    let icz = Int((wcz + 0.5).rounded(.towardZero)) & 15

                    let h0 = cloudCellHash3(icx, icz, salt: 71)

                    var active = h0.x < 0.72
                    var fx = 0.24 + 0.52 * h0.y
                    var fz = 0.24 + 0.52 * h0.z
                    var isHero = false
                    var rPuff: Float = 0.0
                    var hPuff: Float = 0.0
                    var yPuff: Float = 0.0
                    var ang: Float = 0.0

                    // Periodic hero mid-air puffs: frame spawn vista & cast crisp 3D cloud shadows across welcome islands!
                    if icx == 0 && icz == 15 {
                        // Sunward overhead of Welcome Island 0 (+74, 55, -172) along sunDir (+0.58, +0.62, -0.53)
                        active = true; isHero = true; fx = 0.42; fz = 0.355; rPuff = 45.0; hPuff = 22.0; yPuff = 136.0; ang = 0.65
                    } else if icx == 15 && icz == 15 {
                        active = true; isHero = true; fx = 0.80; fz = 0.18; rPuff = 38.0; hPuff = 18.0; yPuff = 152.0; ang = 2.15
                    } else if icx == 0 && icz == 14 {
                        active = true; isHero = true; fx = 0.16; fz = 0.72; rPuff = 46.0; hPuff = 21.0; yPuff = 196.0; ang = 3.80
                    } else if icx == 15 && icz == 14 {
                        active = true; isHero = true; fx = 0.74; fz = 0.38; rPuff = 48.0; hPuff = 24.0; yPuff = 185.0; ang = 5.10
                    }

                    guard active else { continue }

                    let dx = pxPuff - (cx + fx) * cellSize
                    let dz = pzPuff - (cz + fz) * cellSize
                    let d2XZ = dx * dx + dz * dz
                    if d2XZ > 10_800.0 { continue }

                    if !isHero {
                        let h1 = cloudCellHash3(icx, icz, salt: 97)
                        rPuff = 26.0 + 30.0 * h1.x
                        hPuff = 14.0 + 15.0 * h1.y
                        yPuff = 76.0 + 185.0 * h1.z
                        ang = (h0.y + h1.x) * 6.2831853
                        if (icx == 0 || icx == 15) && icz == 0 {
                            yPuff = max(yPuff, 128.0)
                        }
                    }

                    let dy = y - yPuff
                    let maxR = rPuff * 1.85
                    if d2XZ > maxR * maxR || abs(dy) > hPuff * 1.85 { continue }

                    // Flat condensation base (lower half compressed 1.5x) + fluffy asymmetric sibling dome
                    let dy0S = (dy < 0.0) ? (dy * 1.50) : dy
                    let d0 = sqrt((dx * dx + dz * dz) / (rPuff * rPuff) + (dy0S * dy0S) / (hPuff * hPuff))

                    let ca = cos(ang)
                    let sa = sin(ang)
                    let dx1 = dx - ca * rPuff * 0.42
                    let dz1 = dz - sa * rPuff * 0.42
                    let dy1 = y - (yPuff + hPuff * 0.22)
                    let dy1S = (dy1 < 0.0) ? (dy1 * 1.45) : dy1
                    let r1 = rPuff * 0.68
                    let h1v = hPuff * 0.78
                    let d1 = sqrt((dx1 * dx1 + dz1 * dz1) / (r1 * r1) + (dy1S * dy1S) / (h1v * h1v))

                    let dPuff = sminCloud(d0, d1, 0.25)
                    let m = 1.0 - dPuff
                    if m > puffMargin {
                        puffMargin = m
                        puffH = max(0.0, min(1.0, (dy + hPuff * 0.68) / max(1.0, hPuff * 1.75)))
                    }
                    let dens = smoothstepFloat(-0.08, 0.38, m) * 0.90
                    if dens > puffDens {
                        puffDens = dens
                    }
                    if m > 0.0 {
                        updraftMS = max(updraftMS, 2.2 * smoothstepFloat(0.0, 0.50, m))
                    }
                }
            }
        }

        // Combine structures smoothly so heightFraction transitions cleanly where towers surge out of the deck
        let lowerDens = max(deckDens, shredDens)
        let lowerMargin = max(deckMargin, shredMargin)
        let lowerH = (shredMargin > deckMargin) ? 0.18 : deckH
        let upperDens = max(towerDens, puffDens)
        let upperMargin = max(towerMargin, puffMargin)
        let upperH = (puffMargin > towerMargin) ? puffH : towerH

        let macroDensity = max(lowerDens, upperDens)
        let macroMargin = max(lowerMargin, upperMargin)
        let wUpper = smoothstepFloat(-0.12, 0.12, upperMargin - lowerMargin)
        let heightFraction = lowerH + (upperH - lowerH) * wUpper

        return SkyCloudVolumeSample(
            density: macroDensity,
            towerUpdraftMS: updraftMS,
            isInsideCloud: macroDensity >= cloudInsideDensityThreshold,
            heightFraction: heightFraction,
            macroMargin: macroMargin
        )
    }

    /// Instance convenience wrapper for evaluating the shared 3D periodic volumetric cloud field.
    public func sampleCloudVolume(at worldPos: SIMD3<Float>, time: Float = 0.0) -> SkyCloudVolumeSample {
        Self.sampleCloudVolume(at: worldPos, time: time)
    }

    /// Conservative projection-exact frustum check for whether any volumetric cloud intersects the near-camera
    /// `[0.4 m, 18.0 m]` full-resolution overlay wedge across arbitrary aspect ratios (including 21:9 ultrawide) and dynamic FOV.
    /// Skips the full-res overlay completely (`0.00 ms`) in clear open air while activating smoothly before any cloud enters screen!
    public static func hasNearCameraCloudProximity(
        cameraPos: SIMD3<Float>,
        forward: SIMD3<Float>,
        fovYRadians: Float = 1.20,
        aspect: Float = 1.78,
        time: Float
    ) -> Bool {
        if cameraPos.y < cloudVolumeMinY - 25.0 || cameraPos.y > cloudVolumeMaxY + 25.0 {
            return false
        }
        let fwd = simd_length_squared(forward) > 1e-6 ? simd_normalize(forward) : SIMD3<Float>(0, 0, -1)
        let worldUp = abs(fwd.y) < 0.98 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(0, 0, -1)
        let right = simd_normalize(simd_cross(fwd, worldUp))
        let up = simd_normalize(simd_cross(right, fwd))

        let safeFovY = max(0.35, min(2.40, fovYRadians.isFinite ? fovYRadians : 1.20))
        let safeAspect = max(0.50, min(4.0, aspect.isFinite ? aspect : 1.78))
        let tanHalfY = tan(safeFovY * 0.5)
        let tanHalfX = tanHalfY * safeAspect

        // Probe origin + center + 4 corners + 4 edge midpoints of the actual view frustum at 10 m and 18 m!
        let dirs: [SIMD3<Float>] = [
            fwd,
            simd_normalize(fwd + right * tanHalfX + up * tanHalfY),
            simd_normalize(fwd - right * tanHalfX + up * tanHalfY),
            simd_normalize(fwd + right * tanHalfX - up * tanHalfY),
            simd_normalize(fwd - right * tanHalfX - up * tanHalfY),
            simd_normalize(fwd + right * tanHalfX),
            simd_normalize(fwd - right * tanHalfX),
            simd_normalize(fwd + up * tanHalfY),
            simd_normalize(fwd - up * tanHalfY)
        ]
        if sampleCloudVolume(at: cameraPos, time: time).macroMargin > -0.36 {
            return true
        }
        for dir in dirs {
            if sampleCloudVolume(at: cameraPos + dir * 10.0, time: time).macroMargin > -0.36 {
                return true
            }
            if sampleCloudVolume(at: cameraPos + dir * 18.0, time: time).macroMargin > -0.36 {
                return true
            }
        }
        return false
    }

    // MARK: - Deterministic 3D Basin Generation

    /// Generates the complete deterministic open-3D archipelago, thermal columns, and jet streams for a `Course`
    /// (seeded from `course.workout.id`, strictly independent of `course.totalDistance`).
    public static func generate(for course: Course) -> SkyIslandsField {
        var seedVal: UInt64 = 0x51C0_4B91_77A3_2E19
        for b in course.workout.id.uuidString.utf8 {
            seedVal ^= UInt64(b)
            seedVal &*= 1099511628211
        }
        return generate(seed: seedVal)
    }

    /// Generates a deterministic 6400×6400 m seamless wrapping Sky Islands world from a 64-bit seed.
    public static func generate(seed seedVal: UInt64) -> SkyIslandsField {
        var rng = SkySplitMix64(seed: seedVal)
        let tempField = SkyIslandsField(seed: seedVal, islands: [], thermals: [], jetStreams: [])

        var islands: [SkyIsland] = []
        var thermals: [SkyThermalZone] = []
        var jetStreams: [SkyJetStream] = []

        let wingspan = RiderMeshBuilder.gossamerWingspanMeters
        func maxTopDome(radius r: Float) -> Float {
            min(6.2, r * 0.15) + min(3.2, r * 0.085) + min(1.3, r * 0.036) + 0.65
        }

        func makeIsland(
            id: Int,
            xz: SIMD2<Float>,
            radius: Float,
            depthScale: Float,
            altAboveCloud: Float,
            hasWaterfall: Bool,
            waterfallAngle: Float,
            isOuterVista: Bool
        ) -> SkyIsland {
            let wrappedXZ = wrapXZ(xz)
            let cloudY = tempField.cloudSurfaceHeight(atWorldXZ: wrappedXZ)
            let depth = radius * depthScale
            let heroTreeScale = max(1.55, min(2.85, radius * rng.nextRange(0.055, 0.072)))
            let canopyH = maxTopDome(radius: radius) + heroTreeScale * SkyIsland.broadleafUnitHeight
            let topPos = SIMD3<Float>(wrappedXZ.x, cloudY + altAboveCloud, wrappedXZ.y)
            return SkyIsland(
                id: id,
                worldPosition: topPos,
                topRadius: radius,
                depth: depth,
                heroTreeScale: heroTreeScale,
                canopyHeight: canopyH,
                hasWaterfall: hasWaterfall,
                waterfallAngle: waterfallAngle,
                waterfallWidth: radius * rng.nextRange(0.18, 0.27),
                waterfallDrop: max(28.0, min(110.0, altAboveCloud + 10.0)),
                isOuterVista: isOuterVista,
                seed: rng.next()
            )
        }

        var nextIslandID = 0

        // 1A. Guaranteed scenic welcome archipelago framing the opening vista ahead of spawn (0, y, 0) heading -Z.
        //     Keeps the immediate spawn lane ([-42, +42] x [-95, +35]) open while showcasing meadows, waterfalls & sanctuaries!
        let welcomeSpecs: [(xz: SIMD2<Float>, r: Float, depthSc: Float, alt: Float, fall: Bool, fallAng: Float)] = [
            (SIMD2<Float>(  74.0, -172.0), wingspan * 3.6, 0.88, 28.0, true,  Float.pi * 0.82),
            (SIMD2<Float>( -96.0, -295.0), wingspan * 4.1, 0.94, 42.0, true,  Float.pi * 0.18),
            (SIMD2<Float>( 142.0, -475.0), wingspan * 4.5, 1.02, 78.0, true,  Float.pi * 0.72),
            (SIMD2<Float>(-168.0, -680.0), wingspan * 4.8, 1.04, 58.0, true,  Float.pi * 0.12)
        ]
        for spec in welcomeSpecs {
            let isl = makeIsland(
                id: nextIslandID,
                xz: spec.xz,
                radius: spec.r,
                depthScale: spec.depthSc,
                altAboveCloud: spec.alt,
                hasWaterfall: spec.fall,
                waterfallAngle: spec.fallAng,
                isOuterVista: false
            )
            if isIslandClear(isl, of: islands, padding: 36.0) {
                islands.append(isl)
                nextIslandID += 1
            }
        }

        // 1B. Full 360-degree 6400x6400m archipelago basin (12x12 jittered toroidal cells = 533m cells, ~130-145 grand islands)
        let gridCells = 12
        let cellSize = worldExtent / Float(gridCells)
        for cz in 0..<gridCells {
            for cx in 0..<gridCells {
                // Leave ~14% of cells as broad open sunlit cloud bays for soaring circles
                if rng.nextUnit() < 0.14 { continue }

                let baseX = -halfWorldExtent + (Float(cx) + 0.5) * cellSize
                let baseZ = -halfWorldExtent + (Float(cz) + 0.5) * cellSize
                let jitter = cellSize * 0.36
                let candXZ = wrapXZ(SIMD2<Float>(
                    baseX + rng.nextRange(-jitter, jitter),
                    baseZ + rng.nextRange(-jitter, jitter)
                ))

                // Keep immediate spawn area cleanly clear of islands
                if hypot(candXZ.x, candXZ.y) < 125.0 { continue }

                let isHighSanctuary = rng.nextUnit() < 0.28
                let isLowMeadow = !isHighSanctuary && (nextIslandID % 2 == 0)
                let radius = isHighSanctuary
                    ? rng.nextRange(wingspan * 3.3, wingspan * 4.9) // 66m - 98m diameter
                    : rng.nextRange(wingspan * 2.6, wingspan * 4.4) // 52m - 88m diameter
                let depthSc = rng.nextRange(0.80, 1.08)
                let altAboveCloud: Float
                if isHighSanctuary {
                    altAboveCloud = rng.nextRange(76.0, 128.0)
                } else if isLowMeadow {
                    altAboveCloud = rng.nextRange(18.0, 32.0) + radius * depthSc * 0.32
                } else {
                    altAboveCloud = rng.nextRange(32.0, 56.0) + radius * depthSc * 0.42
                }
                let isl = makeIsland(
                    id: nextIslandID,
                    xz: candXZ,
                    radius: radius,
                    depthScale: depthSc,
                    altAboveCloud: altAboveCloud,
                    hasWaterfall: rng.nextUnit() < 0.74,
                    waterfallAngle: rng.nextRange(0.0, .pi * 2.0),
                    isOuterVista: false
                )
                if isIslandClear(isl, of: islands, padding: 38.0) {
                    islands.append(isl)
                    nextIslandID += 1

                    // Occasionally pair a smaller companion island nearby to form scenic archipelago clusters
                    if rng.nextUnit() < 0.20 {
                        let pairAng = rng.nextRange(0.0, .pi * 2.0)
                        let pairDist = rng.nextRange(165.0, 235.0)
                        let pairXZ = wrapXZ(candXZ + SIMD2<Float>(cos(pairAng) * pairDist, sin(pairAng) * pairDist))
                        if hypot(pairXZ.x, pairXZ.y) >= 125.0 {
                            let compR = rng.nextRange(wingspan * 2.5, wingspan * 3.5)
                            let compDepthSc = rng.nextRange(0.82, 1.08)
                            let compAlt = rng.nextRange(24.0, 72.0)
                            let comp = makeIsland(
                                id: nextIslandID,
                                xz: pairXZ,
                                radius: compR,
                                depthScale: compDepthSc,
                                altAboveCloud: compAlt,
                                hasWaterfall: rng.nextUnit() < 0.65,
                                waterfallAngle: pairAng + .pi + rng.nextRange(-0.5, 0.5),
                                isOuterVista: false
                            )
                            if isIslandClear(comp, of: islands, padding: 36.0) {
                                islands.append(comp)
                                nextIslandID += 1
                            }
                        }
                    }
                }
            }
        }

        // 2. Updraft & Downdraft Thermal Columns distributed across the 6400x6400m basin (strictly clear of islands & spawn)
        var nextThermalID = 0

        func tryAddThermal(xz: SIMD2<Float>, kind: SkyThermalKind, radius: Float) -> Bool {
            let wrappedXZ = wrapXZ(xz)
            // Keep opening ~95m around spawn thermal-free so level-flight / cadence-climb behavior starts in clean air
            if hypot(wrappedXZ.x, wrappedXZ.y) < 95.0 { return false }
            let clearOfIslands = !islands.contains { isl in
                let d = wrapDeltaXZ(from: SIMD2<Float>(isl.worldPosition.x, isl.worldPosition.z), to: wrappedXZ)
                return simd_length(d) < isl.maxHullRadius + radius + 12.0
            }
            guard clearOfIslands else { return false }
            let clearOfThermals = !thermals.contains { other in
                let d = wrapDeltaXZ(from: SIMD2<Float>(other.basePosition.x, other.basePosition.z), to: wrappedXZ)
                return simd_length(d) < other.radius + radius + 40.0
            }
            guard clearOfThermals else { return false }
            let baseCloudY = tempField.cloudSurfaceHeight(atWorldXZ: wrappedXZ)
            let topY = baseCloudY + (kind == .updraft ? rng.nextRange(128.0, 155.0) : rng.nextRange(138.0, 162.0))
            let peakRate: Float = kind == .updraft ? rng.nextRange(9.4, 12.6) : -rng.nextRange(8.2, 10.8)
            thermals.append(SkyThermalZone(
                id: nextThermalID,
                kind: kind,
                basePosition: SIMD3<Float>(wrappedXZ.x, baseCloudY, wrappedXZ.y),
                baseY: baseCloudY,
                topY: topY,
                radius: radius,
                peakVerticalSpeedMS: peakRate
            ))
            nextThermalID += 1
            return true
        }

        // Guaranteed inviting updraft & downdraft within easy sightseeing range ahead of spawn
        _ = tryAddThermal(xz: SIMD2<Float>(-46.0, -175.0), kind: .updraft, radius: 24.0)
        _ = tryAddThermal(xz: SIMD2<Float>( 88.0, -335.0), kind: .downdraft, radius: 24.0)

        let thermalGrid = 10
        let thermalCell = worldExtent / Float(thermalGrid)
        var placeUpdraft = true
        for tz in 0..<thermalGrid {
            for tx in 0..<thermalGrid {
                let kind: SkyThermalKind = placeUpdraft ? .updraft : .downdraft
                placeUpdraft.toggle()
                let baseX = -halfWorldExtent + (Float(tx) + 0.5) * thermalCell
                let baseZ = -halfWorldExtent + (Float(tz) + 0.5) * thermalCell
                for _ in 0..<6 {
                    let candXZ = wrapXZ(SIMD2<Float>(
                        baseX + rng.nextRange(-thermalCell * 0.40, thermalCell * 0.40),
                        baseZ + rng.nextRange(-thermalCell * 0.40, thermalCell * 0.40)
                    ))
                    if tryAddThermal(xz: candXZ, kind: kind, radius: rng.nextRange(20.0, 27.0)) {
                        break
                    }
                }
            }
        }

        // 3. Sweeping 3D Jet Streams across the 6400x6400m basin (curving luminous wind lanes at varied altitudes)
        var nextJetID = 0

        func tryAddJetStream(originXZ: SIMD2<Float>, dirAngle: Float, length: Float, altAboveCloud: Float) -> Bool {
            let dir = SIMD2<Float>(sin(dirAngle), -cos(dirAngle))
            let tubeR = rng.nextRange(16.0, 21.0)
            let swayAmp = rng.nextRange(14.0, 28.0)
            let swayPhase = rng.nextRange(0.0, .pi * 2.0)
            let cand = SkyJetStream(
                id: nextJetID,
                originXZ: originXZ,
                directionXZ: dir,
                length: length,
                lateralSwayAmp: swayAmp,
                lateralSwayPhase: swayPhase,
                altitudeAboveClouds: altAboveCloud,
                tubeRadius: tubeR,
                speedBoost: rng.nextRange(0.72, 0.90)
            )
            // Keep jet ribbon clear of floating island hulls along sampled stations
            for step in 0...6 {
                let u = Float(step) / 6.0
                let pt = cand.continuousCenterPosition(in: tempField, atU: u)
                let ptXZ = SIMD2<Float>(pt.x, pt.z)
                for isl in islands {
                    let hullR = isl.maxHullRadius(inLocalYRange: pt.y - isl.worldPosition.y - tubeR, pt.y - isl.worldPosition.y + tubeR)
                    guard hullR > 0.1 else { continue }
                    let d = wrapDeltaXZ(from: SIMD2<Float>(isl.worldPosition.x, isl.worldPosition.z), to: ptXZ)
                    if simd_length(d) < hullR + tubeR + 8.0 {
                        return false
                    }
                }
            }
            jetStreams.append(cand)
            nextJetID += 1
            return true
        }

        // Guaranteed inviting jet stream visible cleanly ahead down the central channel of the welcome archipelago
        _ = tryAddJetStream(originXZ: SIMD2<Float>(10.0, -365.0), dirAngle: 0.0, length: 240.0, altAboveCloud: 34.0)

        let jetGrid = 7
        let jetCell = worldExtent / Float(jetGrid)
        for jz in 0..<jetGrid {
            for jx in 0..<jetGrid {
                let baseX = -halfWorldExtent + (Float(jx) + 0.5) * jetCell
                let baseZ = -halfWorldExtent + (Float(jz) + 0.5) * jetCell
                for _ in 0..<6 {
                    let ox = baseX + rng.nextRange(-jetCell * 0.35, jetCell * 0.35)
                    let oz = baseZ + rng.nextRange(-jetCell * 0.35, jetCell * 0.35)
                    if hypot(ox, oz) < 120.0 { continue }
                    let isHigh = (nextJetID % 3 == 1)
                    let alt: Float = isHigh ? rng.nextRange(64.0, 108.0) : rng.nextRange(20.0, 44.0)
                    let len = rng.nextRange(230.0, 355.0)
                    let ang = rng.nextRange(0.0, .pi * 2.0)
                    if tryAddJetStream(originXZ: SIMD2<Float>(ox, oz), dirAngle: ang, length: len, altAboveCloud: alt) {
                        break
                    }
                }
            }
        }

        return SkyIslandsField(
            seed: seedVal,
            islands: islands,
            thermals: thermals,
            jetStreams: jetStreams
        )
    }

    private static func isIslandClear(_ candidate: SkyIsland, of existing: [SkyIsland], padding: Float) -> Bool {
        let wingspanGap = RiderMeshBuilder.gossamerWingspanMeters + 2.4 // >= 2x hardWingMargin clear channel
        let candXZ = SIMD2<Float>(candidate.worldPosition.x, candidate.worldPosition.z)
        for other in existing {
            let maxSpan = (candidate.topRadius + other.topRadius) * 1.48 + wingspanGap + padding
            let otherXZ = SIMD2<Float>(other.worldPosition.x, other.worldPosition.z)
            let d = wrapDeltaXZ(from: otherXZ, to: candXZ)
            if simd_length(d) < maxSpan {
                // Allow vertical stacking only if cleanly separated vertically (including aircraft vertical clearance)
                let vertGap = abs(candidate.worldPosition.y - other.worldPosition.y)
                if vertGap < max(candidate.depth + other.canopyHeight, other.depth + candidate.canopyHeight) + 18.0 {
                    return false
                }
            }
        }
        return true
    }

    // MARK: - 3D Toroidal Field Queries

    /// Evaluates combined vertical thermal velocity (m/s) and strongest active thermal kind at a 3D world position.
    public func evaluateThermal(at worldPos: SIMD3<Float>) -> (verticalSpeedMS: Float, activeKind: SkyThermalKind?) {
        var totalV: Float = 0
        var strongestAbs: Float = 0
        var strongestKind: SkyThermalKind? = nil
        for thermal in thermals {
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

    /// Evaluates active jet stream speed boost multiplier `(1.0 ... ~1.9)` at a 3D world position.
    public func evaluateJetStream(at worldPos: SIMD3<Float>) -> (intensity: Float, speedMultiplier: Float) {
        var maxIntensity: Float = 0
        var maxBoost: Float = 0
        for jet in jetStreams {
            let res = jet.evaluateBoost(in: self, at: worldPos)
            if res.intensity > maxIntensity { maxIntensity = res.intensity }
            if res.boost > maxBoost { maxBoost = res.boost }
        }
        return (maxIntensity, 1.0 + maxBoost)
    }
}

/// Immutable per-frame 3D open-world flight telemetry snapshot passed to the Metal renderer and HUD.
public struct SkyFlightRenderState: Sendable, Equatable {
    /// True when populated by a live `SkyFlightController` or explicit flight test state.
    public var isInitialized: Bool
    /// Aircraft 3D position in toroidal world coordinates (X and Z wrapped in `[-3200, +3200)`).
    public var worldPosition: SIMD3<Float>
    /// True aircraft horizontal yaw heading in radians (`0` = `-Z`, increasing turns RIGHT toward `+X`).
    public var headingRadians: Float
    /// Pilot-selected bank trim notch in `-3...3` (`-30°, -20°, -10°, 0°, +10°, +20°, +30°`).
    public var bankTrimNotch: Int
    /// Cumulative horizontal distance flown through the Sky Islands world (meters).
    public var flightDistanceMeters: Double
    /// Rider signed altitude relative to the local baseline cloud deck (meters; negative inside deep cloud rifts).
    public var altitudeAboveClouds: Float
    /// Rider world Y position (meters, identical to `worldPosition.y`).
    public var worldY: Float
    /// Current vertical climb/sink rate (m/s; positive = climbing, negative = descending).
    public var verticalSpeedMS: Float
    /// Active visual speed multiplier from jet streams (`1.0` nominal, up to `~1.90` in jet streams).
    public var jetStreamMultiplier: Float
    /// Normalized jet stream slipstream immersion `[0...1]`.
    public var jetStreamIntensity: Float
    /// Active thermal draft (`updraft`, `downdraft`, or `nil`).
    public var activeThermal: SkyThermalKind?
    /// Smoothly eased wing bank/roll angle in radians (`+` bank right, `-` bank left).
    public var bankAngle: Float
    /// Flight pitch angle in radians (`+` nose up, `-` nose down).
    public var pitchAngle: Float
    /// Aerodynamic shear deflection intensity `[0...1]` when sliding past a sky island.
    public var shearIntensity: Float
    /// Direction of shear push relative to aircraft (`-1` pushed left, `+1` pushed right, `0` none).
    public var shearDirection: Float
    /// Smoothly sampled 3D volumetric cloud density at the aircraft (`0` = clear air, `1` = dense cloud core).
    public var cloudDensity: Float
    /// Convective upward air velocity inside rising cumulus towers / domes (m/s, `0...~9.0`).
    public var cloudUpdraftMS: Float
    /// True when the aircraft is actively flying inside volumetric cloud mist.
    public var isInsideCloud: Bool

    public init(
        isInitialized: Bool,
        worldPosition: SIMD3<Float>,
        headingRadians: Float,
        bankTrimNotch: Int,
        flightDistanceMeters: Double,
        altitudeAboveClouds: Float,
        worldY: Float,
        verticalSpeedMS: Float,
        jetStreamMultiplier: Float,
        jetStreamIntensity: Float,
        activeThermal: SkyThermalKind?,
        bankAngle: Float,
        pitchAngle: Float,
        shearIntensity: Float,
        shearDirection: Float,
        cloudDensity: Float = 0.0,
        cloudUpdraftMS: Float = 0.0,
        isInsideCloud: Bool = false
    ) {
        self.isInitialized = isInitialized
        self.worldPosition = worldPosition
        self.headingRadians = headingRadians
        self.bankTrimNotch = bankTrimNotch
        self.flightDistanceMeters = flightDistanceMeters
        self.altitudeAboveClouds = altitudeAboveClouds
        self.worldY = worldY
        self.verticalSpeedMS = verticalSpeedMS
        self.jetStreamMultiplier = jetStreamMultiplier
        self.jetStreamIntensity = jetStreamIntensity
        self.activeThermal = activeThermal
        self.bankAngle = bankAngle
        self.pitchAngle = pitchAngle
        self.shearIntensity = shearIntensity
        self.shearDirection = shearDirection
        self.cloudDensity = cloudDensity
        self.cloudUpdraftMS = cloudUpdraftMS
        self.isInsideCloud = isInsideCloud
    }

    /// Target bank angle in degrees corresponding to `bankTrimNotch`.
    public var targetBankDegrees: Float {
        Float(bankTrimNotch) * SkyFlightController.bankDegreesPerNotch
    }

    public static let `default` = SkyFlightRenderState(
        isInitialized: false,
        worldPosition: SIMD3<Float>(0, 48.0, 0),
        headingRadians: 0.0,
        bankTrimNotch: 0,
        flightDistanceMeters: 0.0,
        altitudeAboveClouds: SkyIslandsField.defaultSpawnAltitudeAboveDeck,
        worldY: 48.0,
        verticalSpeedMS: 0.0,
        jetStreamMultiplier: 1.0,
        jetStreamIntensity: 0.0,
        activeThermal: nil,
        bankAngle: 0.0,
        pitchAngle: 0.0,
        shearIntensity: 0.0,
        shearDirection: 0.0,
        cloudDensity: 0.0,
        cloudUpdraftMS: 0.0,
        isInsideCloud: false
    )
}

/// Stateful, pure open-3D aerodynamic flight controller for Sky Islands:
/// handles true heading + coordinated bank-to-turn flight across a seamless 6400×6400 m toroidal world,
/// tap-to-set bank trim (`-3...3` notches = `-30°...+30°`), thermal updrafts/downdrafts,
/// convective cumulus tower updrafts & free flight through 3D clouds/rifts,
/// cadence-controlled climb/descent & standing boost, jet-stream speed boosts,
/// soft abyssal floor & generous upper sky ceiling, and smooth 3D analytical island shear deflection.
public struct SkyFlightController: Sendable {
    public static let minBankTrimNotch: Int = -3
    public static let maxBankTrimNotch: Int = 3
    public static let bankDegreesPerNotch: Float = 10.0
    /// Coordinated turn rate scale (`yawRate = turnRateScale * tan(bankAngle)`).
    /// Calibrated so at 10 m/s cruise speed: 10° -> ~312 m radius, 20° -> ~151 m radius, 30° -> ~95 m radius.
    public static let turnRateScale: Float = 0.182
    /// Exponential smoothing time constant (seconds) for live cadence input so single-packet jitter and seated/standing shifts feel smooth.
    public static let cadenceSmoothingTauSeconds: Double = 0.40

    public private(set) var worldPosition: SIMD3<Float> = SIMD3<Float>(0, 48.0, 0)
    public private(set) var headingRadians: Float = 0.0
    public private(set) var bankTrimNotch: Int = 0
    public private(set) var flightDistanceMeters: Double = 0.0
    /// First-order smoothed bank target (radians) feeding the critically-damped 2nd-order roll spring for graceful S-curve onset.
    public private(set) var filteredTargetBank: Float = 0.0
    public private(set) var bankAngle: Float = 0.0
    /// Current wing roll angular velocity (rad/s) for critically-damped 2nd-order banking inertia.
    public private(set) var bankVelocity: Float = 0.0
    public private(set) var pitchAngle: Float = 0.0
    /// Exponentially filtered cadence climb-rate drive (m/s).
    public private(set) var smoothedCadenceClimbMS: Float = 0.0
    public private(set) var verticalVelocity: Float = 0.0
    public private(set) var jetStreamMultiplier: Float = 1.0
    public private(set) var jetStreamIntensity: Float = 0.0
    public private(set) var shearIntensity: Float = 0.0
    public private(set) var shearDirection: Float = 0.0
    public private(set) var activeThermal: SkyThermalKind? = nil
    public private(set) var cloudDensity: Float = 0.0
    public private(set) var cloudUpdraftMS: Float = 0.0
    public private(set) var isInsideCloud: Bool = false
    public private(set) var lastAltitudeAboveClouds: Float = SkyIslandsField.defaultSpawnAltitudeAboveDeck
    public private(set) var lastWorldY: Float = 48.0

    public init() {}

    /// Clamps a bank trim notch strictly to `minBankTrimNotch...maxBankTrimNotch` (`-3...3`).
    @inline(__always)
    public static func clampedBankTrimNotch(_ notch: Int) -> Int {
        max(minBankTrimNotch, min(maxBankTrimNotch, notch))
    }

    /// Maps a bank trim notch (`-3...3`) to its target bank angle in radians (`-30°...+30°`).
    @inline(__always)
    public static func targetBankAngleRadians(forNotch notch: Int) -> Float {
        Float(clampedBankTrimNotch(notch)) * (bankDegreesPerNotch * .pi / 180.0)
    }

    /// Right-handed horizontal unit forward vector for `headingRadians` (`0` = `(0, 0, -1)`, `+` turns right toward `+X`).
    @inline(__always)
    public static func forwardVector(forHeading headingRadians: Float) -> SIMD3<Float> {
        SIMD3<Float>(sin(headingRadians), 0.0, -cos(headingRadians))
    }

    /// Right-handed horizontal unit right vector (`cross(forward, up)`) for `headingRadians` (`0` = `(+1, 0, 0)`).
    @inline(__always)
    public static func rightVector(forHeading headingRadians: Float) -> SIMD3<Float> {
        SIMD3<Float>(cos(headingRadians), 0.0, sin(headingRadians))
    }

    /// Normalizes an angle in radians into `[-π, +π)`.
    @inline(__always)
    public static func normalizeAngle(_ radians: Float) -> Float {
        guard radians.isFinite else { return 0.0 }
        let twoPi = Float.pi * 2.0
        var r = (radians + .pi).truncatingRemainder(dividingBy: twoPi)
        if r < 0.0 { r += twoPi }
        if r >= twoPi { r -= twoPi }
        return r - .pi
    }

    /// Updates the pilot's active bank trim notch (`-3...3`) immediately.
    public mutating func setBankTrimNotch(_ notch: Int) {
        bankTrimNotch = Self.clampedBankTrimNotch(notch)
    }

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

    /// Resets flight state cleanly into open 3D toroidal space, guaranteeing `[abyssFloorY, skyCeilingY]` bounds
    /// and full 10 m wingspan island clearance. Allows spawning at any altitude (including inside deep rifts or beside towers).
    public mutating func reset(
        field: SkyIslandsField,
        startXZ: SIMD2<Float> = .zero,
        headingRadians initialHeading: Float = 0.0,
        altitudeAboveClouds initialAltitude: Float = SkyIslandsField.defaultSpawnAltitudeAboveDeck,
        worldTime: Float = 0.0
    ) {
        headingRadians = Self.normalizeAngle(initialHeading)
        bankTrimNotch = 0
        flightDistanceMeters = 0.0
        filteredTargetBank = 0.0
        bankAngle = 0.0
        bankVelocity = 0.0
        pitchAngle = 0.0
        smoothedCadenceClimbMS = 0.0
        verticalVelocity = 0.0
        jetStreamMultiplier = 1.0
        jetStreamIntensity = 0.0
        shearIntensity = 0.0
        shearDirection = 0.0
        activeThermal = nil

        var spawnXZ = SkyIslandsField.wrapXZ(startXZ)
        let baseDeckY = field.cloudSurfaceHeight(atWorldXZ: spawnXZ)
        let safeInitAlt = initialAltitude.isFinite ? initialAltitude : SkyIslandsField.defaultSpawnAltitudeAboveDeck
        var spawnY = max(SkyIslandsField.abyssFloorY, min(SkyIslandsField.skyCeilingY, baseDeckY + safeInitAlt))
        let hardWingMargin: Float = RiderMeshBuilder.gossamerWingspanMeters * 0.5 + 0.8 // 5.8m protects full 10m wingspan
        let right2D = {
            let r = Self.rightVector(forHeading: headingRadians)
            return SIMD2<Float>(r.x, r.z)
        }()

        // 3D toroidal island spawn safety loop
        for _ in 0..<5 {
            var changed = false
            for island in field.islands {
                let localY = spawnY - island.worldPosition.y
                let hullR = island.maxHullRadius(inLocalYRange: localY - 3.0, localY + 8.5)
                guard hullR > 0.001 else { continue }
                let hardR = hullR + hardWingMargin
                let islXZ = SIMD2<Float>(island.worldPosition.x, island.worldPosition.z)
                let rel = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: spawnXZ)
                let dist = simd_length(rel)
                if dist < hardR {
                    let dir = dist > 1e-4 ? (rel / dist) : right2D
                    spawnXZ = SkyIslandsField.wrapXZ(islXZ + dir * (hardR + 0.6))
                    changed = true
                }
            }
            if !changed { break }
        }
        spawnY = max(SkyIslandsField.abyssFloorY, min(SkyIslandsField.skyCeilingY, spawnY))

        worldPosition = SIMD3<Float>(spawnXZ.x, spawnY, spawnXZ.y)
        let finalDeckY = field.cloudSurfaceHeight(atWorldXZ: spawnXZ)
        lastWorldY = spawnY
        lastAltitudeAboveClouds = spawnY - finalDeckY

        let cloudSamp = field.sampleCloudVolume(at: worldPosition, time: worldTime)
        cloudDensity = cloudSamp.density
        cloudUpdraftMS = cloudSamp.towerUpdraftMS
        isInsideCloud = cloudSamp.isInsideCloud
    }

    /// Refreshes sampled cloud density & immersion telemetry at the aircraft's current position (used while paused
    /// so HUD & wing flex stay in lockstep with live drifting clouds).
    public mutating func refreshCloudSample(field: SkyIslandsField, worldTime: Float) {
        let cloudSamp = field.sampleCloudVolume(at: worldPosition, time: worldTime)
        cloudDensity = cloudSamp.density
        cloudUpdraftMS = cloudSamp.towerUpdraftMS
        isInsideCloud = cloudSamp.isInsideCloud
    }

    public func makeRenderState() -> SkyFlightRenderState {
        SkyFlightRenderState(
            isInitialized: true,
            worldPosition: worldPosition,
            headingRadians: headingRadians,
            bankTrimNotch: bankTrimNotch,
            flightDistanceMeters: flightDistanceMeters,
            altitudeAboveClouds: lastAltitudeAboveClouds,
            worldY: worldPosition.y,
            verticalSpeedMS: verticalVelocity,
            jetStreamMultiplier: jetStreamMultiplier,
            jetStreamIntensity: jetStreamIntensity,
            activeThermal: activeThermal,
            bankAngle: bankAngle,
            pitchAngle: pitchAngle,
            shearIntensity: shearIntensity,
            shearDirection: shearDirection,
            cloudDensity: cloudDensity,
            cloudUpdraftMS: cloudUpdraftMS,
            isInsideCloud: isInsideCloud
        )
    }

    /// Advances open-3D Sky Islands flight physics by `dt` seconds using bounded substeps so 4x/12x playback
    /// and temporary frame hitches never discard simulation time or tunnel through islands.
    public mutating func step(
        dt: Float,
        baseForwardSpeedMS: Float,
        bankTrimNotch overrideNotch: Int? = nil,
        isPaused: Bool,
        field: SkyIslandsField,
        cadenceRPM: Double? = nil,
        powerWatts: Double = 0.0,
        ftpWatts: Double = 260.0,
        preferredCadenceRPM: Double = RideEngine.defaultPreferredCadenceRPM,
        standingThresholdRPM: Double = RideEngine.defaultStandingCadenceThresholdRPM,
        worldTime: Float = 0.0,
        unscaledCloudDt: Float? = nil
    ) {
        if let overrideNotch {
            bankTrimNotch = Self.clampedBankTrimNotch(overrideNotch)
        }
        var remaining = max(0.0, min(4.0, dt))
        let safeTime = worldTime.isFinite ? worldTime : 0.0
        if isPaused {
            smoothedCadenceClimbMS = 0.0
            let deckY = field.cloudSurfaceHeight(atWorldXZ: SIMD2<Float>(worldPosition.x, worldPosition.z))
            lastWorldY = worldPosition.y
            lastAltitudeAboveClouds = worldPosition.y - deckY
            let cloudSamp = field.sampleCloudVolume(at: worldPosition, time: safeTime)
            cloudDensity = cloudSamp.density
            cloudUpdraftMS = cloudSamp.towerUpdraftMS
            isInsideCloud = cloudSamp.isInsideCloud
            return
        }
        guard remaining > 0 else { return }
        let totalDt = remaining
        let safeCloudSpan: Float = {
            if let span = unscaledCloudDt, span.isFinite {
                return max(0.0, span)
            }
            return totalDt
        }()
        let cloudRate = (totalDt > 1e-6) ? (safeCloudSpan / totalDt) : 0.0
        let maxSubstep: Float = 0.05
        var simTime = safeTime
        while remaining > 1e-6 {
            let h = min(maxSubstep, remaining)
            stepSubstep(
                dt: h,
                baseForwardSpeedMS: baseForwardSpeedMS,
                field: field,
                cadenceRPM: cadenceRPM,
                powerWatts: powerWatts,
                ftpWatts: ftpWatts,
                preferredCadenceRPM: preferredCadenceRPM,
                standingThresholdRPM: standingThresholdRPM,
                worldTime: simTime
            )
            simTime += h * cloudRate
            remaining -= h
        }
    }

    private mutating func stepSubstep(
        dt clampedDt: Float,
        baseForwardSpeedMS: Float,
        field: SkyIslandsField,
        cadenceRPM: Double?,
        powerWatts: Double,
        ftpWatts: Double,
        preferredCadenceRPM: Double,
        standingThresholdRPM: Double,
        worldTime: Float
    ) {
        let safeBaseSpeed = max(0.0, baseForwardSpeedMS.isFinite ? baseForwardSpeedMS : 0.0)

        // 1. 3D Toroidal Jet Stream evaluation: boosts visual flight speed smoothly without altering ERG or workout timers.
        let jetEval = field.evaluateJetStream(at: worldPosition)
        let jetRate: Float = jetEval.speedMultiplier > jetStreamMultiplier ? 2.8 : 1.35
        let jetBlend = 1.0 - exp(-clampedDt * jetRate)
        jetStreamMultiplier += (jetEval.speedMultiplier - jetStreamMultiplier) * jetBlend
        jetStreamIntensity += (jetEval.intensity - jetStreamIntensity) * (1.0 - exp(-clampedDt * 4.0))

        let effectiveSpeed = safeBaseSpeed * jetStreamMultiplier

        // 2. Smooth Gossamer aerodynamic wing bank toward pilot's tap-set bank trim notch (-30°..+30°).
        //    Cascading a 1st-order filter (rate 5.5) into a 2nd-order critically damped spring (omega 7.5)
        //    guarantees silky S-curve onset, zero single-frame snap, and mathematically zero overshoot!
        let maxBankRad: Float = 0.56 // slightly above 30° (0.5236 rad) for gentle island-shear assist
        let trimTargetBank = Self.targetBankAngleRadians(forNotch: bankTrimNotch)
        let desiredTargetBank = max(-maxBankRad, min(maxBankRad, trimTargetBank + shearDirection * 0.08))
        let targetFilterAlpha = 1.0 - exp(-clampedDt * 5.5)
        filteredTargetBank += (desiredTargetBank - filteredTargetBank) * targetFilterAlpha
        if abs(desiredTargetBank) < 1e-5 && abs(filteredTargetBank) < 1e-5 {
            filteredTargetBank = 0.0
        }

        let bankOmega: Float = 7.5
        let bankX0 = bankAngle - filteredTargetBank
        let bankDecay = exp(-clampedDt * bankOmega)
        let bankB = bankVelocity + bankOmega * bankX0
        let unclampedBank = filteredTargetBank + (bankX0 + bankB * clampedDt) * bankDecay
        bankVelocity = (bankVelocity - bankOmega * bankB * clampedDt) * bankDecay
        if unclampedBank > maxBankRad {
            bankAngle = maxBankRad
            if bankVelocity > 0 { bankVelocity = 0.0 }
        } else if unclampedBank < -maxBankRad {
            bankAngle = -maxBankRad
            if bankVelocity < 0 { bankVelocity = 0.0 }
        } else {
            bankAngle = unclampedBank
        }
        if abs(desiredTargetBank) < 1e-5 && abs(filteredTargetBank) < 1e-5 && abs(bankAngle) < 1e-5 && abs(bankVelocity) < 1e-5 {
            bankAngle = 0.0
            bankVelocity = 0.0
        }

        // 3. Coordinated bank-to-turn yaw rate & 2nd-order midpoint forward integration (no corridor walls!)
        let speedTurnScale = min(1.0, effectiveSpeed / 2.5)
        let yawRate = Self.turnRateScale * tan(bankAngle) * speedTurnScale
        let midHeading = Self.normalizeAngle(headingRadians + 0.5 * yawRate * clampedDt)
        headingRadians = Self.normalizeAngle(headingRadians + yawRate * clampedDt)

        let fwd = Self.forwardVector(forHeading: midHeading)
        let moveDist = effectiveSpeed * clampedDt
        var nextXZ = SkyIslandsField.wrapXZ(SIMD2<Float>(
            worldPosition.x + fwd.x * moveDist,
            worldPosition.z + fwd.z * moveDist
        ))
        flightDistanceMeters += Double(moveDist)

        // 4. Thermal columns + 3D volumetric convective cumulus updrafts + cadence-controlled climb/descent!
        //    No rigid 2D cloud floor: aircraft dives freely into deep cloud rifts and flies straight through clouds.
        let thermalEval = field.evaluateThermal(at: worldPosition)
        activeThermal = thermalEval.activeKind

        let cloudEval = field.sampleCloudVolume(at: worldPosition, time: worldTime)
        let cloudDensAlpha = 1.0 - exp(-clampedDt * 8.0)
        let cloudUpAlpha = 1.0 - exp(-clampedDt * 3.5)
        cloudDensity += (cloudEval.density - cloudDensity) * cloudDensAlpha
        cloudUpdraftMS += (cloudEval.towerUpdraftMS - cloudUpdraftMS) * cloudUpAlpha
        if cloudEval.density < 1e-4 && cloudDensity < 1e-4 { cloudDensity = 0.0 }
        if cloudEval.towerUpdraftMS < 1e-4 && cloudUpdraftMS < 1e-4 { cloudUpdraftMS = 0.0 }
        isInsideCloud = cloudDensity >= SkyIslandsField.cloudInsideDensityThreshold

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

        // Soft abyssal buoyancy cushion only in the bottom 18 m above the deep rift floor (-162..-180 m)
        let minAllowedY = SkyIslandsField.abyssFloorY
        let maxAllowedY = SkyIslandsField.skyCeilingY
        var targetVertVel: Float = thermalEval.verticalSpeedMS + cloudUpdraftMS + cadenceClimbMS
        if worldPosition.y < minAllowedY + 18.0 && targetVertVel < 0.0 {
            let cushionFrac = max(0.0, min(1.0, (worldPosition.y - minAllowedY) / 18.0))
            targetVertVel *= cushionFrac * cushionFrac
        }
        if worldPosition.y > maxAllowedY - 18.0 && targetVertVel > 0.0 {
            let ceilFrac = max(0.0, min(1.0, (maxAllowedY - worldPosition.y) / 18.0))
            targetVertVel *= ceilFrac * ceilFrac
        }
        if abs(targetVertVel) < 0.05 {
            targetVertVel = 0.0
        }
        let hasVerticalDrive = abs(thermalEval.verticalSpeedMS) > 0.1 || cloudUpdraftMS > 0.1 || abs(cadenceClimbMS) > 0.1
        let vertResponse: Float = hasVerticalDrive ? 3.2 : 2.1
        verticalVelocity += (targetVertVel - verticalVelocity) * (1.0 - exp(-clampedDt * vertResponse))

        var nextWorldY = worldPosition.y + verticalVelocity * clampedDt
        if nextWorldY < minAllowedY {
            nextWorldY = minAllowedY
            verticalVelocity = max(0.0, verticalVelocity)
        } else if nextWorldY > maxAllowedY {
            nextWorldY = maxAllowedY
            verticalVelocity = min(0.0, verticalVelocity)
        }

        // 5. Smooth 3D Toroidal Aerodynamic Shear Forces around Floating Sky Islands (no corridor walls!)
        //    Protects the full 10m Gossamer wingspan (`hardWingMargin = 5.6m`) across vertical span [-1.5, +5.2]m.
        var shearPeak: Float = 0.0
        var shearSigned: Float = 0.0
        let boundaryThickness: Float = 24.0
        let hardWingMargin: Float = RiderMeshBuilder.gossamerWingspanMeters * 0.5 + 0.6 // 5.6m > 5.0m half-wingspan!

        // 5a. Smooth buoyant canopy-top ridge cushion & vertical-shelf guard
        let prevWorldY = worldPosition.y
        for island in field.islands {
            let islXZ = SIMD2<Float>(island.worldPosition.x, island.worldPosition.z)
            let relXZ = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: nextXZ)
            let maxCheckR = island.maxHullRadius + hardWingMargin + 8.0
            let distSq = simd_length_squared(relXZ)
            guard distSq < maxCheckR * maxCheckR else { continue }
            let distXZ = sqrt(distSq)

            // Buoyant cushion band above the crowning canopy top (smooth rate-limited ridge-lift)
            let canopyClearY = island.worldPosition.y + island.canopyHeight + 6.6 // canopyClearY - 1.5 > hullTopLimit
            let canopyTopR = island.maxHullRadius(inLocalYRange: island.canopyHeight - 10.0, island.canopyHeight + 5.0) + hardWingMargin + 6.0
            if canopyClearY <= maxAllowedY && distXZ < canopyTopR && prevWorldY >= canopyClearY - 1.5 {
                let heightAbove = max(0.0, prevWorldY - canopyClearY)
                if heightAbove < 12.0 && verticalVelocity < 0.0 {
                    let cushionT = 1.0 - smoothstepFloat(0.0, 12.0, heightAbove)
                    let dampedV = verticalVelocity * (1.0 - cushionT * 0.85)
                    verticalVelocity += (dampedV - verticalVelocity) * (1.0 - exp(-clampedDt * 12.0))
                    nextWorldY = max(minAllowedY, prevWorldY + verticalVelocity * clampedDt)
                }
                if nextWorldY < canopyClearY {
                    let rateLimitedLift = min(canopyClearY, prevWorldY + 6.0 * clampedDt)
                    nextWorldY = max(nextWorldY, rateLimitedLift)
                    verticalVelocity = max(0.0, verticalVelocity)
                    shearPeak = max(shearPeak, 0.30)
                }
                continue
            }

            // General vertical-shelf guard: if previous altitude was clear over this XZ and vertical motion alone
            // would enter a wider hull slice (descending onto companion grove or climbing into overhanging spire), stay clear smoothly!
            if abs(nextWorldY - prevWorldY) > 1e-4 {
                let prevLocalY = prevWorldY - island.worldPosition.y
                let nextLocalY = nextWorldY - island.worldPosition.y
                let prevHullR = island.maxHullRadius(inLocalYRange: prevLocalY - 1.5, prevLocalY + 5.2)
                let nextHullR = island.maxHullRadius(inLocalYRange: nextLocalY - 1.5, nextLocalY + 5.2)
                let wasClear = (prevHullR <= 0.1) || (distXZ >= prevHullR + hardWingMargin - 0.15)
                if wasClear && nextHullR > 0.1 && distXZ < nextHullR + hardWingMargin {
                    if nextWorldY < prevWorldY {
                        nextWorldY = prevWorldY
                        verticalVelocity = max(0.0, verticalVelocity)
                    } else {
                        nextWorldY = max(minAllowedY, prevWorldY)
                        verticalVelocity = min(0.0, verticalVelocity)
                    }
                    shearPeak = max(shearPeak, 0.35)
                }
            }
        }

        func resolveIslandShearPass(pass: Int) {
            let curFwd3 = Self.forwardVector(forHeading: headingRadians)
            let curRight3 = Self.rightVector(forHeading: headingRadians)
            let curFwd2 = SIMD2<Float>(curFwd3.x, curFwd3.z)
            let curRight2 = SIMD2<Float>(curRight3.x, curRight3.z)

            for island in field.islands {
                let localY = nextWorldY - island.worldPosition.y
                let hardHullR = island.maxHullRadius(inLocalYRange: localY - 1.5, localY + 5.2)
                let softHullR = (pass == 0)
                    ? island.maxHullRadius(inLocalYRange: localY - 3.0, localY + 9.0)
                    : hardHullR
                let activeHullR = max(hardHullR, softHullR)
                guard activeHullR > 0.001 else { continue }

                let outerR = activeHullR + boundaryThickness
                let softHardR = activeHullR + hardWingMargin
                let islXZ = SIMD2<Float>(island.worldPosition.x, island.worldPosition.z)
                let relXZ = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: nextXZ)
                let distSq = simd_length_squared(relXZ)
                guard distSq < outerR * outerR else { continue }

                let distXZ = sqrt(distSq)
                let outDir = distXZ > 1e-4 ? (relXZ / distXZ) : curRight2
                let sideDot = simd_dot(outDir, curRight2)
                let pushSign: Float = sideDot >= 0.0 ? 1.0 : -1.0

                let t = max(0.0, min(1.0, (outerR - distXZ) / max(0.5, outerR - softHardR)))
                let smoothT = t * t * (3.0 - 2.0 * t)
                if smoothT > shearPeak {
                    shearPeak = smoothT
                    shearSigned = pushSign * smoothT
                }

                if pass == 0 {
                    let radialSpeed = (12.0 + effectiveSpeed * 1.45) * smoothT
                    nextXZ = SkyIslandsField.wrapXZ(nextXZ + outDir * (radialSpeed * clampedDt))

                    let headOn = -simd_dot(curFwd2, outDir) // > 0 when flying toward island center
                    if headOn > 0.02 && effectiveSpeed > 0.5 {
                        let tangentTurnRate = pushSign * (0.48 + 0.55 * headOn) * smoothT
                        headingRadians = Self.normalizeAngle(headingRadians + tangentTurnRate * clampedDt)
                    }
                }

                // Exact analytical non-penetration safety floor in 3D toroidal space
                if hardHullR > 0.1 {
                    let hardR = hardHullR + hardWingMargin
                    let postRel = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: nextXZ)
                    let postDist = simd_length(postRel)
                    if postDist < hardR {
                        let safeDir = postDist > 1e-4 ? (postRel / postDist) : outDir
                        nextXZ = SkyIslandsField.wrapXZ(islXZ + safeDir * (hardR + 0.15))
                        shearPeak = 1.0
                        shearSigned = pushSign
                    }
                }
            }
        }

        resolveIslandShearPass(pass: 0)
        resolveIslandShearPass(pass: 1)

        // Final altitude bounds clamp (never drops into abyss or exceeds upper sky ceiling)
        if nextWorldY < minAllowedY {
            nextWorldY = minAllowedY
            verticalVelocity = max(0.0, verticalVelocity)
        } else if nextWorldY > maxAllowedY {
            nextWorldY = maxAllowedY
            verticalVelocity = min(0.0, verticalVelocity)
        }

        worldPosition = SIMD3<Float>(nextXZ.x, nextWorldY, nextXZ.y)
        let finalDeckY = field.cloudSurfaceHeight(atWorldXZ: nextXZ)
        lastWorldY = nextWorldY
        lastAltitudeAboveClouds = nextWorldY - finalDeckY

        // 6. Smooth aerodynamic pitch & shear telemetry
        let targetPitch = max(-0.34, min(0.36, verticalVelocity * 0.030))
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
