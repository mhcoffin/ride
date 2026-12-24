import Foundation
import simd

/// Distinct geomorphological & aesthetic archetype for a floating Sky Island.
public enum SkyIslandArchetype: Int, Codable, Sendable, Equatable, CaseIterable {
    /// Evolved classic snow-capped Alpine peaks, carved valley pass & glacial tarn.
    case alpineHighland = 0
    /// Wild, untamed shaggy grove / meadow clump with thick overhanging moss skirt & rocky spine.
    case shaggyGrove = 1
    /// Dramatic vertical stratified karst rock pinnacles, narrow saddles & slender stalactite roots.
    case karstSpires = 2
    /// Multi-tiered rocky amphitheater terraces with multiple cascading waterfalls & lush cliff ledges.
    case terracedCascades = 3
    /// Architectural (~5% + opening hero): weathered cliff-edge domes, crumbling sanctuary towers, broken arches & hanging vines.
    case ruinSanctuary = 4
    /// Architectural (~5%): dense baroque/gothic spire citadel crowning sheer stratified cliffs with multi-tiered waterfalls.
    case baroqueCitadel = 5

    /// True for islands featuring procedural weathered architecture (ruins, domes, towers, citadels).
    public var isArchitectural: Bool {
        self == .ruinSanctuary || self == .baroqueCitadel
    }

    /// True when the island's upper summits carry high-altitude Alpine snowfields.
    public var hasAlpineSnow: Bool {
        self == .alpineHighland
    }

    /// True when the island drapes long hanging roots & creeping vine curtains beneath its cliff rim.
    public var hasHangingVines: Bool {
        switch self {
        case .ruinSanctuary, .shaggyGrove, .terracedCascades, .baroqueCitadel:
            return true
        case .karstSpires, .alpineHighland:
            return false
        }
    }
}

/// Per-island painterly rock, moss & foliage color palette (encoded in vertex `extra.w` for `World.metal`).
public enum SkyIslandPalette: Int, Codable, Sendable, Equatable, CaseIterable {
    /// Deep pine/heather highland slopes, cool granite & crisp summit snow.
    case alpineSlate = 0
    /// Moody dark jungle-emerald foliage & pale weathered karst limestone cliffs.
    case overgrownEmerald = 1
    /// Deep forest green with golden-autumn foliage patches & warm weathered ochre/travertine stone.
    case baroqueOchre = 2
    /// Wild shaggy olive-sage grass, dark mossy humus skirt & pale weathered earth/rock path.
    case wildShaggyMeadow = 3
    /// Pale chalky stratified limestone crags & muted celadon moss shelves.
    case mistyKarst = 4
    /// Dark charcoal-indigo volcanic basalt spires with iron-ochre strata & emerald-gold moss cushions.
    case obsidianBasalt = 5

    /// Encoded `extra.w` value for top terrain vertices (strictly `< 0.5`).
    public var topExtraW: Float {
        Float(rawValue) * 0.08
    }

    /// Encoded `extra.w` value for cliff & underside vertices (strictly `>= 0.5`).
    public var cliffExtraW: Float {
        1.0 + Float(rawValue) * 0.08
    }
}

/// Kind of procedural baroque architectural or sculptural rock landmark mounted on an island.
public enum SkyStructureKind: Int, Codable, Sendable, Equatable {
    /// Dense multi-spire gothic/baroque citadel keep & stepped bastion terrace.
    case citadelKeep = 0
    /// Clustered slender cathedral spires & buttressed belfry towers.
    case spireCluster = 1
    /// Weathered ribbed stone sanctuary dome perched near a cliff shoulder or summit.
    case ribbedDome = 2
    /// Crumbling tall cliff-edge watchtower / ruined bastion.
    case cliffTower = 3
    /// Broken stone aqueduct / ruined monumental archway framing a ridge or shoulder.
    case ruinedArch = 4
    /// Stepped weathered stone temple plinth & crumbling colonnade pillars.
    case terracedPlinth = 5
    /// Natural sculptural stratified karst rock pinnacle / cantilevered crag needle.
    case karstPinnacle = 6
    /// Small weathered monolith, shrine spire, or ruined stone bell-tower for satellite islets.
    case brokenObelisk = 7

