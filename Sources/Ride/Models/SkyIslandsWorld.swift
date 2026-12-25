import Foundation
import simd

/// Thermal draft direction in the Sky Islands world.
public enum SkyThermalKind: Int, Codable, Sendable, Equatable {
    case updraft = 1
    case downdraft = -1
}

/// Size tier classifying floating sky islands across the 10x archipelago scale spectrum.
public enum SkyIslandTier: Int, Codable, Sendable, Equatable {
    /// Small satellite islets & craggy rock spires (`topRadius` ~ 32–75 m, 64–150 m across).
    case small = 0
    /// Medium Forest Valley highland islands (`topRadius` ~ 110–220 m, 220–440 m across).
    case medium = 1
    /// Colossal Alpine + Forest mega-islands (`topRadius` ~ 320–560 m, 640–1,120 m across, 100–210 m vertical relief).
    case mega = 2
}

/// Rich procedural geomorphology sample on a floating sky island's top terrain surface.
public struct SkyIslandSurfaceSample: Sendable, Equatable {
    /// Surface height in meters relative to `island.worldPosition.y`.
    public let y: Float
    /// Riparian/bank moisture mask `[0...1]` driving mossy banks & damp pebble streambeds.
    public let moisture: Float
    /// Positive water depth (meters) inside alpine tarns, spring ponds & meandering streams (`0` on dry ground).
    public let waterDepth: Float
    /// Concave drainage gully / couloir mask `[0...1]` (drives deeper shaded forest draws & alpine snow tongues).
    public let gully: Float
    /// Angular scree / talus apron mask `[0...1]` beneath steep granite cliff walls.
    public let talus: Float
    /// Wind-scoured exposed granite ridge / arête mask `[0...1]` poking sharply through upper slopes & snow.
    public let ridge: Float
    /// Carved wooded mountain valley corridor mask `[0...1]`.
    public let valleyMask: Float
    /// Approximate upward normal cosine (`n.y` in `[0.25...1.0]`, lower = steeper alpine cliff face).
    public let normalY: Float
}

/// Result of evaluating 3D solid clearance of a banked 10 m wingspan aircraft against a `SkyIsland`.
public struct SkyIslandClearanceSample: Sendable {
    /// True when any point of the aircraft's horizontal wingspan disk overlaps the island's horizontal footprint.
    public let overlapsFootprint: Bool
    /// Conservative maximum solid ceiling (`terrain + local canopy`, island-local Y) across the aircraft's wingspan disk (if overlapping).
    public let maxLocalTopY: Float
    /// Conservative minimum solid underside rock floor (island-local Y) across the aircraft's wingspan disk (if overlapping).
    public let minLocalUndersideY: Float
    /// Minimum signed 3D clearance in meters (`> 0` strictly clear of terrain, flora & underside; `<= 0` penetrating).
    public let signedClearance: Float
    /// True when the aircraft lies above the rim clearance plane (`midLocalY >= -3.5`).
    public let isAboveRimRegime: Bool
}

/// Internal precomputed geomorphology layout shared across terrain sampling, multi-keel undersides, water, flora & flight clearance.
private struct SkyIslandLayout: Sendable {
    struct PeakLobe: Sendable {
        let center: SIMD2<Float>
        let strikeCos: Float
        let strikeSin: Float
        let radiusAlong: Float
        let radiusAcross: Float
        let height: Float
        let sharpness: Float
    }

    struct KeelLobe: Sendable {
        let center: SIMD2<Float>
        let radius: Float
        let depthReach: Float
        let phase: Float
    }

    let tier: SkyIslandTier
    let archetype: SkyIslandArchetype
    let peakRelief: Float
    let snowlineLocalY: Float
    let treelineLocalY: Float
    let valleyDir: SIMD2<Float>
    let valleyPerp: SIMD2<Float>
    let valleyCurveAmp: Float
    let valleyCurvePhase: Float
    let valleyHalfWidth: Float
    let valleyBackY: Float
    let peaks: (PeakLobe, PeakLobe, PeakLobe)
    let peakCount: Int
    let keels: (KeelLobe, KeelLobe, KeelLobe, KeelLobe, KeelLobe)
    let keelCount: Int
    let pondCenter: SIMD2<Float>
    let pondRadius: Float
    let pondWaterY: Float
    let s1: Float
    let s2: Float
    let s3: Float
    let meanderSign: Float
    let noiseSeed: UInt32
    let chordMargin: Float
    let maxCanopyTreeH: Float

    @inline(__always)
    func valleyCenterXZ(atAlong along: Float, topRadius: Float) -> SIMD2<Float> {
        let u = max(-1.1, min(1.1, along / max(1.0, topRadius)))
        // Smooth S-curve peaking mid-island and landing strictly on the waterfall rim notch at u = +1.0
        let bend = sin((u - 1.0) * .pi * 0.5 + valleyCurvePhase * 0.15) * (1.0 - u * u) * valleyCurveAmp
            + sin(u * .pi + valleyCurvePhase) * (1.0 - min(1.0, abs(u))) * valleyCurveAmp * 0.35
        return valleyDir * along + valleyPerp * bend
    }

    @inline(__always)
    func valleyFloorY(atAlong along: Float, topRadius: Float) -> Float {
        let t = max(0.0, min(1.0, (along + topRadius) / max(1.0, 2.0 * topRadius))) // 0 = back pass rim, 1 = waterfall lip
        // Gentle alpine pass profile: slightly elevated saddle at back entrance, cradling the tarn mid-island, sloping down to waterfall lip
        let smoothSlope = (1.0 - t) * (1.0 - t * 0.35)
        return max(-0.28, -0.28 + valleyBackY * smoothSlope)
    }
}

/// A floating sky island suspended in the cloudscape with complex Alpine/Forest terrain, multi-keel craggy underside,
/// alpine tarns/streams, treeline-grounded flora & plunging waterfalls.
public struct SkyIsland: Identifiable, Sendable {
    public let id: Int
    /// Canonical world-space center of the rim reference plane (X and Z wrapped into `[-halfWorldExtent, +halfWorldExtent)`).
    public let worldPosition: SIMD3<Float>
    /// Horizontal radius of the island rim footprint (meters).
    public let topRadius: Float
    /// Vertical depth of the deepest multi-keel craggy underside below `worldPosition.y` (meters).
    public let depth: Float
    /// Deterministic uniform scale of the hero tree archetype (shared with `SkyIslandsMeshBuilder`).
    public let heroTreeScale: Float
    /// Conservative vertical ceiling above `worldPosition.y` enclosing both mountain peaks and tree canopies (meters).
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
    /// Geomorphological & aesthetic archetype driving silhouette, terracing, foliage, and landmark ruins/citadels.
    public let archetype: SkyIslandArchetype
    /// Per-island painterly rock, moss & foliage palette (encoded into vertex attributes for `World.metal`).
    public let palette: SkyIslandPalette
    /// Analytical 3D bounds & blueprints for procedural baroque ruins, citadels, domes, arches & karst rock pinnacles.
    public let structures: [SkyIslandStructureBound]
    /// Secondary rim & upper-terrace waterfalls cascading down baroque, ruined, and terraced island cliffs.
    public let secondaryWaterfalls: [SkySecondaryWaterfall]

    private let layout: SkyIslandLayout