    /// True when rendered with the weathered masonry shader (`matID == 2, extra.z >= 0`),
    /// false for natural stratified rock crags (`matID == 2, extra.z == -1.0`).
    public var isMasonry: Bool {
        self != .karstPinnacle
    }
}

/// Analytical 3D bounding cylinder & blueprint descriptor for a procedural structure or crag pinnacle on a `SkyIsland`.
/// Shared 1:1 between terrain clearance (`localSolidTopY`), flora exclusion, and `SkyIslandBaroqueBuilder`.
public struct SkyIslandStructureBound: Sendable, Equatable {
    public let kind: SkyStructureKind
    /// Island-local horizontal center `(localX, localZ)`.
    public let centerXZ: SIMD2<Float>
    /// Island-local terrain Y where the structure's foundation emerges.
    public let baseLocalY: Float
    /// Island-local Y of the structure's bottom foundation skirt (embedded below the lowest perimeter terrain point,
    /// yet strictly above the underside rock hull across the entire footprint).
    public let foundationLocalY: Float
    /// Outer conservative horizontal footprint radius enclosing all buttresses, parapets & roofs (meters).
    public let radius: Float
    /// Vertical height from `baseLocalY` to the highest finial/tip (meters).
    public let height: Float
    /// Orientation angle in radians around +Y.
    public let yaw: Float
    /// Deterministic sub-detail seed.
    public let seed: UInt32

    public init(
        kind: SkyStructureKind,
        centerXZ: SIMD2<Float>,
        baseLocalY: Float,
        foundationLocalY: Float,
        radius: Float,
        height: Float,
        yaw: Float,
        seed: UInt32
    ) {
        self.kind = kind
        self.centerXZ = centerXZ
        self.baseLocalY = baseLocalY
        self.foundationLocalY = foundationLocalY
        self.radius = radius
        self.height = height
        self.yaw = yaw
        self.seed = seed
    }

    /// Maximum island-local Y of this structure (strictly bounded inside `SkyIsland.canopyHeight` and `localSolidTopY`).
    public var topLocalY: Float {
        baseLocalY + height
    }
}

/// Additional rim or upper-terrace waterfall spillway on baroque, ruined, or multi-tiered islands.
public struct SkySecondaryWaterfall: Sendable, Equatable {
    /// Local azimuth angle (radians) pointing outward in the plunge direction.
    public let angle: Float
    /// Island-local spillway lip horizontal origin `(localX, localZ)`.
    public let lipXZ: SIMD2<Float>
    /// Island-local terrain elevation at the spillway lip.
    public let lipLocalY: Float
    /// Horizontal width of the cascading water curtain (meters).
    public let width: Float
    /// Vertical plunge length (meters).
    public let drop: Float

    public init(
        angle: Float,
        lipXZ: SIMD2<Float>,
        lipLocalY: Float,
        width: Float,
        drop: Float
    ) {
        self.angle = angle
        self.lipXZ = lipXZ
        self.lipLocalY = lipLocalY
        self.width = width
        self.drop = drop
    }
}

/// Deterministic archetype, palette, terrain-modifier & landmark placement planner for Sky Islands.
enum SkyIslandArchetypePlanner {
    /// Selects a varied archetype & matching painterly palette for an island while maintaining ~10% architectural
    /// islands across the archipelago and giving the opening vista a memorable ruined sanctuary.
    static func selectArchetypeAndPalette(
        tier: SkyIslandTier,
        seed: UInt64,
        overrideArchetype: SkyIslandArchetype? = nil,
        overridePalette: SkyIslandPalette? = nil
    ) -> (archetype: SkyIslandArchetype, palette: SkyIslandPalette) {
        let uArch = Float((seed >> 6) & 0xFFFF) / 65535.0
        let uPal = Float((seed >> 22) & 0xFFFF) / 65535.0

        let archetype: SkyIslandArchetype
        if let forced = overrideArchetype {
            archetype = forced
        } else {
            // Target ~10% architectural islands overall (split evenly between `.ruinSanctuary` and `.baroqueCitadel`)
            // and rich variety across the 90% natural baroque / wild / karst / terraced / alpine islands!
            switch tier {
            case .small:
                if uArch < 0.052 {
                    archetype = .ruinSanctuary
                } else if uArch < 0.098 {
                    archetype = .baroqueCitadel
                } else if uArch < 0.44 {
                    archetype = .shaggyGrove
                } else if uArch < 0.74 {
                    archetype = .karstSpires
                } else if uArch < 0.90 {
                    archetype = .terracedCascades
                } else {
                    archetype = .alpineHighland
                }
            case .medium:
                if uArch < 0.058 {
                    archetype = .ruinSanctuary
                } else if uArch < 0.112 {
                    archetype = .baroqueCitadel
                } else if uArch < 0.34 {
                    archetype = .shaggyGrove
                } else if uArch < 0.58 {
                    archetype = .karstSpires
                } else if uArch < 0.80 {
                    archetype = .terracedCascades
                } else {
                    archetype = .alpineHighland
                }
            case .mega:
                if uArch < 0.055 {
                    archetype = .ruinSanctuary
                } else if uArch < 0.115 {
                    archetype = .baroqueCitadel
                } else if uArch < 0.36 {
                    archetype = .terracedCascades
                } else if uArch < 0.58 {
                    archetype = .karstSpires
                } else if uArch < 0.76 {
                    archetype = .shaggyGrove
                } else {
                    archetype = .alpineHighland
                }
            }
        }

        let palette: SkyIslandPalette
        if let forcedPal = overridePalette {
            palette = forcedPal
        } else {
            palette = defaultPalette(for: archetype, u: uPal)
        }
        return (archetype, palette)
    }

    /// Selects a cohesive yet varied painterly palette tailored to each archetype.
    static func defaultPalette(for archetype: SkyIslandArchetype, u: Float) -> SkyIslandPalette {
        switch archetype {
        case .alpineHighland:
            return u < 0.72 ? .alpineSlate : .obsidianBasalt
        case .shaggyGrove:
            if u < 0.52 { return .wildShaggyMeadow }
            if u < 0.82 { return .overgrownEmerald }
            return .baroqueOchre
        case .karstSpires:
            if u < 0.48 { return .mistyKarst }
            if u < 0.78 { return .obsidianBasalt }
            return .baroqueOchre
        case .terracedCascades:
            if u < 0.44 { return .baroqueOchre }
            if u < 0.76 { return .overgrownEmerald }
            return .mistyKarst
        case .ruinSanctuary:
            if u < 0.58 { return .overgrownEmerald }
            if u < 0.84 { return .mistyKarst }
            return .baroqueOchre
        case .baroqueCitadel:
            if u < 0.62 { return .baroqueOchre }
            if u < 0.86 { return .mistyKarst }
            return .obsidianBasalt
        }
    }

    /// Smooth baroque geological terracing transform: carves dramatic horizontal rock strata shelves & steep riser
    /// cliffs into mountain slopes while staying C1-smooth (zero sharp step discontinuities!).
    @inline(__always)
    static func applyBaroqueTerracing(
        height: Float,
        stepHeight: Float,
        strength: Float,
        noiseShift: Float
    ) -> Float {
        guard strength > 0.001, height > 2.0, stepHeight > 1.0 else { return height }
        let phase = (height + noiseShift) / stepHeight
        let frac = phase - floor(phase)
        // Smooth shelf-and-riser profile (single smoothstep keeps terrace slopes visually dramatic yet C1-smooth for wind-stream continuity!)
        let smoothRiser = frac * frac * (3.0 - 2.0 * frac)
        let terraced = (floor(phase) + smoothRiser) * stepHeight - noiseShift
        let blend = max(0.0, min(1.0, strength)) * min(1.0, max(0.0, (height - 2.0) / (stepHeight * 0.75)))
        return height + (terraced - height) * blend
    }