    private init(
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
        seed: UInt64,
        archetype: SkyIslandArchetype,
        palette: SkyIslandPalette,
        layout: SkyIslandLayout,
        structures: [SkyIslandStructureBound],
        secondaryWaterfalls: [SkySecondaryWaterfall]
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
        self.archetype = archetype
        self.palette = palette
        self.layout = layout
        self.structures = structures
        self.secondaryWaterfalls = secondaryWaterfalls
    }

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
        seed: UInt64,
        archetype overrideArchetype: SkyIslandArchetype? = nil,
        palette overridePalette: SkyIslandPalette? = nil
    ) {
        let tier: SkyIslandTier = topRadius < 85.0 ? .small : (topRadius < 260.0 ? .medium : .mega)
        let picked = SkyIslandArchetypePlanner.selectArchetypeAndPalette(
            tier: tier,
            seed: seed,
            overrideArchetype: overrideArchetype,
            overridePalette: overridePalette
        )
        let computedLayout = Self.makeLayout(
            topRadius: topRadius,
            depth: depth,
            heroTreeScale: heroTreeScale,
            hasWaterfall: hasWaterfall,
            waterfallAngle: waterfallAngle,
            seed: seed,
            archetype: picked.archetype
        )
        let baseMinCanopy = max(
            computedLayout.peakRelief + 8.0,
            (computedLayout.tier == .small ? (computedLayout.peakRelief + heroTreeScale * Self.broadleafUnitHeight + 2.0) : (computedLayout.treelineLocalY + computedLayout.maxCanopyTreeH + 4.0))
        )
        let baseIsland = SkyIsland(
            id: id,
            worldPosition: worldPosition,
            topRadius: topRadius,
            depth: depth,
            heroTreeScale: heroTreeScale,
            canopyHeight: max(canopyHeight, baseMinCanopy),
            hasWaterfall: hasWaterfall,
            waterfallAngle: waterfallAngle,
            waterfallWidth: waterfallWidth,
            waterfallDrop: waterfallDrop,
            isOuterVista: isOuterVista,
            seed: seed,
            archetype: picked.archetype,
            palette: picked.palette,
            layout: computedLayout,
            structures: [],
            secondaryWaterfalls: []
        )

        var peakCenters: [SIMD2<Float>] = []
        if computedLayout.peakCount >= 1 { peakCenters.append(computedLayout.peaks.0.center) }
        if computedLayout.peakCount >= 2 { peakCenters.append(computedLayout.peaks.1.center) }
        if computedLayout.peakCount >= 3 { peakCenters.append(computedLayout.peaks.2.center) }

        let plannedStructures = isOuterVista ? [] : SkyIslandArchetypePlanner.planStructures(
            archetype: picked.archetype,
            tier: tier,
            topRadius: topRadius,
            peakRelief: computedLayout.peakRelief,
            waterfallAngle: waterfallAngle,
            valleyHalfWidth: computedLayout.valleyHalfWidth,
            peakCenters: peakCenters,
            seed: seed,
            sampleGroundY: { lx, lz in
                let d = baseIsland.topSurfaceDetails(localX: lx, localZ: lz)
                return (d.y, d.waterDepth, d.normalY)
            },
            sampleUndersideY: { lx, lz in
                baseIsland.undersideSurfaceY(localX: lx, localZ: lz)
            },
            rimRadiusAtAngle: { ang in
                baseIsland.rimEnvelopeRadius(atAngle: ang)
            },
            valleyCenterAtAlong: { along in
                computedLayout.valleyCenterXZ(atAlong: along, topRadius: topRadius)
            }
        )
        let plannedSecondaryFalls = isOuterVista ? [] : SkyIslandArchetypePlanner.planSecondaryWaterfalls(
            archetype: picked.archetype,
            tier: tier,
            topRadius: topRadius,
            depth: depth,
            primaryAngle: waterfallAngle,
            primaryWidth: waterfallWidth,
            primaryDrop: waterfallDrop,
            hasPrimaryWaterfall: hasWaterfall,
            seed: seed,
            rimRadiusAtAngle: { ang in
                topRadius * max(0.70, Self.radialNoise(angle: ang, ringFrac: 0.0, seed: seed))
            },
            sampleGroundY: { lx, lz in
                baseIsland.topSurfaceDetails(localX: lx, localZ: lz).y
            }
        )

        let maxStructTop = plannedStructures.map(\.topLocalY).max() ?? 0.0
        let finalCanopy = max(canopyHeight, max(baseMinCanopy, maxStructTop + 4.0))

        self.init(
            id: id,
            worldPosition: worldPosition,
            topRadius: topRadius,
            depth: depth,
            heroTreeScale: heroTreeScale,
            canopyHeight: finalCanopy,
            hasWaterfall: hasWaterfall,
            waterfallAngle: waterfallAngle,
            waterfallWidth: waterfallWidth,
            waterfallDrop: waterfallDrop,
            isOuterVista: isOuterVista,
            seed: seed,
            archetype: picked.archetype,
            palette: picked.palette,
            layout: computedLayout,
            structures: plannedStructures,
            secondaryWaterfalls: plannedSecondaryFalls
        )
    }

    /// Size classification across the 10x archipelago hierarchy (`small` <= 85 m, `medium` 85–260 m, `mega` >= 260 m).
    public var sizeTier: SkyIslandTier { layout.tier }

    /// Maximum vertical mountain relief above `worldPosition.y` (meters).
    public var peakReliefHeight: Float { layout.peakRelief }

    /// Local elevation above `worldPosition.y` where Alpine snowfields begin on medium/mega islands (`999` on small islets).
    public var snowlineLocalY: Float { layout.snowlineLocalY }

    /// Local elevation above `worldPosition.y` where subalpine trees stop (strictly below `snowlineLocalY` on mega-islands).
    public var treelineLocalY: Float { layout.treelineLocalY }

    /// Conservative tree archetype bounds at scale 1.0 covering broadleaf, birch, and conifer variants.
    public static let broadleafUnitHeight: Float = 14.8
    public static let broadleafUnitCrownRadius: Float = 6.2
    public static let maxCompanionScaleRatio: Float = 0.70
    public static let maxCompanionRadialFrac: Float = 0.64
    public static let maxHeroOffsetFrac: Float = 0.24

    /// Local vertical threshold below which flight clearance switches to the multi-keel underside hull.
    public static let rimClearanceSplitLocalY: Float = -3.5

    private static func makeLayout(
        topRadius: Float,
        depth: Float,
        heroTreeScale: Float,
        hasWaterfall: Bool,
        waterfallAngle: Float,
        seed: UInt64,
        archetype: SkyIslandArchetype
    ) -> SkyIslandLayout {
        let tier: SkyIslandTier = topRadius < 85.0 ? .small : (topRadius < 260.0 ? .medium : .mega)
        let u0 = Float((seed >> 4) & 0xFF) / 255.0
        let u1 = Float((seed >> 12) & 0xFF) / 255.0
        let u2 = Float((seed >> 20) & 0xFF) / 255.0
        let u3 = Float((seed >> 28) & 0xFF) / 255.0
        let u4 = Float((seed >> 36) & 0xFF) / 255.0
        let u5 = Float((seed >> 44) & 0xFF) / 255.0
        let u6 = Float((seed >> 52) & 0xFF) / 255.0

        let peakRelief: Float
        let snowlineLocalY: Float
        let treelineLocalY: Float
        let chordMargin: Float
        let maxCanopyTreeH: Float
        switch tier {
        case .small:
            let smallBoost: Float = (archetype == .karstSpires) ? 1.28 : 1.0
            peakRelief = min(18.0, topRadius * (0.14 + 0.05 * u0) * smallBoost)
            snowlineLocalY = 999.0
            treelineLocalY = 999.0
            chordMargin = 1.4
            maxCanopyTreeH = heroTreeScale * broadleafUnitHeight + 1.5
        case .medium:
            let medScale: Float = archetype.isArchitectural ? 0.88 : ((archetype == .karstSpires) ? 1.12 : 1.0)
            peakRelief = max(32.0, min(82.0, topRadius * (0.31 + 0.08 * u0) * medScale))
            snowlineLocalY = max(58.0, peakRelief * 0.96 + 10.0)
            treelineLocalY = max(30.0, peakRelief * (archetype == .karstSpires ? 0.56 : 0.70))
            chordMargin = 3.5
            maxCanopyTreeH = min(38.0, heroTreeScale * broadleafUnitHeight + 2.0)
        case .mega:
            // Leave headroom under the 195 m summit ceiling on architectural & karst islands so soaring spires/domes crown the peaks!
            let megaScale: Float = archetype.isArchitectural ? 0.84 : ((archetype == .karstSpires) ? 0.92 : 1.0)
            peakRelief = max(122.0, min(192.0, topRadius * (0.37 + 0.055 * u0) * megaScale))
            snowlineLocalY = max(68.0, peakRelief * (0.49 + 0.06 * u1))
            treelineLocalY = max(44.0, snowlineLocalY - 22.0)
            chordMargin = max(5.2, topRadius * 0.013)
            maxCanopyTreeH = min(44.0, heroTreeScale * broadleafUnitHeight + 2.5)
        }

        let dir = SIMD2<Float>(cos(waterfallAngle), sin(waterfallAngle))
        let perp = SIMD2<Float>(-dir.y, dir.x)
        let meanderSign: Float = ((seed & 1) == 0) ? 1.0 : -1.0
        let valleyCurveAmp: Float = (tier == .small) ? 0.0 : topRadius * (0.065 + 0.045 * u2) * meanderSign
        let valleyCurvePhase: Float = (u3 - 0.5) * 1.1
        let valleyHalfWidth: Float = (tier == .mega)
            ? topRadius * (0.21 + 0.045 * u4)
            : topRadius * (0.20 + 0.04 * u4)
        let valleyBackY: Float = (tier == .mega)
            ? (16.0 + 10.0 * u5)
            : ((tier == .medium) ? (9.0 + 6.0 * u5) : 4.5)

        // Asymmetric twin / triple alpine mountain massifs flanking the carved valley corridor!
        let primarySide: Float = ((seed & 2) == 0) ? 1.0 : -1.0
        let p0Along = topRadius * (-0.04 + 0.24 * u1)
        let p0Perp = primarySide * topRadius * (0.42 + 0.07 * u2)
        let p0Center = dir * p0Along + perp * p0Perp
        let p0Strike = waterfallAngle + primarySide * (0.24 + 0.38 * u3)
        let peakSharpBoost: Float = (archetype == .karstSpires) ? 0.34 : ((archetype == .baroqueCitadel || archetype == .terracedCascades) ? 0.14 : 0.0)
        let peak0 = SkyIslandLayout.PeakLobe(
            center: p0Center,
            strikeCos: cos(p0Strike),
            strikeSin: sin(p0Strike),
            radiusAlong: topRadius * (0.50 + 0.08 * u4),
            radiusAcross: topRadius * (0.31 + 0.06 * u5),
            height: peakRelief * (0.98 + 0.06 * u6),
            sharpness: (tier == .mega ? 1.62 : 1.38) + peakSharpBoost
        )

        let p1Along = topRadius * (-0.10 + 0.28 * u5)
        let p1Perp = -primarySide * topRadius * (0.41 + 0.08 * u3)
        let p1Center = dir * p1Along + perp * p1Perp
        let p1Strike = waterfallAngle - primarySide * (0.22 + 0.44 * u4)
        let peak1 = SkyIslandLayout.PeakLobe(
            center: p1Center,
            strikeCos: cos(p1Strike),
            strikeSin: sin(p1Strike),
            radiusAlong: topRadius * (0.46 + 0.09 * u2),
            radiusAcross: topRadius * (0.29 + 0.06 * u6),
            height: peakRelief * (0.82 + 0.12 * u2),
            sharpness: (tier == .mega ? 1.56 : 1.34) + peakSharpBoost
        )

        let p2Along = topRadius * (-0.38 + 0.16 * u6)
        let p2Perp = primarySide * topRadius * (0.34 + 0.10 * u0)
        let p2Center = dir * p2Along + perp * p2Perp
        let p2Strike = waterfallAngle + primarySide * (0.72 + 0.35 * u1)
        let peak2 = SkyIslandLayout.PeakLobe(
            center: p2Center,
            strikeCos: cos(p2Strike),
            strikeSin: sin(p2Strike),
            radiusAlong: topRadius * (0.36 + 0.08 * u3),
            radiusAcross: topRadius * (0.25 + 0.05 * u1),
            height: peakRelief * (0.68 + 0.14 * u4),
            sharpness: 1.50 + peakSharpBoost
        )
        let peakCount = (tier == .mega) ? 3 : ((tier == .medium) ? 2 : 0)

        // Asymmetric multi-keel hanging granite roots positioned isostatically beneath the mountain massifs
        // (broad interlocking craggy rock roots — never a flat-bottomed pan with a narrow center spike!)
        let keelCount = (tier == .mega) ? 5 : ((tier == .medium) ? 4 : 3)
        let k0Pos = (tier == .small)
            ? SIMD2<Float>(cos(u0 * .pi * 2.0) * topRadius * 0.15, sin(u0 * .pi * 2.0) * topRadius * 0.15)
            : (p0Center * 0.66)
        let k1Pos = (tier == .small)
            ? SIMD2<Float>(cos(u0 * .pi * 2.0 + 2.15) * topRadius * 0.38, sin(u0 * .pi * 2.0 + 2.15) * topRadius * 0.38)
            : (p1Center * 0.68)
        let k2Pos = (tier == .small)
            ? SIMD2<Float>(cos(u0 * .pi * 2.0 + 4.30) * topRadius * 0.42, sin(u0 * .pi * 2.0 + 4.30) * topRadius * 0.42)
            : (tier == .mega
                ? (p2Center * 0.72)
                : (dir * (topRadius * (0.28 + 0.10 * u2)) - perp * (primarySide * topRadius * 0.18)))
        let k3Pos = dir * (topRadius * (0.44 + 0.14 * u3)) + perp * (primarySide * topRadius * 0.42)
        let k4Pos = dir * (-topRadius * (0.42 + 0.14 * u4)) - perp * (primarySide * topRadius * 0.38)

        let keels = (
            SkyIslandLayout.KeelLobe(center: k0Pos, radius: topRadius * (tier == .small ? 0.88 : 0.66), depthReach: depth * 1.00, phase: u0 * 6.28),
            SkyIslandLayout.KeelLobe(center: k1Pos, radius: topRadius * (tier == .small ? 0.62 : 0.60), depthReach: depth * (tier == .small ? 0.76 : 0.90), phase: u1 * 6.28),
            SkyIslandLayout.KeelLobe(center: k2Pos, radius: topRadius * (tier == .small ? 0.54 : 0.54), depthReach: depth * (tier == .small ? 0.64 : 0.80), phase: u2 * 6.28),
            SkyIslandLayout.KeelLobe(center: k3Pos, radius: topRadius * 0.52, depthReach: depth * 0.72, phase: u3 * 6.28),
            SkyIslandLayout.KeelLobe(center: k4Pos, radius: topRadius * 0.50, depthReach: depth * 0.66, phase: u4 * 6.28)
        )

        // Highland spring pond (small) or glacial alpine tarn cradled inside the carved mountain valley (medium/mega)!
        let pondCenter: SIMD2<Float>
        let pondRadius: Float
        let pondWaterY: Float
        if tier == .small {
            let s0 = Float((seed >> 5) & 0xFF) / 255.0
            let s1p = Float((seed >> 13) & 0xFF) / 255.0
            let s2p = Float((seed >> 21) & 0xFF) / 255.0
            let baseAng: Float = hasWaterfall
                ? (waterfallAngle + .pi + (s0 - 0.5) * 0.85)
                : (s0 * .pi * 2.0)
            let offsetFrac: Float = hasWaterfall ? (0.16 + s1p * 0.14) : (0.06 + s1p * 0.14)
            pondCenter = SIMD2<Float>(cos(baseAng) * topRadius * offsetFrac, sin(baseAng) * topRadius * offsetFrac)
            pondRadius = topRadius * (0.20 + s2p * 0.08)
            let baseDome = max(0.0, 1.0 - offsetFrac * offsetFrac) * min(6.2, topRadius * 0.15)
            pondWaterY = max(0.55, baseDome - 0.50)
        } else {
            let tarnAlong = topRadius * (-0.14 + 0.16 * u2)
            let u = max(-1.1, min(1.1, tarnAlong / max(1.0, topRadius)))
            let bend = sin((u - 1.0) * .pi * 0.5 + valleyCurvePhase * 0.15) * (1.0 - u * u) * valleyCurveAmp
                + sin(u * .pi + valleyCurvePhase) * (1.0 - min(1.0, abs(u))) * valleyCurveAmp * 0.35
            pondCenter = dir * tarnAlong + perp * bend
            pondRadius = (tier == .mega)
                ? topRadius * (0.115 + 0.025 * u3)
                : topRadius * (0.135 + 0.030 * u3)
            let tFloor = max(0.0, min(1.0, (tarnAlong + topRadius) / max(1.0, 2.0 * topRadius)))
            let floorY = max(1.2, -0.28 + valleyBackY * (1.0 - tFloor) * (1.0 - tFloor * 0.35))
            pondWaterY = max(tier == .mega ? 4.8 : 2.2, floorY - 0.55)
        }

        return SkyIslandLayout(
            tier: tier,
            archetype: archetype,
            peakRelief: peakRelief,
            snowlineLocalY: snowlineLocalY,
            treelineLocalY: treelineLocalY,
            valleyDir: dir,
            valleyPerp: perp,
            valleyCurveAmp: valleyCurveAmp,
            valleyCurvePhase: valleyCurvePhase,
            valleyHalfWidth: valleyHalfWidth,
            valleyBackY: valleyBackY,
            peaks: (peak0, peak1, peak2),
            peakCount: peakCount,
            keels: keels,
            keelCount: keelCount,
            pondCenter: pondCenter,
            pondRadius: pondRadius,
            pondWaterY: pondWaterY,
            s1: Float(seed & 0x3FF) * 0.023,
            s2: Float((seed >> 10) & 0x3FF) * 0.029,
            s3: Float((seed >> 20) & 0x3FF) * 0.031,
            meanderSign: meanderSign,
            noiseSeed: UInt32(truncatingIfNeeded: seed ^ (seed >> 32)),
            chordMargin: chordMargin,
            maxCanopyTreeH: maxCanopyTreeH
        )
    }

    /// Evaluates the centerline of the carved wooded valley pass (`frac in [-0.95...0.95]`, `-1` back saddle -> `+1` waterfall rim).
    public func valleyPassCenter(atNormalizedAlong frac: Float) -> (localXZ: SIMD2<Float>, floorY: Float) {
        let clamped = max(-0.98, min(0.98, frac))
        let along = clamped * topRadius
        let xz = layout.valleyCenterXZ(atAlong: along, topRadius: topRadius)
        let y = topSurfaceSample(localX: xz.x, localZ: xz.y).y
        return (xz, y)
    }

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

    /// Conservative horizontal rim radius enclosing the top outer ring and draping moss cushion at azimuth `angle`.
    public func rimEnvelopeRadius(atAngle angle: Float) -> Float {
        let rimN = max(0.70, Self.radialNoise(angle: angle, ringFrac: 0.0, seed: seed))
        return topRadius * rimN * 1.08 + 0.6
    }

    /// Deterministic highland pond / glacial alpine tarn center (island-local XZ), radius (meters) & water elevation.
    public var pondSpec: (center: SIMD2<Float>, radius: Float, waterY: Float) {
        (layout.pondCenter, layout.pondRadius, layout.pondWaterY)
    }

    /// Shared meandering brook / mountain stream path geometry from the pond/tarn to the waterfall rim spillway.
    public func brookPathSpec() -> (origin: SIMD2<Float>, dir: SIMD2<Float>, perp: SIMD2<Float>, length: Float, pondWaterY: Float, s2: Float, meanderSign: Float) {
        let dir = SIMD2<Float>(cos(waterfallAngle), sin(waterfallAngle))
        let lipRim = topRadius * Self.radialNoise(angle: waterfallAngle, ringFrac: 0.0, seed: seed) * 1.03
        let lipPt = dir * lipRim
        let seg = lipPt - layout.pondCenter
        let segLen = max(2.0, simd_length(seg))
        let segDir = seg / segLen
        let segPerp = SIMD2<Float>(-segDir.y, segDir.x)
        return (layout.pondCenter, segDir, segPerp, segLen, layout.pondWaterY, layout.s2, layout.meanderSign)
    }

    /// Deterministic lobed shoreline radius of the highland pond / alpine tarn at angle `ang` around `pondSpec.center`.
    public func pondBoundaryRadius(atAngle ang: Float) -> Float {
        let lobe = 1.0 + sin(ang * 2.0 + layout.s1) * 0.14 + cos(ang * 3.0 - layout.s2) * 0.09
        return max(2.2, layout.pondRadius * lobe)
    }

    /// Normalized brook coordinate `u` where the meandering stream leaves the actual lobed pond/tarn shoreline.
    public func brookOutletU() -> Float {
        let spec = brookPathSpec()
        let outletAng = atan2(spec.dir.y, spec.dir.x)
        let lobedR = pondBoundaryRadius(atAngle: outletAng)
        return max(0.05, min(0.62, (lobedR * 0.94) / max(2.0, spec.length)))
    }

    /// Evaluates the shared stream centerline point, surface water elevation, and half-width at normalized `u in [0...1]`.
    public func brookSample(atU uRaw: Float) -> (centerXZ: SIMD2<Float>, waterY: Float, halfWidth: Float, perp: SIMD2<Float>) {
        let u = max(0.0, min(1.0, uRaw))
        let spec = brookPathSpec()
        let uStart = brookOutletU()
        let tDown = max(0.0, min(1.0, (u - uStart) / max(0.1, 1.0 - uStart)))
        let meanderScale: Float = (layout.tier == .small) ? 0.085 : 0.055
        let meanderAmp = topRadius * meanderScale * sin(tDown * .pi)
        let meander = sin(tDown * .pi * 2.0 + spec.s2 * 0.5) * meanderAmp * spec.meanderSign
        let centerXZ = spec.origin + spec.dir * (u * spec.length) + spec.perp * meander
        // Stay level with the tarn/pond across the outlet (`u <= uStart`), then descend smoothly to the waterfall lip!
        let slopeProfile = (layout.tier == .small) ? (tDown * tDown) : (tDown * (0.45 + 0.55 * tDown))
        let waterY = spec.pondWaterY * (1.0 - slopeProfile) + (-0.28) * slopeProfile
        let minHalfW: Float = (layout.tier == .mega) ? max(12.5, topRadius * 0.032) : ((layout.tier == .medium) ? max(6.8, topRadius * 0.044) : 2.8)
        let halfWidth = max(minHalfW, waterfallWidth * (0.46 + 0.14 * tDown))
        return (centerXZ, waterY, halfWidth, spec.perp)
    }

    /// Conservative analytical upper bound of the top ground elevation above `worldPosition.y`.
    public var maxTopSurfaceHeight: Float {
        switch layout.tier {
        case .small:
            let karstExtra: Float = (layout.archetype == .karstSpires) ? min(3.4, topRadius * 0.07) : 0.0
            return min(6.2, topRadius * 0.15) + min(3.2, topRadius * 0.085) + min(1.3, topRadius * 0.036) + 0.65 + karstExtra
        case .medium, .mega:
            return layout.peakRelief + 6.0
        }
    }

    /// Strict conservative maximum horizontal hull radius across all vertical levels `localY` of this island.
    public var maxHullRadius: Float {
        let rockPeak = topRadius * 1.48
        var structPeak: Float = 0.0
        for s in structures {
            structPeak = max(structPeak, simd_length(s.centerXZ) + s.radius + 1.0)
        }
        if layout.tier == .small {
            let heroPeak = topRadius * Self.maxHeroOffsetFrac + heroTreeScale * Self.broadleafUnitCrownRadius
            let compPeak = topRadius * Self.maxCompanionRadialFrac + heroTreeScale * Self.maxCompanionScaleRatio * Self.broadleafUnitCrownRadius
            return max(max(rockPeak, structPeak), max(heroPeak, compPeak)) + 0.15
        }
        // Medium & mega islands keep all trees & structures well inside the rim so rock overhang (`<= 1.38 R`) bounds everything
        return max(rockPeak, structPeak) + 0.5
    }

    /// Conservative 3D bounding sphere enclosing the island mountain summits, multi-keel cliff underside, and tree canopy.
    public var boundingSphere: (center: SIMD3<Float>, radius: Float) {
        let topExtent = max(canopyHeight, maxTopSurfaceHeight + 6.0)
        let midY = worldPosition.y + (topExtent - depth) * 0.5
        let halfH = (topExtent + depth) * 0.5 + 6.0
        let r = hypot(maxHullRadius + 6.0, halfH)
        return (SIMD3<Float>(worldPosition.x, midY, worldPosition.z), r)
    }

    private var hullTopLimit: Float { max(canopyHeight, maxTopSurfaceHeight + 4.0) + 5.0 }
    private var hullBotLimit: Float { -depth - 4.5 }

    /// Evaluates the conservative maximum hull radius across a vertical interval `[minLocalY, maxLocalY]`.
    public func maxHullRadius(inLocalYRange minLocalY: Float, _ maxLocalY: Float) -> Float {
        let lo = min(minLocalY, maxLocalY)
        let hi = max(minLocalY, maxLocalY)
        if hi < hullBotLimit || lo > hullTopLimit { return 0 }
        var best = max(hullRadius(atLocalY: lo), hullRadius(atLocalY: hi))
        let mid = 0.5 * (lo + hi)
        best = max(best, hullRadius(atLocalY: mid))
        let rimLipY: Float = 0.0
        let mossBulgeY: Float = -0.05 * depth
        if rimLipY >= lo && rimLipY <= hi {
            best = max(best, hullRadius(atLocalY: rimLipY))
        }
        if mossBulgeY >= lo && mossBulgeY <= hi {
            best = max(best, hullRadius(atLocalY: mossBulgeY))
        }
        return best
    }

    /// Evaluates the multi-scale procedural landscape height, wetness, water depth, gully/talus/ridge masks & slope
    /// at island-local `(localX, localZ)`. Shared 1:1 between terrain mesh, water mesh, flora placement & 3D flight clearance!
    public func topSurfaceDetails(localX: Float, localZ: Float) -> SkyIslandSurfaceSample {
        let r = hypot(localX, localZ)
        let ang = atan2(localZ, localX)
        let rimScale = max(0.70, Self.radialNoise(angle: ang, ringFrac: 0.0, seed: seed))
        let rNorm = min(1.06, r / max(1.0, topRadius * rimScale))

        // 1. Pond / Alpine Tarn & Meandering Stream proximity masks (computed first so hills calm cleanly into water banks!)
        let dp = SIMD2<Float>(localX - layout.pondCenter.x, localZ - layout.pondCenter.y)
        let pondAng = atan2(dp.y, dp.x)
        let pondR = pondBoundaryRadius(atAngle: pondAng)
        let dPond = hypot(dp.x, dp.y)
        let pondBedMask = 1.0 - smoothstepFloat(pondR * 0.72, pondR * 0.96, dPond)
        let pondEmbankMask = 1.0 - smoothstepFloat(pondR * 1.14, pondR * 1.85, dPond)
        let pondWaterMask = 1.0 - smoothstepFloat(pondR * 0.92, pondR * 1.06, dPond)

        var chBedMask: Float = 0.0
        var chEmbankMask: Float = 0.0
        var chWaterMask: Float = 0.0
        var chWaterY: Float = layout.pondWaterY
        if hasWaterfall {
            let spec = brookPathSpec()
            let rel = SIMD2<Float>(localX, localZ) - spec.origin
            let u = simd_dot(rel, spec.dir) / spec.length
            if u >= -0.06 && u <= 1.08 {
                let uClamped = max(0.0, min(1.0, u))
                let bs = brookSample(atU: uClamped)
                let across = abs(simd_dot(SIMD2<Float>(localX, localZ) - bs.centerXZ, bs.perp))
                let endEnv = smoothstepFloat(-0.04, 0.08, u) * (1.0 - smoothstepFloat(1.03, 1.08, u))
                chBedMask = (1.0 - smoothstepFloat(bs.halfWidth * 0.68, bs.halfWidth * 1.00, across)) * endEnv
                chEmbankMask = (1.0 - smoothstepFloat(bs.halfWidth * 1.24, bs.halfWidth * 2.55, across)) * endEnv
                chWaterMask = (1.0 - smoothstepFloat(bs.halfWidth * 0.90, bs.halfWidth * 1.08, across)) * endEnv
                chWaterY = bs.waterY
            }
        }

        let waterCalm = max(pondEmbankMask, chEmbankMask)

        if layout.tier == .small {
            // Charming small satellite islet & rock knoll (preserves Phase 1/2 lush emerald meadow scale & character!)
            let domeAmp = min(6.2, topRadius * 0.15)
            let dome = max(0.0, 1.0 - rNorm * rNorm) * domeAmp
            let hillEnv = (1.0 - smoothstepFloat(0.58, 1.00, rNorm)) * (1.0 - waterCalm * 0.92)
            let freq1 = 2.6 / max(12.0, topRadius)
            let freq2 = 5.4 / max(12.0, topRadius)
            let hill1 = sin(localX * freq1 + layout.s1) * cos(localZ * freq1 - layout.s2) * min(3.2, topRadius * 0.085)
            let hill2 = sin((localX * 0.74 + localZ * 0.67) * freq2 + layout.s3) * min(1.3, topRadius * 0.036)
            let terraceWave = sin(rNorm * .pi * 2.5 + layout.s1 * 0.4) * 0.30 * hillEnv
            var y = dome + (hill1 + hill2) * hillEnv + terraceWave

            let pondBankFloor = layout.pondWaterY + 0.34
            y = y * (1.0 - pondEmbankMask) + max(y, pondBankFloor) * pondEmbankMask
            if chEmbankMask > 0.001 {
                let brookBankFloor = chWaterY + 0.32
                y = y * (1.0 - chEmbankMask) + max(y, brookBankFloor) * chEmbankMask
            }
            let pondBedTarget = layout.pondWaterY - (0.55 + 0.85 * (1.0 - smoothstepFloat(0.0, pondR * 0.82, dPond)))
            y = y * (1.0 - pondBedMask) + min(y, pondBedTarget) * pondBedMask
            if chBedMask > 0.001 {
                let brookBedTarget = chWaterY - 1.10
                y = y * (1.0 - chBedMask) + min(y, brookBedTarget) * chBedMask
            }

            let rimRoll = smoothstepFloat(0.92, 1.05, rNorm) * (1.0 - chEmbankMask * 0.85)
            y -= rimRoll * min(1.1, topRadius * 0.032)

            let moisture = min(1.0, max(pondEmbankMask * 0.92, chEmbankMask * 0.90))
            let pondDepth = max(0.0, layout.pondWaterY - y) * pondWaterMask
            let brookDepth = hasWaterfall ? (max(0.0, chWaterY - y) * chWaterMask) : 0.0
            let waterDepth = max(pondDepth, brookDepth)

            // Archetype-specific small-islet character: rocky spine trail on shaggy groves (Image 2),
            // craggy stratified rock needles on karst spires, and weathered stone steps on ruin islets!
            let smallRidge: Float
            let smallTalus: Float
            switch layout.archetype {
            case .shaggyGrove:
                let spineAlong = simd_dot(SIMD2<Float>(localX, localZ), layout.valleyPerp)
                let spineWave = sin(spineAlong / max(8.0, topRadius * 0.35) + layout.s1) * topRadius * 0.14
                let spineAcross = abs(simd_dot(SIMD2<Float>(localX, localZ), layout.valleyDir) - spineWave)
                let pathMask = (1.0 - smoothstepFloat(topRadius * 0.06, topRadius * 0.18, spineAcross)) * (1.0 - waterCalm) * (1.0 - smoothstepFloat(0.76, 0.96, rNorm))
                smallTalus = pathMask * 0.85
                smallRidge = pathMask * 0.25
            case .karstSpires:
                let cragF = skyFbm2D(localX * 0.045, localZ * 0.045, seed: layout.noiseSeed &+ 137)
                y += cragF * min(3.4, topRadius * 0.07) * hillEnv
                smallRidge = clampFloat(cragF * 0.88 * (1.0 - waterCalm), 0.0, 1.0)
                smallTalus = clampFloat((1.0 - cragF) * 0.55 * (1.0 - waterCalm), 0.0, 1.0)
            case .baroqueCitadel, .ruinSanctuary, .terracedCascades:
                y = SkyIslandArchetypePlanner.applyBaroqueTerracing(height: y, stepHeight: max(1.8, topRadius * 0.065), strength: 0.48 * hillEnv, noiseShift: layout.s2)
                smallRidge = clampFloat(smoothstepFloat(0.25, 0.75, rNorm) * 0.38 * (1.0 - waterCalm), 0.0, 1.0)
                smallTalus = 0.22 * (1.0 - waterCalm)
            case .alpineHighland:
                smallRidge = 0.12 * hillEnv
                smallTalus = 0.0
            }
            return SkyIslandSurfaceSample(
                y: y,
                moisture: moisture,
                waterDepth: waterDepth,
                gully: 0.0,
                talus: smallTalus,
                ridge: smallRidge,
                valleyMask: 1.0,
                normalY: layout.archetype == .karstSpires ? 0.82 : 0.92
            )
        }

        // 2. Complex Alpine High & Forest Valley Landscape (Medium Highland & Colossal Mega-Islands!)
        let pt = SIMD2<Float>(localX, localZ)
        let along = simd_dot(pt, layout.valleyDir)
        let valCenter = layout.valleyCenterXZ(atAlong: along, topRadius: topRadius)
        let distFromValley = abs(simd_dot(pt - valCenter, layout.valleyPerp))

        // Broad U-shaped glacial valley pass cutting cleanly through the mountain massifs from back saddle to waterfall notch!
        let vNorm = distFromValley / max(12.0, layout.valleyHalfWidth)
        let valleyFloorFlat = 1.0 - smoothstepFloat(0.55, 1.55, vNorm)
        let valleyWallRise = smoothstepFloat(0.45, 2.05, vNorm) // 0 in valley corridor, 1 up on mountain massifs
        // Keep dramatic rocky headlands & stepped cliff shoulders alive all the way to the rim (eliminates flat tabletop apron!),
        // while still tapering smoothly down to 0 around the open central valley pass & primary waterfall notch!
        let headlandWave = 0.5 + 0.5 * sin(ang * 3.0 + layout.s1) * cos(ang * 2.0 - layout.s2)
        let rimBluffFloor: Float = (layout.archetype == .alpineHighland) ? 0.08 : 0.22
        let rimFalloff = (rimBluffFloor + (1.0 - rimBluffFloor) * (1.0 - smoothstepFloat(0.78, 1.03, rNorm)))
            * (1.0 - chEmbankMask * 0.96)

        // Multi-scale ridged multifractal granite erosion & dendritic drainage gullies (fast branchless integer-hash noise!)
        let invScale = 1.0 / max(48.0, topRadius * 0.23)
        let nx = localX * invScale
        let nz = localZ * invScale
        let ridgedMacro = skyRidgedFbm2D(nx * 1.15, nz * 1.15, seed: layout.noiseSeed)
        let ridgedFine = skyRidgedFbm2D(nx * 2.85 + 3.7, nz * 2.85 - 2.1, seed: layout.noiseSeed &+ 7919)
        let macroFbm = skyFbm2D(nx * 0.72 - 1.9, nz * 0.72 + 4.3, seed: layout.noiseSeed &+ 3571)

        // Evaluate anisotropic twin/triple Alpine mountain massifs with sharp razor arêtes, glacial cirques & radiating spurs!
        @inline(__always)
        func evalPeak(_ p: SkyIslandLayout.PeakLobe) -> Float {
            let d = pt - p.center
            let uA = (d.x * p.strikeCos + d.y * p.strikeSin) / max(10.0, p.radiusAlong)
            let uB = (-d.x * p.strikeSin + d.y * p.strikeCos) / max(10.0, p.radiusAcross)
            // Geological folding bends alpine ridge spines organically (zero symmetric gumdrop cones!)
            let bend = (macroFbm - 0.5) * 0.34
            let aFold = uA + bend * 0.55
            let bFold = uB - bend * 0.90
            // Sharp triangular/concave arête cross-section across ridge crest + elongated knife-edge spine
            let ridgeDist = hypot(aFold * 0.88, abs(bFold) * 1.08 + 0.14 * bFold * bFold)
            if ridgeDist >= 1.28 { return 0.0 }
            let t = max(0.0, 1.0 - ridgeDist / 1.28)
            let hornEnv = pow(t, p.sharpness)
            let areteCrest = exp(-abs(bFold) * 3.8) * exp(-aFold * aFold * 1.35) * (0.12 + 0.14 * ridgedMacro)
            let ridgeCarve = 0.42 + 0.50 * ridgedMacro + 0.18 * ridgedFine
            return p.height * (hornEnv * ridgeCarve + areteCrest * t)
        }

        let h0 = evalPeak(layout.peaks.0)
        let h1 = evalPeak(layout.peaks.1)
        let h2 = layout.peakCount >= 3 ? evalPeak(layout.peaks.2) : 0.0
        let peaksCombined = skySmoothMax(skySmoothMax(h0, h1, layout.peakRelief * 0.08), h2, layout.peakRelief * 0.07)

        // Broad foothill benches, craggy coastal headlands & rocky cliff-rim bluffs (breaks up flat cookie-cutter tabletop!)
        let foothillBase = layout.peakRelief * (0.14 + 0.13 * macroFbm) * rimFalloff * valleyWallRise
        let rimBenchMask = smoothstepFloat(0.38, 0.72, rNorm) * valleyWallRise * (1.0 - chEmbankMask * 0.96)
        let rimBluffHeight: Float = (layout.tier == .mega)
            ? ((layout.archetype == .alpineHighland) ? 24.0 : 38.0)
            : ((layout.archetype == .alpineHighland) ? 10.0 : 17.0)
        let rimFoothills = rimBenchMask * (0.30 + 0.45 * ridgedMacro + 0.25 * headlandWave) * rimBluffHeight
        let mountainH = (peaksCombined * 1.02 + foothillBase + rimFoothills) * rimFalloff * (0.06 + 0.94 * valleyWallRise)

        // Deeply eroded alpine couloirs & drainage ravines descending from granite ridges toward the central valley floor
        let gullyPattern = 1.0 - ridgedMacro // high in concave ravines between granite ribs
        let gullyWeight = smoothstepFloat(0.32, 0.84, gullyPattern) * smoothstepFloat(0.16, 0.70, valleyWallRise) * rimFalloff
        let gullyCarve = gullyWeight * (layout.tier == .mega ? 19.5 : 8.0)

        // Smooth valley floor & gentle meadow hummocks inside the carved pass
        let valleyBase = layout.valleyFloorY(atAlong: along, topRadius: topRadius)
        let meadowRoll = (macroFbm - 0.48) * (layout.tier == .mega ? 5.5 : 3.2) * (1.0 - waterCalm * 0.92) * (1.0 - smoothstepFloat(0.84, 1.02, rNorm))

        var rawMountain = max(0.0, mountainH - gullyCarve)
        // Baroque geological terracing & stratified cliff-shelf sculpting tailored to each island archetype!
        let terraceStep: Float = (layout.tier == .mega) ? 24.0 : 12.5
        let terraceNoise = (macroFbm - 0.5) * terraceStep * 0.45
        switch layout.archetype {
        case .baroqueCitadel:
            rawMountain = SkyIslandArchetypePlanner.applyBaroqueTerracing(height: rawMountain, stepHeight: terraceStep * 0.90, strength: 0.72, noiseShift: terraceNoise)
        case .terracedCascades:
            rawMountain = SkyIslandArchetypePlanner.applyBaroqueTerracing(height: rawMountain, stepHeight: terraceStep * 0.82, strength: 0.80, noiseShift: terraceNoise)
        case .ruinSanctuary:
            rawMountain = SkyIslandArchetypePlanner.applyBaroqueTerracing(height: rawMountain, stepHeight: terraceStep * 1.05, strength: 0.54, noiseShift: terraceNoise)
        case .karstSpires:
            rawMountain = SkyIslandArchetypePlanner.applyBaroqueTerracing(height: rawMountain, stepHeight: terraceStep * 1.15, strength: 0.46, noiseShift: terraceNoise)
            // Accentuate sharp vertical karst needles along ridged crests
            rawMountain *= (0.86 + 0.28 * ridgedMacro)
        case .shaggyGrove:
            rawMountain *= 0.82
        case .alpineHighland:
            rawMountain = SkyIslandArchetypePlanner.applyBaroqueTerracing(height: rawMountain, stepHeight: terraceStep * 1.35, strength: 0.16, noiseShift: terraceNoise)
        }

        var y = valleyBase * (1.0 - smoothstepFloat(0.88, 1.03, rNorm)) + rawMountain + meadowRoll

        // Smooth C1 asymptotic summit soft-cap: strictly bounded <= `layout.peakRelief` (<= 195 m on mega-islands)
        // with strictly positive slope everywhere so natural alpine horns NEVER clamp into flat tabletop plateaus!
        let softCap = layout.peakRelief
        let softKnee = softCap * 0.80
        if y > softKnee {
            let span = max(1.0, softCap - softKnee)
            let over = y - softKnee
            y = softKnee + span * (over / (over + span))
        }

        // Frame glacial alpine tarn & meandering stream shorelines cleanly above water so water NEVER floats!
        let bankLift: Float = (layout.tier == .mega) ? 0.72 : 0.50
        let pondBankFloor = layout.pondWaterY + bankLift
        y = y * (1.0 - pondEmbankMask) + max(y, pondBankFloor) * pondEmbankMask
        if chEmbankMask > 0.001 {
            let brookBankFloor = chWaterY + bankLift * 0.90
            y = y * (1.0 - chEmbankMask) + max(y, brookBankFloor) * chEmbankMask
        }

        // Carve deep smooth glacial tarn basin & mountain stream channel strictly beneath water surface (zero terrain poke-through!)
        let tarnDepth: Float = (layout.tier == .mega) ? 2.4 : 1.5
        let pondBedTarget = layout.pondWaterY - (tarnDepth * 0.55 + tarnDepth * 0.75 * (1.0 - smoothstepFloat(0.0, pondR * 0.82, dPond)))
        y = y * (1.0 - pondBedMask) + min(y, pondBedTarget) * pondBedMask
        if chBedMask > 0.001 {
            let streamDepth: Float = (layout.tier == .mega) ? 2.4 : 1.5
            let brookBedTarget = chWaterY - streamDepth
            y = y * (1.0 - chBedMask) + min(y, brookBedTarget) * chBedMask
        }

        // Smooth cliff-lip roll-off right at the outer dry rim (keeping waterfall spillway notch crisp at -0.28 m!)
        let rimRoll = smoothstepFloat(0.93, 1.05, rNorm) * (1.0 - chEmbankMask * 0.90)
        y -= rimRoll * min(3.2, topRadius * 0.014)

        let moisture = min(1.0, max(pondEmbankMask * 0.94, chEmbankMask * 0.92))
        let pondDepth = max(0.0, layout.pondWaterY - y) * pondWaterMask
        let brookDepth = hasWaterfall ? (max(0.0, chWaterY - y) * chWaterMask) : 0.0
        let waterDepth = max(pondDepth, brookDepth)

        // Geomorphological masks driving Alpine High / Baroque / Karst PBR shading & treeline placement
        let relElev = max(0.0, y / max(1.0, layout.peakRelief))
        let archRockBoost: Float = switch layout.archetype {
        case .karstSpires: 0.36
        case .baroqueCitadel, .terracedCascades: 0.22
        case .ruinSanctuary: 0.16
        case .shaggyGrove, .alpineHighland: 0.0
        }
        let ridgeMask = clampFloat((smoothstepFloat(0.42, 0.84, ridgedMacro) * smoothstepFloat(0.14, 0.52, relElev) + archRockBoost * smoothstepFloat(0.08, 0.35, relElev)) * (1.0 - valleyFloorFlat * 0.72), 0.0, 1.0)
        let gullyMask = clampFloat(gullyWeight * (0.45 + 0.55 * smoothstepFloat(0.10, 0.60, relElev)), 0.0, 1.0)
        let talusMask = clampFloat(smoothstepFloat(0.14, 0.50, relElev) * (1.0 - smoothstepFloat(0.70, 0.94, relElev)) * (0.35 + 0.65 * gullyPattern) * (1.0 - moisture), 0.0, 1.0)
        // Fast analytical slope estimate for treeline/flora gating
        let approxSlope = clampFloat(1.0 / hypot(1.0, (mountainH / max(24.0, topRadius * 0.24)) * (0.65 + 0.70 * ridgedMacro)), 0.30, 1.0)

        return SkyIslandSurfaceSample(
            y: y,
            moisture: moisture,
            waterDepth: waterDepth,
            gully: gullyMask,
            talus: talusMask,
            ridge: ridgeMask,
            valleyMask: valleyFloorFlat,
            normalY: approxSlope
        )
    }

    /// Evaluates the smoothly contoured top terrain height, bank moisture `[0...1]`, and water depth (`>0` inside tarn/stream).
    public func topSurfaceSample(localX: Float, localZ: Float) -> (y: Float, moisture: Float, waterDepth: Float) {
        let d = topSurfaceDetails(localX: localX, localZ: localZ)
        return (d.y, d.moisture, d.waterDepth)
    }

    /// Evaluates the exact sculpted asymmetric multi-keel underside elevation (negative local Y meters below `worldPosition.y`)
    /// at island-local `(localX, localZ)`. Shared 1:1 between `SkyIslandsMeshBuilder` (Near & Far LOD) and 3D flight clearance!
    public func undersideSurfaceY(localX: Float, localZ: Float) -> Float {
        let r = hypot(localX, localZ)
        let ang = atan2(localZ, localX)
        let rimScale = max(0.70, Self.radialNoise(angle: ang, ringFrac: 0.0, seed: seed))
        let rNorm = min(1.08, r / max(1.0, topRadius * rimScale))

        // Natural steep monumental cliff hull plunging sharply below the rim into broad interlocking hanging granite keels!
        let invScale = 1.0 / max(32.0, topRadius * 0.34)
        let crag = skyRidgedFbm2D(localX * invScale + 5.1, localZ * invScale - 3.4, seed: layout.noiseSeed &+ 5113)
        let strata = sin(rNorm * 13.0 + crag * 2.8 + layout.s1) * 0.055
        let edgeMask = 1.0 - smoothstepFloat(0.84, 1.04, rNorm)
        let rClamped = min(1.0, rNorm * 0.955)
        let r2 = rClamped * rClamped
        // Small islets taper organically like fractured rock wedges; medium/mega islands plunge steeply into thick monumental cliffs!
        let rimTap: Float = (layout.tier == .small)
            ? pow(max(0.0, 1.0 - r2), 0.56)
            : pow(max(0.0, 1.0 - r2 * r2 * r2), 0.42)
        let vaultBaseFrac: Float = switch layout.archetype {
        case .karstSpires, .ruinSanctuary:
            // Sculptural concave vaulted underside between slender, dramatic hanging stalactite pillar roots (Image 3!)
            (layout.tier == .small) ? 0.34 : 0.30
        case .baroqueCitadel, .terracedCascades:
            (layout.tier == .small) ? 0.42 : 0.38
        case .shaggyGrove, .alpineHighland:
            (layout.tier == .small) ? 0.44 : 0.40
        }
        let baseVaultDepth = depth * vaultBaseFrac * rimTap * (0.76 + 0.40 * crag + strata)

        // Asymmetric hanging rock roots / stalactite pillars merged via smooth-max
        let keelPower: Float = switch layout.archetype {
        case .karstSpires: 1.68
        case .ruinSanctuary: 1.56
        case .baroqueCitadel, .terracedCascades: 1.42
        case .shaggyGrove, .alpineHighland: 1.22
        }
        let ribAmp: Float = (layout.archetype == .karstSpires || layout.archetype == .ruinSanctuary) ? 0.20 : 0.14
        let pt = SIMD2<Float>(localX, localZ)
        @inline(__always)
        func evalKeel(_ k: SkyIslandLayout.KeelLobe) -> Float {
            let d = pt - k.center
            let dist = simd_length(d)
            if dist >= k.radius * 1.20 { return 0.0 }
            let kAng = atan2(d.y, d.x)
            let rib = 1.0 + ribAmp * sin(kAng * 3.0 + k.phase) + 0.10 * cos(kAng * 5.0 - k.phase * 1.3)
            let effR = max(4.0, k.radius * rib)
            let t = max(0.0, 1.0 - dist / effR)
            // Dramatic fluted baroque rock root profile with stepped strata ledges!
            let strataStep = 1.0 + 0.095 * sin(t * 16.0 + k.phase)
            return k.depthReach * pow(t, keelPower) * strataStep
        }

        var keelDepth = evalKeel(layout.keels.0)
        if layout.keelCount >= 2 { keelDepth = skySmoothMax(keelDepth, evalKeel(layout.keels.1), depth * 0.12) }
        if layout.keelCount >= 3 { keelDepth = skySmoothMax(keelDepth, evalKeel(layout.keels.2), depth * 0.12) }
        if layout.keelCount >= 4 { keelDepth = skySmoothMax(keelDepth, evalKeel(layout.keels.3), depth * 0.11) }
        if layout.keelCount >= 5 { keelDepth = skySmoothMax(keelDepth, evalKeel(layout.keels.4), depth * 0.11) }

        let totalDepth = skySmoothMax(baseVaultDepth, keelDepth * (0.28 + 0.72 * edgeMask), depth * 0.13)
        // Clamp strictly inside `[-depth, -1.5]` inside the island belly
        let minBellyFloor = 1.5 * (1.0 - smoothstepFloat(0.88, 1.05, rNorm))
        let clampedDepth = max(minBellyFloor, min(depth, totalDepth))
        return -clampedDepth
    }

    /// Conservative analytical local tree/shrub/boulder canopy clearance height (meters above ground) at `(localX, localZ)`.
    /// Drops cleanly to `0` over open alpine tarns/streams, sheer cliffs, and above alpine treeline so pilots can
    /// skim over tarns, soar through mountain passes, and glide past snow-capped granite peaks with zero invisible walls!
    public func localCanopyAddition(localX: Float, localZ: Float) -> Float {
        let samp = topSurfaceDetails(localX: localX, localZ: localZ)
        return localCanopyAddition(sample: samp, localX: localX, localZ: localZ)
    }

    private func localCanopyAddition(sample samp: SkyIslandSurfaceSample, localX: Float, localZ: Float) -> Float {
        if layout.tier == .small {
            return samp.waterDepth > 0.02 ? 0.0 : layout.maxCanopyTreeH
        }
        let r = hypot(localX, localZ)
        let ang = atan2(localZ, localX)
        let rimScale = max(0.70, Self.radialNoise(angle: ang, ringFrac: 0.0, seed: seed))
        let rNorm = r / max(1.0, topRadius * rimScale)
        let rimFade = 1.0 - smoothstepFloat(0.86, 0.96, rNorm)
        if rimFade <= 0.001 { return 0.0 }

        // Open central valley meadow & water corridor clearance:
        // Keeps the central emerald valley floor, alpine tarn & meandering stream open for exhilarating low valley flight,
        // framed on both sides by lush Forest Valley woodland climbing up to alpine treeline!
        let pt = SIMD2<Float>(localX, localZ)
        let along = simd_dot(pt, layout.valleyDir)
        let valCenter = layout.valleyCenterXZ(atAlong: along, topRadius: topRadius)
        let distFromValley = abs(simd_dot(pt - valCenter, layout.valleyPerp))
        let valleyClearInner = layout.valleyHalfWidth * (layout.tier == .mega ? 0.30 : 0.24)
        let valleyClearOuter = layout.valleyHalfWidth * (layout.tier == .mega ? 0.56 : 0.48)
        let valleyCorridorClear = smoothstepFloat(valleyClearInner, valleyClearOuter, distFromValley)

        let dp = SIMD2<Float>(localX - layout.pondCenter.x, localZ - layout.pondCenter.y)
        let pondR = pondBoundaryRadius(atAngle: atan2(dp.y, dp.x))
        let dPond = hypot(dp.x, dp.y)
        var waterClear = min(valleyCorridorClear, smoothstepFloat(pondR * 1.02, pondR * 1.02 + 16.0, dPond))
        if hasWaterfall {
            let spec = brookPathSpec()
            let rel = SIMD2<Float>(localX, localZ) - spec.origin
            let u = simd_dot(rel, spec.dir) / spec.length
            // Cover strictly past `rimEnvelopeRadius` (`u <= 1.20`) so stream clearing never switches off discontinuously at the waterfall lip!
            if u >= -0.05 && u <= 1.20 {
                let bs = brookSample(atU: max(0.0, min(1.0, u)))
                let across = abs(simd_dot(SIMD2<Float>(localX, localZ) - bs.centerXZ, bs.perp))
                let streamClear = smoothstepFloat(bs.halfWidth * 1.05, bs.halfWidth * 1.05 + 16.0, across)
                waterClear = min(waterClear, streamClear)
            }
        }
        let dryMask = 1.0 - smoothstepFloat(0.0, 0.08, samp.waterDepth)
        waterClear *= dryMask

        // Strictly zero trees above alpine treeline or on sheer vertical cliffs; gentle boulder/shrub cover below snowline
        let elevTreeFade = 1.0 - smoothstepFloat(layout.treelineLocalY - 8.0, layout.treelineLocalY + 10.0, samp.y)
        let slopeTreeFade = smoothstepFloat(0.56, 0.76, samp.normalY)
        let treeCover = layout.maxCanopyTreeH * waterClear * elevTreeFade * slopeTreeFade * rimFade

        let shrubBoulderCover: Float = dryMask
            * (4.8 * (1.0 - smoothstepFloat(layout.snowlineLocalY + 12.0, layout.snowlineLocalY + 38.0, samp.y)) * rimFade)
        return max(treeCover, shrubBoulderCover)
    }

    /// Conservative analytical ceiling (island-local Y) of any architectural structure or karst crag pinnacle
    /// covering `(localX, localZ)`, or `nil` if outside all structure envelopes.
    /// When `smoothCollar > 0`, blends `top` smoothly into `baselineY` across `[rInner, rOuter]` with zero value
    /// jump and zero radial derivative at `d == rOuter` (strictly C1-continuous with the local terrain ceiling!).
    public func structureCeilingLocalY(
        localX: Float,
        localZ: Float,
        padRadius: Float = 0.0,
        smoothCollar: Float = 0.0,
        baselineY: Float? = nil
    ) -> Float? {
        guard !structures.isEmpty else { return nil }
        var best: Float? = nil
        for s in structures {
            let dx = localX - s.centerXZ.x
            let dz = localZ - s.centerXZ.y
            let rInner = max(0.0, s.radius + padRadius)
            let rOuter = rInner + max(0.0, smoothCollar)
            let dSq = dx * dx + dz * dz
            if dSq <= rOuter * rOuter {
                let top = s.topLocalY + 1.2
                let val: Float
                if smoothCollar <= 0.001 || dSq <= rInner * rInner {
                    val = top
                } else {
                    let d = sqrt(dSq)
                    let fade = 1.0 - smoothstepFloat(rInner, rOuter, d)
                    let base = baselineY ?? s.baseLocalY
                    val = base + max(0.0, top - base) * fade
                }
                best = best.map { max($0, val) } ?? val
            }
        }
        return best
    }

    /// Strict conservative local solid ceiling (`terrain + local canopy + adaptive concave-ravine chord margin`,
    /// plus any architectural spire/dome/pinnacle ceiling) in island-local Y.
    /// Keeps clearance razor-tight in the open valley pass & over alpine tarns while conservatively bounding triangle chords
    /// bridging deeply incised alpine rock couloirs & sharp granite ridge faces!
    public func localSolidTopY(localX: Float, localZ: Float) -> Float {
        let samp = topSurfaceDetails(localX: localX, localZ: localZ)
        let canopy = localCanopyAddition(sample: samp, localX: localX, localZ: localZ)
        let ravineChordPad: Float
        switch layout.tier {
        case .small:
            ravineChordPad = 0.0
        case .medium:
            ravineChordPad = samp.gully * 6.5 + (1.0 - samp.valleyMask) * 4.8 + samp.ridge * 2.0
        case .mega:
            ravineChordPad = samp.gully * 15.5 + (1.0 - samp.valleyMask) * 14.5 + samp.ridge * 5.0
        }
        let terrainCeil = samp.y + canopy + layout.chordMargin + ravineChordPad
        if let structCeil = structureCeilingLocalY(
            localX: localX,
            localZ: localZ,
            padRadius: 1.5,
            smoothCollar: 16.0,
            baselineY: terrainCeil
        ) {
            return max(terrainCeil, structCeil)
        }
        return terrainCeil
    }

    /// Strict conservative local underside rock floor (island-local Y) enclosing the multi-keel underside mesh & hanging crag spires
    /// (including interior & edge-midpoint chords of steep curved cliff/belly triangles!).
    public func localUndersideFloorY(localX: Float, localZ: Float) -> Float {
        let rawY = undersideSurfaceY(localX: localX, localZ: localZ)
        let spirePad: Float = switch layout.tier {
        case .small: max(4.5, depth * 0.09)
        case .medium: max(22.0, depth * 0.245)
        case .mega: max(25.0, depth * 0.21)
        }
        return max(-depth - 4.2, rawY - spirePad)
    }

    /// Evaluates the exact signed horizontal clearance from ALL 13 banked wingspan probes to the curved lobed rim,
    /// plus the exact outward boundary normal of the lobed rim at the deepest-penetrating (or closest) probe.
    public func wingRimClearance(
        relXZ: SIMD2<Float>,
        wingRadius: Float = RiderMeshBuilder.gossamerWingspanMeters * 0.5 + 0.6
    ) -> (minGap: Float, outwardDir: SIMD2<Float>) {
        let rMid = wingRadius * 0.5
        let diag = wingRadius * 0.70710678
        let offsets: [SIMD2<Float>] = [
            .zero,
            SIMD2<Float>( wingRadius, 0), SIMD2<Float>(-wingRadius, 0),
            SIMD2<Float>(0,  wingRadius), SIMD2<Float>(0, -wingRadius),
            SIMD2<Float>( diag,  diag), SIMD2<Float>(-diag,  diag),
            SIMD2<Float>( diag, -diag), SIMD2<Float>(-diag, -diag),
            SIMD2<Float>( rMid, 0), SIMD2<Float>(-rMid, 0),
            SIMD2<Float>(0,  rMid), SIMD2<Float>(0, -rMid)
        ]
        var minGap: Float = .greatestFiniteMagnitude
        var worstQ = relXZ
        for off in offsets {
            let q = relXZ + off
            let qR = simd_length(q)
            let rimR = rimEnvelopeRadius(atAngle: atan2(q.y, q.x))
            let gap = qR - rimR
            if gap < minGap {
                minGap = gap
                worstQ = q
            }
        }
        // Outward normal of the curved lobed rim `F(x, z) = |q| - rimEnvelopeRadius(atan2(z, x))` at `worstQ`
        let eps: Float = 1.5
        @inline(__always)
        func rimSDF(_ p: SIMD2<Float>) -> Float {
            simd_length(p) - rimEnvelopeRadius(atAngle: atan2(p.y, p.x))
        }
        let gx = rimSDF(SIMD2<Float>(worstQ.x + eps, worstQ.y)) - rimSDF(SIMD2<Float>(worstQ.x - eps, worstQ.y))
        let gz = rimSDF(SIMD2<Float>(worstQ.x, worstQ.y + eps)) - rimSDF(SIMD2<Float>(worstQ.x, worstQ.y - eps))
        let gVec = SIMD2<Float>(gx, gz)
        let gLen = simd_length(gVec)
        let outwardDir: SIMD2<Float>
        if gLen > 1e-4 {
            outwardDir = gVec / gLen
        } else {
            let d = simd_length(relXZ)
            outwardDir = d > 1e-4 ? (relXZ / d) : SIMD2<Float>(1, 0)
        }
        return (minGap, outwardDir)
    }

    /// Evaluates exact 3D solid clearance of a banked 10 m wingspan aircraft (`wingRadius = 5.6 m`, vertical `[-1.8, +5.8] m`)
    /// against this island in toroidal world coordinates. Used identically by flight physics and verification tests!
    public func evaluateAircraftClearance(
        worldPosition aircraftPos: SIMD3<Float>,
        wingRadius: Float = RiderMeshBuilder.gossamerWingspanMeters * 0.5 + 0.6
    ) -> SkyIslandClearanceSample {
        let relXZ = SkyIslandsField.wrapDeltaXZ(
            from: SIMD2<Float>(worldPosition.x, worldPosition.z),
            to: SIMD2<Float>(aircraftPos.x, aircraftPos.z)
        )
        let localY = aircraftPos.y - worldPosition.y
        let botLocalY = localY - 1.8
        let topLocalY = localY + 5.8
        let isAboveRim = localY >= Self.rimClearanceSplitLocalY

        // Fast broadphase reject
        let broadR = maxHullRadius + wingRadius + 4.0
        if simd_length_squared(relXZ) > broadR * broadR {
            return SkyIslandClearanceSample(
                overlapsFootprint: false,
                maxLocalTopY: -depth - 10.0,
                minLocalUndersideY: hullTopLimit + 10.0,
                signedClearance: simd_length(relXZ) - (maxHullRadius + wingRadius),
                isAboveRimRegime: isAboveRim
            )
        }

        // Small islets preserve exact radial hull clearance (seamless compatibility & crisp glide-around feel!)
        if layout.tier == .small {
            let hullR = maxHullRadius(inLocalYRange: localY - 1.8, localY + 5.8)
            let dist = simd_length(relXZ)
            let clearance = (hullR > 0.001) ? (dist - (hullR + wingRadius)) : 100.0
            return SkyIslandClearanceSample(
                overlapsFootprint: hullR > 0.001 && dist < hullR + wingRadius,
                maxLocalTopY: canopyHeight + 5.0,
                minLocalUndersideY: -depth - 4.5,
                signedClearance: clearance,
                isAboveRimRegime: isAboveRim
            )
        }

        // Medium & Colossal Mega-Islands: 13-point banked wingspan disk probe against 3D terrain + canopy + multi-keel underside!
        let rMid = wingRadius * 0.5
        let diag = wingRadius * 0.70710678
        let offsets: [SIMD2<Float>] = [
            .zero,
            SIMD2<Float>( wingRadius, 0), SIMD2<Float>(-wingRadius, 0),
            SIMD2<Float>(0,  wingRadius), SIMD2<Float>(0, -wingRadius),
            SIMD2<Float>( diag,  diag), SIMD2<Float>(-diag,  diag),
            SIMD2<Float>( diag, -diag), SIMD2<Float>(-diag, -diag),
            SIMD2<Float>( rMid, 0), SIMD2<Float>(-rMid, 0),
            SIMD2<Float>(0,  rMid), SIMD2<Float>(0, -rMid)
        ]

        var overlaps = false
        var maxTopY: Float = -depth - 10.0
        var minBotY: Float = hullTopLimit + 10.0
        var minHorizMargin: Float = .greatestFiniteMagnitude

        for off in offsets {
            let q = relXZ + off
            let qR = simd_length(q)
            let qAng = atan2(q.y, q.x)
            // Always preserve the full azimuth footprint `rimR` and let exact local `localSolidTopY` / `localUndersideFloorY`
            // determine 3D vertical separation — guarantees offset deep keels NEVER escape collision detection!
            let activeR = rimEnvelopeRadius(atAngle: qAng)
            minHorizMargin = min(minHorizMargin, qR - activeR)
            if qR <= activeR {
                overlaps = true
                let tY = localSolidTopY(localX: q.x, localZ: q.y)
                let bY = localUndersideFloorY(localX: q.x, localZ: q.y)
                if tY > maxTopY { maxTopY = tY }
                if bY < minBotY { minBotY = bY }
            }
        }

        if !overlaps {
            return SkyIslandClearanceSample(
                overlapsFootprint: false,
                maxLocalTopY: maxTopY,
                minLocalUndersideY: minBotY,
                signedClearance: max(0.0, minHorizMargin),
                isAboveRimRegime: isAboveRim
            )
        }

        let aboveClear = botLocalY - maxTopY
        let belowClear = minBotY - topLocalY
        let signed = max(aboveClear, belowClear)
        return SkyIslandClearanceSample(
            overlapsFootprint: true,
            maxLocalTopY: maxTopY,
            minLocalUndersideY: minBotY,
            signedClearance: signed,
            isAboveRimRegime: isAboveRim
        )
    }

    /// Shared cliff overhang profile used for outer moss rim, stepped rock ledges, and conservative underside bounds.
    public static let cliffProfile: [(df: Float, rScale: Float, moss: Float)] = [
        (0.00, 1.04, 1.00), // overhanging lush turf lip (watertight match to top outer ring!)
        (0.05, 1.052, 0.96), // rounded draping emerald moss cushion
        (0.11, 0.995, 0.72), // mossy earthen overhang skirt
        (0.19, 0.935, 0.32), // upper granite shelf ledge with hanging moss
        (0.28, 0.855, 0.08), // stepped mid-upper granite buttress
        (0.42, 0.74, 0.02),  // outer multi-keel belly ring
        (0.58, 0.58, 0.00),  // mid multi-keel belly ring
        (0.74, 0.40, 0.00),  // inner multi-keel belly ring
        (0.88, 0.20, 0.00),  // core belly ring
        (1.00, 0.00, 0.00)   // center closure vertex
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

    /// Conservative horizontal radial hull enclosing the island's rendered geometry at height `localY`.
    /// Used directly for small islets, broadphase culling, thermal/jet separation, and below-rim rock bounds.
    public func hullRadius(atLocalY localY: Float) -> Float {
        let topLimit = hullTopLimit
        let botLimit = hullBotLimit
        if localY > topLimit || localY < botLimit {
            return 0
        }
        if localY >= 0 {
            if layout.tier == .small {
                let domePeak = maxTopSurfaceHeight
                let domeTop = domePeak + 5.2
                let domeR = topRadius * 1.47 * (1.0 - smoothstepFloat(domePeak * 0.45, domeTop, localY))
                let heroFullR = topRadius * Self.maxHeroOffsetFrac + heroTreeScale * Self.broadleafUnitCrownRadius
                let heroR = heroFullR * (1.0 - smoothstepFloat(canopyHeight - 1.0, topLimit, localY))
                let compTop = domePeak + heroTreeScale * Self.maxCompanionScaleRatio * Self.broadleafUnitHeight
                let compFullR = topRadius * Self.maxCompanionRadialFrac
                    + heroTreeScale * Self.maxCompanionScaleRatio * Self.broadleafUnitCrownRadius
                let compR = (topRadius > 10.5)
                    ? compFullR * (1.0 - smoothstepFloat(compTop - 1.0, compTop + 2.8, localY))
                    : 0.0
                var structR: Float = 0.0
                for s in structures {
                    let sFullR = simd_length(s.centerXZ) + s.radius + 0.8
                    let sFade = 1.0 - smoothstepFloat(s.topLocalY + 0.4, s.topLocalY + 3.2, localY)
                    structR = max(structR, sFullR * sFade)
                }
                return max(max(domeR, structR), max(heroR, compR))
            } else {
                // Conservative outer envelope for medium/mega islands (exact 3D valley clearance uses `evaluateAircraftClearance`)
                let topFade = 1.0 - smoothstepFloat(maxTopSurfaceHeight * 0.65, topLimit, localY)
                return topRadius * 1.44 * max(0.0, topFade)
            }
        } else {
            let df = max(0.0, min(1.0, -localY / max(1.0, depth)))
            let rawScale = max(Self.interpolatedCliffScale(atDepthFrac: max(0.0, df - 0.06)),
                               Self.interpolatedCliffScale(atDepthFrac: df))
            // Enclose both the thick monumental cliff drop, primary offset keel down to `-depth`, AND broader hanging roots/spires!
            let primaryKeelFloor = topRadius * (layout.tier == .small ? 0.56 : 0.94)
            let secondaryKeelFloor = topRadius * (layout.tier == .small ? 0.88 : 1.18) * (1.0 - smoothstepFloat(0.55, 0.95, df))
            let rockBodyR = topRadius * rawScale * 1.40
            let botTaper = smoothstepFloat(botLimit, -depth - 0.5, localY)
            return max(rockBodyR, max(primaryKeelFloor, secondaryKeelFloor)) * botTaper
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
/// Mirrors the GPU macro cloud field (`evalSkyCloudMacro` in `SkyClouds.metal`) 1:1.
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
    public static let cloudVolumeMaxY: Float = 460.0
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

    /// Exact bit-for-bit parity with Metal `skyCloudCellHash3(uint, uint, uint)` in `SkyClouds.metal`.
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

    /// Two-stage domain warp that bends the smooth macro ellipsoids into irregular cumulus masses. Horizontal wavenumbers are integer
    /// multiples of `2π / 6400`, so the field stays exactly periodic. The warp fades to 15% around the opening vista, whose clear spawn
    /// air, first rift, welcome islands and hero puffs were placed by hand. Mirrors Metal `skyCloudWarp` 1:1.
    private static func cloudWarp(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let k0: Float = (.pi * 2.0) / 6400.0
        let ax = p.x * k0
        let az = p.z * k0
        let w1 = SIMD3<Float>(
            sin(ax * 17.0 + az * 9.0 + p.y * 0.021 + 0.6),
            sin(az * 21.0 - ax * 11.0 + p.y * 0.017 + 2.1),
            sin(az * 19.0 + ax * 14.0 - p.y * 0.023 + 4.4)
        )
        let bx = ax + w1.x * (26.0 * k0)
        let bz = az + w1.z * (26.0 * k0)
        let w2 = SIMD3<Float>(
            sin(bz * 43.0 - bx * 18.0 + p.y * 0.041 + 1.3),
            sin(bx * 39.0 + bz * 27.0 - p.y * 0.033 + 5.2),
            sin(bx * 47.0 + bz * 15.0 + p.y * 0.037 + 3.7)
        )
        let sx = sin(ax * 0.5)
        let sz = sin((p.z + 170.0) * (k0 * 0.5))
        let vistaDist = sqrt(sx * sx + sz * sz) * (6400.0 / .pi)
        let strength = 0.15 + 0.85 * smoothstepFloat(150.0, 520.0, vistaDist)
        return (w1 * SIMD3<Float>(26.0, 8.0, 26.0) + w2 * SIMD3<Float>(13.0, 5.0, 13.0)) * strength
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
        if worldPos.y < -200.0 || worldPos.y > 460.0 {
            return SkyCloudVolumeSample(density: 0, towerUpdraftMS: 0, isInsideCloud: false, heightFraction: worldPos.y > 0 ? 1.0 : 0.0, macroMargin: -1.0)
        }
        let safeTime = time.isFinite ? time : 0.0
        let k0: Float = (.pi * 2.0) / 6400.0

        let deckOffX = wrap6400(cloudWindDirXZ.x * (safeTime * cloudDeckWindSpeedMS))
        let deckOffZ = wrap6400(cloudWindDirXZ.y * (safeTime * cloudDeckWindSpeedMS))
        let deckPos = SIMD3<Float>(wrap6400(worldPos.x + deckOffX), worldPos.y, wrap6400(worldPos.z + deckOffZ))
        let deckW = deckPos + cloudWarp(deckPos)
        let y = deckW.y
        let pxDeck = wrap6400(deckW.x)
        let pzDeck = wrap6400(deckW.z)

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

        if y > -20.0 {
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

        if worldPos.y > 24.0 && worldPos.y < 320.0 {
            let puffOffX = wrap6400(cloudWindDirXZ.x * (safeTime * cloudPuffWindSpeedMS))
            let puffOffZ = wrap6400(cloudWindDirXZ.y * (safeTime * cloudPuffWindSpeedMS))
            let puffPos = SIMD3<Float>(wrap6400(worldPos.x + puffOffX), worldPos.y, wrap6400(worldPos.z + puffOffZ))
            // Puffs are only 50-110 m wide, so they take a gentler share of the warp than the towers.
            let puffW = puffPos + cloudWarp(puffPos) * 0.42
            let y = puffW.y
            let pxPuff = wrap6400(puffW.x)
            let pzPuff = wrap6400(puffW.z)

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

    /// Below this macro margin no detail lobe shows (`kSkyCloudCullMargin` in `SkyClouds.metal`, less 8-bit rounding).
    private static let nearCloudMargin: Float = -0.23

    /// Highest macro margin a trilinear lookup in one of the renderer's baked grids can return inside a world-space box. Such a blend
    /// peaks at voxel centres or on the box faces, so testing every combination of those coordinates is exact.
    private static func peakBakedMargin(from lo: SIMD3<Float>, to hi: SIMD3<Float>, grid: SkyCloudVolumes.MacroGrid, time: Float) -> Float {
        if hi.y < grid.minY || lo.y > grid.minY + grid.spanY { return -1.0 }
        let voxel = grid.voxel
        let drift = cloudWindDirXZ * (grid.windSpeedMS * (time.isFinite ? time : 0.0))
        let shift = SIMD3<Float>(wrap6400(drift.x), -grid.minY, wrap6400(drift.y))
        let top = Float(grid.size.height - 1)
        // Voxel coordinates: whole numbers are voxel centres. Y clamps at the volume's floor and ceiling like the GPU sampler.
        var a = (lo + shift) / voxel - 0.5
        var b = (hi + shift) / voxel - 0.5
        a.y = max(0.0, min(top, a.y))
        b.y = max(0.0, min(top, b.y))
        let base = a.rounded(.down)
        let count = b.rounded(.down) - base + 2.0
        let nx = Int(count.x), ny = Int(count.y), nz = Int(count.z)
        var margins = [Float](repeating: -1.0, count: nx * ny * nz)
        for y in 0..<ny {
            for z in 0..<nz {
                for x in 0..<nx {
                    var cell = base + SIMD3<Float>(Float(x), Float(y), Float(z))
                    cell.y = min(top, cell.y)
                    margins[(y * nz + z) * nx + x] = sampleCloudVolume(at: (cell + 0.5) * voxel - shift, time: time).macroMargin
                }
            }
        }
        func breakpoints(_ axis: Int) -> [Float] {
            let start = a[axis] - base[axis]
            let end = b[axis] - base[axis]
            return [start] + stride(from: Float(1.0), through: end, by: 1.0) + [end]
        }
        let xs = breakpoints(0), ys = breakpoints(1), zs = breakpoints(2)
        var peak: Float = -1.0
        for gy in ys {
            for gz in zs {
                for gx in xs {
                    // `end` can round up onto the last voxel, so the blend always starts at most one voxel before it.
                    let x0 = min(Int(gx), nx - 2), y0 = min(Int(gy), ny - 2), z0 = min(Int(gz), nz - 2)
                    func m(_ x: Int, _ y: Int, _ z: Int) -> Float { margins[((y0 + y) * nz + z0 + z) * nx + x0 + x] }
                    func alongX(_ y: Int, _ z: Int) -> Float { m(0, y, z) + (m(1, y, z) - m(0, y, z)) * (gx - Float(x0)) }
                    func alongZ(_ y: Int) -> Float { alongX(y, 0) + (alongX(y, 1) - alongX(y, 0)) * (gz - Float(z0)) }
                    peak = max(peak, alongZ(0) + (alongZ(1) - alongZ(0)) * (gy - Float(y0)))
                }
            }
        }
        return peak
    }

    /// Conservative check for whether any visible cloud can reach the near-camera `[0.4 m, 18.0 m]` full-resolution overlay wedge
    /// across arbitrary aspect ratios (including 21:9 ultrawide) and dynamic FOV. The renderer draws clouds from baked grids, and on
    /// steep canyon walls a blend of coarse voxels can hold cloud where this field is clear, so it tests the baked blend.
    /// Skips the full-res overlay completely (`0.00 ms`) in clear open air while activating smoothly before any cloud enters screen!
    public static func hasNearCameraCloudProximity(
        cameraPos: SIMD3<Float>,
        forward: SIMD3<Float>,
        fovYRadians: Float = 1.20,
        aspect: Float = 1.78,
        time: Float
    ) -> Bool {
        guard cameraPos.x.isFinite, cameraPos.y.isFinite, cameraPos.z.isFinite else { return false }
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

        // Directions where the view cone reaches furthest along each world axis: the axis itself when it is in view, else its
        // projection onto a side plane, else a corner. Together they bound every ray exactly, whatever the FOV, aspect or pitch.
        func isInView(_ d: SIMD3<Float>) -> Bool {
            let f = simd_dot(d, fwd)
            return f > 0.0 && abs(simd_dot(d, right)) <= tanHalfX * f + 1e-4 && abs(simd_dot(d, up)) <= tanHalfY * f + 1e-4
        }
        var extremes: [SIMD3<Float>] = []
        var sidePlanes: [SIMD3<Float>] = []
        for side: Float in [-1, 1] {
            sidePlanes.append(simd_normalize(right * side - fwd * tanHalfX))
            sidePlanes.append(simd_normalize(up * side - fwd * tanHalfY))
            for top: Float in [-1, 1] {
                extremes.append(simd_normalize(fwd + right * (tanHalfX * side) + up * (tanHalfY * top)))
            }
        }
        for axis in 0..<3 {
            for sign: Float in [-1, 1] {
                var e = SIMD3<Float>(repeating: 0.0)
                e[axis] = sign
                if isInView(e) { extremes.append(e) }
                for n in sidePlanes {
                    let onPlane = e - n * simd_dot(e, n)
                    if simd_length(onPlane) > 1e-3, isInView(simd_normalize(onPlane)) { extremes.append(simd_normalize(onPlane)) }
                }
            }
        }

        // Three depth slabs, each boxed on its own, hug the wedge.
        for slab in 0..<3 {
            var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
            var hi = -lo
            for depth in [Float(slab) * 6.0, Float(slab + 1) * 6.0] {
                for d in extremes {
                    lo = simd_min(lo, cameraPos + d * depth)
                    hi = simd_max(hi, cameraPos + d * depth)
                }
            }
            let rounding = SIMD3<Float>(repeating: 0.01)
            for grid in SkyCloudVolumes.macroGrids
            where peakBakedMargin(from: lo - rounding, to: hi + rounding, grid: grid, time: time) > nearCloudMargin {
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

        func makeIsland(
            id: Int,
            xz: SIMD2<Float>,
            radius: Float,
            depthScale: Float,
            altAboveCloud: Float,
            hasWaterfall: Bool,
            waterfallAngle: Float,
            isOuterVista: Bool,
            explicitSeed: UInt64? = nil,
            overrideArchetype: SkyIslandArchetype? = nil,
            overridePalette: SkyIslandPalette? = nil
        ) -> SkyIsland {
            let wrappedXZ = wrapXZ(xz)
            let cloudY = tempField.cloudSurfaceHeight(atWorldXZ: wrappedXZ)
            let tier: SkyIslandTier = radius < 85.0 ? .small : (radius < 260.0 ? .medium : .mega)
            let islSeed = explicitSeed ?? rng.next()
            let picked = SkyIslandArchetypePlanner.selectArchetypeAndPalette(
                tier: tier,
                seed: islSeed,
                overrideArchetype: overrideArchetype,
                overridePalette: overridePalette
            )
            // Dramatic deeper hanging spire-roots on small & medium karst/ruin/citadel/terraced islands!
            // (Mega-islands already plunge 200–280 m deep into the cloud deck; sharper keelPower sculpts their spire roots!)
            let spireDepthBoost: Float = (tier == .mega)
                ? 1.0
                : {
                    switch picked.archetype {
                    case .karstSpires: return 1.28
                    case .ruinSanctuary: return 1.22
                    case .baroqueCitadel, .terracedCascades: return 1.14
                    case .shaggyGrove, .alpineHighland: return 1.0
                    }
                }()
            let rawDepth = radius * depthScale * spireDepthBoost
            // Keep even the deepest multi-keel underside comfortably above abyssFloorY (-180 m) so pilots can swoop beneath!
            let minBottomY = Self.abyssFloorY + 42.0
            let topY = cloudY + altAboveCloud
            let clampedDepth = max(24.0, min(rawDepth, max(28.0, topY - minBottomY)))

            let heroTreeScale: Float
            let wfWidth: Float
            let wfDrop: Float
            switch tier {
            case .small:
                heroTreeScale = max(1.55, min(2.75, radius * rng.nextRange(0.048, 0.064)))
                wfWidth = max(6.0, min(14.0, radius * rng.nextRange(0.18, 0.25)))
                wfDrop = max(32.0, min(115.0, altAboveCloud + 14.0))
            case .medium:
                heroTreeScale = rng.nextRange(2.15, 2.85)
                wfWidth = max(14.0, min(25.0, radius * rng.nextRange(0.10, 0.14)))
                wfDrop = max(55.0, min(155.0, clampedDepth * 0.85 + 22.0))
            case .mega:
                heroTreeScale = rng.nextRange(2.45, 3.20)
                wfWidth = max(24.0, min(40.0, radius * rng.nextRange(0.060, 0.085)))
                wfDrop = max(95.0, min(195.0, clampedDepth * 0.88 + 26.0))
            }

            let topPos = SIMD3<Float>(wrappedXZ.x, topY, wrappedXZ.y)
            return SkyIsland(
                id: id,
                worldPosition: topPos,
                topRadius: radius,
                depth: clampedDepth,
                heroTreeScale: heroTreeScale,
                canopyHeight: 0.0, // SkyIsland.init computes exact conservative peak + structure + canopy ceiling
                hasWaterfall: hasWaterfall,
                waterfallAngle: waterfallAngle,
                waterfallWidth: wfWidth,
                waterfallDrop: wfDrop,
                isOuterVista: isOuterVista,
                seed: islSeed,
                archetype: picked.archetype,
                palette: picked.palette
            )
        }

        // Keep opening spawn (0,0), plunging canyon rift (0,-340), and hero cumulus tower flight corridor (-360, -340..-640) clear!
        func isClearOfHeroCloudCorridors(xz: SIMD2<Float>, maxHullR: Float) -> Bool {
            if hypot(xz.x, xz.y) < maxHullR + 135.0 { return false }
            let riftD = wrapDeltaXZ(from: SIMD2<Float>(0.0, -340.0), to: xz)
            if simd_length(riftD) < maxHullR + 95.0 { return false }
            let towerD = wrapDeltaXZ(from: SIMD2<Float>(-360.0, -490.0), to: xz)
            if simd_length(towerD) < maxHullR + 185.0 { return false }
            return true
        }

        var nextIslandID = 0

        // 1A. Opening sunny spawn vista showcasing dramatic 10x scale contrast & baroque variety:
        //     foreground wild shaggy grove + karst spire islets framing the sunlit corridor straight ahead,
        //     with a colossal 850 m Overgrown Ruin Sanctuary mega-island floating high above the cloud sea
        //     dead center between the flanking cumulus castles — its weathered cliff-edge ribbed domes,
        //     crumbling towers, broken arches, plunging multi-waterfalls & deep spire-roots immediately greeting the rider!
        let welcomeSpecs: [(xz: SIMD2<Float>, r: Float, depthSc: Float, alt: Float, fall: Bool, fallAng: Float, arch: SkyIslandArchetype, pal: SkyIslandPalette)] = [
            // 0: Foreground right shaggy wild grove islet (thick overhanging moss skirt & rocky spine, Image 2 feel!)
            (SIMD2<Float>(   96.0,  -210.0),  38.0, 0.90,  30.0, true,  2.55, .shaggyGrove, .wildShaggyMeadow),
            // 1: Midground left slender karst spire islet hovering beside the plunging cloud rift
            (SIMD2<Float>( -148.0,  -305.0),  48.0, 1.02,  44.0, true,  0.38, .karstSpires, .mistyKarst),
            // 2: Hero Colossal Mega-Island: Overgrown Ruin Sanctuary (850 m wide, cliff-edge domes, ruined towers, multi-waterfalls!)
            (SIMD2<Float>(   30.0, -1055.0), 425.0, 0.50, 104.0, true,  1.60, .ruinSanctuary, .overgrownEmerald),
            // 3: High orbiting dark basalt karst spire satellite on Hero Mega-Island's right-front shoulder
            (SIMD2<Float>(  765.0,  -750.0),  46.0, 1.12, 152.0, true,  2.85, .karstSpires, .obsidianBasalt),
            // 4: High orbiting autumn-ochre shaggy grove satellite on Hero Mega-Island's left-front shoulder
            (SIMD2<Float>( -705.0,  -735.0),  50.0, 0.98, 138.0, true,  0.18, .shaggyGrove, .baroqueOchre),
            // 5: Mid-distance warm ochre terraced cascade medium island framing the left horizon
            (SIMD2<Float>( -760.0, -1720.0), 178.0, 0.78,  78.0, true,  0.72, .terracedCascades, .baroqueOchre)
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
                isOuterVista: false,
                overrideArchetype: spec.arch,
                overridePalette: spec.pal
            )
            if isIslandClear(isl, of: islands, padding: 40.0) {
                islands.append(isl)
                nextIslandID += 1
            }
        }

        // 1B. Colossal Mega-Islands (320–560 m radius => 640–1,120 m across, varied baroque, karst, terraced, alpine & citadel silhouettes!)
        //     Distributed across a 3x3 macro toroidal grid (~2133 m cells) covering all 4 quadrants.
        let megaGrid = 3
        let megaCell = worldExtent / Float(megaGrid)
        var placedTitan = false
        var placedCitadelMega = false
        var placedAlpineMega = false
        var placedKarstMega = false
        for mz in 0..<megaGrid {
            for mx in 0..<megaGrid {
                let cellIdx = mz * megaGrid + mx
                let baseX = -halfWorldExtent + (Float(mx) + 0.5) * megaCell
                let baseZ = -halfWorldExtent + (Float(mz) + 0.5) * megaCell
                let jitter = megaCell * 0.34
                for attempt in 0..<18 {
                    let candXZ = wrapXZ(SIMD2<Float>(
                        baseX + rng.nextRange(-jitter, jitter),
                        baseZ + rng.nextRange(-jitter, jitter)
                    ))
                    // Guarantee at least one 1+ km titan mega-island (R = 500–560 m => 1,000–1,120 m across!)
                    let radius: Float = (!placedTitan && attempt < 10)
                        ? rng.nextRange(500.0, 560.0)
                        : rng.nextRange(325.0, 545.0)
                    let depthSc = rng.nextRange(0.46, 0.54)
                    let altAboveCloud = rng.nextRange(86.0, 120.0)
                    // Guarantee at least one colossal Baroque Citadel, Alpine Highland & Karst Spires mega-island to discover!
                    let forcedArch: SkyIslandArchetype?
                    if !placedCitadelMega && cellIdx >= 5 {
                        forcedArch = .baroqueCitadel
                    } else if !placedAlpineMega && cellIdx >= 6 {
                        forcedArch = .alpineHighland
                    } else if !placedKarstMega && cellIdx >= 7 {
                        forcedArch = .karstSpires
                    } else {
                        forcedArch = nil
                    }
                    let isl = makeIsland(
                        id: nextIslandID,
                        xz: candXZ,
                        radius: radius,
                        depthScale: depthSc,
                        altAboveCloud: altAboveCloud,
                        hasWaterfall: true,
                        waterfallAngle: rng.nextRange(0.0, .pi * 2.0),
                        isOuterVista: false,
                        overrideArchetype: forcedArch
                    )
                    if isClearOfHeroCloudCorridors(xz: candXZ, maxHullR: isl.maxHullRadius),
                       isIslandClear(isl, of: islands, padding: 64.0) {
                        islands.append(isl)
                        nextIslandID += 1
                        if radius >= 490.0 { placedTitan = true }
                        if isl.archetype == .baroqueCitadel { placedCitadelMega = true }
                        if isl.archetype == .alpineHighland { placedAlpineMega = true }
                        if isl.archetype == .karstSpires { placedKarstMega = true }
                        break
                    }
                }
            }
        }
        let megaIslandsSnapshot = islands.filter { $0.sizeTier == .mega }

        // 1C. Medium Highland Islands (110–220 m radius => 220–440 m across, Forest Valley wooded hills, tarns & waterfalls)
        let medGrid = 6
        let medCell = worldExtent / Float(medGrid)
        for cz in 0..<medGrid {
            for cx in 0..<medGrid {
                if rng.nextUnit() < 0.16 { continue }
                let baseX = -halfWorldExtent + (Float(cx) + 0.5) * medCell
                let baseZ = -halfWorldExtent + (Float(cz) + 0.5) * medCell
                let jitter = medCell * 0.42
                for _ in 0..<12 {
                    let candXZ = wrapXZ(SIMD2<Float>(
                        baseX + rng.nextRange(-jitter, jitter),
                        baseZ + rng.nextRange(-jitter, jitter)
                    ))
                    let radius = rng.nextRange(112.0, 218.0)
                    let depthSc = rng.nextRange(0.62, 0.80)
                    let altAboveCloud = rng.nextRange(48.0, 98.0)
                    let isl = makeIsland(
                        id: nextIslandID,
                        xz: candXZ,
                        radius: radius,
                        depthScale: depthSc,
                        altAboveCloud: altAboveCloud,
                        hasWaterfall: rng.nextUnit() < 0.85,
                        waterfallAngle: rng.nextRange(0.0, .pi * 2.0),
                        isOuterVista: false
                    )
                    if isClearOfHeroCloudCorridors(xz: candXZ, maxHullR: isl.maxHullRadius),
                       isIslandClear(isl, of: islands, padding: 48.0) {
                        islands.append(isl)
                        nextIslandID += 1
                        break
                    }
                }
            }
        }

        // 1D. Clustered Small Satellite Islets & Rock Spires (32–75 m radius) orbiting every colossal mega-island!
        for mega in megaIslandsSnapshot {
            let targetSatellites = 3
            var addedForMega = 0
            let megaXZ = SIMD2<Float>(mega.worldPosition.x, mega.worldPosition.z)
            for _ in 0..<18 {
                if addedForMega >= targetSatellites { break }
                let satR = rng.nextRange(32.0, 72.0)
                let ang = rng.nextRange(0.0, .pi * 2.0)
                let orbitDist = mega.maxHullRadius + satR * 1.48 + rng.nextRange(62.0, 210.0)
                let candXZ = wrapXZ(megaXZ + SIMD2<Float>(cos(ang) * orbitDist, sin(ang) * orbitDist))
                let depthSc = rng.nextRange(0.84, 1.14)
                let highSatellite = (addedForMega % 2 == 1)
                let altAboveCloud = highSatellite ? rng.nextRange(92.0, 168.0) : rng.nextRange(28.0, 76.0)
                let isl = makeIsland(
                    id: nextIslandID,
                    xz: candXZ,
                    radius: satR,
                    depthScale: depthSc,
                    altAboveCloud: altAboveCloud,
                    hasWaterfall: rng.nextUnit() < 0.65,
                    waterfallAngle: ang + .pi + rng.nextRange(-0.6, 0.6),
                    isOuterVista: false
                )
                if isClearOfHeroCloudCorridors(xz: candXZ, maxHullR: isl.maxHullRadius),
                   isIslandClear(isl, of: islands, padding: 42.0) {
                    islands.append(isl)
                    nextIslandID += 1
                    addedForMega += 1
                }
            }
        }

        // 1E. Open-Basin Small Islets & Crags (32–75 m radius) across open cloud bays and above plunging rifts
        let smallGrid = 10
        let smallCell = worldExtent / Float(smallGrid)
        for cz in 0..<smallGrid {
            for cx in 0..<smallGrid {
                if rng.nextUnit() < 0.22 { continue }
                let baseX = -halfWorldExtent + (Float(cx) + 0.5) * smallCell
                let baseZ = -halfWorldExtent + (Float(cz) + 0.5) * smallCell
                let jitter = smallCell * 0.40
                for _ in 0..<6 {
                    let candXZ = wrapXZ(SIMD2<Float>(
                        baseX + rng.nextRange(-jitter, jitter),
                        baseZ + rng.nextRange(-jitter, jitter)
                    ))
                    let radius = rng.nextRange(32.0, 74.0)
                    let depthSc = rng.nextRange(0.82, 1.12)
                    let isHighSpire = rng.nextUnit() < 0.30
                    let altAboveCloud = isHighSpire ? rng.nextRange(82.0, 148.0) : rng.nextRange(24.0, 66.0)
                    let isl = makeIsland(
                        id: nextIslandID,
                        xz: candXZ,
                        radius: radius,
                        depthScale: depthSc,
                        altAboveCloud: altAboveCloud,
                        hasWaterfall: rng.nextUnit() < 0.68,
                        waterfallAngle: rng.nextRange(0.0, .pi * 2.0),
                        isOuterVista: false
                    )
                    if isClearOfHeroCloudCorridors(xz: candXZ, maxHullR: isl.maxHullRadius),
                       isIslandClear(isl, of: islands, padding: 38.0) {
                        islands.append(isl)
                        nextIslandID += 1
                        break
                    }
                }
            }
        }

        // 2. Updraft & Downdraft Thermal Columns distributed across the 6400x6400m basin (strictly clear of ALL island massifs!)
        var nextThermalID = 0

        func tryAddThermal(xz: SIMD2<Float>, kind: SkyThermalKind, radius: Float) -> Bool {
            let wrappedXZ = wrapXZ(xz)
            // Keep opening ~95m around spawn thermal-free so level-flight / cadence-climb behavior starts in clean air
            if hypot(wrappedXZ.x, wrappedXZ.y) < 95.0 { return false }
            let clearOfIslands = !islands.contains { isl in
                let d = wrapDeltaXZ(from: SIMD2<Float>(isl.worldPosition.x, isl.worldPosition.z), to: wrappedXZ)
                return simd_length(d) < isl.maxHullRadius + radius + 16.0
            }
            guard clearOfIslands else { return false }
            let clearOfThermals = !thermals.contains { other in
                let d = wrapDeltaXZ(from: SIMD2<Float>(other.basePosition.x, other.basePosition.z), to: wrappedXZ)
                return simd_length(d) < other.radius + radius + 40.0
            }
            guard clearOfThermals else { return false }
            let baseCloudY = tempField.cloudSurfaceHeight(atWorldXZ: wrappedXZ)
            let topY = baseCloudY + (kind == .updraft ? rng.nextRange(148.0, 195.0) : rng.nextRange(142.0, 178.0))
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
        _ = tryAddThermal(xz: SIMD2<Float>( 88.0, -345.0), kind: .downdraft, radius: 24.0)

        let thermalGrid = 10
        let thermalCell = worldExtent / Float(thermalGrid)
        var placeUpdraft = true
        for tz in 0..<thermalGrid {
            for tx in 0..<thermalGrid {
                let kind: SkyThermalKind = placeUpdraft ? .updraft : .downdraft
                placeUpdraft.toggle()
                let baseX = -halfWorldExtent + (Float(tx) + 0.5) * thermalCell
                let baseZ = -halfWorldExtent + (Float(tz) + 0.5) * thermalCell
                for _ in 0..<14 {
                    let candXZ = wrapXZ(SIMD2<Float>(
                        baseX + rng.nextRange(-thermalCell * 0.44, thermalCell * 0.44),
                        baseZ + rng.nextRange(-thermalCell * 0.44, thermalCell * 0.44)
                    ))
                    if tryAddThermal(xz: candXZ, kind: kind, radius: rng.nextRange(20.0, 27.0)) {
                        break
                    }
                }
            }
        }

        // 3. Sweeping 3D Jet Streams across the 6400x6400m basin (curving luminous wind lanes cleanly clear of all mountain massifs)
        var nextJetID = 0

        func tryAddJetStream(
            originXZ: SIMD2<Float>,
            dirAngle: Float,
            length: Float,
            altAboveCloud: Float,
            maxSwayAmp: Float? = nil
        ) -> Bool {
            let dir = SIMD2<Float>(sin(dirAngle), -cos(dirAngle))
            let tubeR = rng.nextRange(16.0, 21.0)
            let rawSway = rng.nextRange(14.0, 28.0)
            let swayAmp = maxSwayAmp.map { min($0, rawSway) } ?? rawSway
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
            // Keep jet ribbon strictly clear of floating island hulls along sampled stations
            for step in 0...8 {
                let u = Float(step) / 8.0
                let pt = cand.continuousCenterPosition(in: tempField, atU: u)
                let ptXZ = SIMD2<Float>(pt.x, pt.z)
                for isl in islands {
                    let hullR = isl.maxHullRadius(inLocalYRange: pt.y - isl.worldPosition.y - tubeR, pt.y - isl.worldPosition.y + tubeR)
                    guard hullR > 0.1 else { continue }
                    let d = wrapDeltaXZ(from: SIMD2<Float>(isl.worldPosition.x, isl.worldPosition.z), to: ptXZ)
                    if simd_length(d) < hullR + tubeR + 14.0 {
                        return false
                    }
                }
            }
            jetStreams.append(cand)
            nextJetID += 1
            return true
        }

        // Guaranteed inviting jet stream sweeping cleanly down the open sunlit opening channel between Islets #0/#1 and Hero Mega-Island #2!
        _ = tryAddJetStream(originXZ: SIMD2<Float>(-22.0, -120.0), dirAngle: 0.05, length: 225.0, altAboveCloud: 36.0, maxSwayAmp: 8.0)

        let jetGrid = 8
        let jetCell = worldExtent / Float(jetGrid)
        for jz in 0..<jetGrid {
            for jx in 0..<jetGrid {
                let baseX = -halfWorldExtent + (Float(jx) + 0.5) * jetCell
                let baseZ = -halfWorldExtent + (Float(jz) + 0.5) * jetCell
                for _ in 0..<14 {
                    let ox = baseX + rng.nextRange(-jetCell * 0.42, jetCell * 0.42)
                    let oz = baseZ + rng.nextRange(-jetCell * 0.42, jetCell * 0.42)
                    if hypot(ox, oz) < 120.0 { continue }
                    let isHigh = (nextJetID % 3 == 1)
                    let alt: Float = isHigh ? rng.nextRange(72.0, 128.0) : rng.nextRange(22.0, 48.0)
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

    /// Strict shortest-toroidal horizontal clearance check guaranteeing ZERO pairwise overlap across the 6400×6400 m basin!
    private static func isIslandClear(_ candidate: SkyIsland, of existing: [SkyIsland], padding: Float) -> Bool {
        let wingspanGap = RiderMeshBuilder.gossamerWingspanMeters + 2.4 // >= 2x hardWingMargin clear channel
        let candXZ = SIMD2<Float>(candidate.worldPosition.x, candidate.worldPosition.z)
        for other in existing {
            let maxSpan = candidate.maxHullRadius + other.maxHullRadius + wingspanGap + padding
            let otherXZ = SIMD2<Float>(other.worldPosition.x, other.worldPosition.z)
            let d = wrapDeltaXZ(from: otherXZ, to: candXZ)
            if simd_length(d) < maxSpan {
                return false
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

/// One upcoming meaningful interval power step within the Sky Islands 25 s forecast horizon.
public struct SkyWorkoutTransition: Sendable, Equatable {
    /// Seconds ahead of the current workout position (`(0...25 s]`).
    public var seconds: Float
    /// Effective target power fraction immediately before the step.
    public var prePowerFraction: Float
    /// Effective target power fraction immediately after the step.
    public var postPowerFraction: Float
    /// Signed effective power-fraction delta (`postPowerFraction - prePowerFraction`).
    public var delta: Float

    public init(seconds: Float, prePowerFraction: Float, postPowerFraction: Float, delta: Float) {
        self.seconds = seconds
        self.prePowerFraction = prePowerFraction
        self.postPowerFraction = postPowerFraction
        self.delta = delta
    }
}

/// Deterministic workout-effort & upcoming-interval telemetry driving Sky Islands' dynamic atmosphere,
/// kinetic aircraft feel, wingtip airflow slipstreams, and organic ahead-of-nose wind-stream forecast.
public struct SkyWorkoutCueState: Sendable, Equatable {
    /// Horizon covered by the ahead-of-nose wind-stream forecast (seconds).
    public static let lookaheadHorizonSeconds: Float = 25.0
    /// Number of evenly spaced lookahead samples from `0 s` through `25 s` (`0.5 s` spacing).
    public static let lookaheadSampleCount: Int = 51
    /// Minimum power-fraction change (`>= 6% FTP`) treated as a meaningful interval transition for wavefront & swell cues.
    public static let transitionStepThreshold: Float = 0.06
    /// Exponential smoothing time constant (seconds) for live effort changes (`~1.75 s` feels organic without popping).
    public static let effortSmoothingTauSeconds: Float = 1.75
    /// Faster smoothing time constant (seconds) for pre-transition countdown anticipation so it releases cleanly across boundaries.
    public static let anticipationSmoothingTauSeconds: Float = 0.45
    /// Smoothing time constant (seconds) for forecast ribbon transition prominence so boundary crossings stay silky smooth.
    public static let prominenceSmoothingTauSeconds: Float = 0.50
    /// Smoothing time constant (seconds) for easing forecast ribbon prominence into calm extended post-workout flight.
    public static let extendedBlendSmoothingTauSeconds: Float = 0.85
    /// Smoothing time constant (seconds) for horizon weather-front effort transitions so back-to-back intervals stay seamless.
    public static let weatherFrontSmoothingTauSeconds: Float = 0.75
    /// Countdown window (seconds) before a meaningful interval step where anticipation swell / calming builds smoothly.
    public static let transitionSwellWindowSeconds: Float = 5.5
    /// Far-horizon distance (meters) where an approaching weather front first emerges at `25 s` lookahead.
    public static let weatherFrontHorizonDistanceMeters: Float = 1850.0

    /// True when populated for an active Sky Islands workout timeline (`false` for default / non-Sky worlds).
    public var isInitialized: Bool
    /// Smoothly filtered effective target power fraction (accounting for `intensityBias`, 30 W floor, and `isExtendedRide`).
    public var currentPowerFraction: Float
    /// Instantaneous (unsmoothed) effective target power fraction at the current workout position.
    public var rawPowerFraction: Float
    /// Smoothly filtered normalized workout effort `[0...1]` (Recovery `<= 0.55` -> `0.0`, VO2/Anaerobic `>= 1.10` -> `1.0`).
    public var workoutEffort: Float
    /// Smoothly filtered anticipation energy swell `[0...1]` during the final ~5.5 s before a meaningful easy->hard step.
    public var transitionSwell: Float
    /// Smoothly filtered calming anticipation `[0...1]` during the final ~5.5 s before a meaningful hard->easy recovery step.
    public var recoveryCalm: Float
    /// Smoothly filtered forecast-ribbon transition prominence boost `[0...1]` (0 at horizon entry/exit & steady cruising).
    public var transitionProminence: Float
    /// Smoothly filtered blend `[0...1]` into calm extended post-workout riding (`0` during structured workout, easing to `1` after finish).
    public var extendedBlend: Float
    /// Smoothly filtered atmospheric weather effort `[0...1]` beyond the approaching horizon front (`== workoutEffort` when steady).
    public var aheadWeatherEffort: Float
    /// Distance (meters) along the forward view to the approaching weather-front boundary (`0` when steady or just crossed).
    public var weatherFrontDistanceMeters: Float
    /// Smoothly enveloped visibility strength `[0...1]` of the approaching wide-horizon weather-front / clearing curtain.
    public var weatherFrontIntensity: Float
    /// Signed direction of the approaching weather front: `+1` storm squall approaching, `-1` sunlit clearing approaching, `0` none.
    public var weatherFrontDirection: Float
    /// Signed direction of the next meaningful transition within `0...25 s`: `+1` harder, `-1` easier, `0` steady/none.
    public var nextTransitionDirection: Float
    /// Exact seconds until the next meaningful interval power step within `0...25 s` (`nil` if steady or extended ride).
    public var nextTransitionSeconds: Float?
    /// Signed effective power-fraction delta across the next transition (`0` if none).
    public var nextTransitionDelta: Float
    /// Effective target power fraction immediately after the next transition (or current raw fraction if steady).
    public var nextPowerFraction: Float
    /// Power zone corresponding to `nextPowerFraction`.
    public var nextZone: PowerZone
    /// Effective target power fractions sampled evenly from `0 s` to `25 s` ahead (`lookaheadSampleCount` entries when initialized).
    public var lookaheadPowerFractions: [Float]
    /// All meaningful interval power steps inside `(0...25 s]` in ascending `seconds` order so multi-step horizons stay crisp.
    public var upcomingTransitions: [SkyWorkoutTransition]
    /// True when the structured workout has completed and entered extended post-workout riding.
    public var isExtendedRide: Bool
    /// Seconds until the structured workout finish line if within `0...25 s` (and not yet extended), else `nil`.
    public var finishWithinHorizonSeconds: Float?
    /// Monotonically integrated extra atmospheric wisp/cirrus travel offset (unwrapped seconds) for zero-jump speed modulation.
    public var wispPhaseOffset: Float

    public init(
        isInitialized: Bool,
        currentPowerFraction: Float,
        rawPowerFraction: Float,
        workoutEffort: Float,
        transitionSwell: Float,
        recoveryCalm: Float,
        transitionProminence: Float = 0.0,
        extendedBlend: Float = 0.0,
        aheadWeatherEffort: Float? = nil,
        weatherFrontDistanceMeters: Float = 0.0,
        weatherFrontIntensity: Float = 0.0,
        weatherFrontDirection: Float = 0.0,
        nextTransitionDirection: Float,
        nextTransitionSeconds: Float?,
        nextTransitionDelta: Float,
        nextPowerFraction: Float,
        nextZone: PowerZone,
        lookaheadPowerFractions: [Float],
        upcomingTransitions: [SkyWorkoutTransition] = [],
        isExtendedRide: Bool,
        finishWithinHorizonSeconds: Float?,
        wispPhaseOffset: Float = 0.0
    ) {
        self.isInitialized = isInitialized
        self.currentPowerFraction = currentPowerFraction
        self.rawPowerFraction = rawPowerFraction
        self.workoutEffort = workoutEffort
        self.transitionSwell = transitionSwell
        self.recoveryCalm = recoveryCalm
        self.transitionProminence = transitionProminence
        self.extendedBlend = extendedBlend
        self.aheadWeatherEffort = aheadWeatherEffort ?? workoutEffort
        self.weatherFrontDistanceMeters = weatherFrontDistanceMeters
        self.weatherFrontIntensity = weatherFrontIntensity
        self.weatherFrontDirection = weatherFrontDirection
        self.nextTransitionDirection = nextTransitionDirection
        self.nextTransitionSeconds = nextTransitionSeconds
        self.nextTransitionDelta = nextTransitionDelta
        self.nextPowerFraction = nextPowerFraction
        self.nextZone = nextZone
        self.lookaheadPowerFractions = lookaheadPowerFractions
        self.upcomingTransitions = upcomingTransitions
        self.isExtendedRide = isExtendedRide
        self.finishWithinHorizonSeconds = finishWithinHorizonSeconds
        self.wispPhaseOffset = wispPhaseOffset
    }

    public static let `default` = SkyWorkoutCueState(
        isInitialized: false,
        currentPowerFraction: 0.55,
        rawPowerFraction: 0.55,
        workoutEffort: 0.0,
        transitionSwell: 0.0,
        recoveryCalm: 0.0,
        transitionProminence: 0.0,
        extendedBlend: 0.0,
        nextTransitionDirection: 0.0,
        nextTransitionSeconds: nil,
        nextTransitionDelta: 0.0,
        nextPowerFraction: 0.55,
        nextZone: .recovery,
        lookaheadPowerFractions: [],
        upcomingTransitions: [],
        isExtendedRide: false,
        finishWithinHorizonSeconds: nil,
        wispPhaseOffset: 0.0
    )

    /// Smooth C1 mapping from effective FTP power fraction to normalized workout effort `[0...1]`:
    /// Recovery (`<= 0.55`) -> `0.0`, Endurance/Tempo -> `~0.30–0.65`, Threshold/VO2/Anaerobic (`>= 1.10`) -> `1.0`.
    @inline(__always)
    public static func normalizedEffort(forPowerFraction powerFraction: Float) -> Float {
        guard powerFraction.isFinite else { return 0.0 }
        return smoothstepFloat(0.55, 1.10, powerFraction)
    }

    /// Sky-harmonized sRGB color palette for the organic ahead-of-nose wind-stream forecast:
    /// Recovery -> serene sky-aqua, Endurance/Tempo -> sunlit emerald-gold, Threshold/VO2/Anaerobic -> solar amber-coral.
    /// Tuned with clean chroma so streamlines read crisply against both azure sky and sunlit white cloud decks without neon harshness.
    public static func windStreamColor(forPowerFraction powerFraction: Float) -> SIMD3<Float> {
        let p = powerFraction.isFinite ? clampFloat(powerFraction, 0.35, 1.40) : 0.55
        let stops: [(p: Float, c: SIMD3<Float>)] = [
            (0.52, SIMD3<Float>(0.18, 0.74, 0.94)), // Recovery: serene glacial sky-aqua
            (0.68, SIMD3<Float>(0.16, 0.80, 0.64)), // Endurance: luminous sunlit mint-emerald
            (0.82, SIMD3<Float>(0.94, 0.78, 0.18)), // Tempo: warm sunlit honey-gold breeze
            (0.92, SIMD3<Float>(1.00, 0.58, 0.10)), // Sweet Spot: radiant sunlit amber-gold
            (1.02, SIMD3<Float>(1.00, 0.38, 0.08)), // Threshold: vibrant warm solar-tangerine
            (1.15, SIMD3<Float>(1.00, 0.22, 0.16)), // VO2 Max: energetic sunlit solar-coral
            (1.30, SIMD3<Float>(0.96, 0.14, 0.34))  // Anaerobic: vivid sunset coral-rose
        ]
        if p <= stops[0].p { return stops[0].c }
        for i in 0..<(stops.count - 1) {
            let a = stops[i]
            let b = stops[i + 1]
            if p <= b.p {
                let t = (p - a.p) / max(1e-5, b.p - a.p)
                return a.c + (b.c - a.c) * t
            }
        }
        return stops[stops.count - 1].c
    }

    /// Evaluates the lookahead effective target power fraction at `seconds` in `[0...25 s]`.
    /// Preserves crisp step fidelity across every discontinuity in `upcomingTransitions` while smoothly interpolating ramps.
    public func powerFraction(atLookaheadSeconds seconds: Float) -> Float {
        guard !lookaheadPowerFractions.isEmpty else { return currentPowerFraction }
        let s = seconds.isFinite ? clampFloat(seconds, 0.0, Self.lookaheadHorizonSeconds) : 0.0
        let count = lookaheadPowerFractions.count
        if count == 1 { return lookaheadPowerFractions[0] }
        let stepSec = Self.lookaheadHorizonSeconds / Float(count - 1)
        let exact = s / stepSec
        let i0 = max(0, min(count - 1, Int(floor(exact))))
        let i1 = min(count - 1, i0 + 1)
        if i0 == i1 {
            if let lastTr = upcomingTransitions.last, lastTr.seconds >= Self.lookaheadHorizonSeconds - 1e-5 {
                return lastTr.postPowerFraction
            }
            return lookaheadPowerFractions[i0]
        }

        let t0 = Float(i0) * stepSec
        let t1 = Float(i1) * stepSec

        // Preserve every sharp step discontinuity inside [t0, t1] while interpolating any adjacent ramps linearly.
        if !upcomingTransitions.isEmpty {
            var segStartT = t0
            var segStartP = lookaheadPowerFractions[i0]
            var matchedAny = false
            for tr in upcomingTransitions {
                if tr.seconds < t0 - 1e-5 { continue }
                if tr.seconds > t1 { break }
                matchedAny = true
                if tr.seconds <= t0 {
                    // Boundary rounded onto t0 in Float while Double sample[i0] may still have evaluated pre-step: seed post-step!
                    segStartT = t0
                    segStartP = tr.postPowerFraction
                    continue
                }
                if s < tr.seconds {
                    let span = tr.seconds - segStartT
                    if span <= 1e-5 { return segStartP }
                    let f = (s - segStartT) / span
                    return segStartP + (tr.prePowerFraction - segStartP) * f
                }
                segStartT = tr.seconds
                segStartP = tr.postPowerFraction
            }
            if matchedAny {
                let span = t1 - segStartT
                if span <= 1e-5 { return segStartP }
                let f = (s - segStartT) / span
                return segStartP + (lookaheadPowerFractions[i1] - segStartP) * f
            }
        } else if let tTrans = nextTransitionSeconds, tTrans > t0 && tTrans <= t1 {
            return (s < tTrans) ? lookaheadPowerFractions[i0] : nextPowerFraction
        }
        let frac = exact - Float(i0)
        return lookaheadPowerFractions[i0] + (lookaheadPowerFractions[i1] - lookaheadPowerFractions[i0]) * frac
    }

    /// Computes continuous transition-prominence boost `[0...1]` across all upcoming transitions in `[0...25 s]`.
    /// Fades smoothly from `0` at horizon entry (`25 s`), scales by step magnitude, and hands off smoothly to steady effort at `0 s`.
    private static func computeRawTransitionProminence(transitions: [SkyWorkoutTransition]) -> Float {
        var best: Float = 0.0
        for tr in transitions {
            let uT = clampFloat(tr.seconds / lookaheadHorizonSeconds, 0.0, 1.0)
            let jMag = smoothstepFloat(transitionStepThreshold, 0.35, abs(tr.delta))
            let enterFade = 1.0 - smoothstepFloat(0.82, 1.0, uT)
            let exitFade = smoothstepFloat(0.0, 0.08, uT)
            let approachCurve: Float = 0.52 + 0.48 * (1.0 - smoothstepFloat(0.10, 0.88, uT))
            let cand = jMag * enterFade * exitFade * approachCurve
            if cand > best { best = cand }
        }
        return clampFloat(best, 0.0, 1.0)
    }

    /// Computes approaching weather-front horizon state from the first upcoming transition inside `(0...25 s]`
    /// that meaningfully shifts normalized atmospheric effort (`|postEffort - rawEffort| >= 0.08`).
    /// Fades smoothly in across `25 s -> 20 s` and dissolves its curtain cleanly over `3.5 s -> 0.5 s` so crossing `0 s` never pops.
    private static func computeRawWeatherFront(
        rawEffort: Float,
        transitions: [SkyWorkoutTransition]
    ) -> (aheadEffort: Float, distanceMeters: Float, intensity: Float, direction: Float) {
        for tr in transitions {
            let postEff = normalizedEffort(forPowerFraction: tr.postPowerFraction)
            let effDelta = postEff - rawEffort
            let effGap = abs(effDelta)
            guard effGap >= 0.08 else { continue }
            let uT = clampFloat(tr.seconds / lookaheadHorizonSeconds, 0.0, 1.0)
            let enterFade = 1.0 - smoothstepFloat(0.80, 1.0, uT)
            let exitFade = smoothstepFloat(0.02, 0.14, uT)
            let magWeight = smoothstepFloat(0.08, 0.42, effGap)
            let aheadEffort = clampFloat(rawEffort + effDelta * enterFade, 0.0, 1.0)
            let dist = weatherFrontHorizonDistanceMeters * pow(uT, 1.35)
            let intensity = clampFloat(magWeight * enterFade * exitFade, 0.0, 1.0)
            let dir: Float = effDelta > 0.0 ? 1.0 : -1.0
            return (aheadEffort, dist, intensity, dir)
        }
        return (rawEffort, 0.0, 0.0, 0.0)
    }

    /// Pure deterministic evaluator computing an immediately snapped `SkyWorkoutCueState` for both
    /// Strict ERG (time-based) and Soft-ERG (distance-based) workout modes, including `intensityBias`,
    /// 30 W ERG floor, ramps, `isExtendedRide`, and end-of-workout finish lookahead.
    public static func evaluate(
        course: Course,
        elapsed: TimeInterval,
        distance: Double,
        ergControlMode: ErgControlMode,
        effectiveSpeedMS: Double,
        ftp: Double,
        intensityBias: Double,
        isExtendedRide: Bool,
        wispPhaseOffset: Float = 0.0
    ) -> SkyWorkoutCueState {
        let safeFTP = (ftp.isFinite && ftp > 1.0) ? ftp : CourseGenerator.defaultFTP
        let safeBias = intensityBias.isFinite ? max(0.50, min(2.00, intensityBias)) : 1.0
        let floorFrac = 30.0 / safeFTP
        let stepThresholdD = Double(transitionStepThreshold) - 1e-6
        @inline(__always)
        func effectiveFracD(_ raw: Double) -> Double {
            let r = raw.isFinite ? raw : 0.5
            return max(floorFrac, r * safeBias)
        }

        let workout = course.workout
        let finalRawFrac = workout.intervals.last?.endPowerFraction ?? 0.5
        let finalEffFracD = effectiveFracD(finalRawFrac)
        let finalEffFrac = Float(finalEffFracD)
        let sampleCount = lookaheadSampleCount
        let stepSec = Double(lookaheadHorizonSeconds) / Double(max(1, sampleCount - 1))
        let safeWisp = wispPhaseOffset.isFinite ? wispPhaseOffset : 0.0

        // Extended post-workout riding: steady final target, zero upcoming transitions, calm atmosphere.
        if isExtendedRide || workout.intervals.isEmpty {
            let effort = normalizedEffort(forPowerFraction: finalEffFrac)
            return SkyWorkoutCueState(
                isInitialized: true,
                currentPowerFraction: finalEffFrac,
                rawPowerFraction: finalEffFrac,
                workoutEffort: effort,
                transitionSwell: 0.0,
                recoveryCalm: 0.0,
                transitionProminence: 0.0,
                extendedBlend: isExtendedRide ? 1.0 : 0.0,
                nextTransitionDirection: 0.0,
                nextTransitionSeconds: nil,
                nextTransitionDelta: 0.0,
                nextPowerFraction: finalEffFrac,
                nextZone: PowerZone.from(ftpFraction: finalEffFracD),
                lookaheadPowerFractions: [Float](repeating: finalEffFrac, count: sampleCount),
                upcomingTransitions: [],
                isExtendedRide: isExtendedRide,
                finishWithinHorizonSeconds: nil,
                wispPhaseOffset: safeWisp
            )
        }

        var samples = [Float](repeating: finalEffFrac, count: sampleCount)
        var transitions: [SkyWorkoutTransition] = []
        let rawCurrentFracD: Double
        var nextTransSec: Float? = nil
        var nextTransDelta: Float = 0.0
        var nextTransPowerD: Double = finalEffFracD
        var nextTransDir: Float = 0.0
        var finishSec: Float? = nil

        if ergControlMode == .softERG {
            let safeDist = distance.isFinite ? max(0.0, distance) : 0.0
            let sampleAtPos = course.sampleForRide(atDistance: safeDist)
            let speedForETA = max(
                CyclingPhysics.minimumSpeedMS,
                (effectiveSpeedMS.isFinite && effectiveSpeedMS > 0.5) ? effectiveSpeedMS : sampleAtPos.speed
            )
            if let seg = course.segment(atDistance: safeDist) {
                rawCurrentFracD = effectiveFracD(seg.targetPowerFraction(atDistance: safeDist))
                nextTransPowerD = rawCurrentFracD

                for i in 0..<sampleCount {
                    let dt = Double(i) * stepSec
                    let dAhead = safeDist + speedForETA * dt
                    if dAhead >= course.workoutEndDistance {
                        samples[i] = finalEffFrac
                    } else if let sAhead = course.segment(atDistance: dAhead) {
                        samples[i] = Float(effectiveFracD(sAhead.targetPowerFraction(atDistance: dAhead)))
                    } else {
                        samples[i] = finalEffFrac
                    }
                }

                let remToFinish = max(0.0, course.workoutEndDistance - safeDist)
                let etaFinish = remToFinish / speedForETA
                if etaFinish > 1e-3 && etaFinish <= Double(lookaheadHorizonSeconds) {
                    finishSec = Float(etaFinish)
                }

                // Exact scan of ALL subsequent segment boundaries within (0...25 s]
                if seg.id + 1 < course.segments.count {
                    for bIdx in (seg.id + 1)..<course.segments.count {
                        let boundaryDist = course.segments[bIdx].startDistance
                        let dtBoundary = max(0.0, boundaryDist - safeDist) / speedForETA
                        if dtBoundary > Double(lookaheadHorizonSeconds) + 1e-6 { break }
                        let prevEndD = effectiveFracD(course.segments[bIdx - 1].interval.endPowerFraction)
                        let nextStartD = effectiveFracD(course.segments[bIdx].interval.startPowerFraction)
                        let deltaD = nextStartD - prevEndD
                        if abs(deltaD) >= stepThresholdD && dtBoundary > 0.0 {
                            let clampedDt = Float(min(Double(lookaheadHorizonSeconds), dtBoundary))
                            let tr = SkyWorkoutTransition(
                                seconds: clampedDt,
                                prePowerFraction: Float(prevEndD),
                                postPowerFraction: Float(nextStartD),
                                delta: Float(deltaD)
                            )
                            transitions.append(tr)
                            if nextTransSec == nil {
                                nextTransSec = tr.seconds
                                nextTransDelta = tr.delta
                                nextTransPowerD = nextStartD
                                nextTransDir = deltaD > 0.0 ? 1.0 : -1.0
                            }
                        }
                    }
                }
            } else {
                // At or past Soft-ERG workout finish line
                rawCurrentFracD = finalEffFracD
                nextTransPowerD = finalEffFracD
                samples = [Float](repeating: finalEffFrac, count: sampleCount)
            }
        } else {
            let totalDur = workout.totalDuration
            let safeElapsed = elapsed.isFinite ? max(0.0, min(totalDur, elapsed)) : 0.0
            rawCurrentFracD = effectiveFracD(workout.targetPowerFraction(at: safeElapsed))
            nextTransPowerD = rawCurrentFracD

            for i in 0..<sampleCount {
                let dt = Double(i) * stepSec
                let tAhead = safeElapsed + dt
                if tAhead >= totalDur {
                    samples[i] = finalEffFrac
                } else {
                    samples[i] = Float(effectiveFracD(workout.targetPowerFraction(at: tAhead)))
                }
            }

            let remToFinish = max(0.0, totalDur - safeElapsed)
            if remToFinish > 1e-3 && remToFinish <= Double(lookaheadHorizonSeconds) {
                finishSec = Float(remToFinish)
            }

            if let activeInfo = workout.interval(at: safeElapsed), safeElapsed < totalDur {
                // Compute start time of `activeInfo.index + 1` and scan ALL boundaries inside (0...25 s]
                var boundaryTime: TimeInterval = 0.0
                for idx in 0...activeInfo.index {
                    boundaryTime += workout.intervals[idx].duration
                }
                for bIdx in (activeInfo.index + 1)..<workout.intervals.count {
                    let dtBoundary = max(0.0, boundaryTime - safeElapsed)
                    if dtBoundary > Double(lookaheadHorizonSeconds) + 1e-6 { break }
                    let prevEndD = effectiveFracD(workout.intervals[bIdx - 1].endPowerFraction)
                    let nextStartD = effectiveFracD(workout.intervals[bIdx].startPowerFraction)
                    let deltaD = nextStartD - prevEndD
                    if abs(deltaD) >= stepThresholdD && dtBoundary > 0.0 {
                        let clampedDt = Float(min(Double(lookaheadHorizonSeconds), dtBoundary))
                        let tr = SkyWorkoutTransition(
                            seconds: clampedDt,
                            prePowerFraction: Float(prevEndD),
                            postPowerFraction: Float(nextStartD),
                            delta: Float(deltaD)
                        )
                        transitions.append(tr)
                        if nextTransSec == nil {
                            nextTransSec = tr.seconds
                            nextTransDelta = tr.delta
                            nextTransPowerD = nextStartD
                            nextTransDir = deltaD > 0.0 ? 1.0 : -1.0
                        }
                    }
                    boundaryTime += workout.intervals[bIdx].duration
                }
            }
        }

        // Countdown anticipation swell (final ~5.5 s before easy->hard surge) vs calming opening (hard->easy recovery)
        var rawSwell: Float = 0.0
        var rawCalm: Float = 0.0
        if let tNext = nextTransSec, tNext <= transitionSwellWindowSeconds {
            let countdownFrac = 1.0 - smoothstepFloat(0.0, transitionSwellWindowSeconds, tNext)
            let jumpMag = smoothstepFloat(transitionStepThreshold, 0.35, abs(nextTransDelta))
            if nextTransDir > 0.0 {
                rawSwell = countdownFrac * jumpMag
            } else if nextTransDir < 0.0 {
                rawCalm = countdownFrac * jumpMag
            }
        }

        let rawCurrentFrac = Float(rawCurrentFracD)
        let rawTransProm = computeRawTransitionProminence(transitions: transitions)
        let effort = normalizedEffort(forPowerFraction: rawCurrentFrac)
        let front = computeRawWeatherFront(rawEffort: effort, transitions: transitions)
        return SkyWorkoutCueState(
            isInitialized: true,
            currentPowerFraction: rawCurrentFrac,
            rawPowerFraction: rawCurrentFrac,
            workoutEffort: effort,
            transitionSwell: rawSwell,
            recoveryCalm: rawCalm,
            transitionProminence: rawTransProm,
            extendedBlend: 0.0,
            aheadWeatherEffort: front.aheadEffort,
            weatherFrontDistanceMeters: front.distanceMeters,
            weatherFrontIntensity: front.intensity,
            weatherFrontDirection: front.direction,
            nextTransitionDirection: nextTransDir,
            nextTransitionSeconds: nextTransSec,
            nextTransitionDelta: nextTransDelta,
            nextPowerFraction: Float(nextTransPowerD),
            nextZone: PowerZone.from(ftpFraction: nextTransPowerD),
            lookaheadPowerFractions: samples,
            upcomingTransitions: transitions,
            isExtendedRide: false,
            finishWithinHorizonSeconds: finishSec,
            wispPhaseOffset: safeWisp
        )
    }
}

/// Stateful exponential smoother for `SkyWorkoutCueState` during live Sky Islands riding:
/// smoothly filters effort transitions over `~1.75 s` while snapping immediately on seek, reset, or offline snapshot.
public struct SkyWorkoutCueController: Sendable {
    public private(set) var isInitialized: Bool = false
    public private(set) var smoothedPowerFraction: Float = 0.55
    public private(set) var smoothedEffort: Float = 0.0
    public private(set) var smoothedTransitionSwell: Float = 0.0
    public private(set) var smoothedRecoveryCalm: Float = 0.0
    public private(set) var smoothedTransitionProminence: Float = 0.0
    public private(set) var smoothedExtendedBlend: Float = 0.0
    public private(set) var smoothedAheadWeatherEffort: Float = 0.0
    public private(set) var smoothedWeatherFrontIntensity: Float = 0.0
    public private(set) var activeWeatherFrontDistanceMeters: Float = 0.0
    public private(set) var activeWeatherFrontDirection: Float = 0.0
    public private(set) var wispPhaseOffset: Float = 0.0

    public init() {}

    /// Resets atmospheric wisp phase and snaps immediately to the evaluated workout state.
    @discardableResult
    public mutating func snap(
        course: Course,
        elapsed: TimeInterval,
        distance: Double,
        ergControlMode: ErgControlMode,
        effectiveSpeedMS: Double,
        ftp: Double,
        intensityBias: Double,
        isExtendedRide: Bool,
        resetWispPhase: Bool = false
    ) -> SkyWorkoutCueState {
        if resetWispPhase {
            wispPhaseOffset = 0.0
        }
        let raw = SkyWorkoutCueState.evaluate(
            course: course,
            elapsed: elapsed,
            distance: distance,
            ergControlMode: ergControlMode,
            effectiveSpeedMS: effectiveSpeedMS,
            ftp: ftp,
            intensityBias: intensityBias,
            isExtendedRide: isExtendedRide,
            wispPhaseOffset: wispPhaseOffset
        )
        isInitialized = true
        smoothedPowerFraction = raw.rawPowerFraction
        smoothedEffort = raw.workoutEffort
        smoothedTransitionSwell = raw.transitionSwell
        smoothedRecoveryCalm = raw.recoveryCalm
        smoothedTransitionProminence = raw.transitionProminence
        smoothedExtendedBlend = raw.extendedBlend
        smoothedAheadWeatherEffort = raw.aheadWeatherEffort
        smoothedWeatherFrontIntensity = raw.weatherFrontIntensity
        activeWeatherFrontDistanceMeters = raw.weatherFrontDistanceMeters
        activeWeatherFrontDirection = raw.weatherFrontDirection
        return raw
    }

    /// Advances smooth effort & anticipation filtering by `dt` seconds (or snaps if uninitialized).
    @discardableResult
    public mutating func step(
        dt: Float,
        isPaused: Bool,
        course: Course,
        elapsed: TimeInterval,
        distance: Double,
        ergControlMode: ErgControlMode,
        effectiveSpeedMS: Double,
        ftp: Double,
        intensityBias: Double,
        isExtendedRide: Bool
    ) -> SkyWorkoutCueState {
        if !isInitialized {
            return snap(
                course: course,
                elapsed: elapsed,
                distance: distance,
                ergControlMode: ergControlMode,
                effectiveSpeedMS: effectiveSpeedMS,
                ftp: ftp,
                intensityBias: intensityBias,
                isExtendedRide: isExtendedRide
            )
        }
        let clampedDt = dt.isFinite ? max(0.0, min(4.0, dt)) : 0.0
        let raw = SkyWorkoutCueState.evaluate(
            course: course,
            elapsed: elapsed,
            distance: distance,
            ergControlMode: ergControlMode,
            effectiveSpeedMS: effectiveSpeedMS,
            ftp: ftp,
            intensityBias: intensityBias,
            isExtendedRide: isExtendedRide,
            wispPhaseOffset: wispPhaseOffset
        )
        if !isPaused && clampedDt > 1e-6 {
            let effortAlpha = 1.0 - exp(-clampedDt / SkyWorkoutCueState.effortSmoothingTauSeconds)
            smoothedPowerFraction += (raw.rawPowerFraction - smoothedPowerFraction) * effortAlpha
            smoothedEffort += (raw.workoutEffort - smoothedEffort) * effortAlpha

            let antAlpha = 1.0 - exp(-clampedDt / SkyWorkoutCueState.anticipationSmoothingTauSeconds)
            smoothedTransitionSwell += (raw.transitionSwell - smoothedTransitionSwell) * antAlpha
            smoothedRecoveryCalm += (raw.recoveryCalm - smoothedRecoveryCalm) * antAlpha
            if raw.transitionSwell < 1e-4 && smoothedTransitionSwell < 1e-4 { smoothedTransitionSwell = 0.0 }
            if raw.recoveryCalm < 1e-4 && smoothedRecoveryCalm < 1e-4 { smoothedRecoveryCalm = 0.0 }

            let promAlpha = 1.0 - exp(-clampedDt / SkyWorkoutCueState.prominenceSmoothingTauSeconds)
            smoothedTransitionProminence += (raw.transitionProminence - smoothedTransitionProminence) * promAlpha
            if raw.transitionProminence < 1e-4 && smoothedTransitionProminence < 1e-4 { smoothedTransitionProminence = 0.0 }

            // Weather-front handoff guard:
            // - While `smoothedEffort` is still settling after a crossing (`>= 0.04` away from `raw.workoutEffort`),
            //   hold off acquiring the next distant front so short (`<= 25 s`) intervals never flash back to the prior weather!
            // - Never flip `activeWeatherFrontDirection` while residual curtain opacity is still visible (`>= 0.015`).
            // - On mid-ride bias cancellation, keep the active front distance latched while `aheadWeatherEffort` & intensity decay cleanly.
            let rawHasFront = raw.weatherFrontDistanceMeters > 0.0 && abs(raw.weatherFrontDirection) > 0.5
            let effortSettling = abs(smoothedEffort - raw.workoutEffort) >= 0.04
            let opposingDirectionWhileVisible = rawHasFront
                && activeWeatherFrontDirection != 0.0
                && (raw.weatherFrontDirection * activeWeatherFrontDirection < 0.0)
                && smoothedWeatherFrontIntensity >= 0.015

            let targetAheadEffort: Float
            let targetFrontIntensity: Float
            if effortSettling || opposingDirectionWhileVisible {
                targetAheadEffort = raw.workoutEffort
                targetFrontIntensity = 0.0
                if activeWeatherFrontDistanceMeters < 20.0 {
                    activeWeatherFrontDistanceMeters = 0.0
                }
            } else if rawHasFront {
                targetAheadEffort = raw.aheadWeatherEffort
                targetFrontIntensity = raw.weatherFrontIntensity
                activeWeatherFrontDistanceMeters = raw.weatherFrontDistanceMeters
                activeWeatherFrontDirection = raw.weatherFrontDirection
            } else {
                targetAheadEffort = raw.workoutEffort
                targetFrontIntensity = 0.0
                if abs(smoothedAheadWeatherEffort - smoothedEffort) < 0.025 && smoothedWeatherFrontIntensity < 0.01 {
                    activeWeatherFrontDistanceMeters = 0.0
                    activeWeatherFrontDirection = 0.0
                }
            }

            let frontAlpha = 1.0 - exp(-clampedDt / SkyWorkoutCueState.weatherFrontSmoothingTauSeconds)
            smoothedAheadWeatherEffort += (targetAheadEffort - smoothedAheadWeatherEffort) * frontAlpha
            smoothedWeatherFrontIntensity += (targetFrontIntensity - smoothedWeatherFrontIntensity) * promAlpha
            if targetFrontIntensity < 1e-4 && smoothedWeatherFrontIntensity < 1e-4 {
                smoothedWeatherFrontIntensity = 0.0
                if effortSettling || opposingDirectionWhileVisible || !rawHasFront {
                    activeWeatherFrontDirection = 0.0
                }
            }
            if !rawHasFront && smoothedWeatherFrontIntensity == 0.0 && abs(smoothedAheadWeatherEffort - smoothedEffort) < 0.025 {
                activeWeatherFrontDistanceMeters = 0.0
                activeWeatherFrontDirection = 0.0
            }

            let extAlpha = 1.0 - exp(-clampedDt / SkyWorkoutCueState.extendedBlendSmoothingTauSeconds)
            smoothedExtendedBlend += (raw.extendedBlend - smoothedExtendedBlend) * extAlpha
            if raw.extendedBlend < 1e-4 && smoothedExtendedBlend < 1e-4 { smoothedExtendedBlend = 0.0 }
            if raw.extendedBlend > 0.9999 && smoothedExtendedBlend > 0.9999 { smoothedExtendedBlend = 1.0 }

            // Monotonic unwrapped wisp phase integration (strictly non-decreasing, matching unwrapped visual clock -> zero jumps!)
            let wispRate = 0.65 * smoothedEffort + 0.30 * smoothedTransitionSwell
            wispPhaseOffset += clampedDt * wispRate
        }
        return SkyWorkoutCueState(
            isInitialized: true,
            currentPowerFraction: smoothedPowerFraction,
            rawPowerFraction: raw.rawPowerFraction,
            workoutEffort: clampFloat(smoothedEffort, 0.0, 1.0),
            transitionSwell: clampFloat(smoothedTransitionSwell, 0.0, 1.0),
            recoveryCalm: clampFloat(smoothedRecoveryCalm, 0.0, 1.0),
            transitionProminence: clampFloat(smoothedTransitionProminence, 0.0, 1.0),
            extendedBlend: clampFloat(smoothedExtendedBlend, 0.0, 1.0),
            aheadWeatherEffort: clampFloat(smoothedAheadWeatherEffort, 0.0, 1.0),
            weatherFrontDistanceMeters: activeWeatherFrontDistanceMeters,
            weatherFrontIntensity: clampFloat(smoothedWeatherFrontIntensity, 0.0, 1.0),
            weatherFrontDirection: activeWeatherFrontDirection,
            nextTransitionDirection: raw.nextTransitionDirection,
            nextTransitionSeconds: raw.nextTransitionSeconds,
            nextTransitionDelta: raw.nextTransitionDelta,
            nextPowerFraction: raw.nextPowerFraction,
            nextZone: raw.nextZone,
            lookaheadPowerFractions: raw.lookaheadPowerFractions,
            upcomingTransitions: raw.upcomingTransitions,
            isExtendedRide: raw.isExtendedRide,
            finishWithinHorizonSeconds: raw.finishWithinHorizonSeconds,
            wispPhaseOffset: wispPhaseOffset
        )
    }

    /// Returns a cue state preserving current smoothed effort while updating live lookahead samples (e.g. mid-ride intensity bias change).
    public func currentStateWithRefreshedLookahead(
        course: Course,
        elapsed: TimeInterval,
        distance: Double,
        ergControlMode: ErgControlMode,
        effectiveSpeedMS: Double,
        ftp: Double,
        intensityBias: Double,
        isExtendedRide: Bool
    ) -> SkyWorkoutCueState {
        let raw = SkyWorkoutCueState.evaluate(
            course: course,
            elapsed: elapsed,
            distance: distance,
            ergControlMode: ergControlMode,
            effectiveSpeedMS: effectiveSpeedMS,
            ftp: ftp,
            intensityBias: intensityBias,
            isExtendedRide: isExtendedRide,
            wispPhaseOffset: wispPhaseOffset
        )
        guard isInitialized else { return raw }
        return SkyWorkoutCueState(
            isInitialized: true,
            currentPowerFraction: smoothedPowerFraction,
            rawPowerFraction: raw.rawPowerFraction,
            workoutEffort: clampFloat(smoothedEffort, 0.0, 1.0),
            transitionSwell: clampFloat(smoothedTransitionSwell, 0.0, 1.0),
            recoveryCalm: clampFloat(smoothedRecoveryCalm, 0.0, 1.0),
            transitionProminence: clampFloat(smoothedTransitionProminence, 0.0, 1.0),
            extendedBlend: clampFloat(smoothedExtendedBlend, 0.0, 1.0),
            aheadWeatherEffort: clampFloat(smoothedAheadWeatherEffort, 0.0, 1.0),
            weatherFrontDistanceMeters: activeWeatherFrontDistanceMeters,
            weatherFrontIntensity: clampFloat(smoothedWeatherFrontIntensity, 0.0, 1.0),
            weatherFrontDirection: activeWeatherFrontDirection,
            nextTransitionDirection: raw.nextTransitionDirection,
            nextTransitionSeconds: raw.nextTransitionSeconds,
            nextTransitionDelta: raw.nextTransitionDelta,
            nextPowerFraction: raw.nextPowerFraction,
            nextZone: raw.nextZone,
            lookaheadPowerFractions: raw.lookaheadPowerFractions,
            upcomingTransitions: raw.upcomingTransitions,
            isExtendedRide: raw.isExtendedRide,
            finishWithinHorizonSeconds: raw.finishWithinHorizonSeconds,
            wispPhaseOffset: wispPhaseOffset
        )
    }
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

    /// Level the wings immediately, including any turn still in the roll spring.
    mutating func resetBank() {
        bankTrimNotch = 0
        filteredTargetBank = 0.0
        bankAngle = 0.0
        bankVelocity = 0.0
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
        resetBank()
        flightDistanceMeters = 0.0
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

        // 3D toroidal island spawn safety loop (supports spawning directly inside mega-island valley passes!)
        for _ in 0..<5 {
            var changed = false
            for island in field.islands {
                let candPos = SIMD3<Float>(spawnXZ.x, spawnY, spawnXZ.y)
                if island.sizeTier == .small {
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
                } else {
                    let clr = island.evaluateAircraftClearance(worldPosition: candPos, wingRadius: hardWingMargin)
                    guard clr.overlapsFootprint && clr.signedClearance < 0.25 else { continue }
                    let aboveTargetY = island.worldPosition.y + clr.maxLocalTopY + 1.8 + 0.65
                    let belowTargetY = island.worldPosition.y + clr.minLocalUndersideY - 5.8 - 0.65
                    if clr.isAboveRimRegime && aboveTargetY <= SkyIslandsField.skyCeilingY - 2.0 {
                        spawnY = aboveTargetY
                        changed = true
                    } else if !clr.isAboveRimRegime && belowTargetY >= SkyIslandsField.abyssFloorY + 2.0 {
                        spawnY = belowTargetY
                        changed = true
                    } else {
                        let islXZ = SIMD2<Float>(island.worldPosition.x, island.worldPosition.z)
                        let rel = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: spawnXZ)
                        let dist = simd_length(rel)
                        let dir = dist > 1e-4 ? (rel / dist) : right2D
                        let rimR = island.rimEnvelopeRadius(atAngle: atan2(dir.y, dir.x))
                        spawnXZ = SkyIslandsField.wrapXZ(islXZ + dir * (max(rimR, island.maxHullRadius) + hardWingMargin + 0.6))
                        changed = true
                    }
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

    /// Maps virtual road speed + smoothed workout effort into Sky Islands' kinetic visual airspeed (m/s)
    /// so hard intervals feel brisk and exhilarating instead of slowing to a steep-road climb crawl,
    /// while easy recovery feels tranquil and coasting/pausing settles smoothly to `0 m/s`.
    /// Never alters ERG target watts, workout timers, or Soft-ERG physical course distance!
    @inline(__always)
    public static func skyAirspeedMS(
        roadSpeedMS: Float,
        workoutEffort: Float,
        transitionSwell: Float = 0.0
    ) -> Float {
        guard roadSpeedMS.isFinite && roadSpeedMS > 0.05 else { return 0.0 }
        let e = clampFloat(workoutEffort.isFinite ? workoutEffort : 0.0, 0.0, 1.0)
        let s = clampFloat(transitionSwell.isFinite ? transitionSwell : 0.0, 0.0, 1.0)
        let coastBlend = min(1.0, roadSpeedMS / 4.0)
        let effortCruise: Float = 9.2 + 6.8 * e + 1.0 * s
        return max(0.0, (effortCruise * 0.80 + roadSpeedMS * 0.20) * coastBlend)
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
        unscaledCloudDt: Float? = nil,
        workoutEffort: Float = 0.0,
        transitionSwell: Float = 0.0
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
        let clampedEffort = clampFloat(workoutEffort.isFinite ? workoutEffort : 0.0, 0.0, 1.0)
        let clampedSwell = clampFloat(transitionSwell.isFinite ? transitionSwell : 0.0, 0.0, 1.0)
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
                worldTime: simTime,
                workoutEffort: clampedEffort,
                transitionSwell: clampedSwell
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
        worldTime: Float,
        workoutEffort: Float,
        transitionSwell: Float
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
        // Heightened convective buoyancy responsiveness inside rising thermals & cumulus towers during hard efforts
        let convectiveEnergy = clampFloat(workoutEffort + transitionSwell * 0.25, 0.0, 1.0)
        let thermalVert = thermalEval.verticalSpeedMS > 0.0
            ? thermalEval.verticalSpeedMS * (1.0 + 0.14 * convectiveEnergy)
            : thermalEval.verticalSpeedMS
        let cloudVert = cloudUpdraftMS * (1.0 + 0.16 * convectiveEnergy)
        var targetVertVel: Float = thermalVert + cloudVert + cadenceClimbMS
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

        // 5. Smooth 3D Terrain-Following Valley Flight Clearance & Aerodynamic Shear Forces around Floating Sky Islands!
        //    Protects the full 10 m banked Gossamer wingspan (`hardWingMargin = 5.6 m`, vertical `[-1.8, +5.8] m`)
        //    while enabling pilots to soar freely through mega-island mountain passes, skim alpine tarns, and dive off waterfalls!
        var shearPeak: Float = 0.0
        var shearSigned: Float = 0.0
        let boundaryThickness: Float = 24.0
        let hardWingMargin: Float = RiderMeshBuilder.gossamerWingspanMeters * 0.5 + 0.6 // 5.6m > 5.0m half-wingspan!
        let prevXZ = SIMD2<Float>(worldPosition.x, worldPosition.z)
        let prevWorldY = worldPosition.y

        // 5a. Small Islets: buoyant canopy-top ridge cushion & vertical-shelf guard (100% continuous glide-around)
        for island in field.islands where island.sizeTier == .small {
            let islXZ = SIMD2<Float>(island.worldPosition.x, island.worldPosition.z)
            let relXZ = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: nextXZ)
            let maxCheckR = island.maxHullRadius + hardWingMargin + 8.0
            let distSq = simd_length_squared(relXZ)
            guard distSq < maxCheckR * maxCheckR else { continue }
            let distXZ = sqrt(distSq)

            let canopyClearY = island.worldPosition.y + island.canopyHeight + 6.6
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

            if abs(nextWorldY - prevWorldY) > 1e-4 {
                let prevLocalY = prevWorldY - island.worldPosition.y
                let nextLocalY = nextWorldY - island.worldPosition.y
                let prevHullR = island.maxHullRadius(inLocalYRange: prevLocalY - 1.8, prevLocalY + 5.8)
                let nextHullR = island.maxHullRadius(inLocalYRange: nextLocalY - 1.8, nextLocalY + 5.8)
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

        // 5b. Medium & Colossal Mega-Islands: True 3D Terrain-Following Valley Flight Clearance + Multi-Keel Underside Deflection!
        func resolveTerrainIslandSoftPass() {
            let curFwd3 = Self.forwardVector(forHeading: headingRadians)
            let curRight3 = Self.rightVector(forHeading: headingRadians)
            let curFwd2 = SIMD2<Float>(curFwd3.x, curFwd3.z)
            let curRight2 = SIMD2<Float>(curRight3.x, curRight3.z)

            for island in field.islands where island.sizeTier != .small {
                let islXZ = SIMD2<Float>(island.worldPosition.x, island.worldPosition.z)
                let relXZ = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: nextXZ)
                let broadR = island.maxHullRadius + hardWingMargin + 44.0
                let distSq = simd_length_squared(relXZ)
                guard distSq < broadR * broadR else { continue }

                let localY = nextWorldY - island.worldPosition.y
                if localY - 1.8 > island.canopyHeight + 24.0 || localY + 5.8 < -island.depth - 24.0 {
                    continue
                }

                let clr = island.evaluateAircraftClearance(
                    worldPosition: SIMD3<Float>(nextXZ.x, nextWorldY, nextXZ.y),
                    wingRadius: hardWingMargin
                )

                let prevLocalY = prevWorldY - island.worldPosition.y
                let closerToTopThanBottom = clr.overlapsFootprint && ((localY - clr.maxLocalTopY) >= (clr.minLocalUndersideY - localY))
                let inAboveRimRegime = localY >= SkyIsland.rimClearanceSplitLocalY
                    || prevLocalY >= SkyIsland.rimClearanceSplitLocalY
                    || closerToTopThanBottom

                if inAboveRimRegime {
                    // Above-rim valley-flight regime: evaluate local terrain + forward lookahead across full 10 m wingspan!
                    var aheadMaxTopY = clr.overlapsFootprint ? clr.maxLocalTopY : (-island.depth - 10.0)
                    var anyAheadOverlaps = clr.overlapsFootprint
                    var lookContactDist: Float = 36.0
                    let lookDists: [Float] = [5.0, 12.0, 22.0, 34.0]
                    for ld in lookDists {
                        let centerProbe = relXZ + curFwd2 * ld
                        for wingOff: Float in [-hardWingMargin, 0.0, hardWingMargin] {
                            let q = centerProbe + curRight2 * wingOff
                            let qR = simd_length(q)
                            let rimR = island.rimEnvelopeRadius(atAngle: atan2(q.y, q.x))
                            if qR <= rimR {
                                anyAheadOverlaps = true
                                let topY = island.localSolidTopY(localX: q.x, localZ: q.y)
                                if topY > aheadMaxTopY {
                                    aheadMaxTopY = topY
                                    lookContactDist = min(lookContactDist, ld)
                                }
                            }
                        }
                    }
                    guard anyAheadOverlaps else { continue }

                    let botLocalY = localY - 1.8
                    let curGap = clr.overlapsFootprint ? (botLocalY - clr.maxLocalTopY) : 99.0
                    let aheadGap = botLocalY - aheadMaxTopY

                    // Approaching a sheer tall outer cliff wall from OUTSIDE the island -> smooth horizontal glide-around
                    // using the exact 13-probe curved lobed-rim normal (so protruding rim lobes never surprise the wingspan!).
                    if !clr.overlapsFootprint && (aheadGap < -24.0 || (localY < 6.0 && aheadGap < -6.0)) {
                        let rimInfo = island.wingRimClearance(relXZ: relXZ, wingRadius: hardWingMargin)
                        let t = max(0.0, min(1.0, (boundaryThickness - rimInfo.minGap) / max(0.5, boundaryThickness)))
                        let smoothT = t * t * (3.0 - 2.0 * t)
                        if smoothT > 0.001 {
                            let pushDir = rimInfo.outwardDir
                            let pushSign: Float = simd_dot(pushDir, curRight2) >= 0.0 ? 1.0 : -1.0
                            let radialSpeed = (10.0 + effectiveSpeed * 1.25) * smoothT
                            nextXZ = SkyIslandsField.wrapXZ(nextXZ + pushDir * (radialSpeed * clampedDt))
                            let headOn = -simd_dot(curFwd2, pushDir)
                            if headOn > 0.02 && effectiveSpeed > 0.5 {
                                headingRadians = Self.normalizeAngle(headingRadians + pushSign * (0.45 + 0.50 * headOn) * smoothT * clampedDt)
                            }
                            if smoothT > shearPeak {
                                shearPeak = smoothT
                                shearSigned = pushSign * smoothT
                            }
                        }
                        continue
                    }

                    // Inside or cresting the mountain landscape: smooth buoyant terrain-following ridge-lift + steep peak deflection!
                    let minGap = min(curGap, aheadGap)
                    if minGap < 16.0 {
                        // Compute horizontal downhill gradient of `localSolidTopY` around aircraft
                        let gEps: Float = 6.0
                        let hX0 = island.localSolidTopY(localX: relXZ.x - gEps, localZ: relXZ.y)
                        let hX1 = island.localSolidTopY(localX: relXZ.x + gEps, localZ: relXZ.y)
                        let hZ0 = island.localSolidTopY(localX: relXZ.x, localZ: relXZ.y - gEps)
                        let hZ1 = island.localSolidTopY(localX: relXZ.x, localZ: relXZ.y + gEps)
                        let grad = SIMD2<Float>((hX1 - hX0) / (2.0 * gEps), (hZ1 - hZ0) / (2.0 * gEps))
                        let gradMag = simd_length(grad)

                        // Smooth vertical ridge-lift cushion over valleys, tarns & slopes (never a hard jolt!)
                        if curGap < 15.0 && verticalVelocity < 0.0 {
                            let cushionT = 1.0 - smoothstepFloat(0.0, 15.0, max(0.0, curGap))
                            let dampedV = verticalVelocity * (1.0 - cushionT * 0.88)
                            verticalVelocity += (dampedV - verticalVelocity) * (1.0 - exp(-clampedDt * 12.0))
                            nextWorldY = max(minAllowedY, prevWorldY + verticalVelocity * clampedDt)
                        }
                        if aheadGap < 9.0 {
                            let prox = 1.0 - smoothstepFloat(0.0, 9.0, max(0.0, aheadGap))
                            let neededClimb = max(0.0, (aheadMaxTopY + 3.2) - botLocalY)
                            let targetLiftMS = min(13.5, neededClimb / max(0.8, lookContactDist / max(4.0, effectiveSpeed)) + 2.5 * prox)
                            if verticalVelocity < targetLiftMS {
                                verticalVelocity += (targetLiftMS - verticalVelocity) * (1.0 - exp(-clampedDt * 6.5))
                            }
                            let liftedY = min(maxAllowedY, prevWorldY + verticalVelocity * clampedDt)
                            if liftedY > nextWorldY { nextWorldY = liftedY }
                        }

                        // Steep mountain wall / peak face deflection -> glide smoothly downhill back into open valley air!
                        if gradMag > 0.30 {
                            let downhillDir = -grad / gradMag
                            let steepW = smoothstepFloat(0.30, 1.10, gradMag)
                            let proxW = 1.0 - smoothstepFloat(0.0, 16.0, max(0.0, minGap))
                            let latStrength = steepW * proxW
                            if latStrength > 0.005 {
                                let pushSign: Float = simd_dot(downhillDir, curRight2) >= 0.0 ? 1.0 : -1.0
                                let latSpeed = (8.5 + effectiveSpeed * 1.15) * latStrength
                                // Cap the push component opposing heading so head-on mountain slopes deflect smoothly without hovering/freezing!
                                var pushV = downhillDir * latSpeed
                                let back = simd_dot(pushV, curFwd2)
                                let backCap = -0.60 * effectiveSpeed
                                if back < backCap { pushV += curFwd2 * (backCap - back) }
                                nextXZ = SkyIslandsField.wrapXZ(nextXZ + pushV * clampedDt)
                                let uphillDot = -simd_dot(curFwd2, downhillDir)
                                if uphillDot > 0.02 && effectiveSpeed > 0.5 {
                                    headingRadians = Self.normalizeAngle(headingRadians + pushSign * (0.42 + 0.52 * uphillDot) * latStrength * clampedDt)
                                }
                                if latStrength * 0.85 > shearPeak {
                                    shearPeak = latStrength * 0.85
                                    shearSigned = pushSign * latStrength * 0.85
                                }
                            }
                        }
                    }
                } else {
                    // Below-rim underside regime: full forward lookahead & smooth keel-flank deflection mirroring above-rim flight!
                    let nextTopLocalY = (nextWorldY + 5.8) - island.worldPosition.y
                    var aheadMinBotY = clr.overlapsFootprint ? clr.minLocalUndersideY : (island.canopyHeight + 10.0)
                    var anyAheadOverlaps = clr.overlapsFootprint
                    var lookContactDist: Float = 36.0
                    let lookDists: [Float] = [5.0, 12.0, 22.0, 34.0]
                    for ld in lookDists {
                        let centerProbe = relXZ + curFwd2 * ld
                        for wingOff: Float in [-hardWingMargin, 0.0, hardWingMargin] {
                            let q = centerProbe + curRight2 * wingOff
                            let qR = simd_length(q)
                            let rimR = island.rimEnvelopeRadius(atAngle: atan2(q.y, q.x))
                            if qR <= rimR {
                                anyAheadOverlaps = true
                                let botY = island.localUndersideFloorY(localX: q.x, localZ: q.y)
                                if botY < aheadMinBotY {
                                    aheadMinBotY = botY
                                    lookContactDist = min(lookContactDist, ld)
                                }
                            }
                        }
                    }
                    guard anyAheadOverlaps else { continue }

                    let curGapBelow = clr.overlapsFootprint ? (clr.minLocalUndersideY - nextTopLocalY) : 99.0
                    let aheadGapBelow = aheadMinBotY - nextTopLocalY

                    // Approaching a monumental vertical cliff wall from OUTSIDE the island -> smooth curved-rim glide-around!
                    if !clr.overlapsFootprint && aheadGapBelow < -18.0 {
                        let rimInfo = island.wingRimClearance(relXZ: relXZ, wingRadius: hardWingMargin)
                        let t = max(0.0, min(1.0, (boundaryThickness - rimInfo.minGap) / max(0.5, boundaryThickness)))
                        let smoothT = t * t * (3.0 - 2.0 * t)
                        if smoothT > 0.001 {
                            let pushDir = rimInfo.outwardDir
                            let pushSign: Float = simd_dot(pushDir, curRight2) >= 0.0 ? 1.0 : -1.0
                            let radialSpeed = (12.0 + effectiveSpeed * 1.40) * smoothT
                            nextXZ = SkyIslandsField.wrapXZ(nextXZ + pushDir * (radialSpeed * clampedDt))
                            let headOn = -simd_dot(curFwd2, pushDir)
                            if headOn > 0.02 && effectiveSpeed > 0.5 {
                                headingRadians = Self.normalizeAngle(headingRadians + pushSign * (0.48 + 0.55 * headOn) * smoothT * clampedDt)
                            }
                            if smoothT > shearPeak {
                                shearPeak = smoothT
                                shearSigned = pushSign * smoothT
                            }
                        }
                        continue
                    }

                    // Swooping beneath vaulted arches & offset hanging keels: smooth climb damping, proactive dive, and keel deflection!
                    let minGapBelow = min(curGapBelow, aheadGapBelow)
                    if minGapBelow < 18.0 {
                        if curGapBelow < 16.0 && verticalVelocity > 0.0 {
                            let cushionT = 1.0 - smoothstepFloat(0.0, 16.0, max(0.0, curGapBelow))
                            let dampedV = verticalVelocity * (1.0 - cushionT * 0.90)
                            verticalVelocity += (dampedV - verticalVelocity) * (1.0 - exp(-clampedDt * 12.0))
                            nextWorldY = max(minAllowedY, prevWorldY + verticalVelocity * clampedDt)
                            shearPeak = max(shearPeak, cushionT * 0.35)
                        }
                        if aheadGapBelow < 11.0 {
                            let prox = 1.0 - smoothstepFloat(0.0, 11.0, max(0.0, aheadGapBelow))
                            let neededDrop = max(0.0, nextTopLocalY - (aheadMinBotY - 3.2))
                            let targetDiveMS = -min(16.0, neededDrop / max(0.65, lookContactDist / max(4.0, effectiveSpeed)) + 2.5 * prox)
                            if verticalVelocity > targetDiveMS {
                                verticalVelocity += (targetDiveMS - verticalVelocity) * (1.0 - exp(-clampedDt * 7.5))
                            }
                            let divedY = max(minAllowedY, prevWorldY + verticalVelocity * clampedDt)
                            if divedY < nextWorldY { nextWorldY = divedY }
                            shearPeak = max(shearPeak, prox * 0.40)
                        }

                        // Horizontal gradient of `localUndersideFloorY`: points toward HIGHER (shallower/open) underside air!
                        let gEps: Float = 6.0
                        let bX0 = island.localUndersideFloorY(localX: relXZ.x - gEps, localZ: relXZ.y)
                        let bX1 = island.localUndersideFloorY(localX: relXZ.x + gEps, localZ: relXZ.y)
                        let bZ0 = island.localUndersideFloorY(localX: relXZ.x, localZ: relXZ.y - gEps)
                        let bZ1 = island.localUndersideFloorY(localX: relXZ.x, localZ: relXZ.y + gEps)
                        let openGrad = SIMD2<Float>((bX1 - bX0) / (2.0 * gEps), (bZ1 - bZ0) / (2.0 * gEps))
                        let gradMag = simd_length(openGrad)
                        if gradMag > 0.25 {
                            let awayFromKeel = openGrad / gradMag
                            let steepW = smoothstepFloat(0.25, 1.00, gradMag)
                            let proxW = 1.0 - smoothstepFloat(0.0, 18.0, max(0.0, minGapBelow))
                            let latStrength = steepW * proxW
                            if latStrength > 0.005 {
                                let pushSign: Float = simd_dot(awayFromKeel, curRight2) >= 0.0 ? 1.0 : -1.0
                                let latSpeed = (9.5 + effectiveSpeed * 1.25) * latStrength
                                // Cap the push component opposing heading so underside keel flanks deflect smoothly without hovering/freezing!
                                var pushV = awayFromKeel * latSpeed
                                let back = simd_dot(pushV, curFwd2)
                                let backCap = -0.60 * effectiveSpeed
                                if back < backCap { pushV += curFwd2 * (backCap - back) }
                                nextXZ = SkyIslandsField.wrapXZ(nextXZ + pushV * clampedDt)
                                let intoKeelDot = -simd_dot(curFwd2, awayFromKeel)
                                if intoKeelDot > 0.02 && effectiveSpeed > 0.5 {
                                    headingRadians = Self.normalizeAngle(headingRadians + pushSign * (0.45 + 0.55 * intoKeelDot) * latStrength * clampedDt)
                                }
                                if latStrength * 0.85 > shearPeak {
                                    shearPeak = latStrength * 0.85
                                    shearSigned = pushSign * latStrength * 0.85
                                }
                            }
                        }
                    }
                }
            }
        }

        func resolveTerrainIslandHardPass() {
            let curFwd3 = Self.forwardVector(forHeading: headingRadians)
            let curFwd2 = SIMD2<Float>(curFwd3.x, curFwd3.z)
            let curRight3 = Self.rightVector(forHeading: headingRadians)
            let curRight2 = SIMD2<Float>(curRight3.x, curRight3.z)
            for island in field.islands where island.sizeTier != .small {
                let islXZ = SIMD2<Float>(island.worldPosition.x, island.worldPosition.z)
                let relXZ = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: nextXZ)
                let broadR = island.maxHullRadius + hardWingMargin + 8.0
                guard simd_length_squared(relXZ) < broadR * broadR else { continue }

                let clr = island.evaluateAircraftClearance(
                    worldPosition: SIMD3<Float>(nextXZ.x, nextWorldY, nextXZ.y),
                    wingRadius: hardWingMargin
                )
                guard clr.overlapsFootprint && clr.signedClearance < 0.05 else { continue }

                let aboveTargetY = island.worldPosition.y + clr.maxLocalTopY + 1.8 + 0.12
                let belowTargetY = island.worldPosition.y + clr.minLocalUndersideY - 5.8 - 0.12
                let canPushUp = aboveTargetY <= maxAllowedY
                let canPushDown = belowTargetY >= minAllowedY
                let upDist = canPushUp ? max(0.0, aboveTargetY - nextWorldY) : Float.greatestFiniteMagnitude
                let downDist = canPushDown ? max(0.0, nextWorldY - belowTargetY) : Float.greatestFiniteMagnitude

                // 1. Evaluate exact 13-probe curved-rim lateral escape (never uses center-azimuth-only `rimR`!).
                let rimInfo = island.wingRimClearance(relXZ: relXZ, wingRadius: hardWingMargin)
                let pushSign: Float = simd_dot(rimInfo.outwardDir, curRight2) >= 0.0 ? 1.0 : -1.0
                let trueOutDist = max(0.0, -rimInfo.minGap + 0.18)

                if trueOutDist > 0.0 && trueOutDist <= 3.2 && trueOutDist < min(upDist, downDist) {
                    var candXZ = nextXZ
                    var totalPushed: Float = 0.0
                    var clearedOutward = false
                    for _ in 0..<3 {
                        let cRel = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: candXZ)
                        let cRim = island.wingRimClearance(relXZ: cRel, wingRadius: hardWingMargin)
                        let need = max(0.0, -cRim.minGap + 0.15)
                        if need <= 1e-3 {
                            clearedOutward = true
                            break
                        }
                        let step = min(need, max(0.0, 3.4 - totalPushed))
                        if step <= 1e-4 { break }
                        candXZ = SkyIslandsField.wrapXZ(candXZ + cRim.outwardDir * step)
                        totalPushed += step
                    }
                    if clearedOutward || island.evaluateAircraftClearance(
                        worldPosition: SIMD3<Float>(candXZ.x, nextWorldY, candXZ.y),
                        wingRadius: hardWingMargin
                    ).signedClearance >= 0.0 {
                        nextXZ = candXZ
                        shearPeak = 1.0
                        shearSigned = pushSign
                        continue
                    }
                }

                // 2. Smooth bounded vertical resolution when vertical gap is small (`<= 1.35 m`).
                let minVertDist = min(upDist, downDist)
                if minVertDist <= 1.35 {
                    if upDist <= downDist && canPushUp {
                        nextWorldY = max(nextWorldY, aboveTargetY)
                        verticalVelocity = max(0.0, verticalVelocity)
                        shearPeak = max(shearPeak, 0.45)
                        continue
                    } else if canPushDown {
                        nextWorldY = min(nextWorldY, belowTargetY)
                        verticalVelocity = min(0.0, verticalVelocity)
                        shearPeak = max(shearPeak, 0.45)
                        continue
                    }
                }

                // 3. Large vertical step (`> 1.35 m`, e.g. grazing a curved rim lobe diagonally):
                //    preserve the largest safe horizontal movement fraction + glide tangentially along the rim
                //    while smoothly climbing/descending (ZERO vertical teleports & ZERO residual clearance violation!).
                let stepDeltaXZ = SkyIslandsField.wrapDeltaXZ(from: prevXZ, to: nextXZ)
                let prevClrAtNextY = island.evaluateAircraftClearance(
                    worldPosition: SIMD3<Float>(prevXZ.x, nextWorldY, prevXZ.y),
                    wingRadius: hardWingMargin
                )
                let prevClrAtPrevY = island.evaluateAircraftClearance(
                    worldPosition: SIMD3<Float>(prevXZ.x, prevWorldY, prevXZ.y),
                    wingRadius: hardWingMargin
                )
                let usePrevY = !(!prevClrAtNextY.overlapsFootprint || prevClrAtNextY.signedClearance >= 0.0)
                    && (!prevClrAtPrevY.overlapsFootprint || prevClrAtPrevY.signedClearance >= 0.0)
                if (!prevClrAtNextY.overlapsFootprint || prevClrAtNextY.signedClearance >= 0.0) || usePrevY {
                    let safeBaseY = usePrevY ? prevWorldY : nextWorldY
                    var lo: Float = 0.0
                    var hi: Float = 1.0
                    for _ in 0..<6 {
                        let mid = 0.5 * (lo + hi)
                        let testXZ = SkyIslandsField.wrapXZ(prevXZ + stepDeltaXZ * mid)
                        let testClr = island.evaluateAircraftClearance(
                            worldPosition: SIMD3<Float>(testXZ.x, safeBaseY, testXZ.y),
                            wingRadius: hardWingMargin
                        )
                        if !testClr.overlapsFootprint || testClr.signedClearance >= 0.02 {
                            lo = mid
                        } else {
                            hi = mid
                        }
                    }
                    var safeXZ = SkyIslandsField.wrapXZ(prevXZ + stepDeltaXZ * lo)
                    // Glide smoothly along the curved rim tangent so forward flight never stalls while cresting!
                    let sRel = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: safeXZ)
                    let sRim = island.wingRimClearance(relXZ: sRel, wingRadius: hardWingMargin)
                    let tangA = SIMD2<Float>(-sRim.outwardDir.y, sRim.outwardDir.x)
                    let tang = (simd_dot(tangA, curFwd2) >= 0.0) ? tangA : -tangA
                    let remSlide = max(0.0, simd_length(stepDeltaXZ) * (1.0 - lo))
                    if remSlide > 0.02 {
                        let slideCand = SkyIslandsField.wrapXZ(safeXZ + tang * remSlide + sRim.outwardDir * 0.08)
                        let slideClr = island.evaluateAircraftClearance(
                            worldPosition: SIMD3<Float>(slideCand.x, safeBaseY, slideCand.y),
                            wingRadius: hardWingMargin
                        )
                        if !slideClr.overlapsFootprint || slideClr.signedClearance >= 0.02 {
                            safeXZ = slideCand
                        }
                    }
                    // Add bounded smooth vertical assist (`<= 0.9 m`) toward cresting/clearing the rim
                    var safeY = safeBaseY
                    if upDist <= downDist && canPushUp {
                        let lift = min(0.90, max(0.0, aboveTargetY - safeBaseY))
                        let liftY = min(maxAllowedY, safeBaseY + lift)
                        let liftClr = island.evaluateAircraftClearance(
                            worldPosition: SIMD3<Float>(safeXZ.x, liftY, safeXZ.y),
                            wingRadius: hardWingMargin
                        )
                        if !liftClr.overlapsFootprint || liftClr.signedClearance >= 0.0 {
                            safeY = liftY
                            verticalVelocity = max(verticalVelocity, min(14.0, lift / max(0.01, clampedDt)))
                        }
                    } else if canPushDown {
                        let drop = min(0.90, max(0.0, safeBaseY - belowTargetY))
                        let dropY = max(minAllowedY, safeBaseY - drop)
                        let dropClr = island.evaluateAircraftClearance(
                            worldPosition: SIMD3<Float>(safeXZ.x, dropY, safeXZ.y),
                            wingRadius: hardWingMargin
                        )
                        if !dropClr.overlapsFootprint || dropClr.signedClearance >= 0.0 {
                            safeY = dropY
                            verticalVelocity = min(verticalVelocity, -min(14.0, drop / max(0.01, clampedDt)))
                        }
                    }
                    nextXZ = safeXZ
                    nextWorldY = safeY
                    shearPeak = max(shearPeak, 0.85)
                    shearSigned = pushSign * 0.85
                    continue
                }

                // 4. Ultimate non-penetration safety fallback (only if starting state was already inside solid envelope)
                if upDist <= downDist && canPushUp {
                    nextWorldY = max(nextWorldY, aboveTargetY)
                    verticalVelocity = max(0.0, verticalVelocity)
                    shearPeak = max(shearPeak, 0.45)
                } else if canPushDown {
                    nextWorldY = min(nextWorldY, belowTargetY)
                    verticalVelocity = min(0.0, verticalVelocity)
                    shearPeak = max(shearPeak, 0.45)
                } else {
                    var candXZ = nextXZ
                    for _ in 0..<4 {
                        let cRel = SkyIslandsField.wrapDeltaXZ(from: islXZ, to: candXZ)
                        let cRim = island.wingRimClearance(relXZ: cRel, wingRadius: hardWingMargin)
                        let need = max(0.0, -cRim.minGap + 0.15)
                        if need <= 1e-3 { break }
                        candXZ = SkyIslandsField.wrapXZ(candXZ + cRim.outwardDir * need)
                    }
                    nextXZ = candXZ
                    shearPeak = 1.0
                    shearSigned = pushSign
                }
            }
        }

        func resolveSmallIslandShearPass(pass: Int) {
            let curFwd3 = Self.forwardVector(forHeading: headingRadians)
            let curRight3 = Self.rightVector(forHeading: headingRadians)
            let curFwd2 = SIMD2<Float>(curFwd3.x, curFwd3.z)
            let curRight2 = SIMD2<Float>(curRight3.x, curRight3.z)

            for island in field.islands where island.sizeTier == .small {
                let localY = nextWorldY - island.worldPosition.y
                let hardHullR = island.maxHullRadius(inLocalYRange: localY - 1.8, localY + 5.8)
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

                    let headOn = -simd_dot(curFwd2, outDir)
                    if headOn > 0.02 && effectiveSpeed > 0.5 {
                        let tangentTurnRate = pushSign * (0.48 + 0.55 * headOn) * smoothT
                        headingRadians = Self.normalizeAngle(headingRadians + tangentTurnRate * clampedDt)
                    }
                }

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

        resolveTerrainIslandSoftPass()
        resolveSmallIslandShearPass(pass: 0)
        resolveTerrainIslandHardPass()
        resolveSmallIslandShearPass(pass: 1)
        resolveTerrainIslandHardPass()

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

        // 6. Smooth aerodynamic pitch & shear telemetry (subtle zero-mean convective air-ripple during hard efforts)
        let airEnergy = max(0.0, (convectiveEnergy - 0.25) / 0.75) * min(1.0, effectiveSpeed / 4.0)
        let convectivePitchRipple: Float = airEnergy > 0.001
            ? (sin(worldTime * 2.7 + Float(flightDistanceMeters) * 0.030) * 0.65
                + cos(worldTime * 4.3 - Float(flightDistanceMeters) * 0.021) * 0.35) * 0.012 * airEnergy
            : 0.0
        let targetPitch = max(-0.34, min(0.36, verticalVelocity * 0.030 + convectivePitchRipple))
        pitchAngle += (targetPitch - pitchAngle) * (1.0 - exp(-clampedDt * 5.5))

        let shearBlend = 1.0 - exp(-clampedDt * (shearPeak > shearIntensity ? 10.0 : 4.5))
        shearIntensity += (shearPeak - shearIntensity) * shearBlend
        shearDirection += (shearSigned - shearDirection) * shearBlend
    }
}

@inline(__always)
private func clampFloat(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
    max(lo, min(hi, x))
}

@inline(__always)
private func skySmoothMax(_ a: Float, _ b: Float, _ k: Float) -> Float {
    let safeK = max(1e-4, k)
    let h = max(0.0, min(1.0, 0.5 + 0.5 * (b - a) / safeK))
    return a + (b - a) * h + safeK * h * (1.0 - h)
}

@inline(__always)
private func skyTerrainHash(_ ix: Int32, _ iz: Int32, _ seed: UInt32) -> Float {
    var h = UInt32(bitPattern: ix) &* 374_761_393
        &+ UInt32(bitPattern: iz) &* 668_265_263
        &+ seed &* 1_442_695_041
    h = (h ^ (h >> 13)) &* 1_274_126_177
    h ^= (h >> 16)
    return Float(h >> 8) * (1.0 / 16_777_216.0)
}

@inline(__always)
private func skyTerrainNoise2D(_ x: Float, _ z: Float, seed: UInt32) -> Float {
    let fx = floor(x)
    let fz = floor(z)
    let ix = Int32(fx)
    let iz = Int32(fz)
    let tx = x - fx
    let tz = z - fz
    let ux = tx * tx * (3.0 - 2.0 * tx)
    let uz = tz * tz * (3.0 - 2.0 * tz)
    let n00 = skyTerrainHash(ix, iz, seed)
    let n10 = skyTerrainHash(ix &+ 1, iz, seed)
    let n01 = skyTerrainHash(ix, iz &+ 1, seed)
    let n11 = skyTerrainHash(ix &+ 1, iz &+ 1, seed)
    let nx0 = n00 + (n10 - n00) * ux
    let nx1 = n01 + (n11 - n01) * ux
    return nx0 + (nx1 - nx0) * uz
}

@inline(__always)
private func skyFbm2D(_ x: Float, _ z: Float, seed: UInt32) -> Float {
    let n0 = skyTerrainNoise2D(x, z, seed: seed)
    let x1 = x * 1.62 - z * 1.22 + 3.1
    let z1 = x * 1.22 + z * 1.62 - 1.7
    let n1 = skyTerrainNoise2D(x1, z1, seed: seed &+ 1013)
    let x2 = x1 * 1.62 - z1 * 1.22 - 4.3
    let z2 = x1 * 1.22 + z1 * 1.62 + 2.9
    let n2 = skyTerrainNoise2D(x2, z2, seed: seed &+ 2027)
    return n0 * 0.56 + n1 * 0.30 + n2 * 0.14
}

@inline(__always)
private func skyRidgedFbm2D(_ x: Float, _ z: Float, seed: UInt32) -> Float {
    var sum: Float = 0.0
    var amp: Float = 0.56
    var weight: Float = 1.0
    var px = x
    var pz = z
    for oct in 0..<3 {
        let n = skyTerrainNoise2D(px, pz, seed: seed &+ UInt32(oct) &* 1301)
        var r = 1.0 - abs(n * 2.0 - 1.0)
        r = r * r * weight
        weight = max(0.25, min(1.0, r * 1.45))
        sum += r * amp
        let rx = px * 1.62 - pz * 1.22 + 2.3
        let rz = px * 1.22 + pz * 1.62 - 1.9
        px = rx
        pz = rz
        amp *= 0.48
    }
    return min(1.0, sum * 1.12)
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