    /// Computes conservative analytical landmark structures (citadels, ruined domes, cliff towers, arches, or karst spires)
    /// anchored to the island's terrain and strictly kept clear of the central valley pass, pond/tarn, and outer cliff rim!
    static func planStructures(
        archetype: SkyIslandArchetype,
        tier: SkyIslandTier,
        topRadius: Float,
        peakRelief: Float,
        waterfallAngle: Float,
        valleyHalfWidth: Float,
        peakCenters: [SIMD2<Float>],
        seed: UInt64,
        sampleGroundY: (Float, Float) -> (y: Float, waterDepth: Float, normalY: Float),
        sampleUndersideY: (Float, Float) -> Float,
        rimRadiusAtAngle: (Float) -> Float,
        valleyCenterAtAlong: (Float) -> SIMD2<Float>
    ) -> [SkyIslandStructureBound] {
        var result: [SkyIslandStructureBound] = []
        let dir = SIMD2<Float>(cos(waterfallAngle), sin(waterfallAngle))
        let perp = SIMD2<Float>(-dir.y, dir.x)
        let baseSeed = UInt32(truncatingIfNeeded: seed ^ (seed >> 32))

        func hashUnit(_ salt: UInt32) -> Float {
            var x = baseSeed &+ salt &* 0x9E37_79B9
            x ^= x >> 16
            x &*= 0x85EB_CA6B
            x ^= x >> 13
            x &*= 0xC2B2_AE35
            x ^= x >> 16
            return Float(x & 0xFFFF) / 65535.0
        }

        // Strict placement validator: inside rim envelope, dry, clear of open valley pass centerline,
        // fully grounded across all 12 perimeter probes without poking out the underside belly, and within 192 m ceiling!
        let maxCeilingY: Float = (tier == .mega) ? 192.0 : ((tier == .medium) ? min(105.0, peakRelief + 36.0) : min(34.0, peakRelief + 20.0))

        @discardableResult
        func tryAdd(
            kind: SkyStructureKind,
            xz: SIMD2<Float>,
            radius: Float,
            desiredHeight: Float,
            yaw: Float,
            salt: UInt32,
            allowValleyEdge: Bool = false
        ) -> Bool {
            let rDist = simd_length(xz)
            let ang = atan2(xz.y, xz.x)
            let rimR = rimRadiusAtAngle(ang)
            let margin: Float = (tier == .small) ? 2.5 : max(8.0, radius * 0.25 + 6.0)
            guard rDist + radius < rimR - margin else { return false }

            if tier != .small {
                let along = simd_dot(xz, dir)
                let vCenter = valleyCenterAtAlong(along)
                let distVal = abs(simd_dot(xz - vCenter, perp))
                let minValClear = valleyHalfWidth * (allowValleyEdge ? 0.68 : 0.90) + radius
                guard distVal >= minValClear else { return false }
            }

            // Sample center + 4 mid-ring + 12 outer-perimeter probes (0.98 * radius) so NO foundation corner
            // can ever float above downhill terrain OR poke out through the underside rock belly!
            let cSamp = sampleGroundY(xz.x, xz.y)
            guard cSamp.waterDepth < 0.02 else { return false }
            var minGround = cSamp.y
            var maxGround = cSamp.y
            var maxBellyY = sampleUndersideY(xz.x, xz.y)
            for k in 0..<4 {
                let pa = Float(k) * (.pi * 0.5) + 0.39
                let px = xz.x + cos(pa) * radius * 0.55
                let pz = xz.y + sin(pa) * radius * 0.55
                let ps = sampleGroundY(px, pz)
                if ps.waterDepth > 0.03 { return false }
                minGround = min(minGround, ps.y)
                maxGround = max(maxGround, ps.y)
                maxBellyY = max(maxBellyY, sampleUndersideY(px, pz))
            }
            for k in 0..<12 {
                let pa = Float(k) / 12.0 * (.pi * 2.0)
                let px = xz.x + cos(pa) * radius * 0.98
                let pz = xz.y + sin(pa) * radius * 0.98
                let ps = sampleGroundY(px, pz)
                if ps.waterDepth > 0.04 { return false }
                minGround = min(minGround, ps.y)
                maxGround = max(maxGround, ps.y)
                maxBellyY = max(maxBellyY, sampleUndersideY(px, pz))
            }

            // Reject extreme sheer dropoffs where the foundation skirt would look awkwardly tall or pierce the belly!
            let maxSlopeSpan: Float = (tier == .small) ? max(5.5, radius * 0.95) : max(28.0, radius * 1.65)
            guard (maxGround - minGround) < maxSlopeSpan else { return false }
            let embedDepth: Float = (tier == .small) ? 2.6 : 4.5
            let foundationY = minGround - embedDepth
            guard foundationY >= maxBellyY + 2.2 else { return false }

            // Avoid overlapping existing structures
            for existing in result {
                let minSep = (existing.radius + radius) * 0.88
                if simd_length_squared(existing.centerXZ - xz) < minSep * minSep { return false }
            }

            let baseY = cSamp.y
            let clampedH = min(desiredHeight, max(0.0, maxCeilingY - baseY))
            guard clampedH >= (tier == .small ? 5.0 : 12.0) else { return false }

            result.append(SkyIslandStructureBound(
                kind: kind,
                centerXZ: xz,
                baseLocalY: baseY,
                foundationLocalY: foundationY,
                radius: radius,
                height: clampedH,
                yaw: yaw,
                seed: baseSeed ^ (salt &* 0x45D9_F3B)
            ))
            return true
        }

        /// Attempts `tryAdd` at `xz`, shrinking footprint radius gracefully if the full width overhangs a steep slope.
        @discardableResult
        func tryAddAdaptive(
            kind: SkyStructureKind,
            xz: SIMD2<Float>,
            radius: Float,
            desiredHeight: Float,
            yaw: Float,
            salt: UInt32,
            allowValleyEdge: Bool = false
        ) -> Bool {
            for scale: Float in [1.0, 0.82, 0.66, 0.54] {
                if tryAdd(kind: kind, xz: xz, radius: radius * scale, desiredHeight: desiredHeight, yaw: yaw, salt: salt, allowValleyEdge: allowValleyEdge) {
                    return true
                }
            }
            return false
        }

        /// Multi-angle dry-ring placement sweep for small architectural islets so they reliably land outside the central pond!
        func placeSmallArchitecturalLandmark(kind: SkyStructureKind, baseSalt: UInt32) {
            let baseAng = waterfallAngle + .pi
            for attempt in 0..<18 {
                let ringIdx = attempt / 6
                let sectorIdx = attempt % 6
                let angOff = (Float(sectorIdx) / 6.0) * .pi * 2.0 + Float(ringIdx) * 0.35 + (hashUnit(baseSalt &+ UInt32(attempt)) - 0.5) * 0.25
                let ang = baseAng + angOff
                let frac: Float = (ringIdx == 0) ? 0.44 : (ringIdx == 1 ? 0.54 : 0.36)
                let radScale: Float = (ringIdx == 0) ? 0.19 : (ringIdx == 1 ? 0.15 : 0.13)
                let r = max(4.2, min(11.5, topRadius * radScale))
                let h = max(9.5, min(20.0, topRadius * 0.34))
                let pt = SIMD2<Float>(cos(ang) * topRadius * frac, sin(ang) * topRadius * frac)
                if tryAdd(kind: kind, xz: pt, radius: r, desiredHeight: h, yaw: ang + 0.4, salt: baseSalt &+ UInt32(attempt * 7)) {
                    return
                }
            }
        }

        /// Fallback shoulder sweep ensuring medium/mega architectural islands never end up empty on unusual terrain seeds.
        func ensureMediumOrMegaArchitecturalFallback(primaryKind: SkyStructureKind, baseSalt: UInt32) {
            guard result.isEmpty else { return }
            let r: Float = (tier == .mega) ? 28.0 : 14.0
            let h: Float = (tier == .mega) ? 38.0 : 22.0
            for attempt in 0..<16 {
                let side: Float = (attempt % 2 == 0) ? 1.0 : -1.0
                let alongFrac: Float = -0.35 + Float(attempt / 2) * 0.14
                let acrossFrac: Float = 0.40 + 0.14 * hashUnit(baseSalt &+ UInt32(attempt))
                let pt = dir * (topRadius * alongFrac) + perp * (side * topRadius * acrossFrac)
                if tryAddAdaptive(kind: primaryKind, xz: pt, radius: r, desiredHeight: h, yaw: waterfallAngle + side * 0.4, salt: baseSalt &+ UInt32(attempt * 13), allowValleyEdge: true) {
                    return
                }
            }
        }

        switch archetype {
        case .baroqueCitadel:
            if tier == .small {
                placeSmallArchitecturalLandmark(kind: .brokenObelisk, baseSalt: 11)
            } else {
                // Monumental Baroque Acropolis (Image 1!): soaring gothic cathedral keep + secondary spire citadel
                // spanning BOTH peaks + stepped bastion towers & broken aqueducts stepping down the cliff shoulders!
                if let p0 = peakCenters.first {
                    let keepR: Float = (tier == .mega) ? min(68.0, topRadius * 0.155) : min(32.0, topRadius * 0.18)
                    let keepH: Float = (tier == .mega) ? 56.0 : 32.0
                    tryAddAdaptive(kind: .citadelKeep, xz: p0 * 0.92, radius: keepR, desiredHeight: keepH, yaw: waterfallAngle + 0.3, salt: 101)
                }
                if peakCenters.count >= 2 {
                    let p1 = peakCenters[1]
                    let spR: Float = (tier == .mega) ? min(54.0, topRadius * 0.128) : min(25.0, topRadius * 0.15)
                    let spH: Float = (tier == .mega) ? 48.0 : 27.0
                    tryAddAdaptive(kind: .spireCluster, xz: p1 * 0.94, radius: spR, desiredHeight: spH, yaw: waterfallAngle - 0.5, salt: 102)
                }
                // Prominent front-facing cliff-shoulder citadel bastions & monumental aqueduct arches!
                let bastionSides: [Float] = [1.0, -1.0]
                for (i, side) in bastionSides.enumerated() {
                    let along = topRadius * (0.48 + 0.12 * hashUnit(UInt32(20 + i)))
                    let across = side * topRadius * (0.34 + 0.08 * hashUnit(UInt32(30 + i)))
                    let pt = dir * along + perp * across
                    let r: Float = (tier == .mega) ? 30.0 : 15.0
                    let h: Float = (tier == .mega) ? 40.0 : 22.0
                    tryAddAdaptive(kind: i == 0 ? .spireCluster : .ruinedArch, xz: pt, radius: r, desiredHeight: h, yaw: waterfallAngle + side * 0.35, salt: UInt32(110 + i), allowValleyEdge: true)
                }
                if tier == .mega && peakCenters.count >= 3 {
                    tryAddAdaptive(kind: .terracedPlinth, xz: peakCenters[2] * 0.92, radius: 36.0, desiredHeight: 32.0, yaw: waterfallAngle + 1.1, salt: 103)
                }
                ensureMediumOrMegaArchitecturalFallback(primaryKind: .spireCluster, baseSalt: 150)
            }

        case .ruinSanctuary:
            if tier == .small {
                let kind: SkyStructureKind = hashUnit(5) < 0.55 ? .ribbedDome : .brokenObelisk
                placeSmallArchitecturalLandmark(kind: kind, baseSalt: 201)
            } else {
                // Monumental cliff-edge ribbed stone sanctuary domes (Image 3!) crowning the main peaks & front promontories!
                if let p0 = peakCenters.first {
                    let domeR: Float = (tier == .mega) ? min(52.0, topRadius * 0.12) : min(26.0, topRadius * 0.15)
                    let domeH: Float = (tier == .mega) ? 52.0 : 30.0
                    tryAddAdaptive(kind: .ribbedDome, xz: p0 * 0.94, radius: domeR, desiredHeight: domeH, yaw: waterfallAngle + 0.2, salt: 211)
                }
                if peakCenters.count >= 2 {
                    let p1 = peakCenters[1]
                    let plR: Float = (tier == .mega) ? min(46.0, topRadius * 0.11) : min(23.0, topRadius * 0.14)
                    let plH: Float = (tier == .mega) ? 42.0 : 24.0
                    tryAddAdaptive(kind: .terracedPlinth, xz: p1 * 0.94, radius: plR, desiredHeight: plH, yaw: waterfallAngle - 0.6, salt: 212)
                }
                // Heroic FRONT-FACING cliff-edge sanctuary dome, crumbling watchtower & broken aqueduct archways
                // framing BOTH sides of the primary waterfall right at the front cliff brow (unmistakable from spawn!)
                let frontRight = dir * (topRadius * 0.64) + perp * (topRadius * 0.36)
                let frontLeft = dir * (topRadius * 0.62) - perp * (topRadius * 0.36)
                let midRight = dir * (topRadius * 0.28) + perp * (topRadius * 0.54)
                let midLeft = dir * (topRadius * 0.22) - perp * (topRadius * 0.54)
                let towerR: Float = (tier == .mega) ? 28.0 : 14.5
                let towerH: Float = (tier == .mega) ? 46.0 : 25.0
                tryAddAdaptive(kind: .ribbedDome, xz: frontRight, radius: towerR * 1.10, desiredHeight: towerH * 1.12, yaw: waterfallAngle + 0.3, salt: 213, allowValleyEdge: true)
                tryAddAdaptive(kind: .cliffTower, xz: frontLeft, radius: towerR, desiredHeight: towerH * 1.05, yaw: waterfallAngle - 0.3, salt: 214, allowValleyEdge: true)
                if tier == .mega {
                    tryAddAdaptive(kind: .ruinedArch, xz: midLeft, radius: 32.0, desiredHeight: 38.0, yaw: waterfallAngle + 0.12, salt: 215, allowValleyEdge: true)
                    tryAddAdaptive(kind: .cliffTower, xz: midRight, radius: 24.0, desiredHeight: 38.0, yaw: waterfallAngle + 1.2, salt: 216, allowValleyEdge: true)
                }
                ensureMediumOrMegaArchitecturalFallback(primaryKind: .ribbedDome, baseSalt: 250)
            }

        case .karstSpires:
            // Sculptural natural stratified karst needles & crag fins (non-architectural vertical drama!)
            let count = (tier == .mega) ? 4 : ((tier == .medium) ? 3 : 2)
            for i in 0..<count {
                let uA = hashUnit(UInt32(300 + i * 3))
                let uR = hashUnit(UInt32(301 + i * 3))
                let uH = hashUnit(UInt32(302 + i * 3))
                let pt: SIMD2<Float>
                if i < peakCenters.count && tier != .small {
                    pt = peakCenters[i] * (0.88 + 0.12 * uR)
                } else {
                    let ang = waterfallAngle + .pi + Float(i) * 2.15 + uA * 0.9
                    let frac: Float = (tier == .small) ? (0.38 + 0.18 * uR) : (0.45 + 0.18 * uR)
                    pt = SIMD2<Float>(cos(ang) * topRadius * frac, sin(ang) * topRadius * frac)
                }
                let r: Float = (tier == .mega) ? (20.0 + 14.0 * uR) : ((tier == .medium) ? (12.0 + 7.0 * uR) : (4.2 + 3.0 * uR))
                let h: Float = (tier == .mega) ? (28.0 + 18.0 * uH) : ((tier == .medium) ? (18.0 + 12.0 * uH) : (8.0 + 8.0 * uH))
                tryAddAdaptive(kind: .karstPinnacle, xz: pt, radius: r, desiredHeight: h, yaw: uA * .pi * 2.0, salt: UInt32(310 + i))
            }

        case .terracedCascades:
            // Occasional natural weathered rock buttress needles crowning upper cascade tiers
            if tier != .small {
                for i in 0..<min(2, peakCenters.count) {
                    let uH = hashUnit(UInt32(400 + i))
                    let r: Float = (tier == .mega) ? 22.0 : 12.0
                    let h: Float = (tier == .mega) ? (20.0 + 12.0 * uH) : (13.0 + 6.0 * uH)
                    tryAddAdaptive(kind: .karstPinnacle, xz: peakCenters[i] * 0.92, radius: r, desiredHeight: h, yaw: waterfallAngle + Float(i) * 1.3, salt: UInt32(410 + i))
                }
            }

        case .shaggyGrove, .alpineHighland:
            break
        }

        return result
    }

    /// Plans 1–3 secondary cascading waterfalls spilling off cliff faces on baroque, ruined & terraced islands.
    static func planSecondaryWaterfalls(
        archetype: SkyIslandArchetype,
        tier: SkyIslandTier,
        topRadius: Float,
        depth: Float,
        primaryAngle: Float,
        primaryWidth: Float,
        primaryDrop: Float,
        hasPrimaryWaterfall: Bool,
        seed: UInt64,
        rimRadiusAtAngle: (Float) -> Float,
        sampleGroundY: (Float, Float) -> Float
    ) -> [SkySecondaryWaterfall] {
        guard tier != .small, hasPrimaryWaterfall else { return [] }
        let targetCount: Int
        switch archetype {
        case .baroqueCitadel:
            targetCount = (tier == .mega) ? 3 : 2
        case .terracedCascades:
            targetCount = (tier == .mega) ? 3 : 2
        case .ruinSanctuary:
            targetCount = (tier == .mega) ? 2 : 1
        case .karstSpires:
            targetCount = (tier == .mega) ? 1 : 0
        case .shaggyGrove, .alpineHighland:
            return []
        }

        var falls: [SkySecondaryWaterfall] = []
        let baseSeed = UInt32(truncatingIfNeeded: seed ^ (seed >> 24))
        // Spread secondary spillways boldly around the visible front/side flanks (away from the primary spillway notch!)
        let angleOffsets: [Float] = [0.68, -0.74, 1.55, -1.62]
        for i in 0..<min(targetCount, angleOffsets.count) {
            let jitter = (Float((baseSeed &+ UInt32(i * 97)) & 0xFF) / 255.0 - 0.5) * 0.24
            let ang = primaryAngle + angleOffsets[i] + jitter
            let rimR = rimRadiusAtAngle(ang)
            // Place secondary spillways directly on the exact emitted outer rim (`1.04 * rimR`)!
            let lipR = rimR * 1.04
            let lipXZ = SIMD2<Float>(cos(ang) * lipR, sin(ang) * lipR)
            let lipY = max(-0.5, sampleGroundY(lipXZ.x, lipXZ.y))
            let widthScale: Float = (i == 0) ? 0.68 : (i == 1 ? 0.56 : 0.46)
            let width = max(7.0, primaryWidth * widthScale)
            let drop = max(48.0, min(primaryDrop * (0.78 + 0.18 * Float(i % 2)), depth * 0.88 + lipY + 18.0))
            falls.append(SkySecondaryWaterfall(
                angle: ang,
                lipXZ: lipXZ,
                lipLocalY: lipY,
                width: width,
                drop: drop
            ))
        }
        return falls
    }
}
