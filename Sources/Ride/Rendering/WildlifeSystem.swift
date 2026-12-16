import Foundation
import simd

/// Grouping categories for wildlife & future whimsical encounters in Settings.
public enum WildlifeCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case mammals
    case birds
    case water
    case prehistoric

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mammals: return "Animals"
        case .birds: return "Birds"
        case .water: return "Water & Shore"
        case .prehistoric: return "Prehistoric"
        }
    }

    public var iconName: String {
        switch self {
        case .mammals: return "pawprint.fill"
        case .birds: return "bird.fill"
        case .water: return "water.waves"
        case .prehistoric: return "lizard.fill"
        }
    }

    public var species: [WildlifeSpecies] {
        WildlifeSpecies.allCases.filter { $0.category == self }
    }
}

/// All wildlife & prehistoric encounter species available in Ride.
public enum WildlifeSpecies: Int, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case stag = 0
    case ibex = 1
    case bear = 2
    case eagle = 3
    case roostedBird = 4
    case walkingBird = 5
    case brachiosaurus = 6
    case triceratops = 7
    case pterodactyl = 8
    case crow = 9
    case jay = 10
    case bluebird = 11
    case wren = 12
    case vulture = 13
    case heron = 14
    case ibis = 15
    case goose = 16
    case otter = 17
    case beaver = 18
    case muskrat = 19

    public var id: Int { rawValue }

    /// Stable persistence key so saved per-species densities survive future species additions.
    public var storageKey: String {
        switch self {
        case .stag: return "stag"
        case .ibex: return "ibex"
        case .bear: return "bear"
        case .eagle: return "eagle"
        case .roostedBird: return "roostedBird"
        case .walkingBird: return "walkingBird"
        case .brachiosaurus: return "brachiosaurus"
        case .triceratops: return "triceratops"
        case .pterodactyl: return "pterodactyl"
        case .crow: return "crow"
        case .jay: return "jay"
        case .bluebird: return "bluebird"
        case .wren: return "wren"
        case .vulture: return "vulture"
        case .heron: return "heron"
        case .ibis: return "ibis"
        case .goose: return "goose"
        case .otter: return "otter"
        case .beaver: return "beaver"
        case .muskrat: return "muskrat"
        }
    }

    public var displayName: String {
        switch self {
        case .stag: return "Red Deer"
        case .ibex: return "Alpine Ibex"
        case .bear: return "Brown Bear"
        case .eagle: return "Golden Eagles"
        case .roostedBird: return "Perched Ravens"
        case .walkingBird: return "Walking Grouse"
        case .brachiosaurus: return "Brachiosaurus"
        case .triceratops: return "Triceratops"
        case .pterodactyl: return "Pterodactyls"
        case .crow: return "Crow Flocks"
        case .jay: return "Mountain Jays"
        case .bluebird: return "Bluebirds"
        case .wren: return "Alpine Wrens"
        case .vulture: return "Vultures"
        case .heron: return "Herons"
        case .ibis: return "Ibis"
        case .goose: return "Geese"
        case .otter: return "River Otters"
        case .beaver: return "Beavers"
        case .muskrat: return "Muskrats"
        }
    }

    public var category: WildlifeCategory {
        switch self {
        case .stag, .ibex, .bear: return .mammals
        case .eagle, .roostedBird, .walkingBird, .crow, .jay, .bluebird, .wren, .vulture: return .birds
        case .heron, .ibis, .goose, .otter, .beaver, .muskrat: return .water
        case .brachiosaurus, .triceratops, .pterodactyl: return .prehistoric
        }
    }

    public var defaultDensity: Double { 0.60 }

    public var isPrehistoric: Bool {
        category == .prehistoric
    }

    public var isWaterWildlife: Bool {
        category == .water
    }

    public var isWader: Bool {
        self == .heron || self == .ibis
    }

    public var isSwimmer: Bool {
        self == .goose || self == .otter || self == .beaver || self == .muskrat
    }

    public var isFlying: Bool {
        self == .eagle || self == .pterodactyl || self == .vulture
    }

    /// True for dynamic flock species (corvids) that perch, flush when alarmed, and alight on a new perch.
    public var isDynamicFlock: Bool {
        self == .crow || self == .jay
    }

    /// True for ground-dwelling mammals, dinosaurs & ground birds evaluated along real 3D terrain-following paths.
    public var isDynamicGroundWalker: Bool {
        switch self {
        case .stag, .ibex, .bear, .walkingBird, .brachiosaurus, .triceratops:
            return true
        default:
            return false
        }
    }

    /// Locomotion & terrain-path constraints shared between path generation, CPU gait evaluation, and GPU vertex shaders.
    public var groundWalkSpec: WildlifeGroundWalkSpec? {
        switch self {
        case .brachiosaurus:
            return WildlifeGroundWalkSpec(
                minRoadLat: 16.5, maxLat: 94.0, minRoadClearance: 13.0,
                minTurnRadius: 11.0, turnRefRadius: 16.0,
                radiusCandidates: [20.0, 15.5, 11.5],
                straightCandidates: [36.0, 22.0, 10.0, 3.0],
                maxSlope: 0.44, maxRelH: 34.0,
                cruiseSpeed: 1.45, swingAmp: 0.86, duty: 0.74,
                wheelbase: 3.64, maxPitch: 0.24, footSink: 0.025, halfStanceX: 1.12,
                boutWalkBase: 28.0, boutWalkSpan: 14.0, boutPauseBase: 4.5, boutPauseSpan: 4.0,
                rampDuration: 2.4, companionArcSpacing: 24.0,
                legIKParams: SIMD4<Float>(4.55, -1.78, 3.72, 1.84),
                runSpeed: 2.55, runDuty: 0.58, runStrideBoost: 0.22,
                curiousDistance: 135.0, fleeDistance: 38.0, safeDistance: 66.0,
                speedFearFactor: 0.75, minFleeDuration: 4.0, fleeMaxSlope: 0.44,
                maxFleeTurnRate: 0.62, maxLookYaw: 1.05, curiousHeadPitch: -0.26,
                maxFleeWaterDepth: 3.00
            )
        case .triceratops:
            return WildlifeGroundWalkSpec(
                minRoadLat: 12.0, maxLat: 78.0, minRoadClearance: 9.5,
                minTurnRadius: 8.0, turnRefRadius: 12.0,
                radiusCandidates: [14.0, 11.0, 8.4],
                straightCandidates: [26.0, 18.0, 10.0, 4.0],
                maxSlope: 0.36, maxRelH: 26.0,
                cruiseSpeed: 1.18, swingAmp: 0.36, duty: 0.66,
                wheelbase: 2.52, maxPitch: 0.26, footSink: 0.02, halfStanceX: 0.85,
                boutWalkBase: 22.0, boutWalkSpan: 12.0, boutPauseBase: 4.0, boutPauseSpan: 3.8,
                rampDuration: 2.0, companionArcSpacing: 13.0,
                legIKParams: SIMD4<Float>(1.48, -1.22, 1.66, 1.22),
                runSpeed: 4.10, runDuty: 0.46, runStrideBoost: 0.38,
                curiousDistance: 105.0, fleeDistance: 34.0, safeDistance: 58.0,
                speedFearFactor: 0.75, minFleeDuration: 3.5, fleeMaxSlope: 0.40,
                maxFleeTurnRate: 1.60, maxLookYaw: 0.72, curiousHeadPitch: 0.12,
                maxFleeWaterDepth: 0.90
            )
        case .stag:
            return WildlifeGroundWalkSpec(
                minRoadLat: 8.5, maxLat: 58.0, minRoadClearance: 6.5,
                minTurnRadius: 6.0, turnRefRadius: 9.0,
                radiusCandidates: [12.0, 9.2, 6.5],
                straightCandidates: [26.0, 16.0, 8.0, 3.0],
                maxSlope: 0.36, maxRelH: 26.0,
                cruiseSpeed: 1.30, swingAmp: 0.28, duty: 0.64,
                wheelbase: 0.96, maxPitch: 0.30, footSink: 0.015, halfStanceX: 0.17,
                boutWalkBase: 19.0, boutWalkSpan: 11.0, boutPauseBase: 4.0, boutPauseSpan: 4.0,
                rampDuration: 1.8, companionArcSpacing: 7.5,
                legIKParams: SIMD4<Float>(1.22, -0.48, -1.22, 0.48),
                runSpeed: 6.40, runDuty: 0.38, runStrideBoost: 0.55,
                curiousDistance: 96.0, fleeDistance: 34.0, safeDistance: 62.0,
                speedFearFactor: 0.90, minFleeDuration: 3.4, fleeMaxSlope: 0.46,
                maxFleeTurnRate: 2.60, maxLookYaw: 0.95, curiousHeadPitch: 0.14,
                maxFleeWaterDepth: 1.05
            )
        case .bear:
            return WildlifeGroundWalkSpec(
                minRoadLat: 10.0, maxLat: 60.0, minRoadClearance: 7.5,
                minTurnRadius: 6.5, turnRefRadius: 9.5,
                radiusCandidates: [12.5, 9.5, 6.8],
                straightCandidates: [24.0, 16.0, 8.0, 3.0],
                maxSlope: 0.36, maxRelH: 26.0,
                cruiseSpeed: 1.12, swingAmp: 0.28, duty: 0.66,
                wheelbase: 1.14, maxPitch: 0.28, footSink: 0.018, halfStanceX: 0.30,
                boutWalkBase: 20.0, boutWalkSpan: 12.0, boutPauseBase: 4.0, boutPauseSpan: 3.5,
                rampDuration: 1.8, companionArcSpacing: 8.5,
                legIKParams: SIMD4<Float>(1.04, -0.50, 0.98, 0.58),
                runSpeed: 3.40, runDuty: 0.46, runStrideBoost: 0.38,
                curiousDistance: 85.0, fleeDistance: 11.5, safeDistance: 24.0,
                speedFearFactor: 0.15, minFleeDuration: 2.8, fleeMaxSlope: 0.44,
                maxFleeTurnRate: 1.55, maxLookYaw: 0.88, curiousHeadPitch: 0.14,
                maxFleeWaterDepth: 0.78
            )
        case .ibex:
            return WildlifeGroundWalkSpec(
                minRoadLat: 11.0, maxLat: 62.0, minRoadClearance: 8.0,
                minTurnRadius: 5.0, turnRefRadius: 7.5,
                radiusCandidates: [9.5, 7.0, 5.2],
                straightCandidates: [16.0, 10.0, 4.0],
                maxSlope: 0.50, maxRelH: 34.0,
                cruiseSpeed: 0.96, swingAmp: 0.22, duty: 0.64,
                wheelbase: 0.72, maxPitch: 0.34, footSink: 0.015, halfStanceX: 0.15,
                boutWalkBase: 15.0, boutWalkSpan: 9.0, boutPauseBase: 5.0, boutPauseSpan: 4.5,
                rampDuration: 1.6, companionArcSpacing: 5.5,
                legIKParams: SIMD4<Float>(0.84, -0.35, -0.86, 0.35),
                runSpeed: 5.50, runDuty: 0.40, runStrideBoost: 0.50,
                curiousDistance: 92.0, fleeDistance: 32.0, safeDistance: 58.0,
                speedFearFactor: 0.80, minFleeDuration: 3.2, fleeMaxSlope: 0.60,
                maxFleeTurnRate: 2.80, maxLookYaw: 0.95, curiousHeadPitch: 0.14,
                maxFleeWaterDepth: 0.48
            )
        case .walkingBird:
            return WildlifeGroundWalkSpec(
                minRoadLat: 6.6, maxLat: 34.0, minRoadClearance: 5.2,
                minTurnRadius: 2.8, turnRefRadius: 4.5,
                radiusCandidates: [5.5, 4.0, 3.0],
                straightCandidates: [10.0, 6.0, 2.5],
                maxSlope: 0.30, maxRelH: 22.0,
                cruiseSpeed: 0.66, swingAmp: 0.11, duty: 0.58,
                wheelbase: 0.30, maxPitch: 0.24, footSink: 0.008, halfStanceX: 0.08,
                boutWalkBase: 10.0, boutWalkSpan: 7.0, boutPauseBase: 2.5, boutPauseSpan: 3.0,
                rampDuration: 1.1, companionArcSpacing: 3.2,
                legIKParams: SIMD4<Float>(0.34, 0.02, 0.0, 0.0),
                runSpeed: 2.95, runDuty: 0.42, runStrideBoost: 0.45,
                curiousDistance: 54.0, fleeDistance: 21.0, safeDistance: 36.0,
                speedFearFactor: 0.60, minFleeDuration: 2.4, fleeMaxSlope: 0.38,
                maxFleeTurnRate: 3.40, maxLookYaw: 0.95, curiousHeadPitch: 0.12,
                maxFleeWaterDepth: 0.0
            )
        default:
            return nil
        }
    }

    /// Longitudinal (and optional lateral) collision zone in an animal's heading frame
    /// (`+forwardOffset` toward snout/head, `-forwardOffset` toward tail, `±lateralOffset` for wide frills/antlers).
    public struct LongitudinalTreeZone: Sendable {
        public let forwardOffset: Float
        public let lateralOffset: Float
        public let trunkPadding: Float
        public let groundPadding: Float?
        public let canopyPadding: Float?

        public init(
            forwardOffset: Float,
            lateralOffset: Float = 0.0,
            trunkPadding: Float,
            groundPadding: Float? = nil,
            canopyPadding: Float? = nil
        ) {
            self.forwardOffset = forwardOffset
            self.lateralOffset = lateralOffset
            self.trunkPadding = trunkPadding
            self.groundPadding = groundPadding
            self.canopyPadding = canopyPadding
        }

        public func worldOffset(forward fwd: SIMD2<Float>, right: SIMD2<Float>) -> SIMD2<Float> {
            fwd * forwardOffset + right * lateralOffset
        }

        public func clearanceRadius(for tree: WildlifeTreeFootprint) -> Float {
            var r = tree.trunkRadius + trunkPadding
            if let groundPadding {
                r = max(r, tree.groundRadius + groundPadding)
            }
            if let canopyPadding {
                r = max(r, tree.canopyRadius + canopyPadding)
            }
            return r
        }
    }

    /// Horizontal center-to-center clearance radius required around a tree for this species.
    /// Tall giants (`brachiosaurus`) clear upper tree crowns/boughs so necks and torsos never pass through branches;
    /// large quadrupeds (`triceratops`, `bear`, `stag`, `ibex`) and ground birds (`walkingBird`) clear conifer
    /// low woody skirts as well as broadleaf/birch trunks.
    public func treeClearanceRadius(for tree: WildlifeTreeFootprint, scale: Float) -> Float {
        let s = max(0.5, scale)
        switch self {
        case .brachiosaurus:
            return tree.canopyRadius + 1.15 * s
        case .triceratops:
            return tree.groundRadius + 0.85 * s + 0.35
        case .bear:
            return tree.groundRadius + 0.35 * s + 0.35
        case .stag:
            return tree.groundRadius + 0.25 * s + 0.30
        case .ibex:
            return tree.groundRadius + 0.22 * s + 0.28
        case .walkingBird:
            return tree.groundRadius + 0.58 * s
        default:
            return 0.0
        }
    }

    /// Additional longitudinal body/neck/head/tail clearance zones (excluding center `0.0`) so elongated
    /// large animals never sweep a head, neck, antler, rump, or tail through solid tree trunks or woody branches while moving or pivoting.
    public func longitudinalTreeZones(scale: Float) -> [LongitudinalTreeZone] {
        let s = max(0.5, scale)
        switch self {
        case .brachiosaurus:
            return [
                LongitudinalTreeZone(forwardOffset:   1.9 * s, trunkPadding: 1.85 * s, groundPadding: 1.75 * s),
                LongitudinalTreeZone(forwardOffset:   3.5 * s, trunkPadding: 1.15 * s, groundPadding: nil, canopyPadding: 0.35 * s),
                LongitudinalTreeZone(forwardOffset:   5.2 * s, trunkPadding: 1.15 * s, groundPadding: 0.35 * s),
                LongitudinalTreeZone(forwardOffset:   7.0 * s, trunkPadding: 1.15 * s, groundPadding: nil),
                LongitudinalTreeZone(forwardOffset:  -2.0 * s, trunkPadding: 1.85 * s, groundPadding: 1.60 * s),
                LongitudinalTreeZone(forwardOffset:  -4.4 * s, trunkPadding: 1.15 * s, groundPadding: 0.85 * s),
                LongitudinalTreeZone(forwardOffset:  -7.2 * s, trunkPadding: 1.25 * s, groundPadding: 0.65 * s),
                LongitudinalTreeZone(forwardOffset: -10.3 * s, trunkPadding: 1.75 * s, groundPadding: 1.00 * s)
            ]
        case .triceratops:
            return [
                LongitudinalTreeZone(forwardOffset:  2.2 * s, trunkPadding: 1.52 * s, groundPadding: 0.52 * s),
                LongitudinalTreeZone(forwardOffset:  1.84 * s, lateralOffset: -1.39 * s, trunkPadding: 0.35 * s, groundPadding: 0.35 * s),
                LongitudinalTreeZone(forwardOffset:  1.84 * s, lateralOffset:  1.39 * s, trunkPadding: 0.35 * s, groundPadding: 0.35 * s),
                LongitudinalTreeZone(forwardOffset:  3.6 * s, trunkPadding: 1.08 * s, groundPadding: 1.08 * s),
                LongitudinalTreeZone(forwardOffset: -1.55 * s, trunkPadding: 1.35 * s, groundPadding: 0.85 * s),
                LongitudinalTreeZone(forwardOffset: -2.6 * s, trunkPadding: 0.55 * s, groundPadding: 0.35 * s),
                LongitudinalTreeZone(forwardOffset: -3.8 * s, trunkPadding: 0.36 * s, groundPadding: 0.40 * s),
                LongitudinalTreeZone(forwardOffset: -5.0 * s, trunkPadding: 0.78 * s, groundPadding: 0.50 * s)
            ]
        case .bear:
            return [
                LongitudinalTreeZone(forwardOffset:  1.45 * s, trunkPadding: 0.45 * s, groundPadding: 0.30 * s),
                LongitudinalTreeZone(forwardOffset: -0.90 * s, trunkPadding: 0.45 * s, groundPadding: 0.25 * s)
            ]
        case .stag:
            return [
                LongitudinalTreeZone(forwardOffset:  1.45 * s, trunkPadding: 0.50 * s, groundPadding: 0.40 * s),
                LongitudinalTreeZone(forwardOffset:  0.90 * s, lateralOffset: -0.50 * s, trunkPadding: 0.22 * s, groundPadding: 0.50 * s),
                LongitudinalTreeZone(forwardOffset:  0.90 * s, lateralOffset:  0.50 * s, trunkPadding: 0.22 * s, groundPadding: 0.50 * s),
                LongitudinalTreeZone(forwardOffset: -0.95 * s, trunkPadding: 0.42 * s, groundPadding: 0.15 * s)
            ]
        case .ibex:
            return [
                LongitudinalTreeZone(forwardOffset:  1.10 * s, trunkPadding: 0.38 * s, groundPadding: 0.15 * s),
                LongitudinalTreeZone(forwardOffset: -0.75 * s, trunkPadding: 0.35 * s, groundPadding: 0.15 * s)
            ]
        default:
            return []
        }
    }
}

/// Species-specific locomotion, turning-radius, stride calibration, curiosity/fear & terrain-following parameters.
public struct WildlifeGroundWalkSpec: Sendable {
    public let minRoadLat: Float
    public let maxLat: Float
    public let minRoadClearance: Float
    public let minTurnRadius: Float
    public let turnRefRadius: Float
    public let radiusCandidates: [Float]
    public let straightCandidates: [Float]
    public let maxSlope: Float
    public let maxRelH: Float
    public let cruiseSpeed: Float
    public let swingAmp: Float
    public let duty: Float
    public let wheelbase: Float
    public let maxPitch: Float
    public let footSink: Float
    public let halfStanceX: Float
    public let boutWalkBase: Float
    public let boutWalkSpan: Float
    public let boutPauseBase: Float
    public let boutPauseSpan: Float
    public let rampDuration: Float
    public let companionArcSpacing: Float
    /// 2-bone analytical leg IK geometry: x = frontHipY, y = frontHipZ, z = signedRearHipY (+ forward knee, - backward hock), w = rearHipZ.
    public let legIKParams: SIMD4<Float>
    /// Running/fleeing speed (m/s), stance duty factor at full run, and fractional stride reach expansion.
    public let runSpeed: Float
    public let runDuty: Float
    public let runStrideBoost: Float
    /// Cyclist curiosity detection distance, fear/spook trigger distance, and safe post-flee distance (meters).
    public let curiousDistance: Float
    public let fleeDistance: Float
    public let safeDistance: Float
    /// Extra fear distance added per m/s of cyclist approach speed (so fast downhill riders spook skittish wildlife sooner).
    public let speedFearFactor: Float
    public let minFleeDuration: Float
    public let fleeMaxSlope: Float
    public let maxFleeTurnRate: Float
    public let maxLookYaw: Float
    public let curiousHeadPitch: Float
    /// Maximum water depth (meters at scale 1.0) this species can wade through when fleeing or returning.
    public let maxFleeWaterDepth: Float
}

/// Per-species wildlife density map (each species independently adjustable 0.0 ... 1.0).
/// Keyed by stable `WildlifeSpecies.storageKey` when persisted so new species seamlessly get defaults.
public struct WildlifeDensitySettings: Equatable, Codable, Sendable {
    private var values: [String: Double]

    public static var `default`: WildlifeDensitySettings {
        WildlifeDensitySettings()
    }

    public init(values: [String: Double] = [:]) {
        var normalized: [String: Double] = [:]
        for sp in WildlifeSpecies.allCases {
            let raw = values[sp.storageKey] ?? sp.defaultDensity
            normalized[sp.storageKey] = max(0.0, min(1.0, raw))
        }
        self.values = normalized
    }

    public static func uniform(_ density: Double, includePrehistoric: Bool = true) -> WildlifeDensitySettings {
        let clamped = max(0.0, min(1.0, density))
        var map: [String: Double] = [:]
        for sp in WildlifeSpecies.allCases {
            map[sp.storageKey] = (sp.isPrehistoric && !includePrehistoric) ? 0.0 : clamped
        }
        return WildlifeDensitySettings(values: map)
    }

    public subscript(species: WildlifeSpecies) -> Double {
        get {
            values[species.storageKey] ?? species.defaultDensity
        }
        set {
            values[species.storageKey] = max(0.0, min(1.0, newValue))
        }
    }

    public var anyEnabled: Bool {
        WildlifeSpecies.allCases.contains { self[$0] > 0.005 }
    }

    public var averageDensity: Double {
        let all = WildlifeSpecies.allCases
        guard !all.isEmpty else { return 0 }
        return all.reduce(0.0) { $0 + self[$1] } / Double(all.count)
    }

    public func isCategoryEnabled(_ category: WildlifeCategory) -> Bool {
        category.species.contains { self[$0] > 0.005 }
    }

    public mutating func setAll(_ density: Double) {
        let clamped = max(0.0, min(1.0, density))
        for sp in WildlifeSpecies.allCases {
            values[sp.storageKey] = clamped
        }
    }

    public mutating func setCategory(_ category: WildlifeCategory, to density: Double) {
        let clamped = max(0.0, min(1.0, density))
        for sp in category.species {
            values[sp.storageKey] = clamped
        }
    }
}

/// 64-byte cache-line-aligned GPU per-instance payload shared with `wildlifeVertex` / `shadowWildlifeVertex`.
public struct WildlifeInstance {
    public var positionAndScale: SIMD4<Float> // xyz = world pos, w = uniform scale
    public var motionParams: SIMD4<Float>     // x = yaw, y = orbitRadiusOrWalkAmp (or pitch for flocks/walkers), z = phase (or stridePhase), w = courseDistance
    public var behaviorParams: SIMD4<Float>   // x = densityThreshold (0.01..1.0), y = hueShift (-1..1), z = animSpeed (or bankRoll/turnBias), w = isPrehistoric (0/1) or flightBlend/gaitBlend
    public var poseParams: SIMD4<Float>       // x = lookYaw (curious head turn toward cyclist, rad), y = alertLevel (0..1), z = runBlend (0..1, walk->run/gallop), w = headPitch (rad)

    public init(
        position: SIMD3<Float>,
        scale: Float,
        yaw: Float,
        orbitOrWalk: Float,
        phase: Float,
        courseDistance: Float,
        densityThreshold: Float,
        hueShift: Float,
        animSpeed: Float,
        isPrehistoric: Bool,
        poseParams: SIMD4<Float> = .zero
    ) {
        self.positionAndScale = SIMD4<Float>(position.x, position.y, position.z, scale)
        self.motionParams = SIMD4<Float>(yaw, orbitOrWalk, phase, courseDistance)
        self.behaviorParams = SIMD4<Float>(densityThreshold, hueShift, animSpeed, isPrehistoric ? 1.0 : 0.0)
        self.poseParams = poseParams
    }
}

/// Reusable high-detail smooth-shaded archetype meshes built once at renderer startup.
public struct WildlifeArchetypeMeshes {
    public let meshes: [WildlifeSpecies: [RideVertex]]
}

/// Real placed tree or shrub crown perch site passed from course mesh builders so birds perch on actual vegetation.
public struct WildlifePerchSite: Sendable {
    public let basePosition: SIMD3<Float>
    public let crownHeight: Float
    public let crownRadius: Float
    public let courseDistance: Float
    public let lateralDistance: Float
    public let side: Float
    public let isShrub: Bool
}

/// Deterministic flight plan for an individual flocking bird (crow / jay) that perches on the road or in a tree,
/// flushes into a cohesive wheeling burst when alarmed by the approaching cyclist, and alights on a destination perch.
public struct FlockBirdFlightPlan: Sendable {
    public let perchPosition: SIMD3<Float>
    public let alightPosition: SIMD3<Float>
    public let control1: SIMD3<Float>
    public let control2: SIMD3<Float>
    public let perchYaw: Float
    public let alightYaw: Float
    public let scale: Float
    public let courseDistance: Float
    public let alightCourseDistance: Float
    public let alarmDistance: Float
    public let reactionDelay: Float
    public let flightDuration: Float
    public let densityThreshold: Float
    public let hueShift: Float
    public let animSpeed: Float
    public let phase: Float
    public let flockID: Int
    public let isRoadPerch: Bool
    public let isTreePerch: Bool
}

/// Grounded 3D terrain waypoint along a smooth closed world-walking circuit for mammals, dinosaurs & ground birds.
public struct GroundWalkWaypoint: Sendable {
    public let position: SIMD3<Float>
    public let yaw: Float
    public let pitch: Float
    public let crossSlope: Float
    public let curvature: Float
    public let arcLength: Float
    public let courseDistance: Float

    public init(
        position: SIMD3<Float>,
        yaw: Float,
        pitch: Float,
        crossSlope: Float = 0.0,
        curvature: Float,
        arcLength: Float,
        courseDistance: Float
    ) {
        self.position = position
        self.yaw = yaw
        self.pitch = pitch
        self.crossSlope = crossSlope
        self.curvature = curvature
        self.arcLength = arcLength
        self.courseDistance = courseDistance
    }
}

/// Deterministic terrain-following world-walking plan for an individual ground animal.
/// Supports sweeping closed 3D meadow circuits, long valley corridor trails (with slow stepping turnarounds),
/// and peaceful stationary browsing.
public struct GroundWalkPlan: Sendable {
    public let species: WildlifeSpecies
    public let waypoints: [GroundWalkWaypoint]
    public let isClosedLoop: Bool
    public let totalLength: Float
    public let courseDistance: Float
    public let minCourseDistance: Float
    public let maxCourseDistance: Float
    public let scale: Float
    public let cruiseSpeed: Float
    public let swingAmp: Float
    public let duty: Float
    public let turnRefRadius: Float
    public let turnFootRadius: Float
    public let maxTurnYawRate: Float
    public let startArcOffset: Float
    public let timeOffset: Float
    public let boutWalkDuration: Float
    public let boutPauseDuration: Float
    public let rampDuration: Float
    public let densityThreshold: Float
    public let hueShift: Float
    public let phaseSeed: Float

    /// True when this individual actively walks a verified terrain-conforming multi-waypoint path.
    public var isWalking: Bool {
        waypoints.count >= 4 && totalLength > 4.0 && cruiseSpeed > 0.05
    }

    /// True for bold grizzly individuals (~61% of bears) that inquisitively step toward an approaching
    /// cyclist during `.curious` before halting safely clear of the road.
    public var isBoldGrizzly: Bool {
        species == .bear && sin(phaseSeed * 3.7) > -0.35
    }
}

/// Per-course distance-sorted wildlife instance buckets, dynamic corvid flock plans, terrain-walking plans & live terrain query.
public struct WildlifeCourseData {
    public let instances: [WildlifeSpecies: [WildlifeInstance]]
    public let flockPlans: [WildlifeSpecies: [FlockBirdFlightPlan]]
    public let walkerPlans: [WildlifeSpecies: [GroundWalkPlan]]
    public let terrainQuery: WildlifeTerrainQuery?

    public init(
        instances: [WildlifeSpecies: [WildlifeInstance]],
        flockPlans: [WildlifeSpecies: [FlockBirdFlightPlan]] = [:],
        walkerPlans: [WildlifeSpecies: [GroundWalkPlan]] = [:],
        terrainQuery: WildlifeTerrainQuery? = nil
    ) {
        self.instances = instances
        self.flockPlans = flockPlans
        self.walkerPlans = walkerPlans
        self.terrainQuery = terrainQuery
    }

    public var totalCount: Int {
        instances.values.reduce(0) { $0 + $1.count }
    }
}

/// A single node along a flowing river, tributary creek, or alpine meltwater stream for water-wildlife placement.
public struct WildlifeWaterNode: Sendable {
    public let position: SIMD2<Float>
    public let waterY: Float
    public let bedY: Float
    public let halfWidth: Float
    public let slope: Float
    public let courseDistance: Float

    public init(
        position: SIMD2<Float>,
        waterY: Float,
        bedY: Float,
        halfWidth: Float,
        slope: Float,
        courseDistance: Float
    ) {
        self.position = position
        self.waterY = waterY
        self.bedY = bedY
        self.halfWidth = halfWidth
        self.slope = slope
        self.courseDistance = courseDistance
    }
}

/// Ordered strictly-downhill water channel (main valley river, tributary creek, or glacial stream).
public struct WildlifeWaterChannel: Sendable {
    public let nodes: [WildlifeWaterNode]
    public let isMainRiver: Bool

    public init(nodes: [WildlifeWaterNode], isMainRiver: Bool) {
        self.nodes = nodes
        self.isMainRiver = isMainRiver
    }
}

/// World-space tree obstacle footprint sorted by `courseDistance` for wildlife tree avoidance.
public struct WildlifeTreeFootprint: Sendable {
    public let x: Float
    public let z: Float
    /// Solid trunk radius at ground level.
    public let trunkRadius: Float
    /// Ground-level obstacle radius (dense low conifer boughs, or solid trunk for high-canopy broadleaf/birch).
    public let groundRadius: Float
    /// Upper-crown/bough radius (used by tall browsers like Brachiosaurus whose bodies and necks sweep 4–12 m high).
    public let canopyRadius: Float
    public let courseDistance: Float

    public init(
        x: Float,
        z: Float,
        trunkRadius: Float,
        groundRadius: Float,
        canopyRadius: Float,
        courseDistance: Float
    ) {
        self.x = x
        self.z = z
        self.trunkRadius = trunkRadius
        self.groundRadius = groundRadius
        self.canopyRadius = canopyRadius
        self.courseDistance = courseDistance
    }
}

/// Evaluates terrain height & suitability at a point off-road for terrain-agnostic wildlife placement.
public struct WildlifeTerrainQuery {
    public let evaluate: (_ sample: CourseSample, _ side: Float, _ lat: Float) -> (position: SIMD3<Float>, relH: Float, isWetOrWater: Bool, slope: Float, waterDepth: Float)
    /// Optional exact world-XZ terrain evaluator (bypasses lateral-direction bending so bank & shallow-water queries land at exact `worldXZ`).
    public let evaluateWorldPoint: ((_ sample: CourseSample, _ worldXZ: SIMD2<Float>) -> (position: SIMD3<Float>, relH: Float, isWetOrWater: Bool, slope: Float, waterDepth: Float))?
    public let bridgeCrossings: [AlpineBridgeCrossing]
    public let tarns: [AlpineTarn]
    public let hasRoadsidePosts: Bool
    public let perchSites: [WildlifePerchSite]
    public let waterChannels: [WildlifeWaterChannel]
    /// Sorted-by-courseDistance obstacle footprints `(x, z, radius, courseDistance)` (e.g. river/tarn boulders) to avoid intersecting.
    public let obstacleFootprints: [SIMD4<Float>]
    /// Sorted-by-courseDistance tree footprints so large animals steer cleanly around trunks and branches.
    public let treeFootprints: [WildlifeTreeFootprint]

    public init(
        evaluate: @escaping (_ sample: CourseSample, _ side: Float, _ lat: Float) -> (position: SIMD3<Float>, relH: Float, isWetOrWater: Bool, slope: Float, waterDepth: Float),
        evaluateWorldPoint: ((_ sample: CourseSample, _ worldXZ: SIMD2<Float>) -> (position: SIMD3<Float>, relH: Float, isWetOrWater: Bool, slope: Float, waterDepth: Float))? = nil,
        bridgeCrossings: [AlpineBridgeCrossing],
        tarns: [AlpineTarn],
        hasRoadsidePosts: Bool,
        perchSites: [WildlifePerchSite] = [],
        waterChannels: [WildlifeWaterChannel] = [],
        obstacleFootprints: [SIMD4<Float>] = [],
        treeFootprints: [WildlifeTreeFootprint] = []
    ) {
        self.evaluate = evaluate
        self.evaluateWorldPoint = evaluateWorldPoint
        self.bridgeCrossings = bridgeCrossings
        self.tarns = tarns
        self.hasRoadsidePosts = hasRoadsidePosts
        self.perchSites = perchSites
        self.waterChannels = waterChannels
        self.obstacleFootprints = obstacleFootprints
        self.treeFootprints = treeFootprints
    }
}

public enum WildlifeSystem {
    private static let matWildlife = RideMaterialID.wildlife.rawValue

    // Surface finish hints in `extra.y`
    private static let finFur: Float       = 0.0
    private static let finFurShaggy: Float = 0.08
    private static let finFurWet: Float    = 0.16
    private static let finReptile: Float   = 0.35
    private static let finFeather: Float   = 0.70
    private static let finHorn: Float      = 1.00

    // Animation mode hints in `extra.w`
    private static let animQuadruped: Float  = 0.0
    private static let animFlyer: Float      = 1.0
    private static let animRoosted: Float    = 2.0
    private static let animWalkBird: Float   = 3.0
    private static let animSauropod: Float   = 4.0
    private static let animFlockBird: Float  = 5.0
    private static let animSongbird: Float   = 6.0
    private static let animVulture: Float    = 7.0
    private static let animWader: Float      = 8.0
    private static let animSwimmer: Float    = 9.0

    /// Exact O(1) distance from a tree center `(tx, tz)` to the continuous 2D polar sector swept by an
    /// elongated dinosaur tail from `0` to `maxTailLen` (including slope-driven distal reach) across all
    /// intermediate bend angles between `0` and `turnBend` plus lateral traveling-wave sway `±waveAng`,
    /// including the distal tip arc.
    internal static func sweptTailSectorDistance(
        tailRoot: SIMD2<Float>,
        fwd: SIMD2<Float>,
        right: SIMD2<Float>,
        yaw: Float,
        species: WildlifeSpecies,
        scale: Float,
        maxTailLen: Float,
        turnBend: Float,
        waveMul: Float = 1.0,
        turnMul: Float = 1.0,
        slopeReach: Float? = nil,
        treeX tx: Float,
        treeZ tz: Float
    ) -> (distance: Float, frac: Float) {
        let rx = tx - tailRoot.x
        let rz = tz - tailRoot.y
        let dist = hypot(rx, rz)
        let defaultSlopeReach: Float = (species == .brachiosaurus) ? (0.35 * scale) : (0.18 * scale)
        let effMaxTailLen = maxTailLen + (slopeReach ?? defaultSlopeReach)
        let frac = min(1.0, (dist + 0.6 * scale) / max(0.5, maxTailLen))
        // Polar angle relative to straight-back axis `-fwd`, positive toward animal's left `-right`
        let along = -(rx * fwd.x + rz * fwd.y)
        let left = -(rx * right.x + rz * right.y)
        let alpha = atan2(left, along)
        let waveAng = ((species == .brachiosaurus) ? (0.04 + 0.135 * frac) : (0.05 + 0.145 * frac)) * waveMul
        let turnTerm = -turnBend * (0.24 + 0.36 * frac) * turnMul
        let minAng = min(0.0, turnTerm) - waveAng
        let maxAng = max(0.0, turnTerm) + waveAng
        let clampedA = max(minAng, min(maxAng, alpha))
        let rClosest = max(0.0, min(effMaxTailLen, dist * cos(alpha - clampedA)))
        let closestDir = SIMD2<Float>(-sin(yaw + clampedA), cos(yaw + clampedA))
        let closestPt = tailRoot + closestDir * rClosest
        let d = hypot(closestPt.x - tx, closestPt.y - tz)
        return (d, min(1.0, rClosest / max(0.5, effMaxTailLen)))
    }

    /// Validates that an elongated ground animal's longitudinal clearance zones, continuous straight-tail
    /// capsule, and continuous swept 2D tail sector (all intermediate bend angles + full-gait wave + tip arc)
    /// all clear every nearby tree footprint.
    internal static func isPoseClearOfTrees(
        _ p2: SIMD2<Float>,
        yaw: Float,
        species: WildlifeSpecies,
        scale: Float,
        courseD: Float,
        treeFootprints: [WildlifeTreeFootprint],
        trunksOnly: Bool = false,
        turnBend: Float = 0.0,
        slopeReach: Float? = nil,
        headDownhillExtend: Float? = nil,
        headSlopeLatPad: Float? = nil
    ) -> Bool {
        guard !treeFootprints.isEmpty else { return true }
        let zones = species.longitudinalTreeZones(scale: scale)
        guard !zones.isEmpty else { return true }
        let fwd = SIMD2<Float>(sin(yaw), -cos(yaw))
        let right = SIMD2<Float>(cos(yaw), sin(yaw))
        let tailRootZ: Float = (species == .brachiosaurus) ? (2.95 * scale) : ((species == .triceratops) ? (2.02 * scale) : 0.0)
        let maxTailLen: Float = (species == .brachiosaurus) ? (7.50 * scale) : ((species == .triceratops) ? (3.16 * scale) : 1.0)
        let neckRootZ: Float
        switch species {
        case .brachiosaurus: neckRootZ = 2.70 * scale
        case .triceratops:   neckRootZ = 1.88 * scale
        case .bear:          neckRootZ = 0.86 * scale
        case .stag:          neckRootZ = 0.62 * scale
        case .ibex:          neckRootZ = 0.46 * scale
        default:             neckRootZ = 0.0
        }
        let headBendScale: Float = (species == .brachiosaurus) ? 0.36 : 0.31
        let headAng = turnBend * headBendScale
        let hasHeadBend = neckRootZ > 0.0 && abs(headAng) > 0.02
        let headDir = SIMD2<Float>(sin(yaw + headAng), -cos(yaw + headAng))
        let headRight = SIMD2<Float>(cos(yaw + headAng), sin(yaw + headAng))
        let brachHeadExtend: Float = (species == .brachiosaurus) ? (headDownhillExtend ?? (0.70 * scale)) : 0.0
        let brachHeadLatPad: Float = (species == .brachiosaurus) ? (headSlopeLatPad ?? (0.42 * scale)) : 0.0
        let loD = courseD - 72.0
        let hiD = courseD + 72.0
        var lo = 0, hi = treeFootprints.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if treeFootprints[mid].courseDistance < loD { lo = mid + 1 } else { hi = mid }
        }
        var idx = lo
        while idx < treeFootprints.count && treeFootprints[idx].courseDistance <= hiD {
            let tree = treeFootprints[idx]
            let tx = tree.x, tz = tree.z
            // Quick bounding-sphere reject before evaluating individual neck/tail circles
            let dx0 = p2.x - tx
            let dz0 = p2.y - tz
            if dx0 * dx0 + dz0 * dz0 < 625.0 {
                let tailRoot = p2 - fwd * tailRootZ
                var prevStraightTail = tailRoot
                for zone in zones {
                    let zp = p2 + zone.worldOffset(forward: fwd, right: right)
                    let r = trunksOnly ? (tree.trunkRadius + zone.trunkPadding) : zone.clearanceRadius(for: tree)
                    let dx = zp.x - tx
                    let dz = zp.y - tz
                    if dx * dx + dz * dz < r * r {
                        return false
                    }
                    // Curved neck/head/frill/antler clearance into turns (matches LandAnimalRigSolver & live steering)
                    if hasHeadBend && (zone.forwardOffset > neckRootZ || ((species == .triceratops || species == .stag) && abs(zone.lateralOffset) > 0.1)) {
                        let neckLen = zone.forwardOffset - neckRootZ
                        let curvedHead = (p2 + fwd * neckRootZ) + headDir * neckLen + headRight * zone.lateralOffset
                        let hdx = curvedHead.x - tx
                        let hdz = curvedHead.y - tz
                        if hdx * hdx + hdz * hdz < r * r {
                            return false
                        }
                    }
                    // Downhill & cross-slope browsing/running reach for Brachiosaurus high head (+7.0s zone leans forward on descents & laterally on cross-slopes)
                    if (brachHeadExtend > 0.05 || brachHeadLatPad > 0.05) && zone.forwardOffset >= 6.5 * scale {
                        let extDir = hasHeadBend ? headDir : fwd
                        let extPt = (p2 + fwd * neckRootZ) + extDir * (zone.forwardOffset - neckRootZ + brachHeadExtend)
                        let rExt = r + brachHeadLatPad
                        let edx = extPt.x - tx
                        let edz = extPt.y - tz
                        if edx * edx + edz * edz < rExt * rExt {
                            return false
                        }
                    }
                    // Continuous straight-tail capsule coverage
                    if tailRootZ > 0.0 && zone.forwardOffset < -tailRootZ {
                        let tailLen = -zone.forwardOffset - tailRootZ
                        let frac = min(1.0, tailLen / max(0.5, maxTailLen))
                        let rStraightBase = tree.trunkRadius + (0.35 - 0.10 * frac) * scale
                        let rStraight: Float
                        if !trunksOnly, let gp = zone.groundPadding {
                            rStraight = max(rStraightBase, tree.groundRadius + gp)
                        } else {
                            rStraight = rStraightBase
                        }
                        let sSeg = zp - prevStraightTail
                        let sLenSq = sSeg.x * sSeg.x + sSeg.y * sSeg.y
                        let sProj = sLenSq > 1e-6
                            ? max(0.0, min(1.0, ((tx - prevStraightTail.x) * sSeg.x + (tz - prevStraightTail.y) * sSeg.y) / sLenSq))
                            : 1.0
                        let sClosest = prevStraightTail + sSeg * sProj
                        let sdx = sClosest.x - tx
                        let sdz = sClosest.y - tz
                        if sdx * sdx + sdz * sdz < rStraight * rStraight {
                            return false
                        }
                        prevStraightTail = zp
                    }
                }
                // Swept 2D polar-sector tail clearance (covers the full wedge between straight and curved tail,
                // all intermediate bend angles & gait blends, lateral traveling-wave sway, and distal tip arc)
                if tailRootZ > 0.0 {
                    let sector = sweptTailSectorDistance(
                        tailRoot: tailRoot, fwd: fwd, right: right, yaw: yaw,
                        species: species, scale: scale, maxTailLen: maxTailLen,
                        turnBend: turnBend, waveMul: 1.0, turnMul: 1.0,
                        slopeReach: slopeReach,
                        treeX: tx, treeZ: tz
                    )
                    let tailThick = (0.45 - 0.12 * sector.frac) * scale
                    let rSector = trunksOnly
                        ? (tree.trunkRadius + tailThick)
                        : max(tree.trunkRadius + tailThick, tree.groundRadius + tailThick)
                    if sector.distance < rSector {
                        return false
                    }
                }
            }
            idx += 1
        }
        return true
    }

    // MARK: - Build All 20 Anatomically Sculpted Archetype Meshes (Once at Startup)

    public static func buildArchetypes() -> WildlifeArchetypeMeshes {
        var map: [WildlifeSpecies: [RideVertex]] = [:]
        map[.stag]          = buildRedDeerStagMesh()
        map[.ibex]          = buildAlpineIbexMesh()
        map[.bear]          = buildBrownBearMesh()
        map[.eagle]         = buildGoldenEagleMesh()
        map[.roostedBird]   = buildRoostedRavenMesh()
        map[.walkingBird]   = buildWalkingGrouseMesh()
        map[.brachiosaurus] = buildBrachiosaurusMesh()
        map[.triceratops]   = buildTriceratopsMesh()
        map[.pterodactyl]   = buildPterodactylMesh()
        map[.crow]          = buildCrowMesh()
        map[.jay]           = buildJayMesh()
        map[.bluebird]      = buildBluebirdMesh()
        map[.wren]          = buildWrenMesh()
        map[.vulture]       = buildVultureMesh()
        map[.heron]         = buildHeronMesh()
        map[.ibis]          = buildIbisMesh()
        map[.goose]         = buildGooseMesh()
        map[.otter]         = buildOtterMesh()
        map[.beaver]        = buildBeaverMesh()
        map[.muskrat]       = buildMuskratMesh()
        return WildlifeArchetypeMeshes(meshes: map)
    }

    /// Extracts roadside tree & shrub crown perch sites from placed vegetation instances for feature-affinity bird placement.
    public static func extractPerchSites(
        course: Course,
        conifers: [NatureInstance],
        broadleaves: [NatureInstance],
        birches: [NatureInstance],
        shrubs: [NatureInstance]
    ) -> [WildlifePerchSite] {
        var trees: [WildlifePerchSite] = []
        var shrubList: [WildlifePerchSite] = []
        trees.reserveCapacity(1024)
        shrubList.reserveCapacity(640)

        func collect(_ list: [NatureInstance], crownH: Float, crownR: Float, maxLat: Float, isShrub: Bool, into dest: inout [WildlifePerchSite], maxCount: Int) {
            guard !list.isEmpty else { return }
            let strideStep = max(1, list.count / max(1, maxCount * 2))
            for idx in stride(from: 0, to: list.count, by: strideStep) {
                let inst = list[idx]
                let d = inst.params.w
                let s = course.sample(atDistance: Double(d))
                let p = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                let scale = max(0.5, inst.positionAndScale.w)
                let signedLat = simd_dot(p - s.position, s.right)
                let absLat = abs(signedLat)
                guard absLat >= 5.5 && absLat <= maxLat else { continue }
                dest.append(WildlifePerchSite(
                    basePosition: p,
                    crownHeight: crownH * scale,
                    crownRadius: crownR * scale,
                    courseDistance: d,
                    lateralDistance: absLat,
                    side: signedLat >= 0 ? 1.0 : -1.0,
                    isShrub: isShrub
                ))
            }
        }

        collect(conifers,    crownH: 9.2, crownR: 1.45, maxLat: 46.0, isShrub: false, into: &trees, maxCount: 500)
        collect(broadleaves, crownH: 7.4, crownR: 2.05, maxLat: 46.0, isShrub: false, into: &trees, maxCount: 400)
        collect(birches,     crownH: 7.8, crownR: 1.15, maxLat: 46.0, isShrub: false, into: &trees, maxCount: 350)
        collect(shrubs,      crownH: 0.78, crownR: 0.48, maxLat: 22.0, isShrub: true,  into: &shrubList, maxCount: 700)

        var combined = trees + shrubList
        combined.sort { $0.courseDistance < $1.courseDistance }
        return combined
    }

    /// Extracts sorted obstacle footprints `(worldX, worldZ, radius, courseDistance)` from placed river/tarn boulders
    /// so swimming loops and shoreline wildlife never clip into rocks.
    public static func extractObstacleFootprints(boulders: [NatureInstance]) -> [SIMD4<Float>] {
        guard !boulders.isEmpty else { return [] }
        var out: [SIMD4<Float>] = []
        out.reserveCapacity(boulders.count)
        for b in boulders {
            let scale = max(0.25, b.positionAndScale.w)
            let hueShift = b.params.y
            let r = 1.21 * scale * (1.0 + abs(hueShift) * 0.24)
            out.append(SIMD4<Float>(b.positionAndScale.x, b.positionAndScale.z, r, b.params.w))
        }
        out.sort { $0.w < $1.w }
        return out
    }

    /// Extracts sorted tree obstacle footprints from all placed conifers, broadleaves, and birches so large animals
    /// avoid walking or fleeing through trunks and branches.
    public static func extractTreeFootprints(
        conifers: [NatureInstance],
        broadleaves: [NatureInstance],
        birches: [NatureInstance]
    ) -> [WildlifeTreeFootprint] {
        let total = conifers.count + broadleaves.count + birches.count
        guard total > 0 else { return [] }
        var out: [WildlifeTreeFootprint] = []
        out.reserveCapacity(total)
        func variantBucket(x: Float, z: Float, count: Int) -> Int {
            let xq = Int((x * 13.7).rounded(.towardZero))
            let zq = Int((z * 29.3).rounded(.towardZero))
            let raw = xq &* 73856093 ^ zq &* 19349663
            return Int(UInt(bitPattern: raw) % UInt(count))
        }
        let coniferWoodyRadii = NatureMeshBuilder.coniferWoodyBarkRadii
        for t in conifers {
            let s = max(0.35, t.positionAndScale.w)
            let variant = variantBucket(x: t.positionAndScale.x, z: t.positionAndScale.z, count: 3)
            let widthScale: Float = (variant == 1) ? 1.24 : ((variant == 2) ? 0.86 : 1.00)
            // Exact per-variant horizontal woody-bark branch envelope measured directly from buildConiferTreeMesh
            let woodyBranchR: Float = (variant < coniferWoodyRadii.count) ? coniferWoodyRadii[variant] : (4.20 * widthScale)
            out.append(WildlifeTreeFootprint(
                x: t.positionAndScale.x,
                z: t.positionAndScale.z,
                trunkRadius: 0.42 * widthScale * s,
                groundRadius: woodyBranchR * s,
                canopyRadius: max(2.65 * widthScale, woodyBranchR) * s,
                courseDistance: t.params.w
            ))
        }
        for t in broadleaves {
            let s = max(0.35, t.positionAndScale.w)
            let variant = variantBucket(x: t.positionAndScale.x, z: t.positionAndScale.z, count: 2)
            let wMul: Float = (variant == 1) ? 0.86 : 1.06
            out.append(WildlifeTreeFootprint(
                x: t.positionAndScale.x,
                z: t.positionAndScale.z,
                trunkRadius: 0.52 * wMul * s,
                groundRadius: 0.65 * wMul * s,
                canopyRadius: 3.05 * wMul * s,
                courseDistance: t.params.w
            ))
        }
        for t in birches {
            let s = max(0.35, t.positionAndScale.w)
            let variant = variantBucket(x: t.positionAndScale.x, z: t.positionAndScale.z, count: 2)
            // Variant 0 has a leaning twin stem reaching ~0.61 * s at animal skull/frill height
            let birchTrunkR: Float = (variant == 0) ? 0.62 : 0.42
            let birchGroundR: Float = (variant == 0) ? 0.68 : 0.52
            out.append(WildlifeTreeFootprint(
                x: t.positionAndScale.x,
                z: t.positionAndScale.z,
                trunkRadius: birchTrunkR * s,
                groundRadius: birchGroundR * s,
                canopyRadius: 2.05 * s,
                courseDistance: t.params.w
            ))
        }
        out.sort { $0.courseDistance < $1.courseDistance }
        return out
    }

    // MARK: - Terrain-Aware Wildlife & Prehistoric Encounter Placement

    public static func populate(
        course: Course,
        query: WildlifeTerrainQuery,
        terrainMesh: IndexedTerrainMesh? = nil
    ) -> WildlifeCourseData {
        let totalDist = course.totalDistance
        guard totalDist > 30 else { return WildlifeCourseData(instances: [:]) }

        var buckets: [WildlifeSpecies: [WildlifeInstance]] = [:]
        var walkerPlans: [WildlifeSpecies: [GroundWalkPlan]] = [:]
        for sp in WildlifeSpecies.allCases {
            buckets[sp] = []
            if sp.isDynamicGroundWalker {
                walkerPlans[sp] = []
            }
        }

        func isNearBridge(_ d: Float, margin: Float = 16.0) -> Bool {
            query.bridgeCrossings.contains { abs($0.courseDist - d) < $0.halfSpan + margin }
        }

        // Helper: stratified density threshold so every species appears evenly across Low / Med / High density!
        var rankCounter: [WildlifeSpecies: Int] = [:]
        func nextThreshold(for sp: WildlifeSpecies, seed: Float, priorityBoost: Float = 0.0) -> Float {
            let idx = rankCounter[sp, default: 0]
            rankCounter[sp] = idx + 1
            // Van der Corput quasi-random sequence in (0.04 .. 0.98) so turning the slider smoothly adds evenly spaced encounters!
            let vdc = vanDerCorput(idx + 1)
            let jitter = (hash21(seed, Float(sp.rawValue) * 13.7) - 0.5) * 0.08
            return max(0.03, min(0.99, vdc - priorityBoost + jitter))
        }

        // 1. Roosted Birds Perched on Stone-Bridge Corner Piers (Alpine High!)
        for (idx, crossing) in query.bridgeCrossings.enumerated() {
            let hSide = hash21(Float(idx) * 3.7, crossing.courseDist * 0.017)
            let side: Float = hSide > 0.5 ? 1.0 : -1.0
            let endSign: Float = hash21(Float(idx) * 7.1, 2.3) > 0.5 ? -1.0 : 1.0
            let pierD = max(5.0, min(Float(totalDist - 5.0), crossing.courseDist + endSign * crossing.halfSpan))
            let s = course.sample(atDistance: Double(pierD))
            // Pier top sits at deckY - 0.20 + 1.32 = deckY + 1.12m, centered at side * 4.66m
            let perchPos = s.position + s.right * (side * 4.66) + SIMD3<Float>(0, 1.12, 0)
            let roadYaw = atan2(-s.tangent.x, -s.tangent.z)
            let faceRoadYaw = roadYaw + (side > 0 ? -.pi * 0.42 : .pi * 0.42)
            buckets[.roostedBird]?.append(WildlifeInstance(
                position: perchPos,
                scale: 1.15 + hash21(Float(idx) * 5.1, 8.9) * 0.25,
                yaw: faceRoadYaw,
                orbitOrWalk: 0.0,
                phase: Float(idx) * 1.9,
                courseDistance: pierD,
                densityThreshold: nextThreshold(for: .roostedBird, seed: Float(idx) * 2.1, priorityBoost: 0.20),
                hueShift: (hSide - 0.5) * 0.6,
                animSpeed: 1.0,
                isPrehistoric: false
            ))
        }

        // 2. Roosted Birds Perched on Wooden Roadside Posts (Forest Valley — matches buildNaturalRoadsidePosts exact sample loop!)
        if query.hasRoadsidePosts {
            var nextPostDist: Double = 22.0
            var postIdx = 0
            for s in course.samples {
                if s.distance >= nextPostDist {
                    nextPostDist += 32.0
                    if postIdx % 3 == 1 && s.distance < totalDist - 20.0 {
                        let h = hash21(Float(postIdx) * 4.3, Float(s.distance) * 0.019)
                        let side: Float = h > 0.5 ? 1.0 : -1.0
                        // Cedar post top sits at s.position.y - 0.26 + 0.88 = s.position.y + 0.62m at lat 5.18m
                        let perchPos = s.position + s.right * (side * 5.18) + SIMD3<Float>(0, 0.62, 0)
                        let roadYaw = atan2(-s.tangent.x, -s.tangent.z)
                        buckets[.roostedBird]?.append(WildlifeInstance(
                            position: perchPos,
                            scale: 1.05 + hash21(Float(postIdx), 11.7) * 0.22,
                            yaw: roadYaw + (side > 0 ? -.pi * 0.38 : .pi * 0.38),
                            orbitOrWalk: 0.0,
                            phase: Float(postIdx) * 2.3,
                            courseDistance: Float(s.distance),
                            densityThreshold: nextThreshold(for: .roostedBird, seed: Float(postIdx) * 5.3, priorityBoost: 0.12),
                            hueShift: (h - 0.5) * 0.8,
                            animSpeed: 1.0,
                            isPrehistoric: false
                        ))
                    }
                    postIdx += 1
                }
            }
        }

        // Helper: compute exact world-space terrain fore-aft pitch (+ uphill forward) and cross-slope (+ rises to animal's right +X)
        func evalLocalTerrainAngles(dk: Double, side: Float, lk: Float, yaw: Float, maxPitch: Float, maxCross: Float) -> (pitch: Float, crossSlope: Float) {
            let dClamped = max(6.0, min(totalDist - 6.0, dk))
            let dStep: Double = (dClamped + 2.0 <= totalDist - 4.0) ? 2.0 : -2.0
            let s0 = course.sample(atDistance: dClamped)
            let p0 = query.evaluate(s0, side, lk).position
            let pD = query.evaluate(course.sample(atDistance: dClamped + dStep), side, lk).position
            let lStep: Float = (lk + 1.6 <= 140.0) ? 1.6 : -1.6
            let pL = query.evaluate(s0, side, max(5.5, lk + lStep)).position

            let u = SIMD2<Float>(pD.x - p0.x, pD.z - p0.z)
            let v = SIMD2<Float>(pL.x - p0.x, pL.z - p0.z)
            let det = u.x * v.y - u.y * v.x
            guard abs(det) > 0.15 else { return (0.0, 0.0) }
            let duY = pD.y - p0.y
            let dvY = pL.y - p0.y
            let gx = (duY * v.y - dvY * u.y) / det
            let gz = (u.x * dvY - v.x * duY) / det

            let fwdXZ = SIMD2<Float>(sin(yaw), -cos(yaw))
            let rightXZ = SIMD2<Float>(cos(yaw), sin(yaw))
            let rawPitch = atan(gx * fwdXZ.x + gz * fwdXZ.y)
            let rawCross = atan(gx * rightXZ.x + gz * rightXZ.y)
            return (
                pitch: max(-maxPitch, min(maxPitch, rawPitch)),
                crossSlope: max(-maxCross, min(maxCross, rawCross))
            )
        }

        // Helper: build a smooth, curvature-bounded, 3D terrain-following closed walking circuit in world space.
        // Uses a rounded organic stadium profile (semicircular turns of radius R >= spec.minTurnRadius, never skinny hairpin ovals!),
        // verifies dry/gentle terrain & world road clearance at every point, subdivides with closed Catmull-Rom re-sampled onto
        // exact terrain height, and precomputes smooth headings, terrain slope pitch, and turning curvature.
        let treeFootprints = query.treeFootprints
        func isClearOfTrees(
            _ p2: SIMD2<Float>,
            species: WildlifeSpecies,
            scale: Float,
            courseD: Float,
            clearanceScale: Float = 1.0
        ) -> Bool {
            guard !treeFootprints.isEmpty else { return true }
            let loD = courseD - 72.0
            let hiD = courseD + 72.0
            var lo = 0, hi = treeFootprints.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if treeFootprints[mid].courseDistance < loD { lo = mid + 1 } else { hi = mid }
            }
            var idx = lo
            while idx < treeFootprints.count && treeFootprints[idx].courseDistance <= hiD {
                let tree = treeFootprints[idx]
                let minDist = species.treeClearanceRadius(for: tree, scale: scale) * clearanceScale
                if minDist > 0.01 {
                    let dx = p2.x - tree.x
                    let dz = p2.y - tree.z
                    if dx * dx + dz * dz < minDist * minDist {
                        return false
                    }
                }
                idx += 1
            }
            return true
        }

        func isSegmentClearOfTrees(
            from a: SIMD2<Float>,
            to b: SIMD2<Float>,
            species: WildlifeSpecies,
            scale: Float,
            courseD: Float,
            clearanceScale: Float = 1.0
        ) -> Bool {
            guard !treeFootprints.isEmpty else { return true }
            let loD = courseD - 72.0
            let hiD = courseD + 72.0
            var lo = 0, hi = treeFootprints.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if treeFootprints[mid].courseDistance < loD { lo = mid + 1 } else { hi = mid }
            }
            let ab = b - a
            let lenSq = simd_dot(ab, ab)
            var idx = lo
            while idx < treeFootprints.count && treeFootprints[idx].courseDistance <= hiD {
                let tree = treeFootprints[idx]
                let minDist = species.treeClearanceRadius(for: tree, scale: scale) * clearanceScale
                if minDist > 0.01 {
                    let c = SIMD2<Float>(tree.x, tree.z)
                    let t: Float = lenSq > 1e-6 ? max(0.0, min(1.0, simd_dot(c - a, ab) / lenSq)) : 1.0
                    let closest = a + ab * t
                    let dVec = c - closest
                    if simd_dot(dVec, dVec) < minDist * minDist {
                        return false
                    }
                }
                idx += 1
            }
            return true
        }

        func isPoseClearOfTrees(
            _ p2: SIMD2<Float>,
            yaw: Float,
            species: WildlifeSpecies,
            scale: Float,
            courseD: Float,
            trunksOnly: Bool = false,
            turnBend: Float = 0.0
        ) -> Bool {
            Self.isPoseClearOfTrees(
                p2, yaw: yaw, species: species, scale: scale, courseD: courseD,
                treeFootprints: treeFootprints, trunksOnly: trunksOnly, turnBend: turnBend
            )
        }

        func buildGroundWalkCircuit(
            dCenter: Double,
            side: Float,
            latCenter: Float,
            species: WildlifeSpecies,
            scale: Float,
            spec: WildlifeGroundWalkSpec,
            radius R: Float,
            straightHalf S: Float,
            cwSign: Float,
            meanderSeed: Float
        ) -> (waypoints: [GroundWalkWaypoint], totalLength: Float, minD: Float, maxD: Float)? {
            guard R >= spec.minTurnRadius * 0.95 else { return nil }
            let coarseN = 32
            let perimeter = 2.0 * Float.pi * R + 4.0 * S
            let seg0 = 2.0 * S
            let seg1 = Float.pi * R
            let seg2 = 2.0 * S

            let h1 = hash21(meanderSeed * 3.1, 17.3) * Float.pi * 2.0
            let h2 = hash21(meanderSeed * 5.7, 29.9) * Float.pi * 2.0

            var dPts = [Double](repeating: 0.0, count: coarseN)
            var latPts = [Float](repeating: 0.0, count: coarseN)

            for k in 0..<coarseN {
                let idx = cwSign >= 0 ? k : (coarseN - 1 - k)
                let u = (Float(idx) / Float(coarseN)) * perimeter
                let dOffBase: Float
                let latOffBase: Float
                if u < seg0 {
                    dOffBase = -S + u
                    latOffBase = R
                } else if u < seg0 + seg1 {
                    let a = Float.pi * 0.5 - (u - seg0) / R
                    dOffBase = S + R * cos(a)
                    latOffBase = R * sin(a)
                } else if u < seg0 + seg1 + seg2 {
                    dOffBase = S - (u - seg0 - seg1)
                    latOffBase = -R
                } else {
                    let a = -Float.pi * 0.5 - (u - seg0 - seg1 - seg2) / R
                    dOffBase = -S + R * cos(a)
                    latOffBase = R * sin(a)
                }
                let theta = (Float(k) / Float(coarseN)) * Float.pi * 2.0
                let organicLat = (sin(2.0 * theta + h1) * 0.08 + cos(3.0 * theta + h2) * 0.04) * R
                let organicD   = cos(2.0 * theta + h2) * 0.06 * R
                dPts[k] = dCenter + Double(dOffBase + organicD)
                latPts[k] = latCenter + latOffBase + organicLat
            }

            // 3 passes of periodic clothoid-like smoothing on (d, lat) for C2 straight-to-curve transitions
            var tmpD = [Double](repeating: 0.0, count: coarseN)
            var tmpLat = [Float](repeating: 0.0, count: coarseN)
            for _ in 0..<3 {
                for k in 0..<coarseN {
                    let km = (k + coarseN - 1) % coarseN
                    let kp = (k + 1) % coarseN
                    tmpD[k] = 0.25 * dPts[km] + 0.50 * dPts[k] + 0.25 * dPts[kp]
                    tmpLat[k] = 0.25 * latPts[km] + 0.50 * latPts[k] + 0.25 * latPts[kp]
                }
                dPts = tmpD
                latPts = tmpLat
            }

            // Fast 8-point cardinal pre-rejection before full evaluation
            for k in stride(from: 0, to: coarseN, by: 4) {
                let dk = dPts[k]
                let lk = latPts[k]
                if dk < 18.0 || dk > totalDist - 18.0 || lk < spec.minRoadLat || lk > spec.maxLat {
                    return nil
                }
                if isNearBridge(Float(dk), margin: 16.0) { return nil }
                let ev = query.evaluate(course.sample(atDistance: dk), side, lk)
                if ev.isWetOrWater || ev.slope > spec.maxSlope || ev.relH > spec.maxRelH {
                    return nil
                }
            }

            // Helper: verify a candidate (d, lat) point on terrain & against nearby road centerline
            func evalValidPoint(_ dk: Double, _ lk: Float) -> (pos: SIMD3<Float>, slope: Float)? {
                guard dk >= 18.0 && dk <= totalDist - 18.0 && lk >= spec.minRoadLat && lk <= spec.maxLat else {
                    return nil
                }
                if isNearBridge(Float(dk), margin: 16.0) { return nil }
                let s = course.sample(atDistance: dk)
                let ev = query.evaluate(s, side, lk)
                if ev.isWetOrWater || ev.slope > spec.maxSlope || ev.relH > spec.maxRelH {
                    return nil
                }
                let pXZ = SIMD2<Float>(ev.position.x, ev.position.z)
                // Check world-space road clearance at dk and nearby ±12m so inner bends never clip the asphalt
                let sXZ = SIMD2<Float>(s.position.x, s.position.z)
                if simd_distance(pXZ, sXZ) < spec.minRoadClearance { return nil }
                let dPrev = max(5.0, dk - 12.0)
                let sPrev = course.sample(atDistance: dPrev)
                if simd_distance(pXZ, SIMD2<Float>(sPrev.position.x, sPrev.position.z)) < spec.minRoadClearance { return nil }
                let dNext = min(totalDist - 5.0, dk + 12.0)
                let sNext = course.sample(atDistance: dNext)
                if simd_distance(pXZ, SIMD2<Float>(sNext.position.x, sNext.position.z)) < spec.minRoadClearance { return nil }
                if !isClearOfTrees(pXZ, species: species, scale: scale, courseD: Float(dk)) { return nil }
                return (ev.position, ev.slope)
            }

            // Evaluate all 32 coarse points & reject pinched curves or excessive world-space curvature
            var coarsePos = [SIMD3<Float>](repeating: .zero, count: coarseN)
            var coarseSlope = [Float](repeating: 0.0, count: coarseN)
            for k in 0..<coarseN {
                guard let valid = evalValidPoint(dPts[k], latPts[k]) else { return nil }
                coarsePos[k] = valid.pos
                coarseSlope[k] = valid.slope
            }

            let maxCoarseKappa = 1.0 / (spec.minTurnRadius * 0.85)
            for k in 0..<coarseN {
                let km = (k + coarseN - 1) % coarseN
                let kp = (k + 1) % coarseN
                let v0 = SIMD2<Float>(coarsePos[k].x - coarsePos[km].x, coarsePos[k].z - coarsePos[km].z)
                let v1 = SIMD2<Float>(coarsePos[kp].x - coarsePos[k].x, coarsePos[kp].z - coarsePos[k].z)
                let l0 = simd_length(v0)
                let l1 = simd_length(v1)
                if l0 < 0.8 || l1 < 0.8 || l0 > 22.0 || l1 > 22.0 { return nil }
                let t0 = v0 / l0
                let t1 = v1 / l1
                let dYaw = atan2(t0.x * t1.y - t0.y * t1.x, simd_dot(t0, t1))
                let kappa = abs(dYaw) / max(0.5, 0.5 * (l0 + l1))
                if kappa > maxCoarseKappa { return nil }
            }

            // Subdivide 32 -> 64 dense waypoints via closed cubic Catmull-Rom in (d, lat) & re-evaluate exact terrain height!
            let denseN = coarseN * 2
            var denseD = [Double](repeating: 0.0, count: denseN)
            var denseLat = [Float](repeating: 0.0, count: denseN)
            var densePos = [SIMD3<Float>](repeating: .zero, count: denseN)
            var denseSlope = [Float](repeating: 0.0, count: denseN)

            for k in 0..<coarseN {
                denseD[k * 2] = dPts[k]
                denseLat[k * 2] = latPts[k]
                densePos[k * 2] = coarsePos[k]
                denseSlope[k * 2] = coarseSlope[k]

                let km1 = (k + coarseN - 1) % coarseN
                let kp1 = (k + 1) % coarseN
                let kp2 = (k + 2) % coarseN
                let midD = 0.5625 * (dPts[k] + dPts[kp1]) - 0.0625 * (dPts[km1] + dPts[kp2])
                let midLat = 0.5625 * (latPts[k] + latPts[kp1]) - 0.0625 * (latPts[km1] + latPts[kp2])
                guard let midValid = evalValidPoint(midD, midLat) else { return nil }
                denseD[k * 2 + 1] = midD
                denseLat[k * 2 + 1] = midLat
                densePos[k * 2 + 1] = midValid.pos
                denseSlope[k * 2 + 1] = midValid.slope
            }

            // Ensure no chord between consecutive dense waypoints slices through a tree trunk/canopy
            for k in 0..<denseN {
                let kp = (k + 1) % denseN
                let p0 = SIMD2<Float>(densePos[k].x, densePos[k].z)
                let p1 = SIMD2<Float>(densePos[kp].x, densePos[kp].z)
                if !isSegmentClearOfTrees(from: p0, to: p1, species: species, scale: scale, courseD: Float(denseD[k])) {
                    return nil
                }
            }

            // Apply subtle grass-tuft contact sink (4-foot IK conforms to exact local terrain plane!)
            for k in 0..<denseN {
                densePos[k].y -= spec.footSink
            }

            // Compute cumulative arc length in world XZ
            var arcLen = [Float](repeating: 0.0, count: denseN)
            var cumArc: Float = 0.0
            for k in 0..<denseN {
                arcLen[k] = cumArc
                let kp = (k + 1) % denseN
                let segXZ = hypot(densePos[kp].x - densePos[k].x, densePos[kp].z - densePos[k].z)
                if segXZ < 0.35 { return nil }
                cumArc += segXZ
            }
            let totalLength = cumArc
            guard totalLength >= 14.0 else { return nil }

            // Compute smoothed unit XZ tangents -> headings (yaw)
            var tangents = [SIMD2<Float>](repeating: SIMD2<Float>(0, -1), count: denseN)
            for k in 0..<denseN {
                let km = (k + denseN - 1) % denseN
                let kp = (k + 1) % denseN
                let delta = SIMD2<Float>(densePos[kp].x - densePos[km].x, densePos[kp].z - densePos[km].z)
                let len = simd_length(delta)
                tangents[k] = len > 1e-4 ? (delta / len) : SIMD2<Float>(0, -1)
            }
            var smoothTan = tangents
            for _ in 0..<2 {
                var nextTan = smoothTan
                for k in 0..<denseN {
                    let km = (k + denseN - 1) % denseN
                    let kp = (k + 1) % denseN
                    let sum = smoothTan[km] * 0.25 + smoothTan[k] * 0.50 + smoothTan[kp] * 0.25
                    let len = simd_length(sum)
                    nextTan[k] = len > 1e-4 ? (sum / len) : smoothTan[k]
                }
                smoothTan = nextTan
            }

            var yaws = [Float](repeating: 0.0, count: denseN)
            for k in 0..<denseN {
                // Meshes face -Z at yaw = 0, so rotP(0,0,-1) = (sin(yaw), 0, -cos(yaw)) -> yaw = atan2(tx, -tz)
                yaws[k] = atan2(smoothTan[k].x, -smoothTan[k].y)
            }

            // Compute signed turning curvature d(yaw)/ds (rad/m) & verify final dense curvature bound
            var curvatures = [Float](repeating: 0.0, count: denseN)
            let maxDenseKappa = 1.0 / (spec.minTurnRadius * 0.80)
            for k in 0..<denseN {
                let km = (k + denseN - 1) % denseN
                let kp = (k + 1) % denseN
                let tPrev = smoothTan[km]
                let tNext = smoothTan[kp]
                let dYaw = atan2(tPrev.x * tNext.y - tPrev.y * tNext.x, simd_dot(tPrev, tNext))
                let dsPrev = (k == 0) ? (totalLength - arcLen[denseN - 1]) : (arcLen[k] - arcLen[km])
                let dsNext = (kp == 0) ? (totalLength - arcLen[k]) : (arcLen[kp] - arcLen[k])
                let kappa = dYaw / max(0.5, dsPrev + dsNext)
                if abs(kappa) > maxDenseKappa { return nil }
                curvatures[k] = kappa
            }
            // Smooth curvature over 2 passes so neck/tail bend glides smoothly into & out of curves
            for _ in 0..<2 {
                var nextK = curvatures
                for k in 0..<denseN {
                    let km = (k + denseN - 1) % denseN
                    let kp = (k + 1) % denseN
                    nextK[k] = 0.25 * curvatures[km] + 0.50 * curvatures[k] + 0.25 * curvatures[kp]
                }
                curvatures = nextK
            }
            // Verify curved & gait-swaying tail displacement along closed-loop routes clears nearby trunks & woody conifer branches
            for k in 0..<denseN {
                let kp = (k + 1) % denseN
                let turnBend = max(-1.0, min(1.0, curvatures[k] * spec.turnRefRadius))
                let pXZ = SIMD2<Float>(densePos[k].x, densePos[k].z)
                if !isPoseClearOfTrees(pXZ, yaw: yaws[k], species: species, scale: scale, courseD: Float(denseD[k]), trunksOnly: false, turnBend: turnBend) {
                    return nil
                }
                let midTurnBend = max(-1.0, min(1.0, 0.5 * (curvatures[k] + curvatures[kp]) * spec.turnRefRadius))
                let midXZ = 0.5 * (SIMD2<Float>(densePos[k].x, densePos[k].z) + SIMD2<Float>(densePos[kp].x, densePos[kp].z))
                let dYawEdge = atan2(sin(yaws[kp] - yaws[k]), cos(yaws[kp] - yaws[k]))
                let midYaw = yaws[k] + 0.5 * dYawEdge
                if !isPoseClearOfTrees(midXZ, yaw: midYaw, species: species, scale: scale, courseD: Float(0.5 * (denseD[k] + denseD[kp])), trunksOnly: false, turnBend: midTurnBend) {
                    return nil
                }
            }

            // Helper: sample dense closed loop position at an arbitrary wrapped arc-length for accurate wheelbase pitch
            func sampleDensePos(atArc rawS: Float) -> SIMD3<Float> {
                var s = rawS.truncatingRemainder(dividingBy: totalLength)
                if s < 0 { s += totalLength }
                var lo = 0, hi = denseN - 1
                while lo < hi {
                    let mid = (lo + hi + 1) >> 1
                    if arcLen[mid] <= s { lo = mid } else { hi = mid - 1 }
                }
                let i0 = lo
                let i1 = (i0 + 1) % denseN
                let s0 = arcLen[i0]
                let s1 = (i1 == 0) ? totalLength : arcLen[i1]
                let frac = (s - s0) / max(1e-4, s1 - s0)
                return densePos[i0] + (densePos[i1] - densePos[i0]) * frac
            }

            var pitches = [Float](repeating: 0.0, count: denseN)
            let halfWB = max(0.25, spec.wheelbase * 0.5)
            for k in 0..<denseN {
                let pFront = sampleDensePos(atArc: arcLen[k] + halfWB)
                let pRear  = sampleDensePos(atArc: arcLen[k] - halfWB)
                let horiz  = max(0.25, hypot(pFront.x - pRear.x, pFront.z - pRear.z))
                let rawP   = atan2(pFront.y - pRear.y, horiz)
                pitches[k] = max(-spec.maxPitch, min(spec.maxPitch, rawP))
            }
            for _ in 0..<2 {
                var nextP = pitches
                for k in 0..<denseN {
                    let km = (k + denseN - 1) % denseN
                    let kp = (k + 1) % denseN
                    nextP[k] = max(-spec.maxPitch, min(spec.maxPitch, 0.25 * pitches[km] + 0.50 * pitches[k] + 0.25 * pitches[kp]))
                }
                pitches = nextP
            }

            let maxCross = min(0.45, spec.maxPitch * 1.35)
            var crossSlopes = [Float](repeating: 0.0, count: denseN)
            for k in 0..<denseN {
                crossSlopes[k] = evalLocalTerrainAngles(
                    dk: denseD[k], side: side, lk: denseLat[k], yaw: yaws[k],
                    maxPitch: spec.maxPitch, maxCross: maxCross
                ).crossSlope
            }
            for _ in 0..<2 {
                var nextC = crossSlopes
                for k in 0..<denseN {
                    let km = (k + denseN - 1) % denseN
                    let kp = (k + 1) % denseN
                    nextC[k] = max(-maxCross, min(maxCross, 0.25 * crossSlopes[km] + 0.50 * crossSlopes[k] + 0.25 * crossSlopes[kp]))
                }
                crossSlopes = nextC
            }

            var minD = Float.greatestFiniteMagnitude
            var maxD = -Float.greatestFiniteMagnitude
            var outWaypoints: [GroundWalkWaypoint] = []
            outWaypoints.reserveCapacity(denseN)
            for k in 0..<denseN {
                let cd = Float(denseD[k])
                minD = min(minD, cd)
                maxD = max(maxD, cd)
                outWaypoints.append(GroundWalkWaypoint(
                    position: densePos[k],
                    yaw: yaws[k],
                    pitch: pitches[k],
                    crossSlope: crossSlopes[k],
                    curvature: curvatures[k],
                    arcLength: arcLen[k],
                    courseDistance: cd
                ))
            }
            return (outWaypoints, totalLength, minD, maxD)
        }

        // Helper: trace a long, gentle, terrain-conforming valley corridor trail (40..150m) when a narrow valley
        // (such as a forested riverbank or steep mountain shelf) cannot fit a wide 2*R closed loop.
        func buildGroundWalkCorridor(
            dCenter: Double,
            side: Float,
            anchorLat: Float,
            species: WildlifeSpecies,
            scale: Float,
            spec: WildlifeGroundWalkSpec,
            seed: Float
        ) -> (waypoints: [GroundWalkWaypoint], totalLength: Float, minD: Float, maxD: Float)? {
            let minCorridorLen: Float = (spec.minTurnRadius >= 10.0) ? 32.0 : ((spec.minTurnRadius >= 6.0) ? 22.0 : 12.0)
            let stepD: Double = 4.0
            let maxHalfSteps = 18 // up to ~72m each way (~144m total!)
            let hWave = hash21(seed * 3.9, 23.7) * Float.pi * 2.0

            func evalCorridorPt(_ dk: Double, _ lk: Float) -> (pos: SIMD3<Float>, slope: Float)? {
                guard dk >= 18.0 && dk <= totalDist - 18.0 && lk >= spec.minRoadLat && lk <= spec.maxLat else {
                    return nil
                }
                if isNearBridge(Float(dk), margin: 16.0) { return nil }
                let s = course.sample(atDistance: dk)
                let ev = query.evaluate(s, side, lk)
                if ev.isWetOrWater || ev.slope > spec.maxSlope || ev.relH > spec.maxRelH {
                    return nil
                }
                let pXZ = SIMD2<Float>(ev.position.x, ev.position.z)
                let sXZ = SIMD2<Float>(s.position.x, s.position.z)
                if simd_distance(pXZ, sXZ) < spec.minRoadClearance { return nil }
                let sPrev = course.sample(atDistance: max(5.0, dk - 12.0))
                if simd_distance(pXZ, SIMD2<Float>(sPrev.position.x, sPrev.position.z)) < spec.minRoadClearance { return nil }
                let sNext = course.sample(atDistance: min(totalDist - 5.0, dk + 12.0))
                if simd_distance(pXZ, SIMD2<Float>(sNext.position.x, sNext.position.z)) < spec.minRoadClearance { return nil }
                if !isClearOfTrees(pXZ, species: species, scale: scale, courseD: Float(dk)) { return nil }
                return (ev.position, ev.slope)
            }

            // Pick a valid starting lateral position near anchorLat
            let startCandidates: [Float] = [
                max(spec.minRoadLat + 0.5, min(spec.maxLat - 1.0, anchorLat)),
                spec.minRoadLat + 2.5,
                spec.minRoadLat + 7.0,
                spec.minRoadLat + 13.0,
                spec.minRoadLat + 22.0,
                min(spec.maxLat - 1.0, anchorLat + 6.0),
                max(spec.minRoadLat + 0.5, anchorLat - 6.0)
            ]
            var startLat: Float? = nil
            for cand in startCandidates where cand <= spec.maxLat - 0.5 {
                if evalCorridorPt(dCenter, cand) != nil {
                    startLat = cand
                    break
                }
            }
            guard let seedLat = startLat else { return nil }

            func traceDirection(dirSign: Double) -> [(d: Double, lat: Float)] {
                var pts: [(d: Double, lat: Float)] = []
                var curLat = seedLat
                var curPosXZ = evalCorridorPt(dCenter, seedLat).map { SIMD2<Float>($0.pos.x, $0.pos.z) }
                for step in 1...maxHalfSteps {
                    let dk = dCenter + dirSign * Double(step) * stepD
                    let targetLat = max(spec.minRoadLat + 0.5, min(spec.maxLat - 0.5, seedLat + sin(Float(dk) * 0.045 + hWave) * 3.0))
                    let offsets: [Float] = [0.0, 1.8, -1.8, 3.2, -3.2]
                    var bestLat: Float? = nil
                    var bestPosXZ: SIMD2<Float>? = nil
                    var bestScore: Float = Float.greatestFiniteMagnitude
                    for off in offsets {
                        let candLat = curLat + off
                        if let ev = evalCorridorPt(dk, candLat) {
                            let candXZ = SIMD2<Float>(ev.pos.x, ev.pos.z)
                            if let prevXZ = curPosXZ,
                               !isSegmentClearOfTrees(from: prevXZ, to: candXZ, species: species, scale: scale, courseD: Float(dk)) {
                                continue
                            }
                            let score = ev.slope * 6.0 + abs(candLat - targetLat) * 0.25 + abs(off) * 0.18
                            if score < bestScore {
                                bestScore = score
                                bestLat = candLat
                                bestPosXZ = candXZ
                            }
                        }
                    }
                    guard let chosenLat = bestLat else { break }
                    pts.append((dk, chosenLat))
                    curLat = chosenLat
                    curPosXZ = bestPosXZ
                }
                return pts
            }

            let backPts = traceDirection(dirSign: -1.0)
            let fwdPts  = traceDirection(dirSign:  1.0)
            var rawPts: [(d: Double, lat: Float)] = []
            rawPts.reserveCapacity(backPts.count + 1 + fwdPts.count)
            for p in backPts.reversed() { rawPts.append(p) }
            rawPts.append((dCenter, seedLat))
            rawPts.append(contentsOf: fwdPts)
            guard rawPts.count >= 6 else { return nil }

            // 3 passes of tree-safe interior smoothing on (d, lat): smooth open segments while preserving
            // valid tree detours instead of pulling carefully woven corridors back into trunks/branches!
            for _ in 0..<3 {
                var nextPts = rawPts
                for k in 1..<(rawPts.count - 1) {
                    let fullD = 0.25 * rawPts[k - 1].d + 0.50 * rawPts[k].d + 0.25 * rawPts[k + 1].d
                    let fullLat = 0.25 * rawPts[k - 1].lat + 0.50 * rawPts[k].lat + 0.25 * rawPts[k + 1].lat
                    guard let evPrev = evalCorridorPt(nextPts[k - 1].d, nextPts[k - 1].lat),
                          let evNext = evalCorridorPt(rawPts[k + 1].d, rawPts[k + 1].lat) else {
                        continue
                    }
                    let pPrev = SIMD2<Float>(evPrev.pos.x, evPrev.pos.z)
                    let pNext = SIMD2<Float>(evNext.pos.x, evNext.pos.z)
                    for alpha: Double in [1.0, 0.5] {
                        let candD = rawPts[k].d + (fullD - rawPts[k].d) * alpha
                        let candLat = rawPts[k].lat + (fullLat - rawPts[k].lat) * Float(alpha)
                        guard let evMid = evalCorridorPt(candD, candLat) else { continue }
                        let pMid = SIMD2<Float>(evMid.pos.x, evMid.pos.z)
                        if isSegmentClearOfTrees(from: pPrev, to: pMid, species: species, scale: scale, courseD: Float(candD)) &&
                           isSegmentClearOfTrees(from: pMid, to: pNext, species: species, scale: scale, courseD: Float(candD)) {
                            nextPts[k].d = candD
                            nextPts[k].lat = candLat
                            break
                        }
                    }
                }
                rawPts = nextPts
            }

            // Subdivide 2x onto exact terrain surface without ever bridging across an invalid wet/steep/road midpoint
            var denseD: [Double] = []
            var denseLat: [Float] = []
            var densePos: [SIMD3<Float>] = []
            var denseSlope: [Float] = []
            var badMidpointEdges: Set<Int> = []
            denseD.reserveCapacity(rawPts.count * 2)
            denseLat.reserveCapacity(rawPts.count * 2)
            densePos.reserveCapacity(rawPts.count * 2)
            denseSlope.reserveCapacity(rawPts.count * 2)

            for k in 0..<rawPts.count {
                guard let ev = evalCorridorPt(rawPts[k].d, rawPts[k].lat) else { return nil }
                let curIdx = densePos.count
                denseD.append(rawPts[k].d)
                denseLat.append(rawPts[k].lat)
                densePos.append(ev.pos)
                denseSlope.append(ev.slope)
                if k + 1 < rawPts.count {
                    let midD = 0.5 * (rawPts[k].d + rawPts[k + 1].d)
                    let midLat = 0.5 * (rawPts[k].lat + rawPts[k + 1].lat)
                    if let midEv = evalCorridorPt(midD, midLat) {
                        denseD.append(midD)
                        denseLat.append(midLat)
                        densePos.append(midEv.pos)
                        denseSlope.append(midEv.slope)
                    } else {
                        // Never silently bridge across a wet strip, steep slope, road encroachment, or tree at the midpoint
                        badMidpointEdges.insert(curIdx)
                    }
                }
            }

            let denseN = densePos.count
            guard denseN >= 10 else { return nil }

            for k in 0..<denseN {
                densePos[k].y -= spec.footSink
            }

            var arcLen = [Float](repeating: 0.0, count: denseN)
            var cumArc: Float = 0.0
            for k in 0..<denseN {
                arcLen[k] = cumArc
                if k + 1 < denseN {
                    let segXZ = hypot(densePos[k + 1].x - densePos[k].x, densePos[k + 1].z - densePos[k].z)
                    if segXZ < 0.30 { return nil }
                    cumArc += segXZ
                }
            }
            let totalLength = cumArc
            guard totalLength >= minCorridorLen else { return nil }

            var tangents = [SIMD2<Float>](repeating: SIMD2<Float>(0, -1), count: denseN)
            for k in 0..<denseN {
                let km = max(0, k - 1)
                let kp = min(denseN - 1, k + 1)
                let delta = SIMD2<Float>(densePos[kp].x - densePos[km].x, densePos[kp].z - densePos[km].z)
                let len = simd_length(delta)
                tangents[k] = len > 1e-4 ? (delta / len) : SIMD2<Float>(0, -1)
            }
            var smoothTan = tangents
            for _ in 0..<2 {
                var nextTan = smoothTan
                for k in 1..<(denseN - 1) {
                    let sum = smoothTan[k - 1] * 0.25 + smoothTan[k] * 0.50 + smoothTan[k + 1] * 0.25
                    let len = simd_length(sum)
                    nextTan[k] = len > 1e-4 ? (sum / len) : smoothTan[k]
                }
                smoothTan = nextTan
            }

            var yaws = [Float](repeating: 0.0, count: denseN)
            for k in 0..<denseN {
                yaws[k] = atan2(smoothTan[k].x, -smoothTan[k].y)
            }

            // Compute signed corridor curvature before trimming so both vertex and midpoint clearance checks
            // account for curved-tail displacement on winding walking legs (exact 1:1 match with final waypoints).
            var preCurvatures = [Float](repeating: 0.0, count: denseN)
            for k in 1..<(denseN - 1) {
                let tPrev = smoothTan[k - 1]
                let tNext = smoothTan[k + 1]
                let dYaw = atan2(tPrev.x * tNext.y - tPrev.y * tNext.x, simd_dot(tPrev, tNext))
                let ds = max(0.5, arcLen[k + 1] - arcLen[k - 1])
                preCurvatures[k] = dYaw / ds
            }
            if denseN >= 2 {
                preCurvatures[0] = preCurvatures[1]
                preCurvatures[denseN - 1] = preCurvatures[denseN - 2]
            }

            // Trim corridor to the longest contiguous sub-span where every waypoint clears elongated
            // head/neck/tail zones (both outbound and return legs, including curved-tail bend), every edge
            // clears trees and valid terrain midpoints with chord-heading agreement (zero crab-walk kinks),
            // and both turnaround endpoints clear a 180° sweep!
            var vertexOK = [Bool](repeating: true, count: denseN)
            for k in 0..<denseN {
                let pXZ = SIMD2<Float>(densePos[k].x, densePos[k].z)
                let cd = Float(denseD[k])
                let bend = max(-1.0, min(1.0, preCurvatures[k] * spec.turnRefRadius))
                if !isPoseClearOfTrees(pXZ, yaw: yaws[k], species: species, scale: scale, courseD: cd, turnBend: bend) ||
                   !isPoseClearOfTrees(pXZ, yaw: yaws[k] + .pi, species: species, scale: scale, courseD: cd, turnBend: -bend) {
                    vertexOK[k] = false
                }
            }
            var edgeOK = [Bool](repeating: true, count: max(0, denseN - 1))
            for k in 0..<(denseN - 1) {
                if badMidpointEdges.contains(k) {
                    edgeOK[k] = false
                    continue
                }
                let p0 = SIMD2<Float>(densePos[k].x, densePos[k].z)
                let p1 = SIMD2<Float>(densePos[k + 1].x, densePos[k + 1].z)
                let midEdgeD = 0.5 * (denseD[k] + denseD[k + 1])
                let midEdgeLat = 0.5 * (denseLat[k] + denseLat[k + 1])
                if evalCorridorPt(midEdgeD, midEdgeLat) == nil {
                    edgeOK[k] = false
                    continue
                }
                if let evalWorld = query.evaluateWorldPoint {
                    let sMid = course.sample(atDistance: max(5.0, min(totalDist - 5.0, midEdgeD)))
                    if evalWorld(sMid, 0.5 * (p0 + p1)).isWetOrWater {
                        edgeOK[k] = false
                        continue
                    }
                }
                if !isSegmentClearOfTrees(from: p0, to: p1, species: species, scale: scale, courseD: Float(denseD[k])) {
                    edgeOK[k] = false
                    continue
                }
                // Validate interpolated midpoint longitudinal/frill/curved-tail pose for both outbound and return legs
                let midXZ = 0.5 * (p0 + p1)
                let dYawEdge = atan2(sin(yaws[k + 1] - yaws[k]), cos(yaws[k + 1] - yaws[k]))
                let midYaw = yaws[k] + 0.5 * dYawEdge
                let midCD = Float(midEdgeD)
                let midBend = max(-1.0, min(1.0, 0.5 * (preCurvatures[k] + preCurvatures[k + 1]) * spec.turnRefRadius))
                if !isPoseClearOfTrees(midXZ, yaw: midYaw, species: species, scale: scale, courseD: midCD, turnBend: midBend) ||
                   !isPoseClearOfTrees(midXZ, yaw: midYaw + .pi, species: species, scale: scale, courseD: midCD, turnBend: -midBend) {
                    edgeOK[k] = false
                    continue
                }
                let chord = p1 - p0
                let chordYaw = atan2(chord.x, -chord.y)
                let diff0 = abs(atan2(sin(chordYaw - yaws[k]), cos(chordYaw - yaws[k])))
                let diff1 = abs(atan2(sin(chordYaw - yaws[k + 1]), cos(chordYaw - yaws[k + 1])))
                if max(diff0, diff1) > 0.26 {
                    edgeOK[k] = false
                }
            }
            func isTurnaroundClear(_ endIdx: Int, turnSign: Float) -> Bool {
                let endXZ = SIMD2<Float>(densePos[endIdx].x, densePos[endIdx].z)
                let endD = Float(denseD[endIdx])
                let baseYaw = yaws[endIdx]
                // 15° steps across the full 180° turnaround arc including curved tail lag
                // (effective rig bend is turnBias * gait <= 0.72^2 ~= 0.52; 0.62 adds pelvis/wave margin)
                let turnaroundBend = turnSign * 0.62
                for step in 0...12 {
                    let frac = Float(step) / 12.0
                    if !isPoseClearOfTrees(endXZ, yaw: baseYaw + frac * .pi, species: species, scale: scale, courseD: endD, trunksOnly: false, turnBend: turnaroundBend) {
                        return false
                    }
                }
                return true
            }
            var bestStart = -1, bestEnd = -1
            var bestSpanLen: Float = 0.0
            var runStart = 0
            while runStart < denseN {
                while runStart < denseN && !vertexOK[runStart] { runStart += 1 }
                if runStart >= denseN { break }
                var runEnd = runStart
                while runEnd + 1 < denseN && vertexOK[runEnd + 1] && edgeOK[runEnd] {
                    runEnd += 1
                }
                // Shrink endpoints inward if needed until both endpoints clear a 180° turnaround sweep
                var sIdx = runStart
                var eIdx = runEnd
                while sIdx < eIdx && !isTurnaroundClear(sIdx, turnSign: -1.0) { sIdx += 1 }
                while eIdx > sIdx && !isTurnaroundClear(eIdx, turnSign: 1.0) { eIdx -= 1 }
                if eIdx - sIdx + 1 >= 8 {
                    let spanLen = arcLen[eIdx] - arcLen[sIdx]
                    if spanLen >= minCorridorLen && spanLen > bestSpanLen {
                        bestSpanLen = spanLen
                        bestStart = sIdx
                        bestEnd = eIdx
                    }
                }
                runStart = runEnd + 1
            }
            guard bestStart >= 0 && bestEnd > bestStart else { return nil }
            var curvatures = preCurvatures
            if bestStart > 0 || bestEnd < denseN - 1 {
                denseD = Array(denseD[bestStart...bestEnd])
                denseLat = Array(denseLat[bestStart...bestEnd])
                densePos = Array(densePos[bestStart...bestEnd])
                denseSlope = Array(denseSlope[bestStart...bestEnd])
                smoothTan = Array(smoothTan[bestStart...bestEnd])
                yaws = Array(yaws[bestStart...bestEnd])
                curvatures = Array(preCurvatures[bestStart...bestEnd])
                let baseArc = arcLen[bestStart]
                arcLen = arcLen[bestStart...bestEnd].map { $0 - baseArc }
            }
            let finalN = densePos.count
            let finalLength = arcLen[finalN - 1]

            let maxDenseKappa = 1.0 / (spec.minTurnRadius * 0.78)
            for k in 0..<finalN {
                if abs(curvatures[k]) > maxDenseKappa { return nil }
            }

            func sampleClampedPos(atArc rawS: Float) -> SIMD3<Float> {
                let s = max(0.0, min(finalLength, rawS))
                var lo = 0, hi = finalN - 1
                while lo < hi {
                    let mid = (lo + hi + 1) >> 1
                    if arcLen[mid] <= s { lo = mid } else { hi = mid - 1 }
                }
                let i0 = min(lo, finalN - 2)
                let i1 = i0 + 1
                let frac = (s - arcLen[i0]) / max(1e-4, arcLen[i1] - arcLen[i0])
                return densePos[i0] + (densePos[i1] - densePos[i0]) * frac
            }

            var pitches = [Float](repeating: 0.0, count: finalN)
            let halfWB = max(0.25, spec.wheelbase * 0.5)
            for k in 0..<finalN {
                let pFront = sampleClampedPos(atArc: arcLen[k] + halfWB)
                let pRear  = sampleClampedPos(atArc: arcLen[k] - halfWB)
                let horiz  = max(0.25, hypot(pFront.x - pRear.x, pFront.z - pRear.z))
                pitches[k] = max(-spec.maxPitch, min(spec.maxPitch, atan2(pFront.y - pRear.y, horiz)))
            }
            for _ in 0..<2 {
                var nextP = pitches
                for k in 1..<(finalN - 1) {
                    nextP[k] = max(-spec.maxPitch, min(spec.maxPitch, 0.25 * pitches[k - 1] + 0.50 * pitches[k] + 0.25 * pitches[k + 1]))
                }
                pitches = nextP
            }

            let maxCross = min(0.45, spec.maxPitch * 1.35)
            var crossSlopes = [Float](repeating: 0.0, count: finalN)
            for k in 0..<finalN {
                crossSlopes[k] = evalLocalTerrainAngles(
                    dk: denseD[k], side: side, lk: denseLat[k], yaw: yaws[k],
                    maxPitch: spec.maxPitch, maxCross: maxCross
                ).crossSlope
            }
            for _ in 0..<2 {
                var nextC = crossSlopes
                for k in 1..<(finalN - 1) {
                    nextC[k] = max(-maxCross, min(maxCross, 0.25 * crossSlopes[k - 1] + 0.50 * crossSlopes[k] + 0.25 * crossSlopes[k + 1]))
                }
                crossSlopes = nextC
            }

            var minD = Float.greatestFiniteMagnitude
            var maxD = -Float.greatestFiniteMagnitude
            var outWaypoints: [GroundWalkWaypoint] = []
            outWaypoints.reserveCapacity(finalN)
            for k in 0..<finalN {
                let cd = Float(denseD[k])
                minD = min(minD, cd)
                maxD = max(maxD, cd)
                outWaypoints.append(GroundWalkWaypoint(
                    position: densePos[k],
                    yaw: yaws[k],
                    pitch: pitches[k],
                    crossSlope: crossSlopes[k],
                    curvature: curvatures[k],
                    arcLength: arcLen[k],
                    courseDistance: cd
                ))
            }
            return (outWaypoints, finalLength, minD, maxD)
        }

        func findBestGroundWalkCircuit(
            dCenter: Double,
            preferredSide: Float,
            anchorLat: Float,
            species: WildlifeSpecies,
            scale: Float,
            spec: WildlifeGroundWalkSpec,
            seed: Float,
            tryAlternateSide: Bool,
            customLatCenters: [Float]? = nil,
            customDCenters: [Double]? = nil
        ) -> (waypoints: [GroundWalkWaypoint], isClosedLoop: Bool, totalLength: Float, minD: Float, maxD: Float, chosenSide: Float)? {
            let cwSign: Float = hash21(seed * 4.7, 23.1) > 0.5 ? 1.0 : -1.0
            let sides: [Float] = tryAlternateSide ? [preferredSide, -preferredSide] : [preferredSide]
            let dCenterPasses: [[Double]] = customDCenters.map { [$0] } ?? [[dCenter], [dCenter + 14.0, dCenter - 14.0]]
            var attempts = 0

            for dCenters in dCenterPasses {
                for R in spec.radiusCandidates {
                    let minValidLat = spec.minRoadLat + R + 1.5
                    let maxValidLat = spec.maxLat - R - 1.5
                    guard maxValidLat >= minValidLat else { continue }

                    let latList: [Float]
                    if let custom = customLatCenters {
                        latList = custom.map { max(minValidLat, min(maxValidLat, $0)) }
                    } else {
                        let c0 = max(minValidLat, min(maxValidLat, anchorLat))
                        let c1 = minValidLat + 1.0
                        let c2 = max(minValidLat, min(maxValidLat, anchorLat + 14.0))
                        let c3 = maxValidLat - 2.0
                        var list: [Float] = [c0]
                        for cand in [c1, c2, c3] where list.allSatisfy({ abs($0 - cand) > 3.5 }) {
                            list.append(cand)
                        }
                        latList = list
                    }

                    // Cap attempts per radius so large radii never starve smaller turning-radius candidates!
                    var attemptsThisRadius = 0
                    let maxPerRadius = 36
                    radiusSearch: for sideTry in sides {
                        for dTry in dCenters {
                            for latTry in latList {
                                for S in spec.straightCandidates {
                                    attempts += 1
                                    attemptsThisRadius += 1
                                    if let circuit = buildGroundWalkCircuit(
                                        dCenter: dTry,
                                        side: sideTry,
                                        latCenter: latTry,
                                        species: species,
                                        scale: scale,
                                        spec: spec,
                                        radius: R,
                                        straightHalf: S,
                                        cwSign: cwSign,
                                        meanderSeed: seed + Float(attempts) * 1.3
                                    ) {
                                        return (circuit.waypoints, true, circuit.totalLength, circuit.minD, circuit.maxD, sideTry)
                                    }
                                    if attemptsThisRadius >= maxPerRadius { break radiusSearch }
                                }
                            }
                        }
                    }
                }
            }

            // Narrow-valley fallback (e.g. forested riverbanks or mountain shelves): trace a long scenic corridor trail!
            let corridorDCenters = customDCenters ?? [dCenter]
            for sideTry in sides {
                for dTry in corridorDCenters {
                    if let corr = buildGroundWalkCorridor(
                        dCenter: dTry,
                        side: sideTry,
                        anchorLat: anchorLat,
                        species: species,
                        scale: scale,
                        spec: spec,
                        seed: seed
                    ) {
                        return (corr.waypoints, false, corr.totalLength, corr.minD, corr.maxD, sideTry)
                    }
                }
            }
            return nil
        }

        @discardableResult
        func emitGroundWalker(
            species: WildlifeSpecies,
            spec: WildlifeGroundWalkSpec,
            circuit: (waypoints: [GroundWalkWaypoint], isClosedLoop: Bool, totalLength: Float, minD: Float, maxD: Float)?,
            fallbackPos: SIMD3<Float>,
            fallbackYaw: Float,
            fallbackPitch: Float,
            fallbackCrossSlope: Float = 0.0,
            anchorCourseDist: Float,
            scale: Float,
            densityThreshold: Float,
            hueShift: Float,
            seed: Float,
            startArcOverride: Float? = nil,
            cruiseSpeedOverride: Float? = nil,
            boutOverride: (walkDur: Float, pauseDur: Float, rampDur: Float, timeOffset: Float)? = nil
        ) -> (walkDur: Float, pauseDur: Float, rampDur: Float, timeOffset: Float) {
            let hSpd   = hash21(seed * 2.9, 11.7)
            let hWalk  = hash21(seed * 4.3, 19.3)
            let hPause = hash21(seed * 6.1, 31.1)
            let hStart = hash21(seed * 8.3, 47.7)
            let hTime  = hash21(seed * 9.7, 61.3)

            let cruiseSpeed = cruiseSpeedOverride ?? (spec.cruiseSpeed * (0.88 + hSpd * 0.24))
            let turnFootRadius = hypot(spec.halfStanceX, spec.wheelbase * 0.5) * scale
            let maxTurnYawRate = min(0.55, max(0.14, cruiseSpeed / max(4.0, spec.minTurnRadius)))
            let snappedWalkDur: Float
            let pauseDur: Float
            let rampDur: Float
            let timeOffset: Float
            if let ov = boutOverride {
                snappedWalkDur = ov.walkDur
                pauseDur = ov.pauseDur
                rampDur = ov.rampDur
                timeOffset = ov.timeOffset
            } else {
                let rawWalkDur = spec.boutWalkBase + hWalk * spec.boutWalkSpan
                pauseDur = spec.boutPauseBase + hPause * spec.boutPauseSpan
                rampDur = min(spec.rampDuration, rawWalkDur * 0.30)

                // Snap each walk bout's traveled distance to an integer multiple of one full gait cycle
                // so deceleration naturally completes the final step cleanly before planting feet to browse!
                let gaitCycleDist = max(0.25, (2.0 * spec.swingAmp * scale) / spec.duty)
                let rawBoutDist = cruiseSpeed * max(1.0, rawWalkDur - rampDur)
                let cycles = max(2.0, (rawBoutDist / gaitCycleDist).rounded())
                snappedWalkDur = (cycles * gaitCycleDist) / max(0.1, cruiseSpeed) + rampDur
                timeOffset = hTime * (snappedWalkDur + pauseDur)
            }

            if let c = circuit {
                let startArc = startArcOverride ?? (hStart * c.totalLength)
                let plan = GroundWalkPlan(
                    species: species,
                    waypoints: c.waypoints,
                    isClosedLoop: c.isClosedLoop,
                    totalLength: c.totalLength,
                    courseDistance: (c.minD + c.maxD) * 0.5,
                    minCourseDistance: c.minD,
                    maxCourseDistance: c.maxD,
                    scale: scale,
                    cruiseSpeed: cruiseSpeed,
                    swingAmp: spec.swingAmp,
                    duty: spec.duty,
                    turnRefRadius: spec.turnRefRadius,
                    turnFootRadius: turnFootRadius,
                    maxTurnYawRate: maxTurnYawRate,
                    startArcOffset: startArc,
                    timeOffset: timeOffset,
                    boutWalkDuration: snappedWalkDur,
                    boutPauseDuration: pauseDur,
                    rampDuration: rampDur,
                    densityThreshold: densityThreshold,
                    hueShift: hueShift,
                    phaseSeed: seed * 2.17
                )
                walkerPlans[species]?.append(plan)

                // Mirror initial world-anchored pose into `instances` for inspection, sorting & preview camera framing
                let wp0 = WildlifeGroundWalkerEvaluator.sampleLoopWaypoint(plan: plan, atArc: startArc)
                buckets[species]?.append(WildlifeInstance(
                    position: wp0.position,
                    scale: scale,
                    yaw: wp0.yaw,
                    orbitOrWalk: max(2.0, c.totalLength / (2.0 * Float.pi)),
                    phase: seed * 2.17,
                    courseDistance: wp0.courseDistance,
                    densityThreshold: densityThreshold,
                    hueShift: hueShift,
                    animSpeed: cruiseSpeed / max(0.5, spec.cruiseSpeed),
                    isPrehistoric: species.isPrehistoric
                ))
            } else {
                let maxCross = min(0.45, spec.maxPitch * 1.35)
                let stationaryWp = GroundWalkWaypoint(
                    position: fallbackPos,
                    yaw: fallbackYaw,
                    pitch: max(-spec.maxPitch, min(spec.maxPitch, fallbackPitch)),
                    crossSlope: max(-maxCross, min(maxCross, fallbackCrossSlope)),
                    curvature: 0.0,
                    arcLength: 0.0,
                    courseDistance: anchorCourseDist
                )
                let plan = GroundWalkPlan(
                    species: species,
                    waypoints: [stationaryWp],
                    isClosedLoop: false,
                    totalLength: 0.0,
                    courseDistance: anchorCourseDist,
                    minCourseDistance: anchorCourseDist,
                    maxCourseDistance: anchorCourseDist,
                    scale: scale,
                    cruiseSpeed: 0.0,
                    swingAmp: spec.swingAmp,
                    duty: spec.duty,
                    turnRefRadius: spec.turnRefRadius,
                    turnFootRadius: turnFootRadius,
                    maxTurnYawRate: maxTurnYawRate,
                    startArcOffset: 0.0,
                    timeOffset: 0.0,
                    boutWalkDuration: 0.0,
                    boutPauseDuration: 10.0,
                    rampDuration: 1.0,
                    densityThreshold: densityThreshold,
                    hueShift: hueShift,
                    phaseSeed: seed * 2.17
                )
                walkerPlans[species]?.append(plan)
                buckets[species]?.append(WildlifeInstance(
                    position: fallbackPos,
                    scale: scale,
                    yaw: fallbackYaw,
                    orbitOrWalk: 0.0,
                    phase: seed * 2.17,
                    courseDistance: anchorCourseDist,
                    densityThreshold: densityThreshold,
                    hueShift: hueShift,
                    animSpeed: 1.0,
                    isPrehistoric: species.isPrehistoric
                ))
            }
            return (snappedWalkDur, pauseDur, rampDur, timeOffset)
        }

        // 3. Iconic Brachiosaurus Encounters Beside Alpine Tarns (Sweeping Glacial-Lake Meadow Walkers & Browsers!)
        if let brachSpec = WildlifeSpecies.brachiosaurus.groundWalkSpec {
            for (idx, tarn) in query.tarns.enumerated() {
                let d = max(25.0, min(Float(totalDist - 25.0), tarn.courseDist + 14.0))
                let s = course.sample(atDistance: Double(d))
                let farShoreLat: Float = 26.0 + tarn.radiusAcross * 1.15
                let res = query.evaluate(s, tarn.side, farShoreLat)
                let tSeed = 300.0 + Float(idx) * 11.3

                let customLats: [Float] = [
                    farShoreLat + 18.0,
                    farShoreLat + 10.0,
                    brachSpec.minRoadLat + 20.0
                ]
                let customDs: [Double] = [
                    Double(tarn.courseDist),
                    Double(min(Float(totalDist) - 45.0, tarn.courseDist + tarn.radiusAlong + 24.0)),
                    Double(max(45.0, tarn.courseDist - tarn.radiusAlong - 24.0))
                ]
                let scale: Float = 1.05 + hash21(Float(idx) * 2.9, 4.1) * 0.25
                let circuitFound = findBestGroundWalkCircuit(
                    dCenter: Double(tarn.courseDist),
                    preferredSide: tarn.side,
                    anchorLat: farShoreLat + 16.0,
                    species: .brachiosaurus,
                    scale: scale,
                    spec: brachSpec,
                    seed: tSeed,
                    tryAlternateSide: false,
                    customLatCenters: customLats,
                    customDCenters: customDs
                )

                var tarnFallbackRes = res
                var tarnFallbackD = d
                var tarnFallbackLat = farShoreLat
                let roadYaw = atan2(s.tangent.x, -s.tangent.z)
                let fallbackYaw = roadYaw + (tarn.side > 0 ? -.pi * 0.55 : .pi * 0.55)
                var fallbackValid = false
                if circuitFound == nil {
                    let tarnNudges: [(dOff: Float, latOff: Float)] = [
                        (0.0, 0.0), (0.0, 5.0), (0.0, -5.0), (6.0, 0.0), (-6.0, 0.0),
                        (6.0, 6.0), (-6.0, 6.0), (0.0, 10.0), (0.0, -10.0)
                    ]
                    for nudge in tarnNudges {
                        let candD = max(25.0, min(Float(totalDist - 25.0), d + nudge.dOff))
                        let candLat = max(brachSpec.minRoadLat, min(brachSpec.maxLat, farShoreLat + nudge.latOff))
                        let candS = course.sample(atDistance: Double(candD))
                        let ev = query.evaluate(candS, tarn.side, candLat)
                        let evXZ = SIMD2<Float>(ev.position.x, ev.position.z)
                        if !ev.isWetOrWater && ev.slope < brachSpec.maxSlope
                            && isClearOfTrees(evXZ, species: .brachiosaurus, scale: scale, courseD: candD)
                            && isPoseClearOfTrees(evXZ, yaw: fallbackYaw, species: .brachiosaurus, scale: scale, courseD: candD) {
                            tarnFallbackRes = ev
                            tarnFallbackD = candD
                            tarnFallbackLat = candLat
                            fallbackValid = true
                            break
                        }
                    }
                }
                if circuitFound != nil || fallbackValid {
                    let fallbackAngles = evalLocalTerrainAngles(
                        dk: Double(tarnFallbackD), side: tarn.side, lk: tarnFallbackLat, yaw: fallbackYaw,
                        maxPitch: brachSpec.maxPitch, maxCross: min(0.45, brachSpec.maxPitch * 1.35)
                    )
                    let fallbackPos = SIMD3<Float>(tarnFallbackRes.position.x, tarnFallbackRes.position.y - brachSpec.footSink, tarnFallbackRes.position.z)
                    let thresh = nextThreshold(for: .brachiosaurus, seed: Float(idx) * 9.3, priorityBoost: 0.22)
                    let hue = (hash21(Float(idx), 6.7) - 0.5) * 1.2
                    let circuitTuple = circuitFound.map { ($0.waypoints, $0.isClosedLoop, $0.totalLength, $0.minD, $0.maxD) }
                    emitGroundWalker(
                        species: .brachiosaurus,
                        spec: brachSpec,
                        circuit: circuitTuple,
                        fallbackPos: fallbackPos,
                        fallbackYaw: fallbackYaw,
                        fallbackPitch: fallbackAngles.pitch,
                        fallbackCrossSlope: fallbackAngles.crossSlope,
                        anchorCourseDist: tarnFallbackD,
                        scale: scale,
                        densityThreshold: thresh,
                        hueShift: hue,
                        seed: tSeed
                    )
                }
            }
        }

        // 4. Scenic Ground Wildlife & Dinosaurs Along the Entire Course (Terrain-Conforming World Walkers!)
        var d: Double = 42.0
        var seed: Float = 1.0
        while d < totalDist - 25.0 {
            let df = Float(d)
            if !isNearBridge(df, margin: 14.0) {
                let s = course.sample(atDistance: d)
                let hSide = hash21(seed * 1.9, 7.3)
                let hKind = hash21(seed * 3.7, 19.1)
                let hLat  = hash21(seed * 5.3, 31.7)
                let hYaw  = hash21(seed * 7.9, 43.3)
                let hHue  = hash21(seed * 9.1, 59.9)
                let side: Float = hSide > 0.5 ? 1.0 : -1.0

                // Pick species naturally suited to terrain + varied excitement
                let species: WildlifeSpecies
                let lat: Float
                let scale: Float
                let wantsWalk: Bool
                if hKind < 0.24 {
                    species = .stag
                    lat = 11.0 + hLat * 24.0
                    scale = 1.02 + hHue * 0.24
                    wantsWalk = hYaw > 0.28
                } else if hKind < 0.40 {
                    species = .ibex
                    lat = 14.0 + hLat * 28.0
                    scale = 0.96 + hHue * 0.22
                    wantsWalk = hYaw > 0.52
                } else if hKind < 0.54 {
                    species = .walkingBird
                    lat = 7.5 + hLat * 9.5
                    scale = 1.05 + hHue * 0.25
                    wantsWalk = true
                } else if hKind < 0.66 {
                    species = .bear
                    lat = 13.5 + hLat * 24.0
                    scale = 1.05 + hHue * 0.24
                    wantsWalk = hYaw > 0.18
                } else if hKind < 0.84 {
                    species = .triceratops
                    lat = 17.0 + hLat * 28.0
                    scale = 0.95 + hHue * 0.32
                    wantsWalk = hYaw > 0.20
                } else {
                    species = .brachiosaurus
                    lat = 26.0 + hLat * 30.0
                    scale = 0.95 + hHue * 0.35
                    wantsWalk = true
                }

                if let spec = species.groundWalkSpec {
                    // Try to find a wide, sweeping, curvature-safe terrain-following closed walking circuit first!
                    let foundCircuit = wantsWalk ? findBestGroundWalkCircuit(
                        dCenter: d,
                        preferredSide: side,
                        anchorLat: lat,
                        species: species,
                        scale: scale,
                        spec: spec,
                        seed: seed,
                        tryAlternateSide: true
                    ) : nil

                    let roadYaw = atan2(s.tangent.x, -s.tangent.z)
                    let fallbackYaw = roadYaw + (hYaw - 0.5) * .pi * 1.4

                    // Fallback anchor evaluation if stationary or if valley corridor is too narrow for a wide turn
                    func evalClearFallback(
                        dk: Double,
                        sideTry: Float,
                        latTry: Float
                    ) -> (position: SIMD3<Float>, relH: Float, isWetOrWater: Bool, slope: Float, waterDepth: Float)? {
                        guard dk >= 18.0 && dk <= totalDist - 18.0 && latTry >= spec.minRoadLat && latTry <= spec.maxLat else {
                            return nil
                        }
                        let st = course.sample(atDistance: dk)
                        let ev = query.evaluate(st, sideTry, latTry)
                        guard !ev.isWetOrWater && ev.slope <= spec.maxSlope && ev.relH <= spec.maxRelH else {
                            return nil
                        }
                        let evXZ = SIMD2<Float>(ev.position.x, ev.position.z)
                        guard simd_distance(evXZ, SIMD2<Float>(st.position.x, st.position.z)) >= spec.minRoadClearance else {
                            return nil
                        }
                        guard isClearOfTrees(evXZ, species: species, scale: scale, courseD: Float(dk))
                            && isPoseClearOfTrees(evXZ, yaw: fallbackYaw, species: species, scale: scale, courseD: Float(dk)) else {
                            return nil
                        }
                        return ev
                    }

                    var chosenRes = query.evaluate(s, side, lat)
                    var chosenSide = side
                    var chosenD = d
                    var chosenLat = lat
                    var hasValidFallback = false
                    if foundCircuit == nil {
                        let nudges: [(dOff: Double, latOff: Float)] = [
                            (0.0, 0.0), (0.0, 3.8), (0.0, -3.8), (4.5, 0.0), (-4.5, 0.0),
                            (4.5, 4.5), (-4.5, 4.5), (0.0, 7.5), (0.0, -7.5)
                        ]
                        fallbackSearch: for trySide in [side, -side] {
                            for nudge in nudges {
                                let candD = d + nudge.dOff
                                let candLat = lat + nudge.latOff
                                if let ok = evalClearFallback(dk: candD, sideTry: trySide, latTry: candLat) {
                                    chosenRes = ok
                                    chosenSide = trySide
                                    chosenD = candD
                                    chosenLat = candLat
                                    hasValidFallback = true
                                    break fallbackSearch
                                }
                            }
                        }
                    }

                    if foundCircuit != nil || hasValidFallback {
                        let fallbackAngles = evalLocalTerrainAngles(
                            dk: chosenD, side: chosenSide, lk: chosenLat, yaw: fallbackYaw,
                            maxPitch: spec.maxPitch, maxCross: min(0.45, spec.maxPitch * 1.35)
                        )
                        let fallbackPos = SIMD3<Float>(chosenRes.position.x, chosenRes.position.y - spec.footSink, chosenRes.position.z)
                        let thresh = nextThreshold(for: species, seed: seed * 3.1, priorityBoost: (species == .stag || species == .triceratops || species == .brachiosaurus) ? 0.08 : 0.0)
                        let hue = (hHue - 0.5) * 1.6
                        let circuitTuple = foundCircuit.map { ($0.waypoints, $0.isClosedLoop, $0.totalLength, $0.minD, $0.maxD) }
                        let leaderStartArc = circuitTuple.map { hash21(seed * 8.3, 47.7) * $0.2 }
                        let leaderSpeed = spec.cruiseSpeed * (0.88 + hash21(seed * 2.9, 11.7) * 0.24)

                        let leaderBout = emitGroundWalker(
                            species: species,
                            spec: spec,
                            circuit: circuitTuple,
                            fallbackPos: fallbackPos,
                            fallbackYaw: fallbackYaw,
                            fallbackPitch: fallbackAngles.pitch,
                            fallbackCrossSlope: fallbackAngles.crossSlope,
                            anchorCourseDist: Float(chosenD),
                            scale: scale,
                            densityThreshold: thresh,
                            hueShift: hue,
                            seed: seed,
                            startArcOverride: leaderStartArc,
                            cruiseSpeedOverride: leaderSpeed
                        )

                        // Occasionally spawn a companion: on closed circuits, trail single-file on the exact same verified loop
                        // at an arc-length offset & matched bout schedule so companions form a cohesive herd and never overtake!
                        let wantsCompanion = (species == .stag || species == .walkingBird || species == .ibex || species == .triceratops || species == .brachiosaurus) && hYaw > 0.64
                        if wantsCompanion {
                            if let c = circuitTuple, c.1, c.2 > spec.companionArcSpacing * 2.4, let leadArc = leaderStartArc {
                                var compArc = (leadArc - spec.companionArcSpacing).truncatingRemainder(dividingBy: c.2)
                                if compArc < 0 { compArc += c.2 }
                                emitGroundWalker(
                                    species: species,
                                    spec: spec,
                                    circuit: c,
                                    fallbackPos: fallbackPos,
                                    fallbackYaw: fallbackYaw,
                                    fallbackPitch: fallbackAngles.pitch,
                                    fallbackCrossSlope: fallbackAngles.crossSlope,
                                    anchorCourseDist: Float(chosenD),
                                    scale: scale * 0.86,
                                    densityThreshold: min(0.98, thresh + 0.16),
                                    hueShift: (hHue - 0.3) * 1.4,
                                    seed: seed + 41.0,
                                    startArcOverride: compArc,
                                    cruiseSpeedOverride: leaderSpeed,
                                    boutOverride: (
                                        walkDur: leaderBout.walkDur,
                                        pauseDur: leaderBout.pauseDur,
                                        rampDur: leaderBout.rampDur,
                                        timeOffset: leaderBout.timeOffset + 0.9
                                    )
                                )
                            } else if species == .stag || species == .walkingBird || species == .ibex {
                                let compLat = chosenLat + (species == .walkingBird ? 1.8 : 4.6)
                                let compD = min(totalDist - 15.0, chosenD + 4.5)
                                let compS = course.sample(atDistance: compD)
                                let compRes = query.evaluate(compS, chosenSide, compLat)
                                let compXZ = SIMD2<Float>(compRes.position.x, compRes.position.z)
                                let compYaw = fallbackYaw + 0.65
                                let compScale = scale * 0.86
                                if !compRes.isWetOrWater && compRes.slope <= spec.maxSlope
                                    && isClearOfTrees(compXZ, species: species, scale: compScale, courseD: Float(compD))
                                    && isPoseClearOfTrees(compXZ, yaw: compYaw, species: species, scale: compScale, courseD: Float(compD)) {
                                    let compAngles = evalLocalTerrainAngles(
                                        dk: compD, side: chosenSide, lk: compLat, yaw: compYaw,
                                        maxPitch: spec.maxPitch, maxCross: min(0.45, spec.maxPitch * 1.35)
                                    )
                                    emitGroundWalker(
                                        species: species,
                                        spec: spec,
                                        circuit: nil,
                                        fallbackPos: SIMD3<Float>(compRes.position.x, compRes.position.y - spec.footSink, compRes.position.z),
                                        fallbackYaw: compYaw,
                                        fallbackPitch: compAngles.pitch,
                                        fallbackCrossSlope: compAngles.crossSlope,
                                        anchorCourseDist: Float(compD),
                                        scale: scale * 0.86,
                                        densityThreshold: min(0.98, thresh + 0.18),
                                        hueShift: (hHue - 0.3) * 1.4,
                                        seed: seed + 41.0
                                    )
                                }
                            }
                        }
                    }
                }
            }

            d += 46.0 + Double(hash21(seed * 2.3, 13.1)) * 22.0
            seed += 1.0
        }

        // 5. Soaring Sky Encounters: Golden Eagles & Dramatic Pterodactyls Gliding Over the Pass!
        var skyD: Double = 78.0
        var skySeed: Float = 1.0
        while skyD < totalDist - 40.0 {
            let s = course.sample(atDistance: skyD)
            let hKind = hash21(skySeed * 2.7, 41.3)
            let hLat  = hash21(skySeed * 4.3, 17.9)
            let hAlt  = hash21(skySeed * 6.1, 29.3)
            let hRad  = hash21(skySeed * 8.3, 53.1)

            let isPtero = hKind > 0.46
            let species: WildlifeSpecies = isPtero ? .pterodactyl : .eagle
            let latOff: Float = (hLat - 0.5) * 44.0
            let alt: Float = isPtero ? (17.0 + hAlt * 20.0) : (13.0 + hAlt * 18.0)
            let orbitR: Float = isPtero ? (24.0 + hRad * 22.0) : (16.0 + hRad * 18.0)
            let centerPos = s.position + s.right * latOff + SIMD3<Float>(0, alt, 0)

            buckets[species]?.append(WildlifeInstance(
                position: centerPos,
                scale: isPtero ? (1.05 + hAlt * 0.35) : (1.15 + hAlt * 0.35),
                yaw: hKind * .pi * 2.0,
                orbitOrWalk: orbitR,
                phase: skySeed * 1.73,
                courseDistance: Float(skyD),
                densityThreshold: nextThreshold(for: species, seed: skySeed * 6.7, priorityBoost: 0.14),
                hueShift: (hLat - 0.5) * 1.4,
                animSpeed: isPtero ? (0.42 + hRad * 0.16) : (0.55 + hRad * 0.22),
                isPrehistoric: isPtero
            ))

            skyD += 88.0 + Double(hash21(skySeed * 3.1, 11.7)) * 45.0
            skySeed += 1.0
        }

        // Pre-split real tree & shrub crown perch sites for feature-affinity placement
        let treeSites = query.perchSites.filter { !$0.isShrub }
        let shrubSites = query.perchSites.filter { $0.isShrub }

        func findPerchSite(in sites: [WildlifePerchSite], minDist: Float, maxDist: Float, preferredSide: Float?, seed: Float) -> WildlifePerchSite? {
            guard !sites.isEmpty else { return nil }
            var lo = 0, hi = sites.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if sites[mid].courseDistance < minDist { lo = mid + 1 } else { hi = mid }
            }
            var preferred: [WildlifePerchSite] = []
            var fallback: [WildlifePerchSite] = []
            var i = lo
            while i < sites.count && sites[i].courseDistance <= maxDist {
                let st = sites[i]
                if let pref = preferredSide, st.side * pref > 0 {
                    preferred.append(st)
                } else {
                    fallback.append(st)
                }
                i += 1
            }
            let pool = !preferred.isEmpty ? preferred : fallback
            guard !pool.isEmpty else { return nil }
            let pick = min(pool.count - 1, Int(hash21(seed * 7.3, minDist * 0.017) * Float(pool.count)))
            return pool[pick]
        }

        func sampleBranchPerch(_ site: WildlifePerchSite, seed: Float, topBias: Float = 0.0) -> SIMD3<Float> {
            let ang = hash21(seed * 3.1, site.courseDistance * 0.031) * .pi * 2.0
            let hFrac: Float = site.isShrub
                ? (0.86 + hash21(seed * 5.3, 17.1) * 0.16)
                : min(1.04, 0.72 + topBias * 0.14 + hash21(seed * 5.3, 17.1) * 0.28)
            let rFrac: Float = site.isShrub
                ? (0.18 + hash21(seed * 8.9, 29.3) * 0.42)
                : (0.28 + (1.0 - min(1.0, hFrac)) * 0.75 + hash21(seed * 8.9, 29.3) * 0.32)
            let r = site.crownRadius * rFrac
            return site.basePosition + SIMD3<Float>(cos(ang) * r, site.crownHeight * hFrac, sin(ang) * r)
        }

        var flockPlans: [WildlifeSpecies: [FlockBirdFlightPlan]] = [.crow: [], .jay: []]
        var nextFlockID = 1

        func emitCorvidFlock(
            species: WildlifeSpecies,
            anchorDist: Float,
            flockSize: Int,
            preferRoad: Bool,
            preferSide: Float,
            flockSeed: Float,
            priorityBoost: Float
        ) {
            let flockID = nextFlockID
            nextFlockID += 1
            let sAnchor = course.sample(atDistance: Double(anchorDist))
            let roadYaw = atan2(sAnchor.tangent.x, -sAnchor.tangent.z)

            // 1. Choose start perch: asphalt/road verge OR real roadside tree crown
            let startTree = preferRoad ? nil : findPerchSite(
                in: treeSites,
                minDist: anchorDist - 12.0,
                maxDist: anchorDist + 14.0,
                preferredSide: preferSide,
                seed: flockSeed * 2.1
            )
            let isRoadFlock = (startTree == nil) && !isNearBridge(anchorDist, margin: 14.0)
            let escapeSide: Float = startTree?.side ?? preferSide

            // 2. Choose destination alight perch 42..90m down the road (prefer a real tree crown!)
            let alightMinD = min(Float(totalDist) - 24.0, anchorDist + 42.0)
            let alightMaxD = min(Float(totalDist) - 18.0, anchorDist + 92.0)
            let destTree = alightMaxD > alightMinD + 4.0
                ? findPerchSite(in: treeSites, minDist: alightMinD, maxDist: alightMaxD, preferredSide: escapeSide, seed: flockSeed * 5.7)
                : nil

            let fallbackDestD = min(Float(totalDist) - 18.0, anchorDist + 52.0 + hash21(flockSeed * 3.9, 41.7) * 28.0)
            let fallbackDestS = course.sample(atDistance: Double(fallbackDestD))
            let fallbackLat: Float = 11.5 + hash21(flockSeed * 6.1, 13.3) * 11.0
            let fallbackDestEval = query.evaluate(fallbackDestS, escapeSide, fallbackLat)
            let fallbackDestBase = fallbackDestEval.isWetOrWater
                ? (fallbackDestS.position + fallbackDestS.right * (escapeSide * 8.5) + SIMD3<Float>(0, 0.25, 0))
                : (fallbackDestEval.position + SIMD3<Float>(0, 0.02, 0))

            let baseThresh = nextThreshold(for: species, seed: flockSeed * 4.3, priorityBoost: priorityBoost)
            let baseAlarmDist: Float = isRoadFlock ? 31.0 : 27.0
            // Shared flock alarm threshold so the whole flock erupts together in a tight reactionDelay cascade!
            let flockTriggerDist = anchorDist - baseAlarmDist
            let arcApexExtra: Float = isRoadFlock ? (9.0 + hash21(flockSeed * 9.7, 7.1) * 5.5) : (7.5 + hash21(flockSeed * 9.7, 7.1) * 6.0)
            let arcSideSwing: Float = escapeSide * (7.5 + hash21(flockSeed * 4.7, 23.9) * 8.5)

            for k in 0..<flockSize {
                let fk = Float(k)
                let h1 = hash21(flockSeed * 11.3 + fk * 3.7, 19.1)
                let h2 = hash21(flockSeed * 13.7 + fk * 5.9, 31.7)
                let h3 = hash21(flockSeed * 17.1 + fk * 7.3, 47.9)

                let perchPos: SIMD3<Float>
                let birdDist: Float
                let perchYaw: Float
                if let tree = startTree {
                    perchPos = sampleBranchPerch(tree, seed: flockSeed * 19.0 + fk * 5.3, topBias: species == .crow ? 0.5 : 0.2)
                    birdDist = tree.courseDistance
                    perchYaw = roadYaw + (tree.side > 0 ? -.pi * 0.45 : .pi * 0.45) + (h2 - 0.5) * 1.1
                } else if isRoadFlock {
                    // Clustered organically across the road surface & verge pecking at gravel/asphalt!
                    let alongOff = (fk - Float(flockSize - 1) * 0.5) * 1.15 + (h1 - 0.5) * 1.2
                    birdDist = max(18.0, min(Float(totalDist) - 30.0, anchorDist + alongOff))
                    let bs = course.sample(atDistance: Double(birdDist))
                    let roadLat = (h2 - 0.5) * 4.8 + escapeSide * 0.55
                    perchPos = bs.position + bs.right * roadLat + SIMD3<Float>(0, 0.015, 0)
                    perchYaw = roadYaw + (h3 - 0.5) * .pi * 1.8
                } else {
                    let alongOff = (fk - Float(flockSize - 1) * 0.5) * 1.4
                    birdDist = max(18.0, min(Float(totalDist) - 30.0, anchorDist + alongOff))
                    let bs = course.sample(atDistance: Double(birdDist))
                    let lat = 7.2 + h1 * 4.2
                    var eval = query.evaluate(bs, escapeSide, lat)
                    if eval.isWetOrWater || eval.slope > 0.45 {
                        let altEval = query.evaluate(bs, -escapeSide, lat)
                        if !altEval.isWetOrWater && altEval.slope <= 0.45 {
                            eval = altEval
                        } else {
                            // Never perch ground corvids on water/gorges beside bridges
                            continue
                        }
                    }
                    perchPos = eval.position + SIMD3<Float>(0, 0.02, 0)
                    perchYaw = roadYaw + (h2 - 0.5) * .pi * 1.5
                }

                let alightPos: SIMD3<Float>
                let alightDist: Float
                let alightYaw: Float
                if let dTree = destTree {
                    alightPos = sampleBranchPerch(dTree, seed: flockSeed * 29.0 + fk * 8.1, topBias: 0.35)
                    alightDist = dTree.courseDistance
                    let dS = course.sample(atDistance: Double(alightDist))
                    let dRoadYaw = atan2(dS.tangent.x, -dS.tangent.z)
                    alightYaw = dRoadYaw + (dTree.side > 0 ? -.pi * 0.48 : .pi * 0.48) + (h3 - 0.5) * 0.8
                } else {
                    let spreadAng = fk * 1.7 + h1 * 1.2
                    let spreadR: Float = 0.85 + h2 * 1.8
                    alightPos = fallbackDestBase + SIMD3<Float>(cos(spreadAng) * spreadR, 0, sin(spreadAng) * spreadR)
                    alightDist = fallbackDestD
                    alightYaw = roadYaw + (h1 - 0.5) * .pi * 1.4
                }

                // Cohesive wheeling flight arc: explosive upward launch -> banking swoop -> flare onto destination perch,
                // verified against intermediate terrain elevation so flight curves never clip through rising hills/switchbacks!
                let midSpan = alightPos - perchPos
                let highestY = max(perchPos.y, alightPos.y)
                let perpRight = SIMD3<Float>(sAnchor.right.x, 0, sAnchor.right.z)
                var c1 = perchPos + midSpan * 0.24 + perpRight * (arcSideSwing * (0.65 + h1 * 0.45)) + SIMD3<Float>(0, (highestY - perchPos.y) + arcApexExtra + (h2 - 0.5) * 2.4, 0)
                var c2 = perchPos + midSpan * 0.76 + perpRight * (arcSideSwing * (0.45 + h3 * 0.35)) + SIMD3<Float>(0, (highestY - perchPos.y) + arcApexExtra * 0.65 + (h1 - 0.5) * 2.0, 0)

                for (frac, isFirst) in [(Float(0.32), true), (Float(0.68), false)] {
                    let midD = max(5.0, min(Float(totalDist) - 5.0, birdDist + (alightDist - birdDist) * frac))
                    let ms = course.sample(atDistance: Double(midD))
                    let ctrl = isFirst ? c1 : c2
                    let signedLat = simd_dot(ctrl - ms.position, ms.right)
                    let terrY = query.evaluate(ms, signedLat >= 0 ? 1.0 : -1.0, max(6.0, abs(signedLat))).position.y
                    let minClearY = max(ms.position.y, terrY) + 5.5
                    if isFirst { c1.y = max(c1.y, minClearY) } else { c2.y = max(c2.y, minClearY) }
                }

                // Closest bird in flock triggers first (0.0s), flockmates burst out in a natural 0.08..0.44s cascade!
                let reactionDelay = Float(k) * 0.065 + h3 * 0.08
                let flightDuration: Float = 4.2 + h2 * 1.5
                let scale: Float = (species == .crow) ? (1.02 + h1 * 0.22) : (0.96 + h1 * 0.22)
                let birdThresh = min(0.99, baseThresh + (k == 0 ? 0.0 : Float(k) * 0.035))
                let phase = flockSeed * 2.9 + fk * 1.37

                let plan = FlockBirdFlightPlan(
                    perchPosition: perchPos,
                    alightPosition: alightPos,
                    control1: c1,
                    control2: c2,
                    perchYaw: perchYaw,
                    alightYaw: alightYaw,
                    scale: scale,
                    courseDistance: birdDist,
                    alightCourseDistance: alightDist,
                    alarmDistance: max(12.0, birdDist - flockTriggerDist),
                    reactionDelay: reactionDelay,
                    flightDuration: flightDuration,
                    densityThreshold: birdThresh,
                    hueShift: (h2 - 0.5) * 0.85,
                    animSpeed: 0.92 + h3 * 0.22,
                    phase: phase,
                    flockID: flockID,
                    isRoadPerch: isRoadFlock,
                    isTreePerch: startTree != nil
                )
                flockPlans[species]?.append(plan)
                buckets[species]?.append(WildlifeInstance(
                    position: perchPos,
                    scale: scale,
                    yaw: perchYaw,
                    orbitOrWalk: 0.0,
                    phase: phase,
                    courseDistance: birdDist,
                    densityThreshold: birdThresh,
                    hueShift: plan.hueShift,
                    animSpeed: 0.0, // bankRoll = 0 when perched
                    isPrehistoric: false // flightBlend = 0 when perched
                ))
            }
        }

        // 6A. Tarn-Affinity Mountain Jay Flocks (lively blue jays roosting in trees beside every glacial tarn!)
        for (tIdx, tarn) in query.tarns.enumerated() {
            let td = max(25.0, min(Float(totalDist) - 45.0, tarn.courseDist - 8.0))
            let fSeed = 700.0 + Float(tIdx) * 13.7
            let count = 4 + Int(hash21(fSeed, 3.1) * 2.0)
            emitCorvidFlock(
                species: .jay,
                anchorDist: td,
                flockSize: count,
                preferRoad: false,
                preferSide: tarn.side,
                flockSeed: fSeed,
                priorityBoost: 0.22
            )
        }

        // 6B. Course-Wide Corvid Flocks (Road & Tree Crows + Tree-Canopy Mountain Jays)
        var flockD: Double = 58.0
        var flockSeed: Float = 1.0
        while flockD < totalDist - 55.0 {
            let hSpec = hash21(flockSeed * 3.3, 19.7)
            let hRoad = hash21(flockSeed * 5.1, 37.3)
            let hSide = hash21(flockSeed * 7.7, 53.9)
            let hCnt  = hash21(flockSeed * 9.3, 71.1)

            let isCrow = hSpec < 0.55
            let species: WildlifeSpecies = isCrow ? .crow : .jay
            let flockSize = isCrow ? (4 + Int(hCnt * 3.5)) : (3 + Int(hCnt * 3.2))
            let preferRoad = isCrow ? (hRoad < 0.52) : (hRoad < 0.16)
            let side: Float = hSide > 0.5 ? 1.0 : -1.0

            emitCorvidFlock(
                species: species,
                anchorDist: Float(flockD),
                flockSize: flockSize,
                preferRoad: preferRoad,
                preferSide: side,
                flockSeed: flockSeed,
                priorityBoost: 0.12
            )

            flockD += 76.0 + Double(hash21(flockSeed * 2.9, 11.3)) * 42.0
            flockSeed += 1.0
        }

        // 7. Small Songbirds (Pairs & Singletons of Bluebirds and Alpine Wrens with Tree, Shrub, Post & Tarn Affinity!)
        func emitSongbirdGroup(
            species: WildlifeSpecies,
            anchorPos: SIMD3<Float>,
            matePos: SIMD3<Float>?,
            courseDist: Float,
            baseYaw: Float,
            mateYaw: Float? = nil,
            flitRadius: Float,
            gSeed: Float,
            priorityBoost: Float
        ) {
            let hScale = hash21(gSeed * 4.1, 17.3)
            let hHue   = hash21(gSeed * 6.7, 29.1)
            let hSpd   = hash21(gSeed * 8.3, 43.7)
            let baseScale: Float = (species == .bluebird) ? (0.86 + hScale * 0.22) : (0.78 + hScale * 0.20)
            let animSpd: Float = (species == .bluebird) ? (0.88 + hSpd * 0.28) : (1.12 + hSpd * 0.34)
            let thresh = nextThreshold(for: species, seed: gSeed * 5.9, priorityBoost: priorityBoost)

            buckets[species]?.append(WildlifeInstance(
                position: anchorPos,
                scale: baseScale,
                yaw: baseYaw,
                orbitOrWalk: flitRadius,
                phase: gSeed * 2.31,
                courseDistance: courseDist,
                densityThreshold: thresh,
                hueShift: (hHue - 0.5) * 0.7,
                animSpeed: animSpd,
                isPrehistoric: false
            ))

            if let matePosition = matePos {
                // Bonded mate perched on a real verified branch, opposite post, or dry ground spot (never floating!)
                buckets[species]?.append(WildlifeInstance(
                    position: matePosition,
                    scale: baseScale * 0.92,
                    yaw: mateYaw ?? (baseYaw + 0.55),
                    orbitOrWalk: flitRadius * 0.88,
                    phase: gSeed * 2.31 + 2.85,
                    courseDistance: courseDist,
                    densityThreshold: min(0.99, thresh + 0.06),
                    hueShift: (hHue - 0.5) * 0.7 - 0.25,
                    animSpeed: animSpd * 1.04,
                    isPrehistoric: false
                ))
            }
        }

        // 7A. Tarn Shoreline Bluebird Pairs & Wrens (Feature Affinity!)
        for (tIdx, tarn) in query.tarns.enumerated() {
            let td = max(20.0, min(Float(totalDist) - 25.0, tarn.courseDist + 4.0))
            let s = course.sample(atDistance: Double(td))
            let roadYaw = atan2(s.tangent.x, -s.tangent.z)
            let tSeed = 900.0 + Float(tIdx) * 17.3

            if let shrub = findPerchSite(in: shrubSites, minDist: td - 28.0, maxDist: td + 28.0, preferredSide: tarn.side, seed: tSeed) {
                emitSongbirdGroup(
                    species: .bluebird,
                    anchorPos: sampleBranchPerch(shrub, seed: tSeed * 1.7),
                    matePos: sampleBranchPerch(shrub, seed: tSeed * 5.3 + 11.1),
                    courseDist: shrub.courseDistance,
                    baseYaw: roadYaw + (tarn.side > 0 ? -.pi * 0.4 : .pi * 0.4),
                    flitRadius: 3.8,
                    gSeed: tSeed,
                    priorityBoost: 0.22
                )
            } else {
                let bankLat = max(6.8, min(18.0, 9.5 + hash21(tSeed, 5.1) * 5.0))
                let bankEval = query.evaluate(s, tarn.side, bankLat)
                if !bankEval.isWetOrWater {
                    let mateS = course.sample(atDistance: min(totalDist - 12.0, Double(td) + 1.4))
                    let mateEval = query.evaluate(mateS, tarn.side, bankLat + 0.9)
                    let matePos: SIMD3<Float>? = (!mateEval.isWetOrWater && mateEval.slope < 0.42)
                        ? (mateEval.position + SIMD3<Float>(0, 0.03, 0))
                        : nil
                    emitSongbirdGroup(
                        species: .bluebird,
                        anchorPos: bankEval.position + SIMD3<Float>(0, 0.03, 0),
                        matePos: matePos,
                        courseDist: td,
                        baseYaw: roadYaw,
                        flitRadius: 4.2,
                        gSeed: tSeed,
                        priorityBoost: 0.22
                    )
                }
            }

            if let wrenShrub = findPerchSite(in: shrubSites, minDist: td - 24.0, maxDist: td + 32.0, preferredSide: tarn.side, seed: tSeed + 5.1) {
                let wantPair = hash21(tSeed, 11.7) > 0.55
                emitSongbirdGroup(
                    species: .wren,
                    anchorPos: sampleBranchPerch(wrenShrub, seed: tSeed * 2.9),
                    matePos: wantPair ? sampleBranchPerch(wrenShrub, seed: tSeed * 7.1 + 19.3) : nil,
                    courseDist: wrenShrub.courseDistance,
                    baseYaw: roadYaw + 0.6,
                    flitRadius: 2.3,
                    gSeed: tSeed + 31.0,
                    priorityBoost: 0.20
                )
            }
        }

        // 7B. Roadside Post Bluebirds (Forest Valley cedar posts not used by ravens; pair mate sits on opposite post!)
        if query.hasRoadsidePosts {
            var nextPostDist: Double = 22.0
            var postIdx = 0
            for s in course.samples {
                if s.distance >= nextPostDist {
                    nextPostDist += 32.0
                    if postIdx % 5 == 2 && postIdx % 3 != 1 && s.distance < totalDist - 20.0 {
                        let pSeed = 1100.0 + Float(postIdx) * 3.7
                        let side: Float = hash21(pSeed, 7.1) > 0.5 ? 1.0 : -1.0
                        let perchPos = s.position + s.right * (side * 5.18) + SIMD3<Float>(0, 0.62, 0)
                        let oppPostPos = s.position - s.right * (side * 5.18) + SIMD3<Float>(0, 0.62, 0)
                        let roadYaw = atan2(-s.tangent.x, -s.tangent.z)
                        let wantPair = hash21(pSeed, 19.3) > 0.52
                        emitSongbirdGroup(
                            species: .bluebird,
                            anchorPos: perchPos,
                            matePos: wantPair ? oppPostPos : nil,
                            courseDist: Float(s.distance),
                            baseYaw: roadYaw + (side > 0 ? -.pi * 0.35 : .pi * 0.35),
                            mateYaw: roadYaw + (side > 0 ? .pi * 0.35 : -.pi * 0.35),
                            flitRadius: 3.4,
                            gSeed: pSeed,
                            priorityBoost: 0.14
                        )
                    }
                    postIdx += 1
                }
            }
        }

        // 7C. Course-Wide Bluebirds & Alpine Wrens (Pairs & Singletons on Shrubs, Low Tree Boughs & Meadow Banks)
        var songD: Double = 34.0
        var songSeed: Float = 1.0
        while songD < totalDist - 22.0 {
            let df = Float(songD)
            if !isNearBridge(df, margin: 10.0) {
                let hSpec = hash21(songSeed * 2.9, 13.7)
                let hSide = hash21(songSeed * 4.7, 29.3)
                let hPair = hash21(songSeed * 6.3, 47.1)
                let side: Float = hSide > 0.5 ? 1.0 : -1.0
                let isBluebird = hSpec < 0.52
                let species: WildlifeSpecies = isBluebird ? .bluebird : .wren
                let isPair = isBluebird ? (hPair > 0.45) : (hPair > 0.65)
                let s = course.sample(atDistance: songD)
                let roadYaw = atan2(s.tangent.x, -s.tangent.z)

                // Wrens strongly favor roadside shrubs; Bluebirds love shrubs & sunny low tree boughs
                let site: WildlifePerchSite?
                if species == .wren {
                    site = findPerchSite(in: shrubSites, minDist: df - 14.0, maxDist: df + 14.0, preferredSide: side, seed: songSeed * 3.1)
                        ?? findPerchSite(in: treeSites, minDist: df - 12.0, maxDist: df + 12.0, preferredSide: side, seed: songSeed * 5.3)
                } else {
                    let tryTree = hash21(songSeed * 8.1, 61.7) > 0.48
                    site = tryTree
                        ? (findPerchSite(in: treeSites, minDist: df - 14.0, maxDist: df + 14.0, preferredSide: side, seed: songSeed * 3.1)
                           ?? findPerchSite(in: shrubSites, minDist: df - 14.0, maxDist: df + 14.0, preferredSide: side, seed: songSeed * 5.3))
                        : (findPerchSite(in: shrubSites, minDist: df - 14.0, maxDist: df + 14.0, preferredSide: side, seed: songSeed * 3.1)
                           ?? findPerchSite(in: treeSites, minDist: df - 14.0, maxDist: df + 14.0, preferredSide: side, seed: songSeed * 5.3))
                }

                if let st = site {
                    let topBias: Float = species == .bluebird ? 0.25 : -0.15
                    let perchPos = sampleBranchPerch(st, seed: songSeed * 7.9, topBias: topBias)
                    let matePos: SIMD3<Float>? = isPair ? sampleBranchPerch(st, seed: songSeed * 13.3 + 27.1, topBias: topBias) : nil
                    emitSongbirdGroup(
                        species: species,
                        anchorPos: perchPos,
                        matePos: matePos,
                        courseDist: st.courseDistance,
                        baseYaw: roadYaw + (st.side > 0 ? -.pi * 0.42 : .pi * 0.42),
                        flitRadius: isBluebird ? (3.0 + hPair * 2.4) : (1.7 + hPair * 1.5),
                        gSeed: songSeed + 1500.0,
                        priorityBoost: 0.10
                    )
                } else {
                    let lat: Float = 6.4 + hash21(songSeed * 9.7, 73.1) * 7.2
                    let eval = query.evaluate(s, side, lat)
                    if !eval.isWetOrWater && eval.slope < 0.42 {
                        var matePos: SIMD3<Float>? = nil
                        if isPair {
                            let mateS = course.sample(atDistance: min(totalDist - 12.0, songD + 1.3))
                            let mateEval = query.evaluate(mateS, side, lat + 0.9)
                            if !mateEval.isWetOrWater && mateEval.slope < 0.42 {
                                matePos = mateEval.position + SIMD3<Float>(0, 0.03, 0)
                            }
                        }
                        emitSongbirdGroup(
                            species: species,
                            anchorPos: eval.position + SIMD3<Float>(0, 0.03, 0),
                            matePos: matePos,
                            courseDist: df,
                            baseYaw: roadYaw + (hSide - 0.5) * 1.6,
                            flitRadius: isBluebird ? 3.5 : 2.1,
                            gSeed: songSeed + 1500.0,
                            priorityBoost: 0.08
                        )
                    }
                }
            }
            songD += 38.0 + Double(hash21(songSeed * 3.7, 23.1)) * 22.0
            songSeed += 1.0
        }

        // 8. High-Soaring Vultures in Lazy Thermal Kettles (38..78m Overhead Over High Passes & Valleys!)
        var vultD: Double = 115.0
        var vultSeed: Float = 1.0
        while vultD < totalDist - 55.0 {
            let s = course.sample(atDistance: vultD)
            let hLat = hash21(vultSeed * 3.9, 17.3)
            let hAlt = hash21(vultSeed * 5.7, 31.1)
            let hRad = hash21(vultSeed * 7.1, 47.9)
            let hCnt = hash21(vultSeed * 9.3, 61.7)

            // Bigger thermal kettles (2..4 vultures) on climbs & high mountain passes!
            let climbBonus = s.grade > 0.035 ? 1 : 0
            let kettleSize = min(4, 1 + climbBonus + Int(hCnt * 2.6))
            let latOff: Float = (hLat - 0.5) * 64.0
            let baseAlt: Float = 38.0 + hAlt * 34.0
            let baseOrbitR: Float = 32.0 + hRad * 28.0
            let kettleCenter = s.position + s.right * latOff + SIMD3<Float>(0, baseAlt, 0)
            let baseThresh = nextThreshold(for: .vulture, seed: vultSeed * 6.3, priorityBoost: 0.16)

            for k in 0..<kettleSize {
                let fk = Float(k)
                let hk = hash21(vultSeed * 11.1 + fk * 4.3, 29.7)
                let altStep = fk * 3.8 + hk * 2.5
                let rStep = baseOrbitR + (hk - 0.5) * 7.5
                let phaseOffset = fk * (.pi * 2.0 / Float(max(1, kettleSize))) + (hk - 0.5) * 0.45
                buckets[.vulture]?.append(WildlifeInstance(
                    position: kettleCenter + SIMD3<Float>(0, altStep, 0),
                    scale: 1.10 + hk * 0.28,
                    yaw: hLat * .pi * 2.0,
                    orbitOrWalk: rStep,
                    phase: vultSeed * 1.91 + phaseOffset,
                    courseDistance: Float(vultD),
                    densityThreshold: min(0.99, baseThresh + Float(k) * 0.09),
                    hueShift: (hk - 0.5) * 0.8,
                    animSpeed: 0.28 + hk * 0.11,
                    isPrehistoric: false
                ))
            }

            vultD += 130.0 + Double(hash21(vultSeed * 4.1, 13.9)) * 68.0
            vultSeed += 1.0
        }

        // 9. Water-Centric Wildlife: Shore & Wading Birds (Herons, Ibis, Geese) + Semi-Aquatic Mammals (River Otters, Beavers, Muskrats)
        func isWaterRoadClear(_ p2: SIMD2<Float>, courseD: Float, minClearance: Float = 8.0) -> Bool {
            guard courseD >= 14.0 && courseD <= Float(totalDist) - 14.0 else { return false }
            for off: Double in [-12.0, 0.0, 12.0] {
                let dk = max(4.0, min(totalDist - 4.0, Double(courseD) + off))
                let s = course.sample(atDistance: dk)
                if simd_distance(p2, SIMD2<Float>(s.position.x, s.position.z)) < minClearance {
                    return false
                }
            }
            return true
        }

        let obstacles = query.obstacleFootprints
        func isClearOfObstacles(_ p2: SIMD2<Float>, clearanceRadius: Float, courseD: Float) -> Bool {
            guard !obstacles.isEmpty else { return true }
            let loD = courseD - 26.0
            let hiD = courseD + 26.0
            var lo = 0, hi = obstacles.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if obstacles[mid].w < loD { lo = mid + 1 } else { hi = mid }
            }
            var idx = lo
            while idx < obstacles.count && obstacles[idx].w <= hiD {
                let obs = obstacles[idx]
                let minDist = obs.z + clearanceRadius
                let dx = p2.x - obs.x
                let dz = p2.y - obs.y
                if dx * dx + dz * dz < minDist * minDist {
                    return false
                }
                idx += 1
            }
            return true
        }

        func evalExactTerrain(at p2: SIMD2<Float>, courseD: Float) -> (position: SIMD3<Float>, relH: Float, isWetOrWater: Bool, slope: Float, waterDepth: Float)? {
            guard courseD >= 14.0 && courseD <= Float(totalDist) - 14.0 else { return nil }
            let s = course.sample(atDistance: Double(courseD))
            // Prefer exact barycentric sampling of the rendered terrain mesh triangles so grounded wildlife
            // sits flush on the actual GPU surface (0 cm float/clip even across coarse bank/ravine triangles!).
            if let mesh = terrainMesh {
                guard let hit = mesh.sampleSurface(at: p2, nearCourseDist: courseD) else { return nil }
                return (SIMD3<Float>(p2.x, hit.y, p2.y), hit.y - s.position.y, false, hit.slope, 0.0)
            }
            if let evalWorld = query.evaluateWorldPoint {
                return evalWorld(s, p2)
            }
            let rel = p2 - SIMD2<Float>(s.position.x, s.position.z)
            let right2 = SIMD2<Float>(s.right.x, s.right.z)
            let signedLat = simd_dot(rel, right2)
            let side: Float = signedLat >= 0 ? 1.0 : -1.0
            let lat = abs(signedLat)
            guard lat >= 7.5 && lat <= 86.0 else { return nil }
            let ev = query.evaluate(s, side, lat)
            guard simd_distance(SIMD2<Float>(ev.position.x, ev.position.z), p2) <= 2.5 else { return nil }
            return ev
        }

        func appendWaterWildlife(
            species: WildlifeSpecies,
            position: SIMD3<Float>,
            scale: Float,
            yaw: Float,
            loopMajorR: Float,
            phase: Float,
            courseDistance: Float,
            densityThreshold: Float,
            hueShift: Float,
            animSpeed: Float,
            waterSlope: Float = 0.0,
            poseParams: SIMD4<Float>
        ) {
            var inst = WildlifeInstance(
                position: position,
                scale: scale,
                yaw: yaw,
                orbitOrWalk: max(0.0, loopMajorR),
                phase: phase,
                courseDistance: max(0.0, min(Float(totalDist), courseDistance)),
                densityThreshold: densityThreshold,
                hueShift: hueShift,
                animSpeed: animSpeed,
                isPrehistoric: false,
                poseParams: poseParams
            )
            // Mode 8/9 encode downhill water slope (rad/m, 0 on flat tarns) in behaviorParams.w
            inst.behaviorParams.w = max(0.0, min(0.12, waterSlope))
            buckets[species]?.append(inst)
        }

        func projectCourseDistance(baseD: Float, from baseP2: SIMD2<Float>, to targetP2: SIMD2<Float>) -> Float {
            let clamped = max(4.0, min(Float(totalDist) - 4.0, baseD))
            let s = course.sample(atDistance: Double(clamped))
            let fwd2 = simd_normalize(SIMD2<Float>(s.tangent.x, s.tangent.z))
            return max(14.0, min(Float(totalDist) - 14.0, baseD + simd_dot(targetP2 - baseP2, fwd2)))
        }

        func sampleBankPlacement(
            near p2: SIMD2<Float>,
            outwardDir: SIMD2<Float>,
            courseD: Float,
            waterY: Float,
            clearanceRadius: Float = 0.55,
            maxSlope: Float = 0.18
        ) -> (pos: SIMD3<Float>, courseD: Float)? {
            let tangBank = SIMD2<Float>(-outwardDir.y, outwardDir.x)
            for step: Float in [0.0, 0.70, 1.45, 2.20] {
                let cand = p2 + outwardDir * step
                let candD = projectCourseDistance(baseD: courseD, from: p2, to: cand)
                guard isWaterRoadClear(cand, courseD: candD, minClearance: 8.0),
                      isClearOfObstacles(cand, clearanceRadius: clearanceRadius, courseD: candD),
                      let ev = evalExactTerrain(at: cand, courseD: candD) else {
                    continue
                }
                guard ev.slope <= maxSlope && ev.position.y >= waterY - 0.02 && ev.position.y <= waterY + 2.0 else {
                    continue
                }
                // Verify the local paw footprint (±0.30 m along & across) stays flat so level bank animals never float or clip paws!
                let fpChecks = [
                    cand + outwardDir * 0.30,
                    cand - outwardDir * 0.30,
                    cand + tangBank * 0.30,
                    cand - tangBank * 0.30
                ]
                var flatFootprint = true
                for fp in fpChecks {
                    let fpD = projectCourseDistance(baseD: candD, from: cand, to: fp)
                    guard let fpEv = evalExactTerrain(at: fp, courseD: fpD),
                          abs(fpEv.position.y - ev.position.y) <= 0.055 else {
                        flatFootprint = false
                        break
                    }
                }
                if flatFootprint {
                    return (ev.position, candD)
                }
            }
            return nil
        }

        /// Finds a genuine shallow-water bed or wet shoreline bar where a wader's feet rest solidly on real terrain
        /// (never floating above deep channels or buried inside steep banks!).
        func sampleWaterEdgePlacement(
            at p2: SIMD2<Float>,
            outwardDir: SIMD2<Float>,
            courseD: Float,
            waterY: Float,
            maxWadeDepth: Float,
            clearanceRadius: Float = 0.45
        ) -> (pos: SIMD3<Float>, courseD: Float)? {
            var dryFallback: (pos: SIMD3<Float>, courseD: Float)? = nil
            for step: Float in [0.0, 0.55, 1.15, 1.85, -0.45] {
                let cand = p2 + outwardDir * step
                let candD = projectCourseDistance(baseD: courseD, from: p2, to: cand)
                guard isWaterRoadClear(cand, courseD: candD, minClearance: 8.0),
                      isClearOfObstacles(cand, clearanceRadius: clearanceRadius, courseD: candD),
                      let ev = evalExactTerrain(at: cand, courseD: candD) else {
                    continue
                }
                guard ev.slope <= 0.36 else { continue }
                let depthBelowWater = waterY - ev.position.y
                if depthBelowWater >= -0.06 && depthBelowWater <= maxWadeDepth {
                    return (SIMD3<Float>(ev.position.x, ev.position.y - 0.01, ev.position.z), candD)
                }
                if dryFallback == nil && ev.position.y > waterY && ev.position.y <= waterY + 0.72 {
                    dryFallback = (SIMD3<Float>(ev.position.x, ev.position.y - 0.01, ev.position.z), candD)
                }
            }
            return dryFallback
        }

        func maxNonOverlappingSwimmers(a: Float, b: Float, desiredCount: Int, minSeparation: Float) -> (count: Int, deltaPhase: Float) {
            let minR = max(0.01, min(a, b))
            let ratio = minSeparation / (2.0 * minR)
            if ratio >= 1.0 {
                return (1, 0.0)
            }
            let minDelta = 2.0 * asin(ratio)
            let maxFit = max(1, Int(floor((.pi * 2.0) / max(1e-4, minDelta))))
            let count = min(desiredCount, maxFit)
            let delta = count > 1 ? min((.pi * 2.0) / Float(count), max(minDelta * 1.08, 0.60)) : 0.0
            return (count, delta)
        }

        // 9A. Glacial Alpine Tarns (Shallow-Cove Herons & Ibis + Open-Water Goose Gaggles, Otters, Beavers & Muskrats!)
        func tarnPoint(_ tarn: AlpineTarn, angle: Float, rFrac: Float) -> (pos2: SIMD2<Float>, courseD: Float) {
            let shoreScale = AlpineHighTerrain.tarnShoreScale(tarn: tarn, angle: angle)
            let rAlong = tarn.radiusAlong * rFrac * shoreScale
            let rAcross = tarn.radiusAcross * rFrac * shoreScale
            let p2 = tarn.center + tarn.forward * (cos(angle) * rAlong) + tarn.right * (sin(angle) * rAcross)
            let projD = max(14.0, min(Float(totalDist) - 14.0, tarn.courseDist + cos(angle) * rAlong))
            return (p2, projD)
        }

        func isInsideTarn(_ tarn: AlpineTarn, _ p2: SIMD2<Float>, maxRFrac: Float) -> Bool {
            let rel = p2 - tarn.center
            let u = simd_dot(rel, tarn.forward) / max(1.0, tarn.radiusAlong)
            let v = simd_dot(rel, tarn.right) / max(1.0, tarn.radiusAcross)
            let ang = atan2(v, u)
            let shoreScale = AlpineHighTerrain.tarnShoreScale(tarn: tarn, angle: ang)
            return hypot(u, v) <= maxRFrac * shoreScale
        }

        func findClearTarnSwimLoop(
            tarn: AlpineTarn,
            center: SIMD2<Float>,
            courseD: Float,
            maxA: Float,
            maxB: Float,
            clearanceRadius: Float,
            reservedLoops: [(center: SIMD2<Float>, a: Float, b: Float, clearance: Float)]
        ) -> (a: Float, b: Float)? {
            for shrink: Float in [1.0, 0.74, 0.52] {
                let a = maxA * shrink
                let b = maxB * shrink
                guard a >= 1.3 && b >= 0.75 else { continue }
                // All tarn swim ellipses align to (tarn.forward, tarn.right), so disjoint tarn-aligned
                // bounding boxes with padding >= (clearanceRadius + prev.clearance) mathematically guarantee
                // zero cross-species collisions across all visual times!
                var overlapsReserved = false
                for prev in reservedLoops {
                    let diff = center - prev.center
                    let du = abs(simd_dot(diff, tarn.forward))
                    let dv = abs(simd_dot(diff, tarn.right))
                    let pad = clearanceRadius + prev.clearance + 0.35
                    if du < (a + prev.a + pad) && dv < (b + prev.b + pad) {
                        overlapsReserved = true
                        break
                    }
                }
                if overlapsReserved { continue }
                var ok = true
                for sIdx in 0..<8 {
                    let th = Float(sIdx) * (.pi * 0.25)
                    let pt = center + tarn.forward * (cos(th) * a) + tarn.right * (sin(th) * b)
                    let ptD = projectCourseDistance(baseD: courseD, from: center, to: pt)
                    if !isInsideTarn(tarn, pt, maxRFrac: 0.80)
                        || !isWaterRoadClear(pt, courseD: ptD, minClearance: 8.5)
                        || !isClearOfObstacles(pt, clearanceRadius: clearanceRadius, courseD: ptD) {
                        ok = false
                        break
                    }
                    if let mesh = terrainMesh,
                       let hit = mesh.sampleSurface(at: pt, nearCourseDist: ptD),
                       hit.y >= tarn.waterY - 0.16 {
                        ok = false
                        break
                    }
                }
                if ok { return (a, b) }
            }
            return nil
        }

        for (tIdx, tarn) in query.tarns.enumerated() {
            let tSeed = 2100.0 + Float(tIdx) * 19.3
            // Road-facing shoreline half has sin(ang) * tarn.side < 0 so near-side coves are prominently visible to the cyclist!
            let nearSign: Float = -tarn.side
            let nearBaseAng: Float = nearSign > 0 ? (.pi * 0.5) : (-.pi * 0.5)
            var reservedTarnLoops: [(center: SIMD2<Float>, a: Float, b: Float, clearance: Float)] = []

            // 1. Great Blue Herons (1–2 solitary sentinels wading on verified shallow tarn bed!)
            let heronCount = hash21(tSeed, 3.7) > 0.42 ? 2 : 1
            for hIdx in 0..<heronCount {
                let fh = Float(hIdx)
                let angOff = (hIdx == 0 ? -0.55 : 0.72) + (hash21(tSeed + fh * 7.1, 11.3) - 0.5) * 0.38
                let ang = nearBaseAng + angOff
                let pt = tarnPoint(tarn, angle: ang, rFrac: 0.96)
                let outDir = simd_normalize(pt.pos2 - tarn.center)
                let scale: Float = 1.08 + hash21(tSeed + fh * 4.3, 41.7) * 0.18
                if let placed = sampleWaterEdgePlacement(at: pt.pos2, outwardDir: outDir, courseD: pt.courseD, waterY: tarn.waterY, maxWadeDepth: 0.32 * scale, clearanceRadius: 0.48) {
                    let toCenter = simd_normalize(tarn.center - SIMD2<Float>(placed.pos.x, placed.pos.z))
                    let faceWaterYaw = atan2(toCenter.x, -toCenter.y) + (hash21(tSeed + fh * 5.9, 29.1) - 0.5) * 0.65
                    appendWaterWildlife(
                        species: .heron,
                        position: placed.pos,
                        scale: scale,
                        yaw: faceWaterYaw,
                        loopMajorR: 0.0,
                        phase: tSeed * 1.13 + fh * 2.4,
                        courseDistance: placed.courseD,
                        densityThreshold: nextThreshold(for: .heron, seed: tSeed + fh * 9.7, priorityBoost: 0.22),
                        hueShift: (hash21(tSeed + fh * 2.1, 53.3) - 0.5) * 0.65,
                        animSpeed: 0.92 + hash21(tSeed + fh * 6.7, 61.1) * 0.22,
                        poseParams: SIMD4<Float>(0.0, 0.0, 0.14, 0.0)
                    )
                }
            }

            // 2. White Ibis (social foraging cluster of 2–4 probing verified shallow tarn cove / wet shore!)
            let ibisClusterSize = 2 + Int(hash21(tSeed * 1.7, 13.1) * 2.6)
            let ibisBaseAng = nearBaseAng + (hash21(tSeed * 2.3, 23.7) - 0.5) * 1.15
            let ibisBaseThresh = nextThreshold(for: .ibis, seed: tSeed * 3.1, priorityBoost: 0.22)
            for k in 0..<ibisClusterSize {
                let fk = Float(k)
                let ang = ibisBaseAng + (fk - Float(ibisClusterSize - 1) * 0.5) * 0.14 + (hash21(tSeed + fk * 4.7, 7.3) - 0.5) * 0.05
                let pt = tarnPoint(tarn, angle: ang, rFrac: 0.98)
                let outDir = simd_normalize(pt.pos2 - tarn.center)
                let scale: Float = 1.10 + hash21(tSeed + fk * 8.3, 31.7) * 0.18
                guard let placed = sampleWaterEdgePlacement(at: pt.pos2, outwardDir: outDir, courseD: pt.courseD, waterY: tarn.waterY, maxWadeDepth: 0.18 * scale, clearanceRadius: 0.36) else {
                    continue
                }
                let toCenter = simd_normalize(tarn.center - SIMD2<Float>(placed.pos.x, placed.pos.z))
                let yaw = atan2(toCenter.x, -toCenter.y) + (hash21(tSeed + fk * 9.1, 47.9) - 0.5) * 1.3
                appendWaterWildlife(
                    species: .ibis,
                    position: placed.pos,
                    scale: scale,
                    yaw: yaw,
                    loopMajorR: 0.0,
                    phase: tSeed * 1.37 + fk * 1.63,
                    courseDistance: placed.courseD,
                    densityThreshold: min(0.99, ibisBaseThresh + fk * 0.06),
                    hueShift: (hash21(tSeed + fk * 3.7, 59.1) - 0.5) * 0.45,
                    animSpeed: 0.90 + hash21(tSeed + fk * 5.3, 71.3) * 0.25,
                    poseParams: SIMD4<Float>(1.0, 0.0, 0.07, 0.0)
                )
            }

            // 3. Canada Geese (swimming gaggle of 3–5 in the upstream-near tarn sector + grazing shore pair!)
            let gaggleCount = 3 + Int(hash21(tSeed * 2.9, 37.1) * 2.6)
            let gaggleBaseThresh = nextThreshold(for: .goose, seed: tSeed * 4.1, priorityBoost: 0.24)
            let gaggleCenter2 = tarn.center - tarn.forward * (tarn.radiusAlong * 0.22) + tarn.right * (nearSign * tarn.radiusAcross * 0.24)
            let gaggleCenterD = max(14.0, min(Float(totalDist) - 14.0, tarn.courseDist - tarn.radiusAlong * 0.22))
            let gaggleBaseYaw = atan2(tarn.forward.x, -tarn.forward.y)
            let gagglePhase = tSeed * 0.91
            let gaggleSpeed: Float = 0.96 + hash21(tSeed, 29.3) * 0.12
            if let gLoop = findClearTarnSwimLoop(
                tarn: tarn,
                center: gaggleCenter2,
                courseD: gaggleCenterD,
                maxA: min(tarn.radiusAlong * 0.24, 5.8),
                maxB: min(tarn.radiusAcross * 0.24, 3.2),
                clearanceRadius: 0.55,
                reservedLoops: reservedTarnLoops
            ) {
                reservedTarnLoops.append((gaggleCenter2, gLoop.a, gLoop.b, 0.55))
                let layout = maxNonOverlappingSwimmers(a: gLoop.a, b: gLoop.b, desiredCount: gaggleCount, minSeparation: 1.15)
                for k in 0..<layout.count {
                    let fk = Float(k)
                    let h1 = hash21(tSeed + fk * 5.3, 17.7)
                    let scale: Float = 1.10 + h1 * 0.16
                    appendWaterWildlife(
                        species: .goose,
                        position: SIMD3<Float>(gaggleCenter2.x, tarn.waterY - 0.22 * scale, gaggleCenter2.y),
                        scale: scale,
                        yaw: gaggleBaseYaw,
                        loopMajorR: gLoop.a,
                        phase: gagglePhase + fk * layout.deltaPhase,
                        courseDistance: gaggleCenterD,
                        densityThreshold: min(0.99, gaggleBaseThresh + fk * 0.055),
                        hueShift: (h1 - 0.5) * 0.65,
                        animSpeed: gaggleSpeed,
                        poseParams: SIMD4<Float>(0.0, 1.0, 0.0, gLoop.b)
                    )
                }
            }
            // Grazing goose pair on the grassy tarn shoreline
            if hash21(tSeed * 3.7, 67.3) > 0.32 {
                let bankAng = nearBaseAng + (hash21(tSeed * 4.3, 19.7) > 0.5 ? 0.42 : -0.42)
                let bankPt = tarnPoint(tarn, angle: bankAng, rFrac: 1.08)
                let outDir = simd_normalize(bankPt.pos2 - tarn.center)
                if let bank0 = sampleBankPlacement(near: bankPt.pos2, outwardDir: outDir, courseD: bankPt.courseD, waterY: tarn.waterY, clearanceRadius: 0.50) {
                    let shoreThresh = nextThreshold(for: .goose, seed: tSeed * 5.9, priorityBoost: 0.12)
                    let tangBank = SIMD2<Float>(-outDir.y, outDir.x)
                    for m in 0..<2 {
                        let fm = Float(m)
                        let candP2 = SIMD2<Float>(bank0.pos.x, bank0.pos.z) + tangBank * (fm * 1.15)
                        let placed = (m == 0)
                            ? bank0
                            : sampleBankPlacement(near: candP2, outwardDir: outDir, courseD: bank0.courseD, waterY: tarn.waterY, clearanceRadius: 0.50)
                        guard let p = placed else { continue }
                        if m == 1 && simd_distance(p.pos, bank0.pos) < 0.70 { continue }
                        appendWaterWildlife(
                            species: .goose,
                            position: SIMD3<Float>(p.pos.x, p.pos.y - 0.01, p.pos.z),
                            scale: 1.08 + hash21(tSeed + fm * 3.1, 83.1) * 0.16,
                            yaw: gaggleBaseYaw + (hash21(tSeed + fm * 7.3, 11.7) - 0.5) * 2.4,
                            loopMajorR: 0.0,
                            phase: tSeed * 1.7 + fm * 2.1,
                            courseDistance: p.courseD,
                            densityThreshold: min(0.99, shoreThresh + fm * 0.07),
                            hueShift: (fm - 0.5) * 0.4,
                            animSpeed: 0.92 + fm * 0.10,
                            poseParams: SIMD4<Float>(0.0, 0.0, 0.0, 0.0)
                        )
                    }
                }
            }

            // 4. River Otters (playful swimming pair in the downstream-near tarn sector + basking shoreline otter on ~80% of tarns!)
            if hash21(tSeed * 5.1, 29.7) > 0.20 {
                let otterThresh = nextThreshold(for: .otter, seed: tSeed * 6.3, priorityBoost: 0.22)
                let otterCenter2 = tarn.center + tarn.forward * (tarn.radiusAlong * 0.34) + tarn.right * (nearSign * tarn.radiusAcross * 0.22)
                let otterCenterD = max(14.0, min(Float(totalDist) - 14.0, tarn.courseDist + tarn.radiusAlong * 0.34))
                let otterYaw = atan2(tarn.forward.x, -tarn.forward.y)
                let otterSpeed: Float = 0.98 + hash21(tSeed, 23.3) * 0.18
                if let oLoop = findClearTarnSwimLoop(
                    tarn: tarn,
                    center: otterCenter2,
                    courseD: otterCenterD,
                    maxA: min(tarn.radiusAlong * 0.22, 5.0),
                    maxB: min(tarn.radiusAcross * 0.20, 2.6),
                    clearanceRadius: 0.65,
                    reservedLoops: reservedTarnLoops
                ) {
                    reservedTarnLoops.append((otterCenter2, oLoop.a, oLoop.b, 0.65))
                    let oScale0: Float = 1.18 + hash21(tSeed, 89.3) * 0.18
                    appendWaterWildlife(
                        species: .otter,
                        position: SIMD3<Float>(otterCenter2.x, tarn.waterY - 0.20 * oScale0, otterCenter2.y),
                        scale: oScale0,
                        yaw: otterYaw,
                        loopMajorR: oLoop.a,
                        phase: tSeed * 1.41,
                        courseDistance: otterCenterD,
                        densityThreshold: otterThresh,
                        hueShift: (hash21(tSeed, 13.7) - 0.5) * 0.6,
                        animSpeed: otterSpeed,
                        poseParams: SIMD4<Float>(1.0, 1.0, 1.0, oLoop.b)
                    )
                    // Playful partner otter either chasing in water (exact same loop & speed, well-separated phase) or basking on shore!
                    let otterLayout = maxNonOverlappingSwimmers(a: oLoop.a, b: oLoop.b, desiredCount: 2, minSeparation: 1.45)
                    if otterLayout.count >= 2 && hash21(tSeed * 2.7, 91.1) > 0.48 {
                        let oScale1: Float = 1.10 + hash21(tSeed + 1.0, 89.3) * 0.16
                        appendWaterWildlife(
                            species: .otter,
                            position: SIMD3<Float>(otterCenter2.x, tarn.waterY - 0.20 * oScale1, otterCenter2.y),
                            scale: oScale1,
                            yaw: otterYaw,
                            loopMajorR: oLoop.a,
                            phase: tSeed * 1.41 - otterLayout.deltaPhase,
                            courseDistance: otterCenterD,
                            densityThreshold: min(0.99, otterThresh + 0.08),
                            hueShift: (hash21(tSeed + 2.0, 13.7) - 0.5) * 0.6,
                            animSpeed: otterSpeed,
                            poseParams: SIMD4<Float>(1.0, 1.0, 1.0, oLoop.b)
                        )
                    } else {
                        let baskPt = tarnPoint(tarn, angle: nearBaseAng + 0.18, rFrac: 1.06)
                        let outDir = simd_normalize(baskPt.pos2 - tarn.center)
                        if let bank = sampleBankPlacement(near: baskPt.pos2, outwardDir: outDir, courseD: baskPt.courseD, waterY: tarn.waterY, clearanceRadius: 0.55) {
                            let toLake = simd_normalize(tarn.center - SIMD2<Float>(bank.pos.x, bank.pos.z))
                            appendWaterWildlife(
                                species: .otter,
                                position: SIMD3<Float>(bank.pos.x, bank.pos.y - 0.01, bank.pos.z),
                                scale: 1.16 + hash21(tSeed, 97.1) * 0.18,
                                yaw: atan2(toLake.x, -toLake.y) + 0.55,
                                loopMajorR: 0.0,
                                phase: tSeed * 2.13,
                                courseDistance: bank.courseD,
                                densityThreshold: min(0.99, otterThresh + 0.09),
                                hueShift: (hash21(tSeed + 3.0, 13.7) - 0.5) * 0.6,
                                animSpeed: 1.0,
                                poseParams: SIMD4<Float>(1.0, 0.0, 0.0, 0.0)
                            )
                        }
                    }
                }
            }

            // 5. Beavers (calm far-upstream cove swimmer + shore-gnawing beaver on ~70% of tarns!)
            if hash21(tSeed * 6.7, 41.9) > 0.30 {
                let beavThresh = nextThreshold(for: .beaver, seed: tSeed * 7.1, priorityBoost: 0.20)
                let beavCenter2 = tarn.center - tarn.forward * (tarn.radiusAlong * 0.36) - tarn.right * (nearSign * tarn.radiusAcross * 0.28)
                let beavCenterD = max(14.0, min(Float(totalDist) - 14.0, tarn.courseDist - tarn.radiusAlong * 0.36))
                if let bLoop = findClearTarnSwimLoop(
                    tarn: tarn,
                    center: beavCenter2,
                    courseD: beavCenterD,
                    maxA: min(tarn.radiusAlong * 0.16, 3.8),
                    maxB: min(tarn.radiusAcross * 0.16, 2.2),
                    clearanceRadius: 0.60,
                    reservedLoops: reservedTarnLoops
                ) {
                    reservedTarnLoops.append((beavCenter2, bLoop.a, bLoop.b, 0.60))
                    let bScale: Float = 1.16 + hash21(tSeed, 63.7) * 0.18
                    appendWaterWildlife(
                        species: .beaver,
                        position: SIMD3<Float>(beavCenter2.x, tarn.waterY - 0.19 * bScale, beavCenter2.y),
                        scale: bScale,
                        yaw: atan2(tarn.forward.x, -tarn.forward.y),
                        loopMajorR: bLoop.a,
                        phase: tSeed * 1.87,
                        courseDistance: beavCenterD,
                        densityThreshold: beavThresh,
                        hueShift: (hash21(tSeed, 77.3) - 0.5) * 0.55,
                        animSpeed: 0.92 + hash21(tSeed, 81.9) * 0.18,
                        poseParams: SIMD4<Float>(2.0, 1.0, 0.0, bLoop.b)
                    )
                }
                if hash21(tSeed * 3.1, 88.7) > 0.42 {
                    let beavAng = nearBaseAng - 0.68 + (hash21(tSeed, 51.3) - 0.5) * 0.45
                    let shorePt = tarnPoint(tarn, angle: beavAng, rFrac: 1.07)
                    let outDir = simd_normalize(shorePt.pos2 - tarn.center)
                    if let bank = sampleBankPlacement(near: shorePt.pos2, outwardDir: outDir, courseD: shorePt.courseD, waterY: tarn.waterY, clearanceRadius: 0.55) {
                        let toLake = simd_normalize(tarn.center - SIMD2<Float>(bank.pos.x, bank.pos.z))
                        appendWaterWildlife(
                            species: .beaver,
                            position: SIMD3<Float>(bank.pos.x, bank.pos.y - 0.01, bank.pos.z),
                            scale: 1.14 + hash21(tSeed + 4.0, 63.7) * 0.18,
                            yaw: atan2(toLake.x, -toLake.y) - 0.45,
                            loopMajorR: 0.0,
                            phase: tSeed * 2.41,
                            courseDistance: bank.courseD,
                            densityThreshold: min(0.99, beavThresh + 0.11),
                            hueShift: (hash21(tSeed + 4.0, 77.3) - 0.5) * 0.55,
                            animSpeed: 1.0,
                            poseParams: SIMD4<Float>(2.0, 0.0, 0.0, 0.0)
                        )
                    }
                }
            }

            // 6. Muskrats (compact far-downstream cove swimmer + occasional shoreline muskrat on ~75% of tarns!)
            if hash21(tSeed * 7.9, 53.7) > 0.25 {
                let muskThresh = nextThreshold(for: .muskrat, seed: tSeed * 8.3, priorityBoost: 0.20)
                let muskCenter2 = tarn.center + tarn.forward * (tarn.radiusAlong * 0.34) - tarn.right * (nearSign * tarn.radiusAcross * 0.30)
                let muskCenterD = max(14.0, min(Float(totalDist) - 14.0, tarn.courseDist + tarn.radiusAlong * 0.34))
                if let mLoop = findClearTarnSwimLoop(
                    tarn: tarn,
                    center: muskCenter2,
                    courseD: muskCenterD,
                    maxA: min(tarn.radiusAlong * 0.12, 2.8),
                    maxB: min(tarn.radiusAcross * 0.12, 1.5),
                    clearanceRadius: 0.42,
                    reservedLoops: reservedTarnLoops
                ) {
                    reservedTarnLoops.append((muskCenter2, mLoop.a, mLoop.b, 0.42))
                    let mScale: Float = 1.22 + hash21(tSeed, 47.3) * 0.20
                    appendWaterWildlife(
                        species: .muskrat,
                        position: SIMD3<Float>(muskCenter2.x, tarn.waterY - 0.115 * mScale, muskCenter2.y),
                        scale: mScale,
                        yaw: atan2(tarn.forward.x, -tarn.forward.y),
                        loopMajorR: mLoop.a,
                        phase: tSeed * 2.63,
                        courseDistance: muskCenterD,
                        densityThreshold: muskThresh,
                        hueShift: (hash21(tSeed, 69.1) - 0.5) * 0.55,
                        animSpeed: 0.95 + hash21(tSeed, 73.9) * 0.24,
                        poseParams: SIMD4<Float>(3.0, 1.0, 0.0, mLoop.b)
                    )
                }
                if hash21(tSeed * 4.3, 61.7) > 0.50 {
                    let muskAng = nearBaseAng + 0.58 + (hash21(tSeed, 39.1) - 0.5) * 0.40
                    let mBankPt = tarnPoint(tarn, angle: muskAng + 0.14, rFrac: 1.06)
                    let outDir = simd_normalize(mBankPt.pos2 - tarn.center)
                    if let bank = sampleBankPlacement(near: mBankPt.pos2, outwardDir: outDir, courseD: mBankPt.courseD, waterY: tarn.waterY, clearanceRadius: 0.40) {
                        let toLake = simd_normalize(tarn.center - SIMD2<Float>(bank.pos.x, bank.pos.z))
                        appendWaterWildlife(
                            species: .muskrat,
                            position: SIMD3<Float>(bank.pos.x, bank.pos.y - 0.008, bank.pos.z),
                            scale: 1.20 + hash21(tSeed + 5.0, 47.3) * 0.18,
                            yaw: atan2(toLake.x, -toLake.y) + 0.35,
                            loopMajorR: 0.0,
                            phase: tSeed * 2.91,
                            courseDistance: bank.courseD,
                            densityThreshold: min(0.99, muskThresh + 0.12),
                            hueShift: (hash21(tSeed + 5.0, 69.1) - 0.5) * 0.55,
                            animSpeed: 1.0,
                            poseParams: SIMD4<Float>(3.0, 0.0, 0.0, 0.0)
                        )
                    }
                }
            }
        }

        // Helper: shortest distance from point p to segment (a, b) with interpolated half-width
        func distanceToWaterSegment(
            _ p: SIMD2<Float>,
            a: SIMD2<Float>,
            b: SIMD2<Float>,
            hwA: Float,
            hwB: Float
        ) -> (dist: Float, halfWidth: Float) {
            let ab = b - a
            let lenSq = simd_length_squared(ab)
            let t = lenSq > 1e-6 ? max(0.0, min(1.0, simd_dot(p - a, ab) / lenSq)) : 0.0
            let closest = a + ab * t
            return (simd_length(p - closest), hwA + (hwB - hwA) * t)
        }

        // 9B. Flowing Rivers, Wet Tributary Creeks & Alpine Meltwater Streams (Forest Valley & Alpine High!)
        var chanSeed: Float = 3100.0
        for channel in query.waterChannels {
            let nodes = channel.nodes
            guard nodes.count >= 4 else { continue }
            let stepIdx = channel.isMainRiver ? 3 : 4
            var i = 2
            while i < nodes.count - 2 {
                let prev = nodes[i - 1]
                let curr = nodes[i]
                let next = nodes[i + 1]
                chanSeed += 1.0

                let cD = curr.courseDistance
                if cD < 18.0 || cD > Float(totalDist) - 18.0 || curr.halfWidth < 0.85 {
                    i += stepIdx
                    continue
                }
                if !isWaterRoadClear(curr.position, courseD: cD, minClearance: 9.0) {
                    i += stepIdx
                    continue
                }
                // Keep bridge spans clear of floating mid-arch spawns while allowing downstream stream pools!
                if !channel.isMainRiver && isNearBridge(cD, margin: 7.0) {
                    let bs = course.sample(atDistance: Double(cD))
                    if simd_distance(curr.position, SIMD2<Float>(bs.position.x, bs.position.z)) < 11.5 {
                        i += stepIdx
                        continue
                    }
                }

                let vIn = curr.position - prev.position
                let vOut = next.position - curr.position
                let lenIn = simd_length(vIn)
                let lenOut = simd_length(vOut)
                guard lenIn > 1.0 && lenOut > 1.0 else {
                    i += stepIdx
                    continue
                }
                let tIn = vIn / lenIn
                let tOut = vOut / lenOut
                let straightness = simd_dot(tIn, tOut)
                let tang = simd_normalize(tIn + tOut) // strictly DOWNSTREAM tangent
                let across = SIMD2<Float>(-tang.y, tang.x)
                let spanLen = lenIn + lenOut
                let slopeIn = max(0.0, (prev.waterY - curr.waterY) / lenIn)
                let slopeOut = max(0.0, (curr.waterY - next.waterY) / lenOut)
                let localSlope = max(0.0, (prev.waterY - next.waterY) / max(1.0, spanLen))

                // Determine which bank faces the road (so shore waders & basking animals are extra visible!)
                let s = course.sample(atDistance: Double(cD))
                let toRoad2 = SIMD2<Float>(s.position.x, s.position.z) - curr.position
                let nearBankSign: Float = simd_dot(across, toRoad2) >= 0 ? 1.0 : -1.0

                let hRole = hash21(chanSeed * 2.9, cD * 0.017)
                let hSide = hash21(chanSeed * 4.7, 19.3)
                let hVar  = hash21(chanSeed * 6.1, 37.9)
                let hHue  = hash21(chanSeed * 8.3, 53.1)
                let bankSign: Float = (hSide < 0.68) ? nearBankSign : -nearBankSign

                // Verified river-reach swimming ellipse:
                // - Rejects waterfall/step-pool segments individually (`slopeIn` and `slopeOut`)
                // - Bounds slope-break vertical error `<= 0.06m` along the entire excursion
                // - Checks ALL 8 ellipse points against exact 2-segment channel polyline width, road clearance & boulder obstacles!
                func riverSwimBounds(
                    center: SIMD2<Float>,
                    maxMajor: Float,
                    maxMinor: Float,
                    maxAllowedSlope: Float,
                    clearanceRadius: Float
                ) -> (a: Float, b: Float)? {
                    guard straightness > 0.78 else { return nil }
                    let waterfallCap: Float = channel.isMainRiver ? 0.095 : 0.060
                    guard slopeIn < waterfallCap, slopeOut < waterfallCap,
                          max(slopeIn, slopeOut) <= maxAllowedSlope else {
                        return nil
                    }
                    let minHW = min(prev.halfWidth, min(curr.halfWidth, next.halfWidth))
                    guard minHW >= 1.35 else { return nil }
                    // Exact worst-case upstream/downstream vertical deviation from length-weighted `localSlope`
                    let maxSlopeDev = max(abs(slopeIn - localSlope), abs(slopeOut - localSlope))
                    let slopeSafeA: Float = maxSlopeDev > 1e-4 ? (0.06 / maxSlopeDev) : maxMajor
                    let baseA = min(min(spanLen * 0.28, maxMajor), slopeSafeA)
                    let baseB = min(minHW * 0.32, maxMinor)
                    guard baseA >= 1.35 && baseB >= 0.40 else { return nil }

                    for shrink: Float in [1.0, 0.74, 0.52] {
                        let a = baseA * shrink
                        let b = baseB * shrink
                        guard a >= 1.25 && b >= 0.36 else { continue }
                        var ok = true
                        for sIdx in 0..<8 {
                            let th = Float(sIdx) * (.pi * 0.25)
                            let pt = center + tang * (cos(th) * a) + across * (sin(th) * b)
                            let d0 = distanceToWaterSegment(pt, a: prev.position, b: curr.position, hwA: prev.halfWidth, hwB: curr.halfWidth)
                            let d1 = distanceToWaterSegment(pt, a: curr.position, b: next.position, hwA: curr.halfWidth, hwB: next.halfWidth)
                            let best = d0.dist <= d1.dist ? d0 : d1
                            if best.dist > best.halfWidth * 0.76 {
                                ok = false
                                break
                            }
                            let ptD = projectCourseDistance(baseD: cD, from: curr.position, to: pt)
                            if !isWaterRoadClear(pt, courseD: ptD, minClearance: 8.5)
                                || !isClearOfObstacles(pt, clearanceRadius: clearanceRadius, courseD: ptD) {
                                ok = false
                                break
                            }
                            if let mesh = terrainMesh {
                                let ptWaterY = curr.waterY - (cos(th) * a) * localSlope
                                guard let hit = mesh.sampleSurface(at: pt, nearCourseDist: ptD),
                                      hit.y < ptWaterY - 0.16 else {
                                    ok = false
                                    break
                                }
                            }
                        }
                        if ok { return (a, b) }
                    }
                    return nil
                }

                if channel.isMainRiver {
                    // Main Valley River (Forest Valley): rich alternating ecosystem of all 6 water species!
                    if hRole < 0.18 {
                        // Great Blue Heron stalking in verified shallow river margin / gravel bar!
                        let offset = curr.halfWidth * (0.86 + hVar * 0.14)
                        let outDir = across * bankSign
                        let p2 = curr.position + outDir * offset
                        let scale: Float = 1.08 + hVar * 0.18
                        if let placed = sampleWaterEdgePlacement(at: p2, outwardDir: outDir, courseD: cD, waterY: curr.waterY, maxWadeDepth: 0.32 * scale, clearanceRadius: 0.48) {
                            let inward = -outDir
                            let yaw = atan2(inward.x, -inward.y) + (hHue - 0.5) * 0.75
                            appendWaterWildlife(
                                species: .heron,
                                position: placed.pos,
                                scale: scale,
                                yaw: yaw,
                                loopMajorR: 0.0,
                                phase: chanSeed * 1.23,
                                courseDistance: placed.courseD,
                                densityThreshold: nextThreshold(for: .heron, seed: chanSeed * 3.1, priorityBoost: 0.18),
                                hueShift: (hHue - 0.5) * 0.6,
                                animSpeed: 0.92 + hVar * 0.20,
                                poseParams: SIMD4<Float>(0.0, 0.0, 0.14, 0.0)
                            )
                        }
                    } else if hRole < 0.35 {
                        // White Ibis foraging pair/trio on verified shallow cobble bar (preserving exact longitudinal separation!)
                        let count = 2 + (hVar > 0.58 ? 1 : 0)
                        let baseThresh = nextThreshold(for: .ibis, seed: chanSeed * 3.7, priorityBoost: 0.18)
                        let outDir = across * bankSign
                        for k in 0..<count {
                            let fk = Float(k)
                            let alongOff = (fk - Float(count - 1) * 0.5) * 1.55
                            let offset = curr.halfWidth * (0.90 + hash21(chanSeed + fk * 3.1, 11.7) * 0.12)
                            let p2 = curr.position + tang * alongOff + outDir * offset
                            let ptD = projectCourseDistance(baseD: cD, from: curr.position, to: p2)
                            let scale: Float = 1.10 + hash21(chanSeed + fk * 5.3, 29.1) * 0.18
                            let localWaterY = curr.waterY - alongOff * localSlope
                            guard let placed = sampleWaterEdgePlacement(at: p2, outwardDir: outDir, courseD: ptD, waterY: localWaterY, maxWadeDepth: 0.18 * scale, clearanceRadius: 0.36) else { continue }
                            let inward = -outDir
                            let yaw = atan2(inward.x, -inward.y) + (hash21(chanSeed + fk * 7.1, 41.3) - 0.5) * 1.4
                            appendWaterWildlife(
                                species: .ibis,
                                position: placed.pos,
                                scale: scale,
                                yaw: yaw,
                                loopMajorR: 0.0,
                                phase: chanSeed * 1.47 + fk * 1.55,
                                courseDistance: placed.courseD,
                                densityThreshold: min(0.99, baseThresh + fk * 0.065),
                                hueShift: (hHue - 0.5) * 0.45,
                                animSpeed: 0.92 + fk * 0.08,
                                poseParams: SIMD4<Float>(1.0, 0.0, 0.07, 0.0)
                            )
                        }
                    } else if hRole < 0.54 {
                        // Canada Geese: swimming gaggle on calm reaches (shared omega + phase gap!) OR grazing on riverbank!
                        if hVar < 0.72, let bounds = riverSwimBounds(center: curr.position, maxMajor: 6.2, maxMinor: 2.2, maxAllowedSlope: 0.050, clearanceRadius: 0.55) {
                            let desiredCount = 2 + Int(hHue * 2.4)
                            let layout = maxNonOverlappingSwimmers(a: bounds.a, b: bounds.b, desiredCount: desiredCount, minSeparation: 1.15)
                            let baseThresh = nextThreshold(for: .goose, seed: chanSeed * 4.3, priorityBoost: 0.20)
                            let downYaw = atan2(tang.x, -tang.y)
                            let sharedSpd: Float = 0.94 + hVar * 0.14
                            for k in 0..<layout.count {
                                let fk = Float(k)
                                let hk = hash21(chanSeed + fk * 4.1, 17.3)
                                let scale: Float = 1.10 + hk * 0.16
                                appendWaterWildlife(
                                    species: .goose,
                                    position: SIMD3<Float>(curr.position.x, curr.waterY - 0.22 * scale, curr.position.y),
                                    scale: scale,
                                    yaw: downYaw,
                                    loopMajorR: bounds.a,
                                    phase: chanSeed * 1.11 + fk * layout.deltaPhase,
                                    courseDistance: cD,
                                    densityThreshold: min(0.99, baseThresh + fk * 0.06),
                                    hueShift: (hk - 0.5) * 0.6,
                                    animSpeed: sharedSpd,
                                    waterSlope: localSlope,
                                    poseParams: SIMD4<Float>(0.0, 1.0, 0.0, bounds.b)
                                )
                            }
                        } else {
                            let outDir = across * bankSign
                            let bankCand = curr.position + outDir * (curr.halfWidth + 1.4)
                            if let bank = sampleBankPlacement(near: bankCand, outwardDir: outDir, courseD: cD, waterY: curr.waterY, clearanceRadius: 0.50) {
                                let baseThresh = nextThreshold(for: .goose, seed: chanSeed * 4.3, priorityBoost: 0.14)
                                let downYaw = atan2(tang.x, -tang.y)
                                appendWaterWildlife(
                                    species: .goose,
                                    position: SIMD3<Float>(bank.pos.x, bank.pos.y - 0.01, bank.pos.z),
                                    scale: 1.08 + hVar * 0.16,
                                    yaw: downYaw + (hHue - 0.5) * 1.8,
                                    loopMajorR: 0.0,
                                    phase: chanSeed * 1.73,
                                    courseDistance: bank.courseD,
                                    densityThreshold: baseThresh,
                                    hueShift: (hHue - 0.5) * 0.55,
                                    animSpeed: 0.95,
                                    poseParams: SIMD4<Float>(0.0, 0.0, 0.0, 0.0)
                                )
                            }
                        }
                    } else if hRole < 0.72 {
                        // River Otters: lively sinuous swimmers (shared omega + wide phase gap!) or basking on sunlit gravel bars!
                        let otterThresh = nextThreshold(for: .otter, seed: chanSeed * 5.1, priorityBoost: 0.20)
                        if hVar < 0.68, let bounds = riverSwimBounds(center: curr.position, maxMajor: 6.8, maxMinor: 2.0, maxAllowedSlope: 0.075, clearanceRadius: 0.65) {
                            let desiredPair = hHue > 0.42 ? 2 : 1
                            let layout = maxNonOverlappingSwimmers(a: bounds.a, b: bounds.b, desiredCount: desiredPair, minSeparation: 1.45)
                            let downYaw = atan2(tang.x, -tang.y)
                            let sharedSpd: Float = 0.96 + hVar * 0.22
                            for k in 0..<layout.count {
                                let fk = Float(k)
                                let scale: Float = (1.18 - fk * 0.08) + hVar * 0.16
                                appendWaterWildlife(
                                    species: .otter,
                                    position: SIMD3<Float>(curr.position.x, curr.waterY - 0.20 * scale, curr.position.y),
                                    scale: scale,
                                    yaw: downYaw,
                                    loopMajorR: bounds.a,
                                    phase: chanSeed * 1.57 - fk * layout.deltaPhase,
                                    courseDistance: cD,
                                    densityThreshold: min(0.99, otterThresh + fk * 0.08),
                                    hueShift: (hHue - 0.5) * 0.55,
                                    animSpeed: sharedSpd,
                                    waterSlope: localSlope,
                                    poseParams: SIMD4<Float>(1.0, 1.0, 1.0, bounds.b)
                                )
                            }
                        } else {
                            let outDir = across * bankSign
                            let bankCand = curr.position + outDir * (curr.halfWidth + 1.1)
                            if let bank = sampleBankPlacement(near: bankCand, outwardDir: outDir, courseD: cD, waterY: curr.waterY, clearanceRadius: 0.55) {
                                let inward = -outDir
                                appendWaterWildlife(
                                    species: .otter,
                                    position: SIMD3<Float>(bank.pos.x, bank.pos.y - 0.01, bank.pos.z),
                                    scale: 1.18 + hVar * 0.16,
                                    yaw: atan2(inward.x, -inward.y) + (hHue - 0.5) * 1.2,
                                    loopMajorR: 0.0,
                                    phase: chanSeed * 1.91,
                                    courseDistance: bank.courseD,
                                    densityThreshold: otterThresh,
                                    hueShift: (hHue - 0.5) * 0.55,
                                    animSpeed: 1.0,
                                    poseParams: SIMD4<Float>(1.0, 0.0, 0.0, 0.0)
                                )
                            }
                        }
                    } else if hRole < 0.87 {
                        // Beavers: calm-reach swimmers with broad flat paddle tail OR riverbank gnawers!
                        let beavThresh = nextThreshold(for: .beaver, seed: chanSeed * 5.9, priorityBoost: 0.18)
                        if hVar < 0.62, let bounds = riverSwimBounds(center: curr.position, maxMajor: 5.0, maxMinor: 1.8, maxAllowedSlope: 0.045, clearanceRadius: 0.60) {
                            let scale: Float = 1.16 + hVar * 0.18
                            appendWaterWildlife(
                                species: .beaver,
                                position: SIMD3<Float>(curr.position.x, curr.waterY - 0.19 * scale, curr.position.y),
                                scale: scale,
                                yaw: atan2(tang.x, -tang.y),
                                loopMajorR: bounds.a,
                                phase: chanSeed * 1.79,
                                courseDistance: cD,
                                densityThreshold: beavThresh,
                                hueShift: (hHue - 0.5) * 0.55,
                                animSpeed: 0.90 + hVar * 0.18,
                                waterSlope: localSlope,
                                poseParams: SIMD4<Float>(2.0, 1.0, 0.0, bounds.b)
                            )
                        } else {
                            let outDir = across * bankSign
                            let bankCand = curr.position + outDir * (curr.halfWidth + 1.2)
                            if let bank = sampleBankPlacement(near: bankCand, outwardDir: outDir, courseD: cD, waterY: curr.waterY, clearanceRadius: 0.55) {
                                let inward = -outDir
                                appendWaterWildlife(
                                    species: .beaver,
                                    position: SIMD3<Float>(bank.pos.x, bank.pos.y - 0.01, bank.pos.z),
                                    scale: 1.16 + hVar * 0.18,
                                    yaw: atan2(inward.x, -inward.y) + (hHue - 0.5) * 1.0,
                                    loopMajorR: 0.0,
                                    phase: chanSeed * 2.09,
                                    courseDistance: bank.courseD,
                                    densityThreshold: beavThresh,
                                    hueShift: (hHue - 0.5) * 0.55,
                                    animSpeed: 1.0,
                                    poseParams: SIMD4<Float>(2.0, 0.0, 0.0, 0.0)
                                )
                            }
                        }
                    } else {
                        // Muskrats: compact bank-hugging river swimmers & water-edge foragers!
                        let muskThresh = nextThreshold(for: .muskrat, seed: chanSeed * 6.7, priorityBoost: 0.18)
                        let outDir = across * bankSign
                        let marginCenter = curr.position + outDir * max(0.0, curr.halfWidth * 0.30)
                        if hVar < 0.65, let bounds = riverSwimBounds(center: marginCenter, maxMajor: 3.8, maxMinor: 1.0, maxAllowedSlope: 0.055, clearanceRadius: 0.42) {
                            let scale: Float = 1.22 + hVar * 0.20
                            appendWaterWildlife(
                                species: .muskrat,
                                position: SIMD3<Float>(marginCenter.x, curr.waterY - 0.115 * scale, marginCenter.y),
                                scale: scale,
                                yaw: atan2(tang.x, -tang.y),
                                loopMajorR: bounds.a,
                                phase: chanSeed * 2.33,
                                courseDistance: cD,
                                densityThreshold: muskThresh,
                                hueShift: (hHue - 0.5) * 0.55,
                                animSpeed: 0.96 + hVar * 0.24,
                                waterSlope: localSlope,
                                poseParams: SIMD4<Float>(3.0, 1.0, 0.0, bounds.b)
                            )
                        } else {
                            let bankCand = curr.position + outDir * (curr.halfWidth + 0.85)
                            if let bank = sampleBankPlacement(near: bankCand, outwardDir: outDir, courseD: cD, waterY: curr.waterY, clearanceRadius: 0.40) {
                                let inward = -outDir
                                appendWaterWildlife(
                                    species: .muskrat,
                                    position: SIMD3<Float>(bank.pos.x, bank.pos.y - 0.008, bank.pos.z),
                                    scale: 1.22 + hVar * 0.20,
                                    yaw: atan2(inward.x, -inward.y) + (hHue - 0.5) * 1.2,
                                    loopMajorR: 0.0,
                                    phase: chanSeed * 2.51,
                                    courseDistance: bank.courseD,
                                    densityThreshold: muskThresh,
                                    hueShift: (hHue - 0.5) * 0.55,
                                    animSpeed: 1.0,
                                    poseParams: SIMD4<Float>(3.0, 0.0, 0.0, 0.0)
                                )
                            }
                        }
                    }
                } else {
                    // Perennial Tributary Creeks (Forest Valley) & Meltwater Streams (Alpine High)!
                    // Keep placement to calmer reaches within scenic road-viewing distance (lat <= 68m)
                    let latToRoad = simd_distance(curr.position, SIMD2<Float>(s.position.x, s.position.z))
                    guard latToRoad <= 68.0 && localSlope <= 0.11 else {
                        i += stepIdx
                        continue
                    }
                    let outDir = across * bankSign
                    if hRole < 0.30 {
                        // Creek-side Great Blue Heron stalking a verified shallow edge
                        let offset = curr.halfWidth * (0.90 + hVar * 0.15)
                        let p2 = curr.position + outDir * offset
                        let scale: Float = 1.08 + hVar * 0.16
                        if let placed = sampleWaterEdgePlacement(at: p2, outwardDir: outDir, courseD: cD, waterY: curr.waterY, maxWadeDepth: 0.30 * scale, clearanceRadius: 0.48) {
                            let inward = -outDir
                            appendWaterWildlife(
                                species: .heron,
                                position: placed.pos,
                                scale: scale,
                                yaw: atan2(inward.x, -inward.y) + (hHue - 0.5) * 0.65,
                                loopMajorR: 0.0,
                                phase: chanSeed * 1.31,
                                courseDistance: placed.courseD,
                                densityThreshold: nextThreshold(for: .heron, seed: chanSeed * 2.7, priorityBoost: 0.14),
                                hueShift: (hHue - 0.5) * 0.55,
                                animSpeed: 0.94 + hVar * 0.18,
                                poseParams: SIMD4<Float>(0.0, 0.0, 0.13, 0.0)
                            )
                        }
                    } else if hRole < 0.58 {
                        // White Ibis pair probing gravelly creek edges (preserving exact longitudinal separation!)
                        let baseThresh = nextThreshold(for: .ibis, seed: chanSeed * 3.3, priorityBoost: 0.14)
                        for k in 0..<2 {
                            let fk = Float(k)
                            let alongOff = (fk - 0.5) * 1.55
                            let p2 = curr.position + tang * alongOff + outDir * (curr.halfWidth * 0.95)
                            let ptD = projectCourseDistance(baseD: cD, from: curr.position, to: p2)
                            let scale: Float = 1.10 + hVar * 0.16
                            let localWaterY = curr.waterY - alongOff * localSlope
                            guard let placed = sampleWaterEdgePlacement(at: p2, outwardDir: outDir, courseD: ptD, waterY: localWaterY, maxWadeDepth: 0.17 * scale, clearanceRadius: 0.36) else { continue }
                            let inward = -outDir
                            appendWaterWildlife(
                                species: .ibis,
                                position: placed.pos,
                                scale: scale,
                                yaw: atan2(inward.x, -inward.y) + (fk - 0.5) * 0.8,
                                loopMajorR: 0.0,
                                phase: chanSeed * 1.61 + fk * 1.4,
                                courseDistance: placed.courseD,
                                densityThreshold: min(0.99, baseThresh + fk * 0.08),
                                hueShift: (hHue - 0.5) * 0.45,
                                animSpeed: 0.95 + fk * 0.10,
                                poseParams: SIMD4<Float>(1.0, 0.0, 0.06, 0.0)
                            )
                        }
                    } else if hRole < 0.80, let bounds = riverSwimBounds(center: curr.position, maxMajor: 3.4, maxMinor: 0.95, maxAllowedSlope: 0.058, clearanceRadius: 0.60) {
                        // Playful stream-swimming River Otter on verified non-waterfall pool reaches!
                        let scale: Float = 1.18 + hVar * 0.16
                        appendWaterWildlife(
                            species: .otter,
                            position: SIMD3<Float>(curr.position.x, curr.waterY - 0.20 * scale, curr.position.y),
                            scale: scale,
                            yaw: atan2(tang.x, -tang.y),
                            loopMajorR: bounds.a,
                            phase: chanSeed * 1.93,
                            courseDistance: cD,
                            densityThreshold: nextThreshold(for: .otter, seed: chanSeed * 4.9, priorityBoost: 0.14),
                            hueShift: (hHue - 0.5) * 0.55,
                            animSpeed: 1.0 + hVar * 0.18,
                            waterSlope: localSlope,
                            poseParams: SIMD4<Float>(1.0, 1.0, 1.0, bounds.b)
                        )
                    } else if localSlope <= 0.065 {
                        // Creek-mouth Muskrat or Beaver on verified shoreline bank!
                        let isBeaver = (curr.halfWidth >= 2.1 && hVar > 0.52)
                        let sp: WildlifeSpecies = isBeaver ? .beaver : .muskrat
                        let bankCand = curr.position + outDir * (curr.halfWidth + 0.9)
                        if let bank = sampleBankPlacement(near: bankCand, outwardDir: outDir, courseD: cD, waterY: curr.waterY, clearanceRadius: isBeaver ? 0.55 : 0.40) {
                            let inward = -outDir
                            appendWaterWildlife(
                                species: sp,
                                position: SIMD3<Float>(bank.pos.x, bank.pos.y - 0.01, bank.pos.z),
                                scale: isBeaver ? (1.16 + hVar * 0.18) : (1.22 + hVar * 0.18),
                                yaw: atan2(inward.x, -inward.y) + (hHue - 0.5) * 0.9,
                                loopMajorR: 0.0,
                                phase: chanSeed * 2.17,
                                courseDistance: bank.courseD,
                                densityThreshold: nextThreshold(for: sp, seed: chanSeed * 5.7, priorityBoost: 0.12),
                                hueShift: (hHue - 0.5) * 0.55,
                                animSpeed: 1.0,
                                poseParams: SIMD4<Float>(isBeaver ? 2.0 : 3.0, 0.0, 0.0, 0.0)
                            )
                        }
                    }
                }

                i += stepIdx
            }
        }

        // Ensure every species bucket, flock plan list & ground walker plan list is strictly sorted by courseDistance!
        for sp in WildlifeSpecies.allCases {
            buckets[sp]?.sort { $0.motionParams.w < $1.motionParams.w }
            flockPlans[sp]?.sort { $0.courseDistance < $1.courseDistance }
            walkerPlans[sp]?.sort { $0.courseDistance < $1.courseDistance }
        }
        return WildlifeCourseData(instances: buckets, flockPlans: flockPlans, walkerPlans: walkerPlans, terrainQuery: query)
    }

    // MARK: - 1. Red Deer Stag (Chestnut Coat, Sculpted Z-Legs, Graceful Neck, Rigid Antlered Skull)

    private static func buildRedDeerStagMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let coatDark  = SIMD4<Float>(0.34, 0.20, 0.11, 1.0)
        let coatWarm  = SIMD4<Float>(0.50, 0.33, 0.19, 1.0)
        let rumpCream = SIMD4<Float>(0.82, 0.76, 0.64, 1.0)
        let hoofCol   = SIMD4<Float>(0.13, 0.12, 0.11, 1.0)
        let antlerCol = SIMD4<Float>(0.76, 0.70, 0.58, 1.0)
        let noseCol   = SIMD4<Float>(0.14, 0.12, 0.12, 1.0)

        // Athletic sculpted torso with continuous spine weights w = 0.0 (pelvis) -> 0.5 (lumbar) -> 1.0 (thorax/withers)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.20,  0.76), 0.14, 0.14, rumpCream, finFur, 0.85, 0, 0.00),
                (SIMD3<Float>(0, 1.25,  0.52), 0.25, 0.25, coatWarm,  finFur, 0.95, 0, 0.08),
                (SIMD3<Float>(0, 1.21,  0.14), 0.21, 0.23, coatWarm,  finFur, 0.93, 0, 0.44),
                (SIMD3<Float>(0, 1.23, -0.22), 0.24, 0.29, coatDark,  finFur, 0.96, 0, 0.78),
                (SIMD3<Float>(0, 1.32, -0.56), 0.24, 0.30, coatDark,  finFur, 0.98, 0, 0.96),
                (SIMD3<Float>(0, 1.31, -0.76), 0.14, 0.18, coatDark,  finFur, 0.88, 0, 1.00)
            ],
            sides: 12, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )

        // Graceful arched neck (w = 0.0 -> 0.88) + 100% rigid sculpted skull & muzzle (w = 1.00, zero shear!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.36, -0.62), 0.15, 0.19, coatDark, finFur, 0.90, 2, 0.00),
                (SIMD3<Float>(0, 1.54, -0.75), 0.12, 0.15, coatDark, finFur, 0.95, 2, 0.35),
                (SIMD3<Float>(0, 1.72, -0.87), 0.10, 0.12, coatWarm, finFur, 0.99, 2, 0.68),
                (SIMD3<Float>(0, 1.88, -0.96), 0.095, 0.11, coatWarm, finFur, 1.01, 2, 0.88),
                (SIMD3<Float>(0, 1.94, -1.04), 0.096, 0.106, coatWarm, finFur, 1.02, 2, 1.00),
                (SIMD3<Float>(0, 1.88, -1.25), 0.055, 0.062, coatWarm, finFur, 1.00, 2, 1.00),
                (SIMD3<Float>(0, 1.86, -1.34), 0.036, 0.040, noseCol,  finHorn, 0.95, 2, 1.00)
            ],
            sides: 10, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
        )

        // Alert ears, glossy eyes & branching multi-tined crown antlers (rigidly locked to skull bone at w = 1.00!)
        addEyePair(
            xOffset: 0.088, y: 1.94, z: -1.08, radius: 0.022,
            chan: 2, w: 1.00, animMode: animQuadruped, into: &out
        )
        for side: Float in [-1, 1] {
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.07, 1.97, -0.97),
                to:   SIMD3<Float>(side * 0.19, 2.13, -0.94),
                r0: 0.030, r1: 0.010, sides: 6, color: coatWarm, finish: finFur, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out
            )
            // Main antler beam sweeping up & back (rigidly locked to skull bone at w = 1.00)
            let a0 = SIMD3<Float>(side * 0.05, 2.01, -0.98)
            let a1 = SIMD3<Float>(side * 0.22, 2.24, -0.96)
            let a2 = SIMD3<Float>(side * 0.36, 2.48, -0.84)
            let a3 = SIMD3<Float>(side * 0.43, 2.68, -0.78)
            addSimpleLimb(from: a0, to: a1, r0: 0.022, r1: 0.017, sides: 6, color: antlerCol, finish: finHorn, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out)
            addSimpleLimb(from: a1, to: a2, r0: 0.017, r1: 0.013, sides: 6, color: antlerCol, finish: finHorn, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out)
            addSimpleLimb(from: a2, to: a3, r0: 0.012, r1: 0.006, sides: 5, color: antlerCol, finish: finHorn, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out)
            addSimpleLimb(from: a1, to: a1 + SIMD3<Float>(side * 0.06, 0.15, -0.19), r0: 0.012, r1: 0.005, sides: 5, color: antlerCol, finish: finHorn, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out)
            addSimpleLimb(from: a2, to: a2 + SIMD3<Float>(side * 0.14, 0.19, -0.12), r0: 0.011, r1: 0.005, sides: 5, color: antlerCol, finish: finHorn, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out)
            addSimpleLimb(from: a2, to: a2 + SIMD3<Float>(side * -0.06, 0.22, 0.08), r0: 0.010, r1: 0.005, sides: 5, color: antlerCol, finish: finHorn, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out)
        }

        // Four anatomically sculpted 3-bone + hoof cervid legs (exact match to LandAnimalRigSolver.stagDef!)
        for side: Float in [-1, 1] {
            let fChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.14, 1.24, -0.48), 0.105, 0.125, coatDark, finFur, 0.85, fChan, 0.00),
                    (SIMD3<Float>(side * 0.15, 1.06, -0.42), 0.086, 0.102, coatDark, finFur, 0.88, fChan, 0.16),
                    (SIMD3<Float>(side * 0.16, 0.88, -0.36), 0.070, 0.080, coatDark, finFur, 0.90, fChan, 0.33),
                    (SIMD3<Float>(side * 0.16, 0.69, -0.40), 0.052, 0.058, coatWarm, finFur, 0.91, fChan, 0.50),
                    (SIMD3<Float>(side * 0.16, 0.50, -0.44), 0.044, 0.050, coatWarm, finFur, 0.92, fChan, 0.66),
                    (SIMD3<Float>(side * 0.16, 0.32, -0.44), 0.032, 0.036, coatWarm, finFur, 0.92, fChan, 0.78),
                    (SIMD3<Float>(side * 0.16, 0.14, -0.44), 0.034, 0.038, coatWarm, finFur, 0.91, fChan, 0.90),
                    (SIMD3<Float>(side * 0.16, 0.06, -0.47), 0.032, 0.036, coatDark, finFur, 0.86, fChan, 0.95),
                    (SIMD3<Float>(side * 0.16, 0.00, -0.49), 0.038, 0.045, hoofCol,  finHorn, 0.70, fChan, 1.00)
                ],
                sides: 8, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
            let rChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.14, 1.22, 0.48), 0.130, 0.162, coatWarm, finFur, 0.86, rChan, 0.00),
                    (SIMD3<Float>(side * 0.155, 1.04, 0.41), 0.114, 0.142, coatWarm, finFur, 0.88, rChan, 0.16),
                    (SIMD3<Float>(side * 0.17, 0.86, 0.34), 0.092, 0.110, coatWarm, finFur, 0.90, rChan, 0.33),
                    (SIMD3<Float>(side * 0.165, 0.67, 0.48), 0.064, 0.076, coatWarm, finFur, 0.91, rChan, 0.50),
                    (SIMD3<Float>(side * 0.16, 0.48, 0.62), 0.048, 0.060, coatWarm, finFur, 0.92, rChan, 0.66),
                    (SIMD3<Float>(side * 0.16, 0.31, 0.58), 0.034, 0.038, coatWarm, finFur, 0.92, rChan, 0.78),
                    (SIMD3<Float>(side * 0.16, 0.14, 0.54), 0.034, 0.038, coatWarm, finFur, 0.91, rChan, 0.90),
                    (SIMD3<Float>(side * 0.16, 0.06, 0.51), 0.032, 0.036, coatDark, finFur, 0.86, rChan, 0.95),
                    (SIMD3<Float>(side * 0.16, 0.00, 0.48), 0.038, 0.045, hoofCol,  finHorn, 0.70, rChan, 1.00)
                ],
                sides: 8, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
        }

        // Articulated cream deer tail (lifts cleanly as alert/fleeing flag!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.24, 0.74), 0.048, 0.044, rumpCream, finFur, 0.90, -2, 0.00),
                (SIMD3<Float>(0, 1.14, 0.80), 0.040, 0.034, rumpCream, finFur, 0.94, -2, 0.45),
                (SIMD3<Float>(0, 1.04, 0.85), 0.022, 0.018, rumpCream, finFur, 0.98, -2, 1.00)
            ],
            sides: 6, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
        )
        return out
    }

    // MARK: - 2. Alpine Ibex (Stocky Mountain Goat with Z-Climbing Legs & Rigid Sweeping Horns)

    private static func buildAlpineIbexMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let coatGrey  = SIMD4<Float>(0.46, 0.43, 0.38, 1.0)
        let coatDark  = SIMD4<Float>(0.26, 0.23, 0.20, 1.0)
        let hornCol   = SIMD4<Float>(0.28, 0.25, 0.22, 1.0)
        let hoofCol   = SIMD4<Float>(0.12, 0.11, 0.10, 1.0)

        // Stocky muscular mountain-goat torso with continuous spine weights w = 0.0 -> 1.0
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.86,  0.54), 0.14, 0.14, coatGrey, finFur, 0.86, 0, 0.00),
                (SIMD3<Float>(0, 0.89,  0.34), 0.22, 0.23, coatGrey, finFur, 0.95, 0, 0.12),
                (SIMD3<Float>(0, 0.87,  0.02), 0.21, 0.23, coatGrey, finFur, 0.94, 0, 0.50),
                (SIMD3<Float>(0, 0.92, -0.34), 0.24, 0.26, coatDark, finFur, 0.97, 0, 0.88),
                (SIMD3<Float>(0, 0.95, -0.52), 0.15, 0.18, coatDark, finFur, 0.90, 0, 1.00)
            ],
            sides: 11, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )

        // Thick neck (w = 0.0 -> 0.86) + rigid bearded head & muzzle (w = 1.00)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.96, -0.46), 0.14, 0.16, coatDark, finFur, 0.92, 2, 0.00),
                (SIMD3<Float>(0, 1.12, -0.58), 0.105, 0.125, coatGrey, finFur, 0.98, 2, 0.52),
                (SIMD3<Float>(0, 1.22, -0.68), 0.092, 0.100, coatGrey, finFur, 1.01, 2, 0.86),
                (SIMD3<Float>(0, 1.24, -0.74), 0.090, 0.096, coatGrey, finFur, 1.02, 2, 1.00),
                (SIMD3<Float>(0, 1.17, -0.92), 0.048, 0.056, coatDark, finFur, 0.98, 2, 1.00)
            ],
            sides: 9, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
        )
        addSimpleLimb(from: SIMD3<Float>(0, 1.14, -0.82), to: SIMD3<Float>(0, 1.00, -0.84), r0: 0.032, r1: 0.010, sides: 6, color: coatDark, finish: finFur, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out)
        addEyePair(
            xOffset: 0.080, y: 1.24, z: -0.76, radius: 0.020,
            chan: 2, w: 1.00, animMode: animQuadruped, into: &out
        )

        // Iconic sweeping backward-curved Alpine Ibex horns & ears (rigid skull w = 1.00!)
        for side: Float in [-1, 1] {
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.06, 1.25, -0.69),
                to:   SIMD3<Float>(side * 0.16, 1.31, -0.66),
                r0: 0.024, r1: 0.009, sides: 5, color: coatDark, finish: finFur, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out
            )
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.04, 1.30, -0.68), 0.035, 0.039, hornCol, finHorn, 0.92, 2, 1.00),
                    (SIMD3<Float>(side * 0.11, 1.54, -0.58), 0.031, 0.035, hornCol, finHorn, 0.98, 2, 1.00),
                    (SIMD3<Float>(side * 0.19, 1.66, -0.34), 0.025, 0.029, hornCol, finHorn, 1.00, 2, 1.00),
                    (SIMD3<Float>(side * 0.24, 1.56, -0.10), 0.015, 0.018, hornCol, finHorn, 1.00, 2, 1.00),
                    (SIMD3<Float>(side * 0.26, 1.40,  0.04), 0.007, 0.008, hornCol, finHorn, 0.95, 2, 1.00)
                ],
                sides: 7, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
            )
        }

        // Sturdy articulated 3-bone climbing legs (exact match to LandAnimalRigSolver.ibexDef!)
        for side: Float in [-1, 1] {
            let fChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.13, 0.86, -0.35), 0.084, 0.096, coatDark, finFur, 0.86, fChan, 0.00),
                    (SIMD3<Float>(side * 0.14, 0.73, -0.30), 0.072, 0.080, coatDark, finFur, 0.88, fChan, 0.16),
                    (SIMD3<Float>(side * 0.15, 0.60, -0.26), 0.060, 0.066, coatDark, finFur, 0.90, fChan, 0.33),
                    (SIMD3<Float>(side * 0.145, 0.48, -0.30), 0.050, 0.055, coatDark, finFur, 0.91, fChan, 0.50),
                    (SIMD3<Float>(side * 0.14, 0.36, -0.34), 0.046, 0.050, coatDark, finFur, 0.91, fChan, 0.66),
                    (SIMD3<Float>(side * 0.14, 0.23, -0.34), 0.040, 0.043, coatDark, finFur, 0.90, fChan, 0.78),
                    (SIMD3<Float>(side * 0.14, 0.11, -0.34), 0.039, 0.042, coatDark, finFur, 0.88, fChan, 0.90),
                    (SIMD3<Float>(side * 0.14, 0.05, -0.36), 0.038, 0.041, coatDark, finFur, 0.84, fChan, 0.95),
                    (SIMD3<Float>(side * 0.14, 0.00, -0.38), 0.041, 0.046, hoofCol,  finHorn, 0.70, fChan, 1.00)
                ],
                sides: 7, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
            let rChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.12, 0.86, 0.35), 0.106, 0.124, coatGrey, finFur, 0.86, rChan, 0.00),
                    (SIMD3<Float>(side * 0.135, 0.73, 0.29), 0.092, 0.106, coatGrey, finFur, 0.88, rChan, 0.16),
                    (SIMD3<Float>(side * 0.15, 0.61, 0.24), 0.078, 0.088, coatGrey, finFur, 0.90, rChan, 0.33),
                    (SIMD3<Float>(side * 0.15, 0.48, 0.35), 0.058, 0.066, coatDark, finFur, 0.91, rChan, 0.50),
                    (SIMD3<Float>(side * 0.15, 0.35, 0.46), 0.048, 0.056, coatDark, finFur, 0.92, rChan, 0.66),
                    (SIMD3<Float>(side * 0.15, 0.23, 0.43), 0.041, 0.046, coatDark, finFur, 0.90, rChan, 0.78),
                    (SIMD3<Float>(side * 0.15, 0.11, 0.40), 0.040, 0.044, coatDark, finFur, 0.88, rChan, 0.90),
                    (SIMD3<Float>(side * 0.15, 0.05, 0.38), 0.039, 0.043, coatDark, finFur, 0.84, rChan, 0.95),
                    (SIMD3<Float>(side * 0.15, 0.00, 0.36), 0.041, 0.046, hoofCol,  finHorn, 0.70, rChan, 1.00)
                ],
                sides: 7, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
        }
        addSimpleLimb(
            from: SIMD3<Float>(0, 0.88, 0.52),
            to:   SIMD3<Float>(0, 0.98, 0.64),
            r0: 0.034, r1: 0.015, sides: 6, color: coatDark, finish: finFur, chan: -2, w0: 0.0, w1: 1.0, animMode: animQuadruped, into: &out
        )
        return out
    }

    // MARK: - 3. Brown Bear (Grizzled Rocky Mountain Grizzly with Sculpted Hump, Proud Head/Ears & Plantigrade Paws)

    private static func buildBrownBearMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        // Grizzled ("silver-tip") Rocky Mountain grizzly palette: rich golden-chestnut dorsal/hump,
        // warm chestnut flanks, dark chocolate legs/brisket (never crushed black in shade), light tan muzzle & inner ears!
        let furSilverTip = SIMD4<Float>(0.53, 0.38, 0.24, 1.0)
        let furChestnut  = SIMD4<Float>(0.41, 0.27, 0.16, 1.0)
        let furChocolate = SIMD4<Float>(0.29, 0.19, 0.12, 1.0)
        let furMuzzle    = SIMD4<Float>(0.51, 0.39, 0.27, 1.0)
        let noseCol      = SIMD4<Float>(0.09, 0.08, 0.08, 1.0)
        let clawCol      = SIMD4<Float>(0.68, 0.61, 0.48, 1.0)

        // 1. Sculpted 8-station grizzly torso with prominent shoulder hump, mid-back dip, deep chest & heavy haunches!
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.90,  0.96), 0.22, 0.21, furChestnut,  finFurShaggy, 0.84, 0, 0.00),
                (SIMD3<Float>(0, 1.03,  0.72), 0.42, 0.41, furChestnut,  finFurShaggy, 0.94, 0, 0.10),
                (SIMD3<Float>(0, 1.07,  0.46), 0.46, 0.45, furSilverTip, finFurShaggy, 0.97, 0, 0.24),
                (SIMD3<Float>(0, 1.04,  0.12), 0.44, 0.45, furSilverTip, finFurShaggy, 0.96, 0, 0.48),
                (SIMD3<Float>(0, 1.11, -0.20), 0.48, 0.49, furSilverTip, finFurShaggy, 0.99, 0, 0.70),
                (SIMD3<Float>(0, 1.21, -0.48), 0.51, 0.54, furSilverTip, finFurShaggy, 1.02, 0, 0.86), // Prominent muscular grizzly shoulder hump!
                (SIMD3<Float>(0, 1.15, -0.74), 0.42, 0.44, furChestnut,  finFurShaggy, 0.97, 0, 0.96),
                (SIMD3<Float>(0, 1.13, -0.90), 0.31, 0.32, furChestnut,  finFurShaggy, 0.93, 0, 1.00)
            ],
            sides: 14, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )

        // Sculpted muscular dorsal grizzly shoulder hump ridge (adds ~8 cm scapular silhouette above the barrel torso!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.44,  0.04), 0.20, 0.11, furSilverTip, finFurShaggy, 0.98, 0, 0.50),
                (SIMD3<Float>(0, 1.58, -0.24), 0.30, 0.16, furSilverTip, finFurShaggy, 1.02, 0, 0.72),
                (SIMD3<Float>(0, 1.65, -0.46), 0.32, 0.18, furSilverTip, finFurShaggy, 1.04, 0, 0.86),
                (SIMD3<Float>(0, 1.50, -0.76), 0.22, 0.12, furChestnut,  finFurShaggy, 0.97, 0, 0.96)
            ],
            sides: 10, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )

        // Deep shaggy chest brisket & furry lower belly (tucked cleanly between forelegs to avoid leg-swing clipping!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.72,  0.34), 0.22, 0.13, furChocolate, finFurShaggy, 0.80, 0, 0.30),
                (SIMD3<Float>(0, 0.67, -0.06), 0.25, 0.15, furChocolate, finFurShaggy, 0.82, 0, 0.60),
                (SIMD3<Float>(0, 0.71, -0.48), 0.20, 0.15, furChocolate, finFurShaggy, 0.84, 0, 0.86),
                (SIMD3<Float>(0, 0.83, -0.78), 0.17, 0.12, furChocolate, finFurShaggy, 0.86, 0, 0.98)
            ],
            sides: 10, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )

        // 2. Muscular neck (w = 0.0 -> 0.56) + proud broad dish-faced grizzly cranium & boxy muzzle (rigid skull w = 1.00!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.13, -0.84), 0.31, 0.31, furChestnut,  finFurShaggy, 0.92, 2, 0.00),
                (SIMD3<Float>(0, 1.17, -1.02), 0.27, 0.26, furChestnut,  finFurShaggy, 0.96, 2, 0.56),
                (SIMD3<Float>(0, 1.23, -1.16), 0.265, 0.245, furChestnut, finFurShaggy, 1.00, 2, 0.92), // Broad crown clear of shoulders!
                (SIMD3<Float>(0, 1.24, -1.25), 0.245, 0.225, furSilverTip, finFurShaggy, 1.02, 2, 1.00), // Prominent grizzly forehead/brow
                (SIMD3<Float>(0, 1.15, -1.36), 0.155, 0.140, furMuzzle,  finFurShaggy, 1.01, 2, 1.00), // Clean dish-faced brow stop!
                (SIMD3<Float>(0, 1.13, -1.50), 0.122, 0.112, furMuzzle,  finFurShaggy, 1.00, 2, 1.00), // Broad boxy grizzly snout
                (SIMD3<Float>(0, 1.12, -1.60), 0.094, 0.086, furMuzzle,  finFurShaggy, 0.98, 2, 1.00),
                (SIMD3<Float>(0, 1.11, -1.64), 0.068, 0.056, noseCol,    finHorn,      0.96, 2, 1.00) // Sculpted glossy black rhinarium nose!
            ],
            sides: 12, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
        )

        // Separate lower jaw & chin for a clear bear mouth silhouette (rigid skull w = 1.00)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.04, -1.24), 0.14, 0.072, furChocolate, finFurShaggy, 0.88, 2, 1.00),
                (SIMD3<Float>(0, 1.03, -1.46), 0.095, 0.052, furMuzzle,   finFurShaggy, 0.92, 2, 1.00),
                (SIMD3<Float>(0, 1.04, -1.56), 0.070, 0.040, furMuzzle,   finFurShaggy, 0.94, 2, 1.00)
            ],
            sides: 8, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )

        // Subtle sculpted cheek ruffs + forward-facing round domed bear ears with proud tan inner-ear fur!
        for side: Float in [-1, 1] {
            // Subtle warm-chestnut cheek fullness (blends smoothly into cranium without chipmunk bulge!)
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.15, 1.18, -1.11), 0.085, 0.115, furChestnut, finFurShaggy, 0.94, 2, 1.00),
                    (SIMD3<Float>(side * 0.185, 1.16, -1.20), 0.090, 0.120, furChestnut, finFurShaggy, 0.98, 2, 1.00),
                    (SIMD3<Float>(side * 0.125, 1.13, -1.29), 0.065, 0.082, furChestnut, finFurShaggy, 0.97, 2, 1.00)
                ],
                sides: 8, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
            // Forward-facing round, blunt-domed grizzly bear ear lofted along -Z so rx/ry form a true wide circular disc!
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.195, 1.455, -1.125), 0.048, 0.050, furChocolate, finFurShaggy, 0.94, 2, 1.00),
                    (SIMD3<Float>(side * 0.195, 1.455, -1.152), 0.068, 0.068, furChocolate, finFurShaggy, 0.99, 2, 1.00),
                    (SIMD3<Float>(side * 0.195, 1.455, -1.178), 0.056, 0.056, furChocolate, finFurShaggy, 1.00, 2, 1.00)
                ],
                sides: 10, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
            // Warm tan inner-ear fur patch proud of the ear's front cap (`z = -1.178`) so the round ears read clearly!
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.192, 1.450, -1.176), 0.040, 0.040, furMuzzle, finFurShaggy, 0.97, 2, 1.00),
                    (SIMD3<Float>(side * 0.192, 1.450, -1.188), 0.026, 0.026, furMuzzle, finFurShaggy, 1.01, 2, 1.00)
                ],
                sides: 8, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
        }
        // Dark glossy grizzly eyes seated right at the brow socket (~50% exposed outside the |x| ≈ 0.175 head surface)
        addEyePair(
            xOffset: 0.168, y: 1.225, z: -1.335, radius: 0.030,
            chan: 2, w: 1.00, animMode: animQuadruped, into: &out
        )

        // 3. Four powerful shaggy 3-bone plantigrade grizzly legs, broad forward paws & curved ivory grizzly claws!
        for side: Float in [-1, 1] {
            let fChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.27, 1.08, -0.48), 0.215, 0.245, furChestnut,  finFurShaggy, 0.85, fChan, 0.00),
                    (SIMD3<Float>(side * 0.30, 0.87, -0.43), 0.195, 0.215, furChestnut,  finFurShaggy, 0.88, fChan, 0.16),
                    (SIMD3<Float>(side * 0.33, 0.66, -0.38), 0.175, 0.190, furChestnut,  finFurShaggy, 0.90, fChan, 0.33),
                    (SIMD3<Float>(side * 0.315, 0.48, -0.43), 0.155, 0.168, furChocolate, finFurShaggy, 0.90, fChan, 0.50),
                    (SIMD3<Float>(side * 0.30, 0.30, -0.48), 0.140, 0.152, furChocolate, finFurShaggy, 0.89, fChan, 0.66),
                    (SIMD3<Float>(side * 0.295, 0.19, -0.50), 0.132, 0.142, furChocolate, finFurShaggy, 0.86, fChan, 0.78),
                    (SIMD3<Float>(side * 0.29, 0.08, -0.52), 0.132, 0.150, furChocolate, finFurShaggy, 0.82, fChan, 0.90),
                    (SIMD3<Float>(side * 0.285, 0.035, -0.545), 0.142, 0.168, furChocolate, finFurShaggy, 0.76, fChan, 0.96),
                    (SIMD3<Float>(side * 0.28, 0.00, -0.56), 0.145, 0.172, furChocolate, finFurShaggy, 0.70, fChan, 1.00)
                ],
                sides: 10, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
            // Broad, flat furry forepaw pad extending forward on the ground (`w = 0.96..1.00`)
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.28, 0.072, -0.54), 0.145, 0.072, furChocolate, finFurShaggy, 0.80, fChan, 0.96),
                    (SIMD3<Float>(side * 0.28, 0.058, -0.66), 0.158, 0.058, furChocolate, finFurShaggy, 0.78, fChan, 1.00),
                    (SIMD3<Float>(side * 0.28, 0.042, -0.74), 0.132, 0.040, furChocolate, finFurShaggy, 0.74, fChan, 1.00)
                ],
                sides: 9, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
            // 5 signature long curved pale-ivory grizzly digging claws!
            for cIdx in -2...2 {
                let fIdx = Float(cIdx)
                let cx = side * 0.28 + fIdx * 0.046
                let zCurve = abs(fIdx) * 0.016
                addSimpleLimb(
                    from: SIMD3<Float>(cx, 0.044, -0.72 + zCurve),
                    to:   SIMD3<Float>(cx + fIdx * 0.006, 0.005, -0.82 + zCurve),
                    r0: 0.014, r1: 0.005, sides: 5, color: clawCol, finish: finHorn, chan: fChan, w0: 0.99, w1: 1.00, animMode: animQuadruped, into: &out
                )
            }

            let rChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.23, 1.00, 0.58), 0.220, 0.260, furChestnut,  finFurShaggy, 0.86, rChan, 0.00),
                    (SIMD3<Float>(side * 0.265, 0.82, 0.52), 0.200, 0.230, furChestnut,  finFurShaggy, 0.88, rChan, 0.16),
                    (SIMD3<Float>(side * 0.30, 0.64, 0.46), 0.180, 0.198, furChestnut,  finFurShaggy, 0.90, rChan, 0.33),
                    (SIMD3<Float>(side * 0.295, 0.45, 0.55), 0.152, 0.170, furChocolate, finFurShaggy, 0.90, rChan, 0.50),
                    (SIMD3<Float>(side * 0.29, 0.26, 0.64), 0.136, 0.155, furChocolate, finFurShaggy, 0.87, rChan, 0.66),
                    (SIMD3<Float>(side * 0.29, 0.16, 0.60), 0.132, 0.160, furChocolate, finFurShaggy, 0.84, rChan, 0.78),
                    (SIMD3<Float>(side * 0.29, 0.07, 0.56), 0.132, 0.172, furChocolate, finFurShaggy, 0.80, rChan, 0.90),
                    (SIMD3<Float>(side * 0.29, 0.03, 0.53), 0.136, 0.176, furChocolate, finFurShaggy, 0.74, rChan, 0.96),
                    (SIMD3<Float>(side * 0.29, 0.00, 0.50), 0.138, 0.178, furChocolate, finFurShaggy, 0.70, rChan, 1.00)
                ],
                sides: 10, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
            // Flat plantigrade bear hindsole & broad hindpaw extending forward (`w = 0.96..1.00`)
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.29, 0.068, 0.56), 0.138, 0.068, furChocolate, finFurShaggy, 0.80, rChan, 0.96),
                    (SIMD3<Float>(side * 0.29, 0.056, 0.44), 0.148, 0.056, furChocolate, finFurShaggy, 0.78, rChan, 1.00),
                    (SIMD3<Float>(side * 0.29, 0.040, 0.35), 0.125, 0.038, furChocolate, finFurShaggy, 0.74, rChan, 1.00)
                ],
                sides: 9, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
            for cIdx in -1...2 {
                let fIdx = Float(cIdx) - 0.5
                let cx = side * 0.29 + fIdx * 0.048
                addSimpleLimb(
                    from: SIMD3<Float>(cx, 0.038, 0.36),
                    to:   SIMD3<Float>(cx, 0.005, 0.29),
                    r0: 0.012, r1: 0.005, sides: 5, color: clawCol, finish: finHorn, chan: rChan, w0: 0.99, w1: 1.00, animMode: animQuadruped, into: &out
                )
            }
        }
        // Short, compact fuzzy bear stub tail tucked cleanly into the rump!
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.96, 0.94), 0.082, 0.078, furChestnut,  finFurShaggy, 0.90, -2, 0.00),
                (SIMD3<Float>(0, 0.92, 1.00), 0.068, 0.064, furChestnut,  finFurShaggy, 0.94, -2, 0.55),
                (SIMD3<Float>(0, 0.90, 1.04), 0.042, 0.040, furChocolate, finFurShaggy, 0.96, -2, 1.00)
            ],
            sides: 7, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )
        return out
    }

    // MARK: - 4. Soaring Golden Eagle (Broad Cambered Wings, Slotted Primaries, Tail Fan)

    private static func buildGoldenEagleMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let plumDark = SIMD4<Float>(0.18, 0.13, 0.09, 1.0)
        let plumGold = SIMD4<Float>(0.54, 0.38, 0.18, 1.0)
        let tailTip  = SIMD4<Float>(0.86, 0.84, 0.78, 1.0)
        let beakCol  = SIMD4<Float>(0.90, 0.72, 0.20, 1.0)

        // Aerodynamic raptor torso + golden nape + hooked beak
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.00,  0.52), 0.07, 0.05, plumDark, finFeather, 0.88, 0, 0),
                (SIMD3<Float>(0, 0.02,  0.14), 0.15, 0.13, plumDark, finFeather, 0.96, 0, 0),
                (SIMD3<Float>(0, 0.04, -0.26), 0.14, 0.13, plumDark, finFeather, 1.00, 0, 0),
                (SIMD3<Float>(0, 0.08, -0.50), 0.085, 0.085, plumGold, finFeather, 1.02, 2, 0.45),
                (SIMD3<Float>(0, 0.09, -0.68), 0.068, 0.068, plumGold, finFeather, 1.04, 2, 0.80),
                (SIMD3<Float>(0, 0.04, -0.82), 0.025, 0.028, beakCol,  finHorn,    1.00, 2, 1.00)
            ],
            sides: 9, animMode: animFlyer, capStart: true, capEnd: true, into: &out
        )

        // Fanned raptor tail (channel -2, strictly monotonic left-to-right so quads never self-overlap)
        addWingSheet(
            spans: [
                (x: -0.26, y: 0.01, zLead: 0.60, zTrail: 0.95, thick: 0.014, w: 0.85, col: tailTip),
                (x: -0.11, y: 0.01, zLead: 0.48, zTrail: 0.99, thick: 0.020, w: 0.55, col: plumDark),
                (x:  0.00, y: 0.02, zLead: 0.45, zTrail: 1.03, thick: 0.022, w: 0.65, col: tailTip),
                (x:  0.11, y: 0.01, zLead: 0.48, zTrail: 0.99, thick: 0.020, w: 0.55, col: plumDark),
                (x:  0.26, y: 0.01, zLead: 0.60, zTrail: 0.95, thick: 0.014, w: 0.85, col: tailTip)
            ],
            channel: -2, finish: finFeather, animMode: animFlyer, into: &out
        )

        // Broad cambered eagle wings (2.4m wingspan, upturned soaring dihedral wingtips!)
        for side: Float in [-1, 1] {
            let chan: Float = side < 0 ? 1 : -1
            addWingSheet(
                spans: [
                    (x: side * 0.10, y: 0.05, zLead: -0.34, zTrail: 0.26, thick: 0.060, w: 0.00, col: plumDark),
                    (x: side * 0.52, y: 0.09, zLead: -0.36, zTrail: 0.28, thick: 0.048, w: 0.34, col: plumDark),
                    (x: side * 0.96, y: 0.11, zLead: -0.28, zTrail: 0.24, thick: 0.034, w: 0.72, col: plumGold),
                    (x: side * 1.28, y: 0.17, zLead: -0.14, zTrail: 0.18, thick: 0.018, w: 1.00, col: plumDark)
                ],
                channel: chan, finish: finFeather, animMode: animFlyer, into: &out
            )
        }
        return out
    }

    // MARK: - 5. Roosted Mountain Raven / Alpine Chough (Perched on Bridge Piers & Posts!)

    private static func buildRoostedRavenMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let ravenBlack = SIMD4<Float>(0.11, 0.12, 0.15, 1.0)
        let wingGloss  = SIMD4<Float>(0.16, 0.18, 0.24, 1.0)
        let beakGold   = SIMD4<Float>(0.88, 0.72, 0.18, 1.0) // iconic Alpine Chough yellow beak!
        let legCol     = SIMD4<Float>(0.68, 0.24, 0.16, 1.0)

        // Perched plump body angled cleanly upward at 35 deg
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.14,  0.22), 0.045, 0.040, ravenBlack, finFeather, 0.85, -2, 0.5),
                (SIMD3<Float>(0, 0.22,  0.08), 0.105, 0.095, ravenBlack, finFeather, 0.95, 0, 0),
                (SIMD3<Float>(0, 0.30, -0.06), 0.110, 0.102, ravenBlack, finFeather, 1.00, 0, 0),
                (SIMD3<Float>(0, 0.39, -0.13), 0.068, 0.068, ravenBlack, finFeather, 1.02, 2, 0.45),
                (SIMD3<Float>(0, 0.45, -0.16), 0.056, 0.060, ravenBlack, finFeather, 1.04, 2, 0.85),
                (SIMD3<Float>(0, 0.43, -0.27), 0.014, 0.016, beakGold,   finHorn,    1.00, 2, 1.00)
            ],
            sides: 9, animMode: animRoosted, capStart: true, capEnd: true, into: &out
        )
        // Folded glossy wings hugging flanks
        for side: Float in [-1, 1] {
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.09, 0.30, -0.04),
                to:   SIMD3<Float>(side * 0.06, 0.16,  0.20),
                r0: 0.048, r1: 0.020, sides: 7, color: wingGloss, finish: finFeather, chan: side < 0 ? 1 : -1, w0: 0.2, w1: 0.8, animMode: animRoosted, into: &out
            )
            // Gripping legs down to pier/post top (y = 0)
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.045, 0.17, 0.02),
                to:   SIMD3<Float>(side * 0.048, 0.00, -0.01),
                r0: 0.012, r1: 0.010, sides: 5, color: legCol, finish: finHorn, chan: 0, w0: 0, w1: 0, animMode: animRoosted, into: &out
            )
        }
        // Tail feathers extending back
        addSimpleLimb(
            from: SIMD3<Float>(0, 0.14, 0.20),
            to:   SIMD3<Float>(0, 0.05, 0.40),
            r0: 0.042, r1: 0.028, sides: 6, color: ravenBlack, finish: finFeather, chan: -2, w0: 0.3, w1: 1.0, animMode: animRoosted, into: &out
        )
        return out
    }

    // MARK: - 6. Walking Alpine Grouse / Wild Turkey (3-Bone Avian Legs, Optokinetic Head-Bobbing & Balance Wings!)

    private static func buildWalkingGrouseMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let plumBrown = SIMD4<Float>(0.34, 0.25, 0.17, 1.0)
        let plumDark  = SIMD4<Float>(0.18, 0.15, 0.13, 1.0)
        let plumWarm  = SIMD4<Float>(0.44, 0.33, 0.22, 1.0)
        let wattleRed = SIMD4<Float>(0.76, 0.20, 0.16, 1.0)
        let beakCol   = SIMD4<Float>(0.72, 0.62, 0.32, 1.0)

        // Plump ground-bird body (spine w = 0.0 -> 1.0)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.36,  0.30), 0.10, 0.10, plumDark,  finFeather, 0.88, 0, 0.00),
                (SIMD3<Float>(0, 0.41,  0.14), 0.21, 0.19, plumBrown, finFeather, 0.96, 0, 0.20),
                (SIMD3<Float>(0, 0.43,  0.00), 0.22, 0.20, plumBrown, finFeather, 0.99, 0, 0.55),
                (SIMD3<Float>(0, 0.45, -0.14), 0.19, 0.18, plumWarm,  finFeather, 1.00, 0, 0.95),
                (SIMD3<Float>(0, 0.48, -0.22), 0.11, 0.11, plumDark,  finFeather, 0.96, 0, 1.00)
            ],
            sides: 10, animMode: animWalkBird, capStart: true, capEnd: true, into: &out
        )
        // Lower-cervical S-neck (w = 0.0 -> 0.86) + rigid head, eye-comb & beak (w = 1.00)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.50, -0.22), 0.095, 0.098, plumDark,  finFeather, 0.96, 2, 0.00),
                (SIMD3<Float>(0, 0.60, -0.27), 0.074, 0.078, plumDark,  finFeather, 1.00, 2, 0.50),
                (SIMD3<Float>(0, 0.69, -0.31), 0.068, 0.070, plumBrown, finFeather, 1.02, 2, 0.86),
                (SIMD3<Float>(0, 0.72, -0.33), 0.066, 0.070, wattleRed, finFeather, 1.03, 2, 1.00),
                (SIMD3<Float>(0, 0.70, -0.45), 0.020, 0.020, beakCol,   finHorn,    1.00, 2, 1.00)
            ],
            sides: 9, animMode: animWalkBird, capStart: false, capEnd: true, into: &out
        )
        addEyePair(
            xOffset: 0.056, y: 0.73, z: -0.36, radius: 0.013,
            chan: 2, w: 1.00, animMode: animWalkBird, into: &out
        )
        // Raised fanned tail plumage (3-bone articulated tail -2, w = 0.0 -> 1.0)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.40, 0.28), 0.085, 0.055, plumDark,  finFeather, 0.90, -2, 0.00),
                (SIMD3<Float>(0, 0.52, 0.39), 0.135, 0.042, plumDark,  finFeather, 0.96, -2, 0.48),
                (SIMD3<Float>(0, 0.66, 0.52), 0.175, 0.026, plumBrown, finFeather, 1.00, -2, 1.00)
            ],
            sides: 8, animMode: animWalkBird, capStart: false, capEnd: true, into: &out
        )
        // Folded flank wings (chan +3 / -3 -> flutter out slightly for balance when fleeing!)
        for side: Float in [-1, 1] {
            let wChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.18, 0.44, -0.08), 0.036, 0.072, plumWarm,  finFeather, 0.96, wChan, 0.15),
                    (SIMD3<Float>(side * 0.20, 0.40,  0.04), 0.032, 0.086, plumBrown, finFeather, 1.00, wChan, 0.50),
                    (SIMD3<Float>(side * 0.16, 0.36,  0.20), 0.020, 0.054, plumDark,  finFeather, 0.94, wChan, 0.90)
                ],
                sides: 7, animMode: animWalkBird, capStart: true, capEnd: true, into: &out
            )
        }
        // True 3-bone articulated avian legs: Hip -> Forward Knee (drumstick) -> Backward Intertarsal Ankle -> Scaled Shank -> 3 Spreading Toes!
        for side: Float in [-1, 1] {
            let lChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.08, 0.34,  0.02), 0.054, 0.060, plumBrown, finFeather, 0.88, lChan, 0.00),
                    (SIMD3<Float>(side * 0.08, 0.29, -0.015), 0.046, 0.052, plumBrown, finFeather, 0.90, lChan, 0.16),
                    (SIMD3<Float>(side * 0.08, 0.24, -0.05), 0.038, 0.042, plumDark,  finFeather, 0.92, lChan, 0.33), // Feathered avian knee
                    (SIMD3<Float>(side * 0.08, 0.19,  0.005), 0.026, 0.028, plumDark,  finFeather, 0.92, lChan, 0.50),
                    (SIMD3<Float>(side * 0.08, 0.14,  0.06), 0.018, 0.020, beakCol,   finHorn,    0.92, lChan, 0.66), // Backward intertarsal ankle!
                    (SIMD3<Float>(side * 0.08, 0.08,  0.03), 0.015, 0.016, beakCol,   finHorn,    0.90, lChan, 0.78),
                    (SIMD3<Float>(side * 0.08, 0.025, 0.00), 0.016, 0.016, beakCol,   finHorn,    0.88, lChan, 0.90), // Metatarsal knuckle
                    (SIMD3<Float>(side * 0.08, 0.008, -0.03), 0.014, 0.010, beakCol,  finHorn,    0.82, lChan, 0.96),
                    (SIMD3<Float>(side * 0.08, 0.00,  -0.05), 0.012, 0.008, beakCol,  finHorn,    0.76, lChan, 1.00)
                ],
                sides: 7, animMode: animWalkBird, capStart: true, capEnd: true, into: &out
            )
            // 3 spreading forward toes + rear hallux (rigidly attached to avian foot bone at w = 0.96..1.00!)
            let toeBase = SIMD3<Float>(side * 0.08, 0.012, 0.00)
            for tAng: Float in [-0.48, 0.0, 0.48] {
                let tip = SIMD3<Float>(side * 0.08 + sin(tAng) * 0.068, 0.002, -cos(tAng) * 0.072)
                addSimpleLimb(from: toeBase, to: tip, r0: 0.009, r1: 0.004, sides: 5, color: beakCol, finish: finHorn, chan: lChan, w0: 0.96, w1: 1.00, animMode: animWalkBird, into: &out)
            }
            addSimpleLimb(from: toeBase, to: SIMD3<Float>(side * 0.08, 0.005, 0.038), r0: 0.008, r1: 0.004, sides: 5, color: beakCol, finish: finHorn, chan: lChan, w0: 0.96, w1: 1.00, animMode: animWalkBird, into: &out)
        }
        return out
    }

    // MARK: - 7. Towering Brachiosaurus (13m Tall Sauropod — Elephant Columnar Limbs & Giraffe S-Neck!)

    private static func buildBrachiosaurusMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let hideSpine = SIMD4<Float>(0.36, 0.40, 0.32, 1.0)
        let hideTop   = SIMD4<Float>(0.44, 0.47, 0.38, 1.0)
        let hideMid   = SIMD4<Float>(0.55, 0.53, 0.44, 1.0)
        let hideBelly = SIMD4<Float>(0.68, 0.63, 0.52, 1.0)
        let footPad   = SIMD4<Float>(0.33, 0.31, 0.26, 1.0)
        let nailCol   = SIMD4<Float>(0.58, 0.53, 0.43, 1.0)

        // Iconic sloped-back Brachiosaurus torso with continuous spine weights w = 0.0 (hips) -> 0.5 (mid-back) -> 1.0 (tall shoulders!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 3.60,  3.10), 0.74, 0.78, hideMid,   finReptile, 0.84, 0, 0.00),
                (SIMD3<Float>(0, 4.18,  1.95), 1.44, 1.56, hideMid,   finReptile, 0.93, 0, 0.10),
                (SIMD3<Float>(0, 4.58,  0.85), 1.60, 1.82, hideMid,   finReptile, 0.97, 0, 0.34),
                (SIMD3<Float>(0, 4.86, -0.35), 1.66, 1.96, hideMid,   finReptile, 0.99, 0, 0.62),
                (SIMD3<Float>(0, 5.42, -1.65), 1.70, 2.06, hideTop,   finReptile, 1.00, 0, 0.92),
                (SIMD3<Float>(0, 5.60, -2.92), 1.16, 1.42, hideTop,   finReptile, 0.95, 0, 1.00)
            ],
            sides: 16, animMode: animSauropod, capStart: true, capEnd: true, into: &out
        )

        // Sculpted dorsal dermal ridge along back & shoulders (aligned to continuous spine weights)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 4.30,  2.80), 0.16, 0.22, hideSpine, finReptile, 0.92, 0, 0.02),
                (SIMD3<Float>(0, 5.55,  1.80), 0.22, 0.30, hideSpine, finReptile, 0.96, 0, 0.14),
                (SIMD3<Float>(0, 6.45,  0.10), 0.25, 0.34, hideSpine, finReptile, 1.00, 0, 0.50),
                (SIMD3<Float>(0, 7.22, -1.60), 0.28, 0.36, hideSpine, finReptile, 1.02, 0, 0.92),
                (SIMD3<Float>(0, 6.82, -2.75), 0.20, 0.26, hideSpine, finReptile, 0.96, 0, 1.00)
            ],
            sides: 8, animMode: animSauropod, capStart: true, capEnd: true, into: &out
        )

        // Soaring 7.5-meter S-curved neck (w = 0.0 -> 0.88) + 100% rigid domed Brachiosaurus skull & snout (w = 1.00!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0,  5.62, -2.70), 0.94, 1.08, hideTop,   finReptile, 0.93, 2, 0.00),
                (SIMD3<Float>(0,  7.25, -3.72), 0.69, 0.78, hideTop,   finReptile, 0.96, 2, 0.26),
                (SIMD3<Float>(0,  9.12, -4.62), 0.51, 0.58, hideMid,   finReptile, 0.98, 2, 0.54),
                (SIMD3<Float>(0, 11.02, -5.44), 0.38, 0.44, hideMid,   finReptile, 1.00, 2, 0.80),
                (SIMD3<Float>(0, 12.18, -5.94), 0.33, 0.40, hideTop,   finReptile, 1.02, 2, 0.90),
                (SIMD3<Float>(0, 12.64, -6.38), 0.35, 0.48, hideSpine, finReptile, 1.04, 2, 1.00),
                (SIMD3<Float>(0, 12.22, -7.08), 0.23, 0.21, hideBelly, finReptile, 1.00, 2, 1.00)
            ],
            sides: 12, animMode: animSauropod, capStart: false, capEnd: true, into: &out
        )

        // Neck dermal crest ridge
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0,  6.40, -2.92), 0.16, 0.22, hideSpine, finReptile, 0.94, 2, 0.10),
                (SIMD3<Float>(0,  8.15, -3.95), 0.13, 0.18, hideSpine, finReptile, 0.97, 2, 0.38),
                (SIMD3<Float>(0, 10.10, -4.85), 0.10, 0.15, hideSpine, finReptile, 1.00, 2, 0.68),
                (SIMD3<Float>(0, 11.85, -5.62), 0.08, 0.12, hideSpine, finReptile, 1.02, 2, 0.88)
            ],
            sides: 7, animMode: animSauropod, capStart: true, capEnd: true, into: &out
        )
        // Lower jaw & glossy eyes (100% rigid skull bone w = 1.00!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 12.06, -6.22), 0.24, 0.16, hideBelly, finReptile, 0.88, 2, 1.00),
                (SIMD3<Float>(0, 11.98, -6.92), 0.18, 0.12, hideBelly, finReptile, 0.92, 2, 1.00)
            ],
            sides: 8, animMode: animSauropod, capStart: true, capEnd: true, into: &out
        )
        addEyePair(
            xOffset: 0.30, y: 12.46, z: -6.48, radius: 0.085,
            chan: 2, w: 1.00, animMode: animSauropod, into: &out
        )

        // Sweeping 8-meter tapering counterbalance tail (7 stations for silky traveling-wave sway!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 3.65,  2.95), 0.78, 0.82, hideMid,   finReptile, 0.88, -2, 0.00),
                (SIMD3<Float>(0, 3.22,  4.25), 0.62, 0.66, hideMid,   finReptile, 0.91, -2, 0.18),
                (SIMD3<Float>(0, 2.85,  5.65), 0.47, 0.50, hideMid,   finReptile, 0.94, -2, 0.36),
                (SIMD3<Float>(0, 2.55,  7.05), 0.34, 0.37, hideTop,   finReptile, 0.96, -2, 0.56),
                (SIMD3<Float>(0, 2.32,  8.35), 0.22, 0.24, hideTop,   finReptile, 0.98, -2, 0.76),
                (SIMD3<Float>(0, 2.20,  9.55), 0.13, 0.14, hideBelly, finReptile, 0.99, -2, 0.90),
                (SIMD3<Float>(0, 2.15, 10.45), 0.07, 0.08, hideBelly, finReptile, 1.00, -2, 1.00)
            ],
            sides: 11, animMode: animSauropod, capStart: false, capEnd: true, into: &out
        )

        // Four elephant-modeled 3-bone columnar pillar legs (exact match to LandAnimalRigSolver.brachiosaurusDef!)
        for side: Float in [-1, 1] {
            let fChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.98, 4.65, -1.74), 0.68, 0.76, hideTop,  finReptile, 0.84, fChan, 0.00),
                    (SIMD3<Float>(side * 1.05, 3.80, -1.62), 0.58, 0.65, hideTop,  finReptile, 0.88, fChan, 0.16),
                    (SIMD3<Float>(side * 1.12, 2.95, -1.50), 0.52, 0.57, hideTop,  finReptile, 0.91, fChan, 0.33), // Elephant elbow (gentle back curve)
                    (SIMD3<Float>(side * 1.12, 2.14, -1.66), 0.48, 0.52, hideMid,  finReptile, 0.92, fChan, 0.50),
                    (SIMD3<Float>(side * 1.12, 1.32, -1.82), 0.45, 0.48, hideMid,  finReptile, 0.91, fChan, 0.66), // Elephant carpus/wrist
                    (SIMD3<Float>(side * 1.12, 0.86, -1.80), 0.44, 0.47, hideMid,  finReptile, 0.88, fChan, 0.78),
                    (SIMD3<Float>(side * 1.12, 0.42, -1.78), 0.46, 0.50, hideMid,  finReptile, 0.84, fChan, 0.90), // Foot cushion collar
                    (SIMD3<Float>(side * 1.12, 0.18, -1.79), 0.51, 0.55, footPad,  finReptile, 0.78, fChan, 0.96),
                    (SIMD3<Float>(side * 1.12, 0.00, -1.80), 0.54, 0.58, footPad,  finReptile, 0.72, fChan, 1.00)
                ],
                sides: 11, animMode: animSauropod, capStart: true, capEnd: true, into: &out
            )
            for toeIdx in -1...1 {
                let ang = Float(toeIdx) * 0.46
                let tx = side * 1.12 + sin(ang) * 0.44
                let tz = -1.80 - cos(ang) * 0.46
                addSimpleLimb(
                    from: SIMD3<Float>(tx, 0.16, tz),
                    to:   SIMD3<Float>(tx + sin(ang) * 0.10, 0.01, tz - cos(ang) * 0.12),
                    r0: 0.12, r1: 0.08, sides: 6, color: nailCol, finish: finHorn, chan: fChan, w0: 0.98, w1: 1.00, animMode: animSauropod, into: &out
                )
            }

            let rChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.86, 3.82, 1.84), 0.60, 0.74, hideMid,  finReptile, 0.84, rChan, 0.00),
                    (SIMD3<Float>(side * 0.95, 3.05, 1.68), 0.55, 0.65, hideMid,  finReptile, 0.88, rChan, 0.16),
                    (SIMD3<Float>(side * 1.04, 2.28, 1.52), 0.50, 0.56, hideMid,  finReptile, 0.92, rChan, 0.33), // Forward elephant stifle/knee!
                    (SIMD3<Float>(side * 1.04, 1.62, 1.73), 0.46, 0.50, hideMid,  finReptile, 0.91, rChan, 0.50),
                    (SIMD3<Float>(side * 1.04, 0.96, 1.94), 0.43, 0.47, hideMid,  finReptile, 0.90, rChan, 0.66), // Low elephant ankle/tarsus
                    (SIMD3<Float>(side * 1.04, 0.66, 1.89), 0.43, 0.46, hideMid,  finReptile, 0.87, rChan, 0.78),
                    (SIMD3<Float>(side * 1.04, 0.36, 1.84), 0.45, 0.49, hideMid,  finReptile, 0.84, rChan, 0.90),
                    (SIMD3<Float>(side * 1.04, 0.16, 1.84), 0.49, 0.53, footPad,  finReptile, 0.78, rChan, 0.96),
                    (SIMD3<Float>(side * 1.04, 0.00, 1.84), 0.52, 0.56, footPad,  finReptile, 0.72, rChan, 1.00)
                ],
                sides: 11, animMode: animSauropod, capStart: true, capEnd: true, into: &out
            )
            for toeIdx in -1...1 {
                let ang = Float(toeIdx) * 0.46
                let tx = side * 1.04 + sin(ang) * 0.42
                let tz = 1.84 - cos(ang) * 0.44
                addSimpleLimb(
                    from: SIMD3<Float>(tx, 0.15, tz),
                    to:   SIMD3<Float>(tx + sin(ang) * 0.09, 0.01, tz - cos(ang) * 0.11),
                    r0: 0.11, r1: 0.075, sides: 6, color: nailCol, finish: finHorn, chan: rChan, w0: 0.98, w1: 1.00, animMode: animSauropod, into: &out
                )
            }
        }
        return out
    }

    // MARK: - 8. Triceratops (Rhino-Modeled Near-Parasagittal Limbs, Rigid Frilled/Horned Skull & Heavy Tail!)

    private static func buildTriceratopsMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let hideDark  = SIMD4<Float>(0.40, 0.33, 0.25, 1.0)
        let hideOchre = SIMD4<Float>(0.56, 0.45, 0.32, 1.0)
        let frillCol  = SIMD4<Float>(0.68, 0.38, 0.22, 1.0)
        let hornIvory = SIMD4<Float>(0.88, 0.84, 0.72, 1.0)
        let footPad   = SIMD4<Float>(0.30, 0.26, 0.21, 1.0)

        // Heavy armored barrel torso with continuous spine weights w = 0.0 -> 1.0
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.56,  2.08), 0.58, 0.58, hideDark,  finReptile, 0.86, 0, 0.00),
                (SIMD3<Float>(0, 1.94,  1.20), 1.04, 1.10, hideOchre, finReptile, 0.96, 0, 0.14),
                (SIMD3<Float>(0, 2.04, -0.05), 1.15, 1.20, hideOchre, finReptile, 1.00, 0, 0.52),
                (SIMD3<Float>(0, 1.88, -1.28), 1.02, 1.08, hideDark,  finReptile, 0.95, 0, 0.90),
                (SIMD3<Float>(0, 1.76, -1.96), 0.66, 0.72, hideDark,  finReptile, 0.90, 0, 1.00)
            ],
            sides: 12, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )

        // Heavy tapering counterbalance tail (6 stations for smooth traveling wave!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.56, 2.02), 0.56, 0.56, hideDark,  finReptile, 0.88, -2, 0.00),
                (SIMD3<Float>(0, 1.40, 2.66), 0.44, 0.46, hideOchre, finReptile, 0.91, -2, 0.20),
                (SIMD3<Float>(0, 1.24, 3.26), 0.34, 0.36, hideOchre, finReptile, 0.94, -2, 0.42),
                (SIMD3<Float>(0, 1.12, 3.88), 0.24, 0.26, hideDark,  finReptile, 0.96, -2, 0.64),
                (SIMD3<Float>(0, 1.02, 4.44), 0.16, 0.18, hideDark,  finReptile, 0.98, -2, 0.84),
                (SIMD3<Float>(0, 0.96, 5.18), 0.06, 0.07, hideDark,  finReptile, 1.00, -2, 1.00)
            ],
            sides: 9, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
        )

        // Thick muscular neck (w = 0.0 -> 0.72) + 100% RIGID armored skull, parrot beak, frill & horns (w = 1.00, ZERO shear!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.76, -1.88), 0.64, 0.68, hideDark,  finReptile, 0.92, 2, 0.00),
                (SIMD3<Float>(0, 1.74, -2.14), 0.58, 0.62, hideDark,  finReptile, 0.95, 2, 0.65),
                (SIMD3<Float>(0, 1.66, -2.65), 0.52, 0.56, hideOchre, finReptile, 0.98, 2, 1.00),
                (SIMD3<Float>(0, 1.44, -3.35), 0.32, 0.34, hideOchre, finReptile, 1.00, 2, 1.00),
                (SIMD3<Float>(0, 1.24, -3.68), 0.14, 0.18, hornIvory, finHorn,    0.96, 2, 1.00)
            ],
            sides: 10, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
        )

        // Broad bony neck frill + scalloped ivory epoccipital osteoderms (rises cleanly from rear cranium clear of shoulders, 100% rigid at w = 1.00!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.98, -2.34), 1.08, 0.16, frillCol,  finReptile, 0.94, 2, 1.00),
                (SIMD3<Float>(0, 2.64, -2.06), 1.38, 0.16, frillCol,  finReptile, 1.04, 2, 1.00),
                (SIMD3<Float>(0, 3.16, -1.84), 0.98, 0.12, hideOchre, finHorn,    1.06, 2, 1.00)
            ],
            sides: 14, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )
        for sIdx in -3...3 {
            let frac = Float(sIdx) / 3.0
            let theta = frac * 1.18
            let sx = sin(theta) * 1.32
            let sy = 2.48 + cos(theta) * 0.72
            let sz = -2.02 + cos(theta) * 0.20
            let tip = SIMD3<Float>(sx + sin(theta) * 0.18, sy + cos(theta) * 0.16, sz + 0.10)
            addSimpleLimb(
                from: SIMD3<Float>(sx, sy, sz),
                to: tip,
                r0: 0.068, r1: 0.022, sides: 5, color: hornIvory, finish: finHorn, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out
            )
        }

        // Twin long curved brow horns + glossy eyes + stout nose horn (all 100% rigid with skull at w = 1.00!)
        addEyePair(
            xOffset: 0.46, y: 1.76, z: -2.66, radius: 0.068,
            chan: 2, w: 1.00, animMode: animQuadruped, into: &out
        )
        for side: Float in [-1, 1] {
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.34, 2.00, -2.42), 0.125, 0.125, hornIvory, finHorn, 0.94, 2, 1.00),
                    (SIMD3<Float>(side * 0.45, 2.14, -3.10), 0.082, 0.082, hornIvory, finHorn, 1.00, 2, 1.00),
                    (SIMD3<Float>(side * 0.48, 2.34, -3.76), 0.026, 0.026, hornIvory, finHorn, 1.04, 2, 1.00)
                ],
                sides: 7, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
            )
        }
        addSimpleLimb(
            from: SIMD3<Float>(0, 1.62, -3.28),
            to:   SIMD3<Float>(0, 2.02, -3.48),
            r0: 0.095, r1: 0.020, sides: 7, color: hornIvory, finish: finHorn, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out
        )

        // Four muscular 3-bone rhino-modeled legs: slightly averted ceratopsian forelimb elbows + flexed rhino hindlimbs!
        for side: Float in [-1, 1] {
            let fChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.66, 1.54, -1.22), 0.36, 0.40, hideDark,  finReptile, 0.84, fChan, 0.00),
                    (SIMD3<Float>(side * 0.80, 1.24, -1.13), 0.32, 0.35, hideDark,  finReptile, 0.87, fChan, 0.16),
                    (SIMD3<Float>(side * 0.94, 0.94, -1.04), 0.29, 0.31, hideOchre, finReptile, 0.91, fChan, 0.33), // Slightly out-bowed backward elbow!
                    (SIMD3<Float>(side * 0.90, 0.71, -1.12), 0.26, 0.28, hideOchre, finReptile, 0.91, fChan, 0.50),
                    (SIMD3<Float>(side * 0.86, 0.48, -1.20), 0.24, 0.26, hideOchre, finReptile, 0.90, fChan, 0.66), // Stout carpus/wrist
                    (SIMD3<Float>(side * 0.855, 0.32, -1.22), 0.24, 0.26, hideDark, finReptile, 0.86, fChan, 0.78),
                    (SIMD3<Float>(side * 0.85, 0.16, -1.24), 0.26, 0.28, hideDark,  finReptile, 0.82, fChan, 0.90),
                    (SIMD3<Float>(side * 0.85, 0.07, -1.25), 0.28, 0.31, footPad,   finReptile, 0.76, fChan, 0.96),
                    (SIMD3<Float>(side * 0.85, 0.00, -1.26), 0.30, 0.33, footPad,   finHorn,    0.72, fChan, 1.00)
                ],
                sides: 9, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
            // Front keratin hooves
            for toeIdx in -1...1 {
                let ang = Float(toeIdx) * 0.48
                let tx = side * 0.85 + sin(ang) * 0.24
                let tz = -1.26 - cos(ang) * 0.26
                addSimpleLimb(from: SIMD3<Float>(tx, 0.09, tz), to: SIMD3<Float>(tx + sin(ang) * 0.05, 0.005, tz - cos(ang) * 0.06), r0: 0.068, r1: 0.048, sides: 5, color: hornIvory, finish: finHorn, chan: fChan, w0: 0.98, w1: 1.00, animMode: animQuadruped, into: &out)
            }

            let rChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.64, 1.68, 1.22), 0.40, 0.46, hideOchre, finReptile, 0.84, rChan, 0.00),
                    (SIMD3<Float>(side * 0.74, 1.40, 1.10), 0.36, 0.41, hideOchre, finReptile, 0.87, rChan, 0.16),
                    (SIMD3<Float>(side * 0.84, 1.12, 0.98), 0.32, 0.36, hideOchre, finReptile, 0.91, rChan, 0.33), // Muscular forward rhino stifle!
                    (SIMD3<Float>(side * 0.84, 0.84, 1.16), 0.28, 0.31, hideDark,  finReptile, 0.91, rChan, 0.50),
                    (SIMD3<Float>(side * 0.84, 0.56, 1.34), 0.25, 0.28, hideDark,  finReptile, 0.90, rChan, 0.66), // Distinct backward rhino hock!
                    (SIMD3<Float>(side * 0.84, 0.37, 1.30), 0.24, 0.27, hideDark,  finReptile, 0.86, rChan, 0.78),
                    (SIMD3<Float>(side * 0.84, 0.18, 1.26), 0.26, 0.29, hideDark,  finReptile, 0.82, rChan, 0.90),
                    (SIMD3<Float>(side * 0.84, 0.08, 1.26), 0.28, 0.31, footPad,   finReptile, 0.76, rChan, 0.96),
                    (SIMD3<Float>(side * 0.84, 0.00, 1.26), 0.30, 0.33, footPad,   finHorn,    0.72, rChan, 1.00)
                ],
                sides: 9, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
            )
            for toeIdx in -1...1 {
                let ang = Float(toeIdx) * 0.48
                let tx = side * 0.84 + sin(ang) * 0.24
                let tz = 1.26 - cos(ang) * 0.26
                addSimpleLimb(from: SIMD3<Float>(tx, 0.09, tz), to: SIMD3<Float>(tx + sin(ang) * 0.05, 0.005, tz - cos(ang) * 0.06), r0: 0.065, r1: 0.045, sides: 5, color: hornIvory, finish: finHorn, chan: rChan, w0: 0.98, w1: 1.00, animMode: animQuadruped, into: &out)
            }
        }
        return out
    }

    // MARK: - 9. Soaring Pteranodon / Pterodactyl (7.8m Leathery Wingspan & Pointed Head Crest!)

    private static func buildPterodactylMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let bodyHide  = SIMD4<Float>(0.36, 0.32, 0.26, 1.0)
        let wingMemb  = SIMD4<Float>(0.54, 0.40, 0.28, 1.0)
        let wingSpar  = SIMD4<Float>(0.26, 0.22, 0.18, 1.0)
        let crestCol  = SIMD4<Float>(0.64, 0.30, 0.18, 1.0)
        let beakCol   = SIMD4<Float>(0.76, 0.64, 0.42, 1.0)

        // Sleek aerodynamic pterosaur torso + neck
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0,  0.00,  0.95), 0.12, 0.10, bodyHide, finReptile, 0.88, 0, 0),
                (SIMD3<Float>(0,  0.04,  0.15), 0.26, 0.24, bodyHide, finReptile, 0.96, 0, 0),
                (SIMD3<Float>(0,  0.08, -0.55), 0.24, 0.22, bodyHide, finReptile, 1.00, 0, 0),
                (SIMD3<Float>(0,  0.14, -1.18), 0.14, 0.16, bodyHide, finReptile, 1.02, 2, 0.40),
                (SIMD3<Float>(0,  0.22, -1.62), 0.15, 0.20, crestCol, finReptile, 1.04, 2, 0.72), // skull
                (SIMD3<Float>(0,  0.10, -2.85), 0.032, 0.045, beakCol, finHorn,   1.02, 2, 1.00)  // long spear beak!
            ],
            sides: 9, animMode: animFlyer, capStart: true, capEnd: true, into: &out
        )

        // Iconic sweeping backward Pteranodon cranial crest!
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.24, -1.56), 0.10, 0.18, crestCol, finReptile, 1.02, 2, 0.74),
                (SIMD3<Float>(0, 0.44, -0.92), 0.06, 0.14, crestCol, finReptile, 1.04, 2, 0.86),
                (SIMD3<Float>(0, 0.62, -0.22), 0.02, 0.05, crestCol, finHorn,    1.04, 2, 0.96)
            ],
            sides: 7, animMode: animFlyer, capStart: false, capEnd: true, into: &out
        )

        // Trailing streamlined hind legs
        for side: Float in [-1, 1] {
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.14, -0.02, 0.82),
                to:   SIMD3<Float>(side * 0.20, -0.08, 1.72),
                r0: 0.075, r1: 0.032, sides: 6, color: bodyHide, finish: finReptile, chan: -2, w0: 0.2, w1: 1.0, animMode: animFlyer, into: &out
            )
        }

        // Massive 7.8m swept leathery pterosaur membrane wings with leading bone spar!
        for side: Float in [-1, 1] {
            let chan: Float = side < 0 ? 1 : -1
            addWingSheet(
                spans: [
                    (x: side * 0.18, y: 0.08, zLead: -0.62, zTrail: 0.85, thick: 0.085, w: 0.00, col: bodyHide),
                    (x: side * 1.15, y: 0.16, zLead: -0.92, zTrail: 0.56, thick: 0.065, w: 0.26, col: wingMemb),
                    (x: side * 2.35, y: 0.14, zLead: -0.68, zTrail: 0.42, thick: 0.042, w: 0.62, col: wingMemb),
                    (x: side * 3.85, y: 0.22, zLead:  0.15, zTrail: 0.52, thick: 0.022, w: 1.00, col: wingSpar)
                ],
                channel: chan, finish: finReptile, animMode: animFlyer, into: &out
            )
        }
        return out
    }

    // MARK: - 10. Flocking Crow (Glossy Obsidian Corvid with Folding/Flapping Broad Wings!)

    private static func buildCrowMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let obsidian  = SIMD4<Float>(0.10, 0.11, 0.14, 1.0)
        let blueSheen = SIMD4<Float>(0.15, 0.17, 0.24, 1.0)
        let billDark  = SIMD4<Float>(0.17, 0.17, 0.19, 1.0)
        let legDark   = SIMD4<Float>(0.14, 0.14, 0.15, 1.0)

        // Sleek corvid torso, neck, head & stout bill (feet stand cleanly at y = 0.0)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.16,  0.22), 0.042, 0.036, obsidian,  finFeather, 0.86,  0, 0.00),
                (SIMD3<Float>(0, 0.21,  0.07), 0.086, 0.078, obsidian,  finFeather, 0.95,  0, 0.00),
                (SIMD3<Float>(0, 0.26, -0.07), 0.088, 0.082, blueSheen, finFeather, 1.00,  0, 0.00),
                (SIMD3<Float>(0, 0.33, -0.15), 0.056, 0.056, obsidian,  finFeather, 1.02,  2, 0.45),
                (SIMD3<Float>(0, 0.38, -0.19), 0.048, 0.050, obsidian,  finFeather, 1.04,  2, 0.82),
                (SIMD3<Float>(0, 0.36, -0.30), 0.014, 0.015, billDark,  finHorn,    1.00,  2, 1.00)
            ],
            sides: 8, animMode: animFlockBird, capStart: true, capEnd: true, into: &out
        )
        // Slender corvid legs (chan = 3.0 -> tucked back neatly in flight, gripping perch at y = 0 when landed)
        for side: Float in [-1, 1] {
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.038, 0.16, 0.02),
                to:   SIMD3<Float>(side * 0.040, 0.00, -0.01),
                r0: 0.011, r1: 0.009, sides: 5, color: legDark, finish: finHorn, chan: 3.0, w0: 0.0, w1: 1.0, animMode: animFlockBird, into: &out
            )
        }
        // Tapered wedge corvid tail fan (monotonic left-to-right CCW sheet)
        addWingSheet(
            spans: [
                (x: -0.08, y: 0.14, zLead: 0.22, zTrail: 0.41, thick: 0.010, w: 0.85, col: obsidian),
                (x: -0.04, y: 0.15, zLead: 0.19, zTrail: 0.44, thick: 0.014, w: 0.65, col: blueSheen),
                (x:  0.00, y: 0.16, zLead: 0.18, zTrail: 0.46, thick: 0.015, w: 0.70, col: obsidian),
                (x:  0.04, y: 0.15, zLead: 0.19, zTrail: 0.44, thick: 0.014, w: 0.65, col: blueSheen),
                (x:  0.08, y: 0.14, zLead: 0.22, zTrail: 0.41, thick: 0.010, w: 0.85, col: obsidian)
            ],
            channel: -2, finish: finFeather, animMode: animFlockBird, into: &out
        )
        // Broad 1.15m wingspan articulated corvid wings (folded against flanks when perched, flapping in flight!)
        for side: Float in [-1, 1] {
            let chan: Float = side < 0 ? 1 : -1
            addWingSheet(
                spans: [
                    (x: side * 0.06, y: 0.24, zLead: -0.10, zTrail: 0.16, thick: 0.028, w: 0.00, col: obsidian),
                    (x: side * 0.24, y: 0.26, zLead: -0.13, zTrail: 0.17, thick: 0.024, w: 0.36, col: blueSheen),
                    (x: side * 0.43, y: 0.27, zLead: -0.09, zTrail: 0.15, thick: 0.016, w: 0.72, col: obsidian),
                    (x: side * 0.58, y: 0.29, zLead: -0.01, zTrail: 0.12, thick: 0.009, w: 1.00, col: obsidian)
                ],
                channel: chan, finish: finFeather, animMode: animFlockBird, into: &out
            )
        }
        return out
    }

    // MARK: - 11. Mountain Jay / Steller's Jay (Crested Cobalt-Blue & Charcoal Flocking Corvid!)

    private static func buildJayMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let charcoal   = SIMD4<Float>(0.13, 0.14, 0.17, 1.0)
        let cobaltBlue = SIMD4<Float>(0.15, 0.42, 0.86, 1.0)
        let azureWing  = SIMD4<Float>(0.18, 0.50, 0.94, 1.0)
        let indigoTip  = SIMD4<Float>(0.09, 0.20, 0.46, 1.0)
        let billDark   = SIMD4<Float>(0.15, 0.15, 0.17, 1.0)

        // Charcoal hooded head & chest transitioning to vivid cobalt back & belly
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.15,  0.20), 0.038, 0.034, cobaltBlue, finFeather, 0.88,  0, 0.00),
                (SIMD3<Float>(0, 0.20,  0.06), 0.076, 0.070, cobaltBlue, finFeather, 0.96,  0, 0.00),
                (SIMD3<Float>(0, 0.25, -0.06), 0.078, 0.074, charcoal,   finFeather, 1.00,  0, 0.00),
                (SIMD3<Float>(0, 0.31, -0.13), 0.050, 0.052, charcoal,   finFeather, 1.02,  2, 0.45),
                (SIMD3<Float>(0, 0.36, -0.16), 0.044, 0.046, charcoal,   finFeather, 1.04,  2, 0.82),
                (SIMD3<Float>(0, 0.34, -0.25), 0.012, 0.013, billDark,   finHorn,    1.00,  2, 1.00)
            ],
            sides: 8, animMode: animFlockBird, capStart: true, capEnd: true, into: &out
        )
        // Iconic pointed Steller's Jay head crest!
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.38, -0.15), 0.028, 0.032, charcoal, finFeather, 1.02, 2, 0.82),
                (SIMD3<Float>(0, 0.44, -0.10), 0.018, 0.022, charcoal, finFeather, 1.04, 2, 0.90),
                (SIMD3<Float>(0, 0.48, -0.05), 0.006, 0.008, charcoal, finFeather, 1.05, 2, 0.98)
            ],
            sides: 6, animMode: animFlockBird, capStart: false, capEnd: true, into: &out
        )
        for side: Float in [-1, 1] {
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.034, 0.15, 0.01),
                to:   SIMD3<Float>(side * 0.036, 0.00, -0.01),
                r0: 0.010, r1: 0.008, sides: 5, color: billDark, finish: finHorn, chan: 3.0, w0: 0.0, w1: 1.0, animMode: animFlockBird, into: &out
            )
        }
        // Long vivid cobalt jay tail
        addWingSheet(
            spans: [
                (x: -0.065, y: 0.14, zLead: 0.19, zTrail: 0.44, thick: 0.009, w: 0.85, col: indigoTip),
                (x: -0.030, y: 0.15, zLead: 0.17, zTrail: 0.47, thick: 0.012, w: 0.65, col: cobaltBlue),
                (x:  0.000, y: 0.16, zLead: 0.16, zTrail: 0.49, thick: 0.013, w: 0.70, col: azureWing),
                (x:  0.030, y: 0.15, zLead: 0.17, zTrail: 0.47, thick: 0.012, w: 0.65, col: cobaltBlue),
                (x:  0.065, y: 0.14, zLead: 0.19, zTrail: 0.44, thick: 0.009, w: 0.85, col: indigoTip)
            ],
            channel: -2, finish: finFeather, animMode: animFlockBird, into: &out
        )
        // Bright cobalt-blue articulated jay wings (0.96m wingspan)
        for side: Float in [-1, 1] {
            let chan: Float = side < 0 ? 1 : -1
            addWingSheet(
                spans: [
                    (x: side * 0.05, y: 0.23, zLead: -0.09, zTrail: 0.14, thick: 0.024, w: 0.00, col: cobaltBlue),
                    (x: side * 0.20, y: 0.25, zLead: -0.11, zTrail: 0.15, thick: 0.020, w: 0.36, col: azureWing),
                    (x: side * 0.36, y: 0.26, zLead: -0.08, zTrail: 0.13, thick: 0.014, w: 0.72, col: azureWing),
                    (x: side * 0.48, y: 0.27, zLead: -0.01, zTrail: 0.10, thick: 0.008, w: 1.00, col: indigoTip)
                ],
                channel: chan, finish: finFeather, animMode: animFlockBird, trailColor: indigoTip, into: &out
            )
        }
        return out
    }

    // MARK: - 12. Western / Mountain Bluebird (Vivid Cerulean Back & Warm Rust-Orange Breast!)

    private static func buildBluebirdMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let skyBlue   = SIMD4<Float>(0.16, 0.52, 0.94, 1.0)
        let deepBlue  = SIMD4<Float>(0.12, 0.36, 0.78, 1.0)
        let rustChest = SIMD4<Float>(0.84, 0.40, 0.16, 1.0)
        let billDark  = SIMD4<Float>(0.14, 0.14, 0.16, 1.0)

        // Plump songbird silhouette with warm rufous-orange breast & cerulean head/back
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.12,  0.14), 0.030, 0.028, deepBlue,  finFeather, 0.88,  0, 0.00),
                (SIMD3<Float>(0, 0.16,  0.04), 0.062, 0.058, rustChest, finFeather, 0.96,  0, 0.00),
                (SIMD3<Float>(0, 0.20, -0.05), 0.064, 0.062, rustChest, finFeather, 1.00,  0, 0.00),
                (SIMD3<Float>(0, 0.25, -0.09), 0.046, 0.046, skyBlue,   finFeather, 1.02,  2, 0.45),
                (SIMD3<Float>(0, 0.28, -0.11), 0.042, 0.042, skyBlue,   finFeather, 1.04,  2, 0.85),
                (SIMD3<Float>(0, 0.27, -0.18), 0.009, 0.009, billDark,  finHorn,    1.00,  2, 1.00)
            ],
            sides: 8, animMode: animSongbird, capStart: true, capEnd: true, into: &out
        )
        // Bright cerulean dorsal mantle cap over back so blue back contrasts with warm orange breast
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.17,  0.12), 0.036, 0.024, deepBlue, finFeather, 0.96, 0, 0.0),
                (SIMD3<Float>(0, 0.22,  0.02), 0.056, 0.034, skyBlue,  finFeather, 1.02, 0, 0.0),
                (SIMD3<Float>(0, 0.25, -0.06), 0.048, 0.030, skyBlue,  finFeather, 1.04, 2, 0.3)
            ],
            sides: 7, animMode: animSongbird, capStart: true, capEnd: true, into: &out
        )
        for side: Float in [-1, 1] {
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.026, 0.12, 0.01),
                to:   SIMD3<Float>(side * 0.028, 0.00, -0.01),
                r0: 0.008, r1: 0.006, sides: 5, color: billDark, finish: finHorn, chan: 3.0, w0: 0.0, w1: 1.0, animMode: animSongbird, into: &out
            )
        }
        // Cerulean tail fan
        addWingSheet(
            spans: [
                (x: -0.045, y: 0.11, zLead: 0.13, zTrail: 0.30, thick: 0.007, w: 0.85, col: deepBlue),
                (x:  0.000, y: 0.12, zLead: 0.12, zTrail: 0.32, thick: 0.009, w: 0.70, col: skyBlue),
                (x:  0.045, y: 0.11, zLead: 0.13, zTrail: 0.30, thick: 0.007, w: 0.85, col: deepBlue)
            ],
            channel: -2, finish: finFeather, animMode: animSongbird, into: &out
        )
        // Agile cerulean wings (0.64m wingspan, folded when perched, rapid flutter during flit-arcs!)
        for side: Float in [-1, 1] {
            let chan: Float = side < 0 ? 1 : -1
            addWingSheet(
                spans: [
                    (x: side * 0.04, y: 0.19, zLead: -0.06, zTrail: 0.10, thick: 0.018, w: 0.00, col: skyBlue),
                    (x: side * 0.15, y: 0.21, zLead: -0.08, zTrail: 0.11, thick: 0.014, w: 0.42, col: skyBlue),
                    (x: side * 0.26, y: 0.22, zLead: -0.05, zTrail: 0.09, thick: 0.009, w: 0.78, col: deepBlue),
                    (x: side * 0.33, y: 0.23, zLead:  0.00, zTrail: 0.07, thick: 0.006, w: 1.00, col: deepBlue)
                ],
                channel: chan, finish: finFeather, animMode: animSongbird, into: &out
            )
        }
        return out
    }

    // MARK: - 13. Alpine / Woodland Wren (Warm Cinnamon Songbird with Jaunty Cocked-Up Tail!)

    private static func buildWrenMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let russet    = SIMD4<Float>(0.54, 0.30, 0.16, 1.0)
        let darkBrown = SIMD4<Float>(0.34, 0.19, 0.11, 1.0)
        let warmBuff  = SIMD4<Float>(0.84, 0.72, 0.56, 1.0)
        let legTan    = SIMD4<Float>(0.48, 0.36, 0.24, 1.0)

        // Round compact wren body with pale buff throat/chest & slender slightly decurved bill
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.12,  0.11), 0.032, 0.030, russet,    finFeather, 0.88,  0, 0.00),
                (SIMD3<Float>(0, 0.15,  0.03), 0.058, 0.056, russet,    finFeather, 0.96,  0, 0.00),
                (SIMD3<Float>(0, 0.18, -0.04), 0.056, 0.054, warmBuff,  finFeather, 1.00,  0, 0.00),
                (SIMD3<Float>(0, 0.22, -0.09), 0.042, 0.040, russet,    finFeather, 1.02,  2, 0.48),
                (SIMD3<Float>(0, 0.24, -0.11), 0.038, 0.036, russet,    finFeather, 1.04,  2, 0.85),
                (SIMD3<Float>(0, 0.22, -0.19), 0.007, 0.007, darkBrown, finHorn,    1.00,  2, 1.00)
            ],
            sides: 8, animMode: animSongbird, capStart: true, capEnd: true, into: &out
        )
        for side: Float in [-1, 1] {
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.024, 0.11, 0.00),
                to:   SIMD3<Float>(side * 0.026, 0.00, -0.01),
                r0: 0.007, r1: 0.005, sides: 5, color: legTan, finish: finHorn, chan: 3.0, w0: 0.0, w1: 1.0, animMode: animSongbird, into: &out
            )
        }
        // Signature jauntily cocked-up wren tail (+44 deg upward fan, monotonic CCW!)
        addWingSheet(
            spans: [
                (x: -0.036, y: 0.21, zLead: 0.10, zTrail: 0.23, thick: 0.007, w: 0.90, col: darkBrown),
                (x:  0.000, y: 0.23, zLead: 0.09, zTrail: 0.24, thick: 0.009, w: 0.80, col: russet),
                (x:  0.036, y: 0.21, zLead: 0.10, zTrail: 0.23, thick: 0.007, w: 0.90, col: darkBrown)
            ],
            channel: -2, finish: finFeather, animMode: animSongbird, into: &out
        )
        // Compact buzzing russet wings (0.50m wingspan)
        for side: Float in [-1, 1] {
            let chan: Float = side < 0 ? 1 : -1
            addWingSheet(
                spans: [
                    (x: side * 0.035, y: 0.17, zLead: -0.05, zTrail: 0.08, thick: 0.015, w: 0.00, col: russet),
                    (x: side * 0.130, y: 0.18, zLead: -0.06, zTrail: 0.09, thick: 0.012, w: 0.45, col: russet),
                    (x: side * 0.250, y: 0.19, zLead: -0.02, zTrail: 0.07, thick: 0.007, w: 1.00, col: darkBrown)
                ],
                channel: chan, finish: finFeather, animMode: animSongbird, trailColor: darkBrown, into: &out
            )
        }
        return out
    }

    // MARK: - 14. High-Soaring Vulture (3.0m Two-Tone Dihedral Wings & Naked Crimson Head!)

    private static func buildVultureMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let bodyDark    = SIMD4<Float>(0.15, 0.12, 0.10, 1.0)
        let covertDark  = SIMD4<Float>(0.17, 0.14, 0.11, 1.0)
        let silverRemig = SIMD4<Float>(0.56, 0.55, 0.52, 1.0) // classic Turkey Vulture silvery-gray trailing flight feathers!
        let bareRed     = SIMD4<Float>(0.70, 0.18, 0.16, 1.0)
        let beakPale    = SIMD4<Float>(0.85, 0.79, 0.66, 1.0)

        // Broad dark vulture torso tapering to small bare crimson head & pale hooked bill
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0,  0.00,  0.56), 0.08, 0.06, bodyDark, finFeather, 0.88, 0, 0),
                (SIMD3<Float>(0,  0.02,  0.16), 0.18, 0.16, bodyDark, finFeather, 0.96, 0, 0),
                (SIMD3<Float>(0,  0.04, -0.28), 0.17, 0.15, bodyDark, finFeather, 1.00, 0, 0),
                (SIMD3<Float>(0,  0.05, -0.52), 0.09, 0.09, bodyDark, finFeather, 1.00, 2, 0.40),
                (SIMD3<Float>(0,  0.05, -0.68), 0.058, 0.058, bareRed, finReptile, 1.02, 2, 0.80),
                (SIMD3<Float>(0,  0.01, -0.80), 0.022, 0.024, beakPale, finHorn,   1.00, 2, 1.00)
            ],
            sides: 9, animMode: animVulture, capStart: true, capEnd: true, into: &out
        )
        // Broad dark vulture tail fan (strictly monotonic left-to-right CCW)
        addWingSheet(
            spans: [
                (x: -0.24, y: 0.00, zLead: 0.56, zTrail: 0.94, thick: 0.014, w: 0.85, col: bodyDark),
                (x: -0.10, y: 0.01, zLead: 0.46, zTrail: 0.98, thick: 0.018, w: 0.55, col: bodyDark),
                (x:  0.00, y: 0.02, zLead: 0.44, zTrail: 1.00, thick: 0.020, w: 0.60, col: covertDark),
                (x:  0.10, y: 0.01, zLead: 0.46, zTrail: 0.98, thick: 0.018, w: 0.55, col: bodyDark),
                (x:  0.24, y: 0.00, zLead: 0.56, zTrail: 0.94, thick: 0.014, w: 0.85, col: bodyDark)
            ],
            channel: -2, finish: finFeather, animMode: animVulture, into: &out
        )
        // Massive 3.0m two-tone wings with unmistakable upward V-shaped soaring dihedral!
        for side: Float in [-1, 1] {
            let chan: Float = side < 0 ? 1 : -1
            addWingSheet(
                spans: [
                    (x: side * 0.12, y: 0.06, zLead: -0.38, zTrail: 0.34, thick: 0.065, w: 0.00, col: covertDark),
                    (x: side * 0.62, y: 0.19, zLead: -0.40, zTrail: 0.36, thick: 0.052, w: 0.34, col: covertDark),
                    (x: side * 1.15, y: 0.36, zLead: -0.32, zTrail: 0.32, thick: 0.036, w: 0.70, col: covertDark),
                    (x: side * 1.54, y: 0.54, zLead: -0.14, zTrail: 0.24, thick: 0.020, w: 1.00, col: silverRemig)
                ],
                channel: chan, finish: finFeather, animMode: animVulture, trailColor: silverRemig, into: &out
            )
        }
        return out
    }

    // MARK: - 15. Great Blue Heron (1.18m Tall Slate-Blue Wading Bird, S-Neck, White Plumed Crown & Dagger Bill!)

    private static func buildHeronMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let slateBlue   = SIMD4<Float>(0.38, 0.45, 0.54, 1.0)
        let slateDark   = SIMD4<Float>(0.24, 0.29, 0.37, 1.0)
        let breastPale  = SIMD4<Float>(0.76, 0.78, 0.81, 1.0)
        let blackAccent = SIMD4<Float>(0.11, 0.12, 0.15, 1.0)
        let crownWhite  = SIMD4<Float>(0.94, 0.95, 0.96, 1.0)
        let neckGrey    = SIMD4<Float>(0.58, 0.62, 0.68, 1.0)
        let billOchre   = SIMD4<Float>(0.86, 0.66, 0.22, 1.0)
        let legOlive    = SIMD4<Float>(0.34, 0.36, 0.26, 1.0)

        // Graceful tilted teardrop heron body (chan 0)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.50,  0.27), 0.055, 0.052, slateDark,  finFeather, 0.88, 0, 0.00),
                (SIMD3<Float>(0, 0.55,  0.14), 0.112, 0.118, slateBlue,  finFeather, 0.95, 0, 0.25),
                (SIMD3<Float>(0, 0.59,  0.00), 0.122, 0.132, slateBlue,  finFeather, 0.99, 0, 0.55),
                (SIMD3<Float>(0, 0.63, -0.12), 0.106, 0.118, breastPale, finFeather, 1.01, 0, 0.85),
                (SIMD3<Float>(0, 0.66, -0.20), 0.068, 0.075, breastPale, finFeather, 0.98, 0, 1.00)
            ],
            sides: 10, animMode: animWader, capStart: true, capEnd: true, into: &out
        )
        // Black shoulder/alula patches & folded slate wings draped along flanks (chan +3 / -3)
        for side: Float in [-1, 1] {
            let wChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.095, 0.63, -0.12), 0.028, 0.058, blackAccent, finFeather, 0.96, wChan, 0.15),
                    (SIMD3<Float>(side * 0.116, 0.59,  0.02), 0.030, 0.088, slateBlue,   finFeather, 1.00, wChan, 0.48),
                    (SIMD3<Float>(side * 0.092, 0.54,  0.18), 0.024, 0.068, slateBlue,   finFeather, 0.96, wChan, 0.78),
                    (SIMD3<Float>(side * 0.052, 0.48,  0.32), 0.015, 0.036, slateDark,   finFeather, 0.92, wChan, 1.00)
                ],
                sides: 7, animMode: animWader, capStart: true, capEnd: true, into: &out
            )
        }
        // Compact slate tail (chan -2)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.50, 0.25), 0.052, 0.032, slateDark, finFeather, 0.90, -2, 0.00),
                (SIMD3<Float>(0, 0.46, 0.36), 0.044, 0.020, slateDark, finFeather, 0.94, -2, 0.60),
                (SIMD3<Float>(0, 0.43, 0.43), 0.026, 0.012, slateDark, finFeather, 0.96, -2, 1.00)
            ],
            sides: 7, animMode: animWader, capStart: false, capEnd: true, into: &out
        )
        // Iconic S-curved heron neck, white-crowned head & long golden-ochre dagger bill (chan +2)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.65, -0.18), 0.052, 0.056, breastPale, finFeather, 0.98, 2, 0.00),
                (SIMD3<Float>(0, 0.70, -0.25), 0.040, 0.044, neckGrey,   finFeather, 1.00, 2, 0.24),
                (SIMD3<Float>(0, 0.81, -0.22), 0.034, 0.036, neckGrey,   finFeather, 1.01, 2, 0.50),
                (SIMD3<Float>(0, 0.97, -0.21), 0.031, 0.033, neckGrey,   finFeather, 1.02, 2, 0.74),
                (SIMD3<Float>(0, 1.11, -0.26), 0.042, 0.046, crownWhite, finFeather, 1.04, 2, 0.90),
                (SIMD3<Float>(0, 1.13, -0.32), 0.032, 0.034, crownWhite, finFeather, 1.04, 2, 0.95),
                (SIMD3<Float>(0, 1.11, -0.42), 0.018, 0.022, billOchre,  finHorn,    1.02, 2, 0.98),
                (SIMD3<Float>(0, 1.09, -0.55), 0.005, 0.006, billOchre,  finHorn,    1.00, 2, 1.00)
            ],
            sides: 9, animMode: animWader, capStart: false, capEnd: true, into: &out
        )
        // Signature black supercilium eyebrow stripe sweeping back into dual occipital plumes!
        for side: Float in [-1, 1] {
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.030, 1.14, -0.30), 0.010, 0.012, blackAccent, finFeather, 1.02, 2, 0.92),
                    (SIMD3<Float>(side * 0.024, 1.15, -0.21), 0.010, 0.011, blackAccent, finFeather, 1.03, 2, 0.94),
                    (SIMD3<Float>(side * 0.016, 1.12, -0.10), 0.006, 0.007, blackAccent, finFeather, 1.04, 2, 0.96)
                ],
                sides: 6, animMode: animWader, capStart: true, capEnd: true, into: &out
            )
        }
        addEyePair(
            xOffset: 0.034, y: 1.125, z: -0.30, radius: 0.0095,
            chan: 2, w: 0.93, animMode: animWader, into: &out
        )
        // Tall slender wading legs with backward intertarsal ankle & spreading wading toes (chan +1 / -1)
        for side: Float in [-1, 1] {
            let lChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.055, 0.54,  0.02), 0.030, 0.034, slateBlue, finFeather, 0.88, lChan, 0.00),
                    (SIMD3<Float>(side * 0.055, 0.44,  0.00), 0.016, 0.018, slateDark, finFeather, 0.90, lChan, 0.20),
                    (SIMD3<Float>(side * 0.055, 0.30,  0.045), 0.013, 0.014, legOlive, finHorn,    0.92, lChan, 0.50),
                    (SIMD3<Float>(side * 0.055, 0.15,  0.020), 0.011, 0.011, legOlive, finHorn,    0.90, lChan, 0.78),
                    (SIMD3<Float>(side * 0.055, 0.014, 0.000), 0.012, 0.010, legOlive, finHorn,    0.86, lChan, 0.98)
                ],
                sides: 7, animMode: animWader, capStart: true, capEnd: true, into: &out
            )
            let toeBase = SIMD3<Float>(side * 0.055, 0.008, 0.00)
            for tAng: Float in [-0.46, 0.0, 0.46] {
                let tip = SIMD3<Float>(side * 0.055 + sin(tAng) * 0.088, 0.002, -cos(tAng) * 0.095)
                addSimpleLimb(from: toeBase, to: tip, r0: 0.006, r1: 0.003, sides: 5, color: legOlive, finish: finHorn, chan: lChan, w0: 0.96, w1: 1.00, animMode: animWader, into: &out)
            }
            addSimpleLimb(from: toeBase, to: SIMD3<Float>(side * 0.055, 0.004, 0.052), r0: 0.006, r1: 0.003, sides: 5, color: legOlive, finish: finHorn, chan: lChan, w0: 0.96, w1: 1.00, animMode: animWader, into: &out)
        }
        return out
    }

    // MARK: - 16. White Ibis (Snowy-White Wader with Black Wingtips & Vivid Coral Curved Sickle Bill!)

    private static func buildIbisMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let snowWhite  = SIMD4<Float>(0.95, 0.95, 0.94, 1.0)
        let ivoryShade = SIMD4<Float>(0.88, 0.87, 0.84, 1.0)
        let blackTip   = SIMD4<Float>(0.10, 0.11, 0.14, 1.0)
        let coralBill  = SIMD4<Float>(0.88, 0.34, 0.23, 1.0)
        let coralLeg   = SIMD4<Float>(0.84, 0.32, 0.24, 1.0)
        let duskyTip   = SIMD4<Float>(0.24, 0.16, 0.15, 1.0)

        // Plump snowy-white ibis body (chan 0)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.34,  0.20), 0.048, 0.044, ivoryShade, finFeather, 0.88, 0, 0.00),
                (SIMD3<Float>(0, 0.38,  0.09), 0.098, 0.095, snowWhite,  finFeather, 0.96, 0, 0.30),
                (SIMD3<Float>(0, 0.40, -0.04), 0.102, 0.098, snowWhite,  finFeather, 1.00, 0, 0.65),
                (SIMD3<Float>(0, 0.42, -0.14), 0.072, 0.074, snowWhite,  finFeather, 1.01, 0, 1.00)
            ],
            sides: 10, animMode: animWader, capStart: true, capEnd: true, into: &out
        )
        // Folded white wings ending in crisp jet-black primary tips (chan +3 / -3)
        for side: Float in [-1, 1] {
            let wChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.088, 0.41, -0.07), 0.024, 0.056, snowWhite, finFeather, 0.98, wChan, 0.15),
                    (SIMD3<Float>(side * 0.098, 0.39,  0.05), 0.024, 0.068, snowWhite, finFeather, 1.00, wChan, 0.50),
                    (SIMD3<Float>(side * 0.072, 0.36,  0.17), 0.018, 0.044, blackTip,  finFeather, 0.96, wChan, 0.82),
                    (SIMD3<Float>(side * 0.036, 0.34,  0.25), 0.011, 0.022, blackTip,  finFeather, 0.92, wChan, 1.00)
                ],
                sides: 7, animMode: animWader, capStart: true, capEnd: true, into: &out
            )
        }
        // Short white tail tucked beneath black wingtips (chan -2)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.34, 0.18), 0.042, 0.024, ivoryShade, finFeather, 0.90, -2, 0.00),
                (SIMD3<Float>(0, 0.31, 0.28), 0.032, 0.014, ivoryShade, finFeather, 0.94, -2, 1.00)
            ],
            sides: 7, animMode: animWader, capStart: false, capEnd: true, into: &out
        )
        // Graceful snowy neck, coral face & iconic long downward-curving sickle bill! (chan +2)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.42, -0.14), 0.048, 0.050, snowWhite, finFeather, 0.99, 2, 0.00),
                (SIMD3<Float>(0, 0.50, -0.19), 0.034, 0.036, snowWhite, finFeather, 1.01, 2, 0.34),
                (SIMD3<Float>(0, 0.58, -0.23), 0.030, 0.032, snowWhite, finFeather, 1.02, 2, 0.66),
                (SIMD3<Float>(0, 0.63, -0.27), 0.038, 0.040, snowWhite, finFeather, 1.04, 2, 0.85),
                (SIMD3<Float>(0, 0.62, -0.32), 0.028, 0.028, coralBill, finHorn,    1.03, 2, 0.92),
                (SIMD3<Float>(0, 0.59, -0.40), 0.015, 0.017, coralBill, finHorn,    1.02, 2, 0.95),
                (SIMD3<Float>(0, 0.53, -0.47), 0.011, 0.012, coralBill, finHorn,    1.01, 2, 0.98),
                (SIMD3<Float>(0, 0.44, -0.52), 0.005, 0.006, duskyTip,  finHorn,    1.00, 2, 1.00)
            ],
            sides: 9, animMode: animWader, capStart: false, capEnd: true, into: &out
        )
        addEyePair(
            xOffset: 0.031, y: 0.632, z: -0.295, radius: 0.0085,
            chan: 2, w: 0.89, animMode: animWader, into: &out
        )
        // Vivid coral wading legs with backward ankle & toes (chan +1 / -1)
        for side: Float in [-1, 1] {
            let lChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.044, 0.33,  0.01), 0.024, 0.026, snowWhite, finFeather, 0.88, lChan, 0.00),
                    (SIMD3<Float>(side * 0.044, 0.25,  0.00), 0.013, 0.014, coralLeg,  finHorn,    0.92, lChan, 0.28),
                    (SIMD3<Float>(side * 0.044, 0.17,  0.032), 0.011, 0.012, coralLeg, finHorn,    0.92, lChan, 0.55),
                    (SIMD3<Float>(side * 0.044, 0.08,  0.014), 0.009, 0.010, coralLeg, finHorn,    0.90, lChan, 0.82),
                    (SIMD3<Float>(side * 0.044, 0.010, 0.000), 0.010, 0.008, coralLeg, finHorn,    0.86, lChan, 0.98)
                ],
                sides: 7, animMode: animWader, capStart: true, capEnd: true, into: &out
            )
            let toeBase = SIMD3<Float>(side * 0.044, 0.007, 0.00)
            for tAng: Float in [-0.46, 0.0, 0.46] {
                let tip = SIMD3<Float>(side * 0.044 + sin(tAng) * 0.062, 0.002, -cos(tAng) * 0.066)
                addSimpleLimb(from: toeBase, to: tip, r0: 0.005, r1: 0.0025, sides: 5, color: coralLeg, finish: finHorn, chan: lChan, w0: 0.96, w1: 1.00, animMode: animWader, into: &out)
            }
            addSimpleLimb(from: toeBase, to: SIMD3<Float>(side * 0.044, 0.004, 0.036), r0: 0.005, r1: 0.0025, sides: 5, color: coralLeg, finish: finHorn, chan: lChan, w0: 0.96, w1: 1.00, animMode: animWader, into: &out)
        }
        return out
    }

    // MARK: - 17. Canada Goose (Buoyant Waterfowl Hull, Black Stocking Neck, White Chinstrap & Webbed Feet!)

    private static func buildGooseMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let bodyTaupe   = SIMD4<Float>(0.42, 0.35, 0.28, 1.0)
        let wingBrown   = SIMD4<Float>(0.33, 0.27, 0.21, 1.0)
        let chestCream  = SIMD4<Float>(0.76, 0.72, 0.64, 1.0)
        let rumpWhite   = SIMD4<Float>(0.94, 0.94, 0.93, 1.0)
        let neckBlack   = SIMD4<Float>(0.10, 0.10, 0.11, 1.0)
        let footDark    = SIMD4<Float>(0.14, 0.14, 0.15, 1.0)

        // Buoyant boat-shaped goose torso (waterline sits at y ~ 0.22 when swimming!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.29,  0.34), 0.072, 0.058, rumpWhite,  finFeather, 0.92, 0, 0.00),
                (SIMD3<Float>(0, 0.28,  0.22), 0.148, 0.122, bodyTaupe,  finFeather, 0.96, 0, 0.22),
                (SIMD3<Float>(0, 0.28,  0.04), 0.175, 0.145, bodyTaupe,  finFeather, 1.00, 0, 0.50),
                (SIMD3<Float>(0, 0.29, -0.14), 0.162, 0.140, chestCream, finFeather, 1.01, 0, 0.78),
                (SIMD3<Float>(0, 0.32, -0.26), 0.105, 0.098, chestCream, finFeather, 1.00, 0, 1.00)
            ],
            sides: 10, animMode: animSwimmer, capStart: true, capEnd: true, into: &out
        )
        // Folded brown wings riding proudly above the waterline (chan +3 / -3)
        for side: Float in [-1, 1] {
            let wChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.145, 0.33, -0.12), 0.034, 0.068, bodyTaupe, finFeather, 0.98, wChan, 0.15),
                    (SIMD3<Float>(side * 0.165, 0.32,  0.06), 0.036, 0.078, wingBrown, finFeather, 1.00, wChan, 0.50),
                    (SIMD3<Float>(side * 0.115, 0.31,  0.24), 0.026, 0.052, wingBrown, finFeather, 0.96, wChan, 0.82),
                    (SIMD3<Float>(side * 0.055, 0.31,  0.36), 0.016, 0.024, neckBlack, finFeather, 0.92, wChan, 1.00)
                ],
                sides: 7, animMode: animSwimmer, capStart: true, capEnd: true, into: &out
            )
        }
        // Crisp upturned black goose tail behind the white rump band (chan -2)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.30, 0.32), 0.062, 0.034, neckBlack, finFeather, 0.92, -2, 0.00),
                (SIMD3<Float>(0, 0.34, 0.42), 0.048, 0.020, neckBlack, finFeather, 0.96, -2, 0.65),
                (SIMD3<Float>(0, 0.37, 0.48), 0.028, 0.012, neckBlack, finFeather, 0.98, -2, 1.00)
            ],
            sides: 7, animMode: animSwimmer, capStart: false, capEnd: true, into: &out
        )
        // Signature long black stocking neck, rounded head & flat black waterfowl bill (chan +2)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.33, -0.22), 0.064, 0.066, neckBlack, finFeather, 0.96, 2, 0.00),
                (SIMD3<Float>(0, 0.43, -0.27), 0.044, 0.046, neckBlack, finFeather, 0.99, 2, 0.36),
                (SIMD3<Float>(0, 0.55, -0.31), 0.039, 0.041, neckBlack, finFeather, 1.01, 2, 0.70),
                (SIMD3<Float>(0, 0.63, -0.33), 0.048, 0.050, neckBlack, finFeather, 1.03, 2, 0.88),
                (SIMD3<Float>(0, 0.62, -0.39), 0.034, 0.024, neckBlack, finHorn,    1.01, 2, 0.95),
                (SIMD3<Float>(0, 0.61, -0.47), 0.024, 0.013, neckBlack, finHorn,    1.00, 2, 1.00)
            ],
            sides: 9, animMode: animSwimmer, capStart: false, capEnd: true, into: &out
        )
        // Iconic bright white Canada Goose cheek chinstrap wrapping from left cheek under throat to right cheek!
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(-0.046, 0.630, -0.320), 0.014, 0.018, rumpWhite, finFeather, 1.04, 2, 0.88),
                (SIMD3<Float>(-0.032, 0.594, -0.336), 0.018, 0.022, rumpWhite, finFeather, 1.04, 2, 0.88),
                (SIMD3<Float>( 0.000, 0.584, -0.342), 0.020, 0.022, rumpWhite, finFeather, 1.04, 2, 0.88),
                (SIMD3<Float>( 0.032, 0.594, -0.336), 0.018, 0.022, rumpWhite, finFeather, 1.04, 2, 0.88),
                (SIMD3<Float>( 0.046, 0.630, -0.320), 0.014, 0.018, rumpWhite, finFeather, 1.04, 2, 0.88)
            ],
            sides: 6, animMode: animSwimmer, capStart: true, capEnd: true, into: &out
        )
        addEyePair(
            xOffset: 0.040, y: 0.642, z: -0.355, radius: 0.009,
            chan: 2, w: 0.90, animMode: animSwimmer, into: &out
        )
        // Sturdy dark waterfowl legs & webbed feet (chan +1 / -1; cleanly submerged when swimming, grounded on banks!)
        for side: Float in [-1, 1] {
            let lChan: Float = side < 0 ? 1 : -1
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.068, 0.18, 0.02),
                to:   SIMD3<Float>(side * 0.068, 0.012, 0.00),
                r0: 0.018, r1: 0.013, sides: 6, color: footDark, finish: finHorn, chan: lChan, w0: 0.0, w1: 0.90, animMode: animSwimmer, into: &out
            )
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.068, 0.010,  0.02), 0.016, 0.008, footDark, finHorn, 0.86, lChan, 0.92),
                    (SIMD3<Float>(side * 0.068, 0.006, -0.05), 0.042, 0.007, footDark, finHorn, 0.84, lChan, 1.00)
                ],
                sides: 6, animMode: animSwimmer, capStart: true, capEnd: true, into: &out
            )
        }
        return out
    }

    // MARK: - 18. River Otter (Sleek Glossy Dark-Brown Mustelid with Whiskered Head & Long Muscular Tail!)

    private static func buildOtterMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let coatDark    = SIMD4<Float>(0.21, 0.13, 0.08, 1.0)
        let coatMid     = SIMD4<Float>(0.29, 0.19, 0.12, 1.0)
        let throatPale  = SIMD4<Float>(0.56, 0.48, 0.39, 1.0)
        let noseBlack   = SIMD4<Float>(0.08, 0.08, 0.09, 1.0)

        // Streamlined elongated mustelid body (chan 0, w = 0.0 rump -> 1.0 chest; finFurWet for glossy wet sheen!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.19,  0.34), 0.082, 0.076, coatDark,   finFurWet, 0.90, 0, 0.00),
                (SIMD3<Float>(0, 0.22,  0.16), 0.118, 0.106, coatDark,   finFurWet, 0.96, 0, 0.28),
                (SIMD3<Float>(0, 0.23, -0.04), 0.115, 0.104, coatMid,    finFurWet, 1.00, 0, 0.56),
                (SIMD3<Float>(0, 0.21, -0.22), 0.102, 0.094, coatMid,    finFurWet, 1.00, 0, 0.82),
                (SIMD3<Float>(0, 0.22, -0.35), 0.084, 0.080, throatPale, finFurWet, 0.98, 0, 1.00)
            ],
            sides: 10, animMode: animSwimmer, capStart: true, capEnd: true, into: &out
        )
        // Thick muscular tapering river-otter rudder tail (chan -2, w = 0 -> 1)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.18, 0.32), 0.074, 0.068, coatDark, finFurWet, 0.90, -2, 0.00),
                (SIMD3<Float>(0, 0.17, 0.48), 0.054, 0.048, coatDark, finFurWet, 0.94, -2, 0.32),
                (SIMD3<Float>(0, 0.16, 0.66), 0.034, 0.030, coatDark, finFurWet, 0.96, -2, 0.68),
                (SIMD3<Float>(0, 0.15, 0.86), 0.014, 0.013, coatDark, finFurWet, 0.96, -2, 1.00)
            ],
            sides: 8, animMode: animSwimmer, capStart: false, capEnd: true, into: &out
        )
        // Sleek neck, broad flattened otter skull, pale cheeks & blunt dark wet nose (chan +2)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.22, -0.33), 0.078, 0.074, coatMid,    finFurWet, 0.98, 2, 0.00),
                (SIMD3<Float>(0, 0.24, -0.43), 0.074, 0.068, coatMid,    finFurWet, 1.01, 2, 0.45),
                (SIMD3<Float>(0, 0.25, -0.51), 0.078, 0.062, coatDark,   finFurWet, 1.03, 2, 0.78),
                (SIMD3<Float>(0, 0.23, -0.58), 0.056, 0.042, throatPale, finFurWet, 1.02, 2, 0.92),
                (SIMD3<Float>(0, 0.22, -0.62), 0.026, 0.020, noseBlack,  finHorn,   1.00, 2, 1.00)
            ],
            sides: 9, animMode: animSwimmer, capStart: false, capEnd: true, into: &out
        )
        // Small low-set rounded otter ears
        for side: Float in [-1, 1] {
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.062, 0.275, -0.47),
                to:   SIMD3<Float>(side * 0.082, 0.300, -0.46),
                r0: 0.020, r1: 0.013, sides: 6, color: coatDark, finish: finFurWet, chan: 2, w0: 0.74, w1: 0.82, animMode: animSwimmer, into: &out
            )
        }
        addEyePair(
            xOffset: 0.052, y: 0.268, z: -0.545, radius: 0.011,
            chan: 2, w: 0.84, animMode: animSwimmer, into: &out
        )
        // Short athletic webbed otter legs (front chan ±1, rear chan ±3)
        for side: Float in [-1, 1] {
            let fChan: Float = side < 0 ? 1 : -1
            let rChan: Float = side < 0 ? 3 : -3
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.090, 0.16, -0.22),
                to:   SIMD3<Float>(side * 0.095, 0.018, -0.25),
                r0: 0.036, r1: 0.026, sides: 7, color: coatDark, finish: finFurWet, chan: fChan, w0: 0.0, w1: 0.92, animMode: animSwimmer, into: &out
            )
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.095, 0.014, -0.23), 0.028, 0.012, coatDark, finFurWet, 0.84, fChan, 0.94),
                    (SIMD3<Float>(side * 0.095, 0.010, -0.30), 0.034, 0.010, coatDark, finFurWet, 0.82, fChan, 1.00)
                ],
                sides: 6, animMode: animSwimmer, capStart: true, capEnd: true, into: &out
            )
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.096, 0.17, 0.22),
                to:   SIMD3<Float>(side * 0.102, 0.018, 0.20),
                r0: 0.042, r1: 0.028, sides: 7, color: coatDark, finish: finFurWet, chan: rChan, w0: 0.0, w1: 0.92, animMode: animSwimmer, into: &out
            )
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.102, 0.014, 0.22), 0.030, 0.012, coatDark, finFurWet, 0.84, rChan, 0.94),
                    (SIMD3<Float>(side * 0.102, 0.010, 0.13), 0.040, 0.010, coatDark, finFurWet, 0.82, rChan, 1.00)
                ],
                sides: 6, animMode: animSwimmer, capStart: true, capEnd: true, into: &out
            )
        }
        return out
    }

    // MARK: - 19. North American Beaver (Plump Chestnut Coat, Orange Incisors & Iconic Broad Flat Scaly Paddle Tail!)

    private static func buildBeaverMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let coatChestnut = SIMD4<Float>(0.32, 0.19, 0.10, 1.0)
        let coatDark     = SIMD4<Float>(0.21, 0.12, 0.07, 1.0)
        let tailBlack    = SIMD4<Float>(0.13, 0.12, 0.12, 1.0)
        let incisorAmber = SIMD4<Float>(0.90, 0.50, 0.12, 1.0)

        // Stocky pear-shaped arched beaver body (chan 0, finFurWet)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.18,  0.32), 0.120, 0.105, coatDark,     finFurWet, 0.88, 0, 0.00),
                (SIMD3<Float>(0, 0.22,  0.14), 0.192, 0.172, coatChestnut, finFurWet, 0.96, 0, 0.30),
                (SIMD3<Float>(0, 0.23, -0.04), 0.182, 0.165, coatChestnut, finFurWet, 1.00, 0, 0.62),
                (SIMD3<Float>(0, 0.22, -0.20), 0.138, 0.132, coatDark,     finFurWet, 1.00, 0, 0.88),
                (SIMD3<Float>(0, 0.23, -0.28), 0.105, 0.102, coatDark,     finFurWet, 0.98, 0, 1.00)
            ],
            sides: 10, animMode: animSwimmer, capStart: true, capEnd: true, into: &out
        )
        // ICONIC broad, flat, leathery scaly black beaver paddle tail! (chan -2, finReptile for pebbled scale texture!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.195, 0.30), 0.056, 0.032, tailBlack, finReptile, 0.90, -2, 0.00),
                (SIMD3<Float>(0, 0.195, 0.42), 0.105, 0.022, tailBlack, finReptile, 0.94, -2, 0.30),
                (SIMD3<Float>(0, 0.192, 0.56), 0.118, 0.019, tailBlack, finReptile, 0.96, -2, 0.65),
                (SIMD3<Float>(0, 0.190, 0.68), 0.088, 0.015, tailBlack, finReptile, 0.96, -2, 0.90),
                (SIMD3<Float>(0, 0.188, 0.74), 0.036, 0.010, tailBlack, finReptile, 0.95, -2, 1.00)
            ],
            sides: 10, animMode: animSwimmer, capStart: false, capEnd: true, into: &out
        )
        // Compact rounded beaver head, small ears & blunt muzzle (chan +2)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.23, -0.26), 0.102, 0.098, coatChestnut, finFurWet, 0.98, 2, 0.00),
                (SIMD3<Float>(0, 0.25, -0.35), 0.098, 0.092, coatChestnut, finFurWet, 1.02, 2, 0.50),
                (SIMD3<Float>(0, 0.23, -0.43), 0.072, 0.068, coatDark,     finFurWet, 1.02, 2, 0.85),
                (SIMD3<Float>(0, 0.22, -0.47), 0.036, 0.030, tailBlack,    finHorn,   1.00, 2, 1.00)
            ],
            sides: 9, animMode: animSwimmer, capStart: false, capEnd: true, into: &out
        )
        // Small rounded ears
        for side: Float in [-1, 1] {
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.070, 0.295, -0.33),
                to:   SIMD3<Float>(side * 0.086, 0.325, -0.32),
                r0: 0.020, r1: 0.014, sides: 6, color: coatDark, finish: finFurWet, chan: 2, w0: 0.55, w1: 0.65, animMode: animSwimmer, into: &out
            )
            // Prominent bright orange beaver chisel incisors!
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.014, 0.195, -0.442),
                to:   SIMD3<Float>(side * 0.013, 0.168, -0.446),
                r0: 0.0085, r1: 0.007, sides: 5, color: incisorAmber, finish: finHorn, chan: 2, w0: 0.88, w1: 0.96, animMode: animSwimmer, into: &out
            )
        }
        addEyePair(
            xOffset: 0.072, y: 0.270, z: -0.395, radius: 0.011,
            chan: 2, w: 0.72, animMode: animSwimmer, into: &out
        )
        // Short sturdy paws & large dark webbed hind feet
        for side: Float in [-1, 1] {
            let fChan: Float = side < 0 ? 1 : -1
            let rChan: Float = side < 0 ? 3 : -3
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.115, 0.16, -0.18),
                to:   SIMD3<Float>(side * 0.115, 0.012, -0.20),
                r0: 0.042, r1: 0.026, sides: 7, color: tailBlack, finish: finFurWet, chan: fChan, w0: 0.0, w1: 0.96, animMode: animSwimmer, into: &out
            )
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.135, 0.17, 0.15),
                to:   SIMD3<Float>(side * 0.140, 0.015, 0.13),
                r0: 0.052, r1: 0.032, sides: 7, color: tailBlack, finish: finFurWet, chan: rChan, w0: 0.0, w1: 0.90, animMode: animSwimmer, into: &out
            )
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.140, 0.014, 0.16), 0.036, 0.012, tailBlack, finHorn, 0.84, rChan, 0.92),
                    (SIMD3<Float>(side * 0.140, 0.010, 0.06), 0.048, 0.010, tailBlack, finHorn, 0.82, rChan, 1.00)
                ],
                sides: 6, animMode: animSwimmer, capStart: true, capEnd: true, into: &out
            )
        }
        return out
    }

    // MARK: - 20. Muskrat (Compact Velvety Russet Semi-Aquatic Rodent with Slender Rudder Tail!)

    private static func buildMuskratMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let coatRusset = SIMD4<Float>(0.30, 0.16, 0.09, 1.0)
        let coatAuburn = SIMD4<Float>(0.38, 0.22, 0.12, 1.0)
        let tailDark   = SIMD4<Float>(0.14, 0.13, 0.13, 1.0)

        // Compact rounded velvety body (chan 0, finFurWet)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.10,  0.17), 0.065, 0.058, coatRusset, finFurWet, 0.90, 0, 0.00),
                (SIMD3<Float>(0, 0.12,  0.06), 0.108, 0.098, coatAuburn, finFurWet, 0.97, 0, 0.35),
                (SIMD3<Float>(0, 0.12, -0.06), 0.100, 0.092, coatAuburn, finFurWet, 1.00, 0, 0.70),
                (SIMD3<Float>(0, 0.12, -0.15), 0.072, 0.068, coatRusset, finFurWet, 0.99, 0, 1.00)
            ],
            sides: 9, animMode: animSwimmer, capStart: true, capEnd: true, into: &out
        )
        // Signature long slender laterally-compressed rudder tail (taller than wide: rx < ry!) (chan -2)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.118, 0.15), 0.015, 0.022, tailDark, finReptile, 0.90, -2, 0.00),
                (SIMD3<Float>(0, 0.116, 0.26), 0.011, 0.020, tailDark, finReptile, 0.94, -2, 0.35),
                (SIMD3<Float>(0, 0.114, 0.37), 0.008, 0.016, tailDark, finReptile, 0.96, -2, 0.70),
                (SIMD3<Float>(0, 0.112, 0.47), 0.004, 0.008, tailDark, finReptile, 0.96, -2, 1.00)
            ],
            sides: 7, animMode: animSwimmer, capStart: false, capEnd: true, into: &out
        )
        // Compact rounded head, tiny ears & blunt dark nose (chan +2)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.12, -0.14), 0.068, 0.064, coatRusset, finFurWet, 0.99, 2, 0.00),
                (SIMD3<Float>(0, 0.13, -0.20), 0.060, 0.056, coatRusset, finFurWet, 1.02, 2, 0.55),
                (SIMD3<Float>(0, 0.115, -0.25), 0.036, 0.032, coatRusset, finFurWet, 1.01, 2, 0.88),
                (SIMD3<Float>(0, 0.112, -0.27), 0.018, 0.015, tailDark,   finHorn,   1.00, 2, 1.00)
            ],
            sides: 8, animMode: animSwimmer, capStart: false, capEnd: true, into: &out
        )
        for side: Float in [-1, 1] {
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.044, 0.160, -0.18),
                to:   SIMD3<Float>(side * 0.054, 0.175, -0.175),
                r0: 0.011, r1: 0.008, sides: 5, color: coatRusset, finish: finFurWet, chan: 2, w0: 0.55, w1: 0.65, animMode: animSwimmer, into: &out
            )
        }
        addEyePair(
            xOffset: 0.044, y: 0.142, z: -0.222, radius: 0.0075,
            chan: 2, w: 0.72, animMode: animSwimmer, into: &out
        )
        // Small dark paws reaching y = 0
        for side: Float in [-1, 1] {
            let fChan: Float = side < 0 ? 1 : -1
            let rChan: Float = side < 0 ? 3 : -3
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.068, 0.08, -0.09),
                to:   SIMD3<Float>(side * 0.068, 0.008, -0.10),
                r0: 0.022, r1: 0.014, sides: 6, color: tailDark, finish: finFurWet, chan: fChan, w0: 0.0, w1: 1.0, animMode: animSwimmer, into: &out
            )
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.076, 0.09, 0.08),
                to:   SIMD3<Float>(side * 0.078, 0.008, 0.07),
                r0: 0.026, r1: 0.016, sides: 6, color: tailDark, finish: finFurWet, chan: rChan, w0: 0.0, w1: 1.0, animMode: animSwimmer, into: &out
            )
        }
        return out
    }

    // MARK: - Smooth 3D Organic Lofting & Wing Geometry Helpers

    private static func addOrganicLoft(
        stations: [(pos: SIMD3<Float>, rx: Float, ry: Float, col: SIMD4<Float>, fin: Float, ao: Float, chan: Float, w: Float)],
        sides: Int,
        animMode: Float,
        capStart: Bool,
        capEnd: Bool,
        into out: inout [RideVertex]
    ) {
        let count = stations.count
        guard count >= 2 else { return }

        var tangs = [SIMD3<Float>](repeating: SIMD3<Float>(0, 0, -1), count: count)
        var rights = [SIMD3<Float>](repeating: SIMD3<Float>(1, 0, 0), count: count)
        var ups = [SIMD3<Float>](repeating: SIMD3<Float>(0, 1, 0), count: count)

        for i in 0..<count {
            let prev = stations[max(0, i - 1)].pos
            let next = stations[min(count - 1, i + 1)].pos
            let d = next - prev
            let len = simd_length(d)
            let tang = len > 1e-5 ? (d / len) : SIMD3<Float>(0, 0, -1)
            tangs[i] = tang

            let refUp: SIMD3<Float> = abs(tang.y) < 0.90 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(0, 0, -1)
            let upProj = i == 0
                ? (refUp - tang * simd_dot(refUp, tang))
                : (ups[i - 1] - tang * simd_dot(ups[i - 1], tang))
            let u = simd_length_squared(upProj) > 1e-5 ? simd_normalize(upProj) : simd_normalize(refUp - tang * simd_dot(refUp, tang))
            ups[i] = u
            rights[i] = simd_normalize(simd_cross(tang, u))
        }

        var gridPos = [SIMD3<Float>](repeating: .zero, count: count * sides)
        for r in 0..<count {
            let st = stations[r]
            for s in 0..<sides {
                let a = Float(s) / Float(sides) * (.pi * 2.0)
                gridPos[r * sides + s] = st.pos + rights[r] * (cos(a) * st.rx) + ups[r] * (sin(a) * st.ry)
            }
        }

        var gridNorm = [SIMD3<Float>](repeating: SIMD3<Float>(0, 1, 0), count: count * sides)
        for r in 0..<count {
            let rPrev = max(0, r - 1)
            let rNext = min(count - 1, r + 1)
            for s in 0..<sides {
                let sPrev = (s + sides - 1) % sides
                let sNext = (s + 1) % sides
                let pLong = gridPos[rNext * sides + s] - gridPos[rPrev * sides + s]
                let pCirc = gridPos[r * sides + sNext] - gridPos[r * sides + sPrev]
                var n = simd_cross(pCirc, pLong)
                let len2 = simd_length_squared(n)
                if len2 > 1e-10 {
                    n /= sqrt(len2)
                    if simd_dot(n, gridPos[r * sides + s] - stations[r].pos) < 0 { n = -n }
                } else {
                    let radial = gridPos[r * sides + s] - stations[r].pos
                    n = simd_length_squared(radial) > 1e-8 ? simd_normalize(radial) : ups[r]
                }
                gridNorm[r * sides + s] = n
            }
        }

        for r in 0..<(count - 1) {
            let st0 = stations[r]
            let st1 = stations[r + 1]
            let uv0 = SIMD2<Float>(st0.chan, st0.w)
            let uv1 = SIMD2<Float>(st1.chan, st1.w)
            let ex0 = SIMD4<Float>(matWildlife, st0.fin, st0.ao, animMode)
            let ex1 = SIMD4<Float>(matWildlife, st1.fin, st1.ao, animMode)

            for s in 0..<sides {
                let s1 = (s + 1) % sides
                let i00 = r * sides + s
                let i01 = r * sides + s1
                let i10 = (r + 1) * sides + s
                let i11 = (r + 1) * sides + s1
                let v00 = RideVertex(position: gridPos[i00], normal: gridNorm[i00], color: st0.col, uv: uv0, extra: ex0)
                let v01 = RideVertex(position: gridPos[i01], normal: gridNorm[i01], color: st0.col, uv: uv0, extra: ex0)
                let v10 = RideVertex(position: gridPos[i10], normal: gridNorm[i10], color: st1.col, uv: uv1, extra: ex1)
                let v11 = RideVertex(position: gridPos[i11], normal: gridNorm[i11], color: st1.col, uv: uv1, extra: ex1)
                out.append(v00); out.append(v01); out.append(v11)
                out.append(v00); out.append(v11); out.append(v10)
            }
        }

        func addCap(idx: Int, poleSign: Float) {
            let st = stations[idx]
            let pole = tangs[idx] * poleSign
            let capR = 0.5 * (st.rx + st.ry) * 0.72
            let centerTip = st.pos + pole * capR
            let uv = SIMD2<Float>(st.chan, st.w)
            let ex = SIMD4<Float>(matWildlife, st.fin, st.ao, animMode)
            let vTip = RideVertex(position: centerTip, normal: pole, color: st.col, uv: uv, extra: ex)
            for s in 0..<sides {
                let s1 = (s + 1) % sides
                let i0 = idx * sides + s
                let i1 = idx * sides + s1
                let v0 = RideVertex(position: gridPos[i0], normal: gridNorm[i0], color: st.col, uv: uv, extra: ex)
                let v1 = RideVertex(position: gridPos[i1], normal: gridNorm[i1], color: st.col, uv: uv, extra: ex)
                out.append(v0); out.append(v1); out.append(vTip)
            }
        }
        if capStart { addCap(idx: 0, poleSign: -1) }
        if capEnd { addCap(idx: count - 1, poleSign: 1) }
    }

    private static func addSimpleLimb(
        from a: SIMD3<Float>,
        to b: SIMD3<Float>,
        r0: Float,
        r1: Float,
        sides: Int,
        color: SIMD4<Float>,
        finish: Float,
        chan: Float,
        w0: Float,
        w1: Float,
        animMode: Float,
        into out: inout [RideVertex]
    ) {
        addOrganicLoft(
            stations: [
                (a, r0, r0, color, finish, 0.90, chan, w0),
                (b, r1, r1, color, finish, 0.98, chan, w1)
            ],
            sides: sides,
            animMode: animMode,
            capStart: false,
            capEnd: true,
            into: &out
        )
    }

    private static func addEyePair(
        xOffset: Float,
        y: Float,
        z: Float,
        radius: Float,
        chan: Float,
        w: Float,
        animMode: Float,
        into out: inout [RideVertex]
    ) {
        // Dark obsidian glossy eye spheres (recognized by low luminance in finHorn shader for crisp corneal glint!)
        let eyeCol = SIMD4<Float>(0.035, 0.035, 0.042, 1.0)
        for side: Float in [-1, 1] {
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * xOffset, y, z + radius * 0.72), radius * 0.62, radius * 0.62, eyeCol, finHorn, 1.04, chan, w),
                    (SIMD3<Float>(side * xOffset, y, z),                 radius,        radius,        eyeCol, finHorn, 1.04, chan, w),
                    (SIMD3<Float>(side * xOffset, y, z - radius * 0.72), radius * 0.62, radius * 0.62, eyeCol, finHorn, 1.04, chan, w)
                ],
                sides: 7,
                animMode: animMode,
                capStart: true,
                capEnd: true,
                into: &out
            )
        }
    }

    /// Single-surface cambered 3D airfoil wing sheet for eagles & pterodactyls.
    /// Rendered double-sided with view-oriented dorsal/ventral normal flipping in `wildlifeFragment`
    /// so thin flapping membranes never Z-fight against an underside quad at distance.
    private static func addWingSheet(
        spans: [(x: Float, y: Float, zLead: Float, zTrail: Float, thick: Float, w: Float, col: SIMD4<Float>)],
        channel: Float,
        finish: Float,
        animMode: Float,
        trailColor: SIMD4<Float>? = nil,
        into out: inout [RideVertex]
    ) {
        guard spans.count >= 2 else { return }
        let upN = SIMD3<Float>(0, 1, 0)

        for i in 0..<(spans.count - 1) {
            let a = spans[i]
            let b = spans[i + 1]
            let aMidZ = a.zLead + (a.zTrail - a.zLead) * 0.36
            let bMidZ = b.zLead + (b.zTrail - b.zLead) * 0.36

            let aL  = SIMD3<Float>(a.x, a.y, a.zLead)
            let aMT = SIMD3<Float>(a.x, a.y + a.thick, aMidZ)
            let aT  = SIMD3<Float>(a.x, a.y - a.thick * 0.15, a.zTrail)

            let bL  = SIMD3<Float>(b.x, b.y, b.zLead)
            let bMT = SIMD3<Float>(b.x, b.y + b.thick, bMidZ)
            let bT  = SIMD3<Float>(b.x, b.y - b.thick * 0.15, b.zTrail)

            let uvA = SIMD2<Float>(channel, a.w)
            let uvB = SIMD2<Float>(channel, b.w)
            let exA = SIMD4<Float>(matWildlife, finish, 0.96, animMode)
            let exB = SIMD4<Float>(matWildlife, finish, 1.00, animMode)
            let aTrailCol = trailColor ?? a.col
            let bTrailCol = trailColor ?? b.col

            // Keep outward geometric winding consistently CCW when viewed from above (+Y)
            // regardless of whether the span walks toward -X (left wing) or +X (right wing / tail).
            let flipWinding = (b.x > a.x)

            func quad(
                _ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>,
                _ n: SIMD3<Float>,
                _ c0: SIMD4<Float>, _ c1: SIMD4<Float>, _ c2: SIMD4<Float>, _ c3: SIMD4<Float>,
                _ eA: SIMD4<Float>, _ eB: SIMD4<Float>
            ) {
                let v0 = RideVertex(position: p0, normal: n, color: c0, uv: uvA, extra: eA)
                let v1 = RideVertex(position: p1, normal: n, color: c1, uv: uvB, extra: eB)
                let v2 = RideVertex(position: p2, normal: n, color: c2, uv: uvB, extra: eB)
                let v3 = RideVertex(position: p3, normal: n, color: c3, uv: uvA, extra: eA)
                if flipWinding {
                    out.append(v0); out.append(v2); out.append(v1)
                    out.append(v0); out.append(v3); out.append(v2)
                } else {
                    out.append(v0); out.append(v1); out.append(v2)
                    out.append(v0); out.append(v2); out.append(v3)
                }
            }

            // Single cambered wing surface (leading coverts + trailing flight feathers)
            quad(aL, bL, bMT, aMT, simd_normalize(upN + SIMD3<Float>(0, 0, -0.25)), a.col, b.col, b.col, a.col, exA, exB)
            quad(aMT, bMT, bT, aT, simd_normalize(upN + SIMD3<Float>(0, 0, 0.18)), a.col, b.col, bTrailCol, aTrailCol, exA, exB)
        }
    }
}

/// Real-time interactive state machine for flocking corvids (crows & mountain jays):
/// perched on road/trees -> startled by approaching cyclist -> staggered burst takeoff ->
/// wheeling flight arc -> flare & alight onto destination tree/perch (never freezes if rider pauses!).
public final class WildlifeFlockSimulator {
    public enum BirdFlightPhase: Equatable, Sendable {
        case perched
        case reacting
        case flying
        case alit
    }

    private enum BirdState {
        case perched
        case reacting(elapsed: Float)
        case flying(elapsed: Float)
        case alit
    }

    private var statesBySpecies: [WildlifeSpecies: [BirdState]] = [:]

    public init() {}

    public func reset() {
        statesBySpecies.removeAll(keepingCapacity: true)
    }

    public func phases(for species: WildlifeSpecies) -> [BirdFlightPhase] {
        guard let arr = statesBySpecies[species] else { return [] }
        return arr.map { st in
            switch st {
            case .perched: return .perched
            case .reacting: return .reacting
            case .flying: return .flying
            case .alit: return .alit
            }
        }
    }

    /// Advances visible corvid flocks in real time (`dt`) and populates `outInstances` for GPU upload.
    public func step(
        species: WildlifeSpecies,
        plans: [FlockBirdFlightPlan],
        riderDist: Float,
        dt: Float,
        minDist: Float,
        maxDist: Float,
        into outInstances: inout [WildlifeInstance]
    ) {
        outInstances.removeAll(keepingCapacity: true)
        guard !plans.isEmpty else { return }

        var states = statesBySpecies[species] ?? []
        if states.count != plans.count {
            states = [BirdState](repeating: .perched, count: plans.count)
        }

        let clampedDt = max(0.0, min(0.1, dt))
        let scanMin = minDist - 120.0

        // Binary search first plan whose courseDistance >= scanMin
        var lo = 0, hi = plans.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if plans[mid].courseDistance < scanMin { lo = mid + 1 } else { hi = mid }
        }

        var idx = lo
        while idx < plans.count && plans[idx].courseDistance <= maxDist {
            let plan = plans[idx]
            var st = states[idx]

            // If the cyclist scrubbed far back before this flock, reset it to perched so it replays naturally!
            if riderDist < plan.courseDistance - plan.alarmDistance - 35.0 {
                st = .perched
            } else {
                switch st {
                case .perched:
                    if riderDist >= plan.courseDistance - plan.alarmDistance && riderDist <= plan.courseDistance + 16.0 {
                        if plan.reactionDelay <= 1e-4 {
                            st = .flying(elapsed: 0.0)
                        } else {
                            st = .reacting(elapsed: 0.0)
                        }
                    }
                case .reacting(let elapsed):
                    let next = elapsed + clampedDt
                    if next >= plan.reactionDelay {
                        st = .flying(elapsed: next - plan.reactionDelay)
                    } else {
                        st = .reacting(elapsed: next)
                    }
                case .flying(let elapsed):
                    let next = elapsed + clampedDt
                    if next >= plan.flightDuration {
                        st = .alit
                    } else {
                        st = .flying(elapsed: next)
                    }
                case .alit:
                    break
                }
            }
            states[idx] = st

            let inst = Self.makeInstance(plan: plan, state: st)
            let liveDist = inst.motionParams.w
            if liveDist >= minDist && liveDist <= maxDist {
                outInstances.append(inst)
            }
            idx += 1
        }

        statesBySpecies[species] = states
    }

    /// Pure deterministic evaluator for offline snapshots (no mutable live state).
    public static func evaluateSnapshot(
        plans: [FlockBirdFlightPlan],
        riderDist: Float,
        minDist: Float,
        maxDist: Float,
        into outInstances: inout [WildlifeInstance]
    ) {
        outInstances.removeAll(keepingCapacity: true)
        guard !plans.isEmpty else { return }

        let scanMin = minDist - 120.0
        var lo = 0, hi = plans.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if plans[mid].courseDistance < scanMin { lo = mid + 1 } else { hi = mid }
        }

        var idx = lo
        while idx < plans.count && plans[idx].courseDistance <= maxDist {
            let plan = plans[idx]
            let triggerDist = plan.courseDistance - plan.alarmDistance
            let state: BirdState
            if riderDist < triggerDist {
                state = .perched
            } else {
                let syntheticElapsed = (riderDist - triggerDist) / 10.5
                if syntheticElapsed < plan.reactionDelay {
                    state = .reacting(elapsed: syntheticElapsed)
                } else {
                    let flightElapsed = syntheticElapsed - plan.reactionDelay
                    state = flightElapsed >= plan.flightDuration ? .alit : .flying(elapsed: flightElapsed)
                }
            }
            let inst = makeInstance(plan: plan, state: state)
            let liveDist = inst.motionParams.w
            if liveDist >= minDist && liveDist <= maxDist {
                outInstances.append(inst)
            }
            idx += 1
        }
    }

    private static func makeInstance(plan: FlockBirdFlightPlan, state: BirdState) -> WildlifeInstance {
        switch state {
        case .perched, .reacting:
            return WildlifeInstance(
                position: plan.perchPosition,
                scale: plan.scale,
                yaw: plan.perchYaw,
                orbitOrWalk: 0.0, // pitch = 0
                phase: plan.phase,
                courseDistance: plan.courseDistance,
                densityThreshold: plan.densityThreshold,
                hueShift: plan.hueShift,
                animSpeed: 0.0,   // bankRoll = 0
                isPrehistoric: false
            )
        case .alit:
            return WildlifeInstance(
                position: plan.alightPosition,
                scale: plan.scale,
                yaw: plan.alightYaw,
                orbitOrWalk: 0.0,
                phase: plan.phase,
                courseDistance: plan.alightCourseDistance,
                densityThreshold: plan.densityThreshold,
                hueShift: plan.hueShift,
                animSpeed: 0.0,
                isPrehistoric: false
            )
        case .flying(let elapsed):
            let u = max(0.0, min(1.0, elapsed / max(0.5, plan.flightDuration)))
            // Brisk takeoff acceleration + smooth braking flare into alight perch
            let s = 0.25 * u + 0.75 * (u * u * (3.0 - 2.0 * u))
            let omt = 1.0 - s
            let omt2 = omt * omt
            let s2 = s * s

            let p0 = plan.perchPosition
            let p1 = plan.control1
            let p2 = plan.control2
            let p3 = plan.alightPosition

            let pos = p0 * (omt2 * omt)
                    + p1 * (3.0 * omt2 * s)
                    + p2 * (3.0 * omt * s2)
                    + p3 * (s2 * s)

            let vel = (p1 - p0) * (3.0 * omt2)
                    + (p2 - p1) * (6.0 * omt * s)
                    + (p3 - p2) * (3.0 * s2)

            let acc = (p2 - p1 * 2.0 + p0) * (6.0 * omt)
                    + (p3 - p2 * 2.0 + p1) * (6.0 * s)

            let horizSpd = hypot(vel.x, vel.z)
            let rawYaw = horizSpd > 1e-3 ? atan2(vel.x, -vel.z) : plan.alightYaw
            let launchBlend = smoothstep01(0.0, 0.09, u)
            let landBlend = smoothstep01(0.88, 1.0, u)
            let yawAfterLaunch = lerpAngle(plan.perchYaw, rawYaw, launchBlend)
            let yaw = lerpAngle(yawAfterLaunch, plan.alightYaw, landBlend)

            let rawPitch = atan2(vel.y, max(0.5, horizSpd))
            let flareBoost = 0.34 * smoothstep01(0.75, 0.94, u) * (1.0 - smoothstep01(0.95, 1.0, u))
            let pitch = max(-0.55, min(0.68, rawPitch + flareBoost)) * (1.0 - landBlend)

            let turnCross = (vel.x * acc.z - vel.z * acc.x) / max(1.0, horizSpd * horizSpd)
            let bankRoll = max(-0.52, min(0.52, -turnCross * 0.42)) * launchBlend * (1.0 - landBlend)

            let flightBlend = smoothstep01(0.0, 0.08, u) * (1.0 - smoothstep01(0.90, 1.0, u))
            let liveDist = plan.courseDistance + (plan.alightCourseDistance - plan.courseDistance) * s

            var inst = WildlifeInstance(
                position: pos,
                scale: plan.scale,
                yaw: yaw,
                orbitOrWalk: pitch,
                phase: plan.phase,
                courseDistance: liveDist,
                densityThreshold: plan.densityThreshold,
                hueShift: plan.hueShift,
                animSpeed: bankRoll,
                isPrehistoric: false
            )
            inst.behaviorParams.w = flightBlend
            return inst
        }
    }

    private static func smoothstep01(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - edge0) / max(1e-5, edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    private static func lerpAngle(_ a: Float, _ b: Float, _ t: Float) -> Float {
        let diff = atan2(sin(b - a), cos(b - a))
        return a + diff * t
    }
}

/// Deterministic, pause-proof CPU evaluator for terrain-following ground wildlife (Brachiosaurus, Triceratops,
/// Red Deer Stag, Brown Bear, Alpine Ibex, Walking Grouse).
/// Computes exact C1 walk-and-browse motion along each verified 3D terrain circuit with zero-slip stride phase
/// integration, smooth terrain slope pitch, and curvature-driven neck/tail turning bend.
public enum WildlifeGroundWalkerEvaluator {
    /// Analytical walk-and-browse motion state at `worldTime`.
    public struct LocomotionState: Sendable {
        public let traveledDistance: Double
        public let linearSpeed: Float
        public let gaitBlend: Float
        public let stridePhase: Float
    }

    /// Evaluates exact analytical C1 distance traveled, instantaneous speed, gait blend (0=browsing, 1=striding),
    /// and zero-slip wrapped stride phase at `worldTime` (in Double precision so multi-hour rides never drift).
    public static func evaluateLocomotion(plan: GroundWalkPlan, at worldTime: Double) -> LocomotionState {
        guard plan.isWalking else {
            return LocomotionState(
                traveledDistance: 0.0,
                linearSpeed: 0.0,
                gaitBlend: 0.0,
                stridePhase: plan.phaseSeed
            )
        }

        let vMax = Double(plan.cruiseSpeed)
        let tWalk = max(0.5, Double(plan.boutWalkDuration))
        let tPause = max(0.0, Double(plan.boutPauseDuration))
        let tRamp = min(Double(plan.rampDuration), tWalk * 0.45)
        let tBout = tWalk + tPause
        let sBout = vMax * (tWalk - tRamp)

        let tShift = max(0.0, worldTime + Double(plan.timeOffset))
        let boutIndex = floor(tShift / tBout)
        let tau = tShift - boutIndex * tBout

        let sInBout: Double
        let speedNow: Double
        if tau < tRamp {
            // Smooth raised-cosine acceleration: v(tau) = 0.5 * vMax * (1 - cos(pi * tau / tRamp))
            let a = Double.pi * tau / max(1e-6, tRamp)
            sInBout = vMax * (0.5 * tau - (tRamp / (2.0 * Double.pi)) * sin(a))
            speedNow = 0.5 * vMax * (1.0 - cos(a))
        } else if tau < tWalk - tRamp {
            // Steady natural cruising stride
            let sRamp = 0.5 * vMax * tRamp
            sInBout = sRamp + vMax * (tau - tRamp)
            speedNow = vMax
        } else if tau < tWalk {
            // Smooth raised-cosine deceleration into a calm browsing/grazing pause
            let u = tau - (tWalk - tRamp)
            let a = Double.pi * u / max(1e-6, tRamp)
            let sBeforeDecel = vMax * (tWalk - 1.5 * tRamp)
            sInBout = sBeforeDecel + vMax * (0.5 * u + (tRamp / (2.0 * Double.pi)) * sin(a))
            speedNow = 0.5 * vMax * (1.0 + cos(a))
        } else {
            // Calm browsing / grazing pause (feet firmly planted, zero body rotation)
            sInBout = sBout
            speedNow = 0.0
        }

        let totalTraveled = boutIndex * sBout + sInBout
        let speedFrac = Float(speedNow / max(1e-6, vMax))
        let gaitBlend = smoothstep01(0.0, 0.36, speedFrac)

        // Exact zero-slip stride phase calibration:
        // During stance (fraction `duty` of a 2*pi cycle), foot moves backward by 2 * swingAmp * scale;
        // matching forward travel deltaS gives d(phase)/dS = (pi * duty) / (swingAmp * scale).
        let radPerMeter = (Double.pi * Double(plan.duty)) / max(0.05, Double(plan.swingAmp) * Double(plan.scale))
        let rawPhase = Double(plan.phaseSeed) + totalTraveled * radPerMeter
        var wrappedPhase = rawPhase.truncatingRemainder(dividingBy: 2.0 * Double.pi)
        if wrappedPhase < 0 { wrappedPhase += 2.0 * Double.pi }

        return LocomotionState(
            traveledDistance: totalTraveled,
            linearSpeed: Float(speedNow),
            gaitBlend: gaitBlend,
            stridePhase: Float(wrappedPhase)
        )
    }

    /// Samples a closed terrain-walking circuit at `rawArc` meters using smooth Catmull-Rom XZ interpolation,
    /// terrain-clamped Y elevation, circular yaw interpolation, and smooth slope pitch & curvature.
    public static func sampleLoopWaypoint(plan: GroundWalkPlan, atArc rawArc: Float) -> GroundWalkWaypoint {
        let wps = plan.waypoints
        guard wps.count >= 2 && plan.totalLength > 1e-3 else {
            return wps.first ?? GroundWalkWaypoint(
                position: .zero, yaw: 0, pitch: 0, curvature: 0, arcLength: 0, courseDistance: plan.courseDistance
            )
        }
        let n = wps.count
        let s: Float
        let i0: Int
        let i1: Int
        let iPrev: Int
        let iNext: Int
        let s0: Float
        let s1: Float
        if plan.isClosedLoop {
            var wrapped = rawArc.truncatingRemainder(dividingBy: plan.totalLength)
            if wrapped < 0 { wrapped += plan.totalLength }
            s = wrapped
            var lo = 0, hi = n - 1
            while lo < hi {
                let mid = (lo + hi + 1) >> 1
                if wps[mid].arcLength <= s { lo = mid } else { hi = mid - 1 }
            }
            i0 = lo
            i1 = (i0 + 1) % n
            iPrev = (i0 + n - 1) % n
            iNext = (i1 + 1) % n
            s0 = wps[i0].arcLength
            s1 = (i1 == 0) ? plan.totalLength : wps[i1].arcLength
        } else {
            s = max(0.0, min(plan.totalLength, rawArc))
            var lo = 0, hi = n - 1
            while lo < hi {
                let mid = (lo + hi + 1) >> 1
                if wps[mid].arcLength <= s { lo = mid } else { hi = mid - 1 }
            }
            i0 = min(lo, n - 2)
            i1 = i0 + 1
            iPrev = max(0, i0 - 1)
            iNext = min(n - 1, i1 + 1)
            s0 = wps[i0].arcLength
            s1 = wps[i1].arcLength
        }

        let u = max(0.0, min(1.0, (s - s0) / max(1e-4, s1 - s0)))

        let pPrev = wps[iPrev].position
        let p0 = wps[i0].position
        let p1 = wps[i1].position
        let pNext = wps[iNext].position

        // Smooth cubic Catmull-Rom in XZ for fluid non-polygonal gliding, with clamped Y so feet never overshoot hills
        let u2 = u * u
        let u3 = u2 * u
        let c0 = -0.5 * u3 + u2 - 0.5 * u
        let c1 =  1.5 * u3 - 2.5 * u2 + 1.0
        let c2 = -1.5 * u3 + 2.0 * u2 + 0.5 * u
        let c3 =  0.5 * u3 - 0.5 * u2

        let px = pPrev.x * c0 + p0.x * c1 + p1.x * c2 + pNext.x * c3
        let pz = pPrev.z * c0 + p0.z * c1 + p1.z * c2 + pNext.z * c3
        let rawY = pPrev.y * c0 + p0.y * c1 + p1.y * c2 + pNext.y * c3
        let minY = min(p0.y, p1.y) - 0.06
        let maxY = max(p0.y, p1.y) + 0.06
        let py = max(minY, min(maxY, rawY))

        let yaw = lerpAngle(wps[i0].yaw, wps[i1].yaw, u)
        let pitch = wps[i0].pitch + (wps[i1].pitch - wps[i0].pitch) * u
        let crossSlope = wps[i0].crossSlope + (wps[i1].crossSlope - wps[i0].crossSlope) * u
        let curvature = wps[i0].curvature + (wps[i1].curvature - wps[i0].curvature) * u
        let courseDist = wps[i0].courseDistance + (wps[i1].courseDistance - wps[i0].courseDistance) * u

        return GroundWalkWaypoint(
            position: SIMD3<Float>(px, py, pz),
            yaw: yaw,
            pitch: pitch,
            crossSlope: crossSlope,
            curvature: curvature,
            arcLength: s,
            courseDistance: courseDist
        )
    }

    /// Smooth raised-cosine trapezoidal motion integral over `[0, duration]` with total displacement `totalDisp`.
    /// Velocity ramps smoothly `0 -> vPeak` over `[0, ramp]`, holds `vPeak`, and ramps `vPeak -> 0` over `[duration - ramp, duration]`.
    private static func evalTrapezoid(tau: Double, duration: Double, ramp: Double, totalDisp: Double) -> (disp: Double, rate: Double, peakRate: Double) {
        let r = min(ramp, duration * 0.45)
        let peakRate = totalDisp / max(1e-6, duration - r)
        if tau <= 0.0 {
            return (0.0, 0.0, peakRate)
        } else if tau >= duration {
            return (totalDisp, 0.0, peakRate)
        } else if tau < r {
            let a = Double.pi * tau / max(1e-6, r)
            let d = peakRate * (0.5 * tau - (r / (2.0 * Double.pi)) * sin(a))
            let v = 0.5 * peakRate * (1.0 - cos(a))
            return (d, v, peakRate)
        } else if tau < duration - r {
            let d = 0.5 * peakRate * r + peakRate * (tau - r)
            return (d, peakRate, peakRate)
        } else {
            let u = tau - (duration - r)
            let a = Double.pi * u / max(1e-6, r)
            let dBefore = peakRate * (duration - 1.5 * r)
            let d = dBefore + peakRate * (0.5 * u + (r / (2.0 * Double.pi)) * sin(a))
            let v = 0.5 * peakRate * (1.0 + cos(a))
            return (d, v, peakRate)
        }
    }

    /// Evaluates a single ground walker plan into a live GPU `WildlifeInstance` at `worldTime`.
    public static func evaluatePlan(_ plan: GroundWalkPlan, at worldTime: Double) -> WildlifeInstance {
        evaluatePlanWithSlope(plan, at: worldTime).instance
    }

    /// Evaluates a single ground walker plan into a live GPU `WildlifeInstance` AND exact terrain cross-slope at `worldTime`.
    public static func evaluatePlanWithSlope(_ plan: GroundWalkPlan, at worldTime: Double) -> (instance: WildlifeInstance, crossSlope: Float) {
        if !plan.isWalking {
            let wp = plan.waypoints.first ?? GroundWalkWaypoint(
                position: .zero, yaw: 0, pitch: 0, crossSlope: 0, curvature: 0, arcLength: 0, courseDistance: plan.courseDistance
            )
            var inst = WildlifeInstance(
                position: wp.position,
                scale: plan.scale,
                yaw: wp.yaw,
                orbitOrWalk: wp.pitch,
                phase: plan.phaseSeed,
                courseDistance: wp.courseDistance,
                densityThreshold: plan.densityThreshold,
                hueShift: plan.hueShift,
                animSpeed: 0.0, // turnBias = 0 when stationary
                isPrehistoric: false
            )
            inst.behaviorParams.w = 0.0 // gaitBlend = 0 (calm browsing / grazing)
            return (inst, wp.crossSlope)
        }

        if plan.isClosedLoop {
            let loco = evaluateLocomotion(plan: plan, at: worldTime)
            let totalLenD = Double(plan.totalLength)
            var liveArcD = (Double(plan.startArcOffset) + loco.traveledDistance).truncatingRemainder(dividingBy: totalLenD)
            if liveArcD < 0 { liveArcD += totalLenD }
            let wp = sampleLoopWaypoint(plan: plan, atArc: Float(liveArcD))

            // Curvature-driven turning bend smoothly relaxes toward 0 as the animal slows to a browsing pause
            let turnBias = max(-1.0, min(1.0, wp.curvature * plan.turnRefRadius)) * loco.gaitBlend

            var inst = WildlifeInstance(
                position: wp.position,
                scale: plan.scale,
                yaw: wp.yaw,
                orbitOrWalk: wp.pitch,
                phase: loco.stridePhase,
                courseDistance: wp.courseDistance,
                densityThreshold: plan.densityThreshold,
                hueShift: plan.hueShift,
                animSpeed: turnBias,
                isPrehistoric: false
            )
            inst.behaviorParams.w = loco.gaitBlend
            return (inst, wp.crossSlope)
        }

        // Open scenic valley corridor trail: smooth out-and-back stroll with calm end pauses
        // and stately active-stepping 180° turns (never rigid frozen-leg spinning!).
        let L = Double(plan.totalLength)
        let vMax = max(0.15, Double(plan.cruiseSpeed))
        let walkRamp = min(Double(plan.rampDuration), (L / vMax) * 0.35)
        let legWalkDur = L / vMax + walkRamp
        let endPause = max(2.5, Double(plan.boutPauseDuration))
        let maxYawRate = max(0.12, Double(plan.maxTurnYawRate))
        let turnRamp = min(2.2, (Double.pi / maxYawRate) * 0.25)
        let turnDur = Double.pi / maxYawRate + turnRamp
        let postPause = 1.5
        let halfCycle = legWalkDur + endPause + turnDur + postPause
        let fullCycle = 2.0 * halfCycle

        let turnStepDistPerHalf = Double.pi * Double(plan.turnFootRadius)
        let stepDistPerFullCycle = 2.0 * (L + turnStepDistPerHalf)

        let initPhaseTime = (Double(plan.startArcOffset) / max(1.0, L)) * legWalkDur + Double(plan.timeOffset)
        let tShift = max(0.0, worldTime + initPhaseTime)
        let cycleIdx = floor(tShift / fullCycle)
        let tInCycle = tShift - cycleIdx * fullCycle
        let isReturn = tInCycle >= halfCycle
        let tau = isReturn ? (tInCycle - halfCycle) : tInCycle
        let baseStepDist = cycleIdx * stepDistPerFullCycle + (isReturn ? (L + turnStepDistPerHalf) : 0.0)

        let arcPos: Double
        let yawOffset: Double
        let extraStepDist: Double
        let gaitBlend: Float
        let turnBiasOverride: Float?
        let dirSign: Float = isReturn ? -1.0 : 1.0
        let turnSign: Double = isReturn ? -1.0 : 1.0

        if tau < legWalkDur {
            let tr = evalTrapezoid(tau: tau, duration: legWalkDur, ramp: walkRamp, totalDisp: L)
            arcPos = isReturn ? (L - tr.disp) : tr.disp
            yawOffset = 0.0
            extraStepDist = tr.disp
            gaitBlend = smoothstep01(0.0, 0.36, Float(tr.rate / max(1e-6, tr.peakRate)))
            turnBiasOverride = nil
        } else if tau < legWalkDur + endPause {
            arcPos = isReturn ? 0.0 : L
            yawOffset = 0.0
            extraStepDist = L
            gaitBlend = 0.0
            turnBiasOverride = 0.0
        } else if tau < legWalkDur + endPause + turnDur {
            // Stately active-stepping turn: legs physically step around the turn at turnFootRadius!
            let tTurn = tau - (legWalkDur + endPause)
            let tr = evalTrapezoid(tau: tTurn, duration: turnDur, ramp: turnRamp, totalDisp: Double.pi)
            arcPos = isReturn ? 0.0 : L
            yawOffset = turnSign * tr.disp
            extraStepDist = L + tr.disp * Double(plan.turnFootRadius)
            let rateFrac = Float(tr.rate / max(1e-6, tr.peakRate))
            gaitBlend = smoothstep01(0.0, 0.32, rateFrac) * 0.72
            turnBiasOverride = Float(turnSign) * gaitBlend
        } else {
            arcPos = isReturn ? 0.0 : L
            yawOffset = turnSign * Double.pi
            extraStepDist = L + turnStepDistPerHalf
            gaitBlend = 0.0
            turnBiasOverride = 0.0
        }

        let wp = sampleLoopWaypoint(plan: plan, atArc: Float(arcPos))
        let baseHeading = isReturn ? (wp.yaw + Float.pi) : wp.yaw
        let liveYaw = atan2(sin(baseHeading + Float(yawOffset)), cos(baseHeading + Float(yawOffset)))
        // Exact 2D rotation of local terrain slope vector `(pitch0, cross0)` across the stepping 180° turnaround!
        let p0 = wp.pitch * dirSign
        let c0 = wp.crossSlope * dirSign
        let cOff = Float(cos(yawOffset))
        let sOff = Float(sin(yawOffset))
        let livePitch = p0 * cOff + c0 * sOff
        let liveCross = -p0 * sOff + c0 * cOff
        let liveTurnBias = turnBiasOverride ?? (max(-1.0, min(1.0, wp.curvature * dirSign * plan.turnRefRadius)) * gaitBlend)

        let totalStepDist = baseStepDist + extraStepDist
        let radPerMeter = (Double.pi * Double(plan.duty)) / max(0.05, Double(plan.swingAmp) * Double(plan.scale))
        let rawPhase = Double(plan.phaseSeed) + totalStepDist * radPerMeter
        var wrappedPhase = rawPhase.truncatingRemainder(dividingBy: 2.0 * Double.pi)
        if wrappedPhase < 0 { wrappedPhase += 2.0 * Double.pi }

        var inst = WildlifeInstance(
            position: wp.position,
            scale: plan.scale,
            yaw: liveYaw,
            orbitOrWalk: livePitch,
            phase: Float(wrappedPhase),
            courseDistance: wp.courseDistance,
            densityThreshold: plan.densityThreshold,
            hueShift: plan.hueShift,
            animSpeed: liveTurnBias,
            isPrehistoric: false
        )
        inst.behaviorParams.w = gaitBlend
        return (inst, liveCross)
    }

    /// Evaluates all visible ground walkers within `[minDist, maxDist]` into `outInstances` for GPU upload.
    public static func evaluateWindow(
        plans: [GroundWalkPlan],
        worldTime: Double,
        minDist: Float,
        maxDist: Float,
        into outInstances: inout [WildlifeInstance]
    ) {
        outInstances.removeAll(keepingCapacity: true)
        guard !plans.isEmpty else { return }

        // Pad binary search window so wide ~120m circuits whose anchor is outside still evaluate when the animal walks inside!
        let scanMin = minDist - 160.0
        let scanMax = maxDist + 160.0
        var lo = 0, hi = plans.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if plans[mid].courseDistance < scanMin { lo = mid + 1 } else { hi = mid }
        }

        var idx = lo
        while idx < plans.count && plans[idx].courseDistance <= scanMax {
            let plan = plans[idx]
            if plan.maxCourseDistance >= minDist && plan.minCourseDistance <= maxDist {
                let inst = evaluatePlan(plan, at: worldTime)
                let liveDist = inst.motionParams.w
                if liveDist >= minDist && liveDist <= maxDist {
                    outInstances.append(inst)
                }
            }
            idx += 1
        }
    }

    private static func smoothstep01(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - edge0) / max(1e-5, edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    private static func lerpAngle(_ a: Float, _ b: Float, _ t: Float) -> Float {
        let diff = atan2(sin(b - a), cos(b - a))
        return a + diff * t
    }
}

/// Real-time interactive behavior & locomotion simulator for all land animals (Red Deer Stag, Alpine Ibex,
/// Brown Bear, Walking Grouse, Triceratops, Brachiosaurus):
/// - Roams calmly along verified 3D terrain paths (`GroundWalkPlan`)
/// - Shows natural curiosity toward the approaching cyclist (slowing/pausing, raising head, smoothly tracking rider)
/// - Spooks & flees into a species-authentic running/bounding/scurrying gait over live dry 3D terrain if cyclist gets too close
/// - Smoothly recovers and walks back once the cyclist has safely passed (pause-proof & scrub-safe!).
public final class WildlifeGroundAnimalSimulator {
    public enum BehaviorPhase: Equatable, Sendable {
        case roaming
        case curious
        case fleeing
        case returning
    }

    private struct AnimalState {
        var phase: BehaviorPhase = .roaming
        var position: SIMD3<Float> = .zero
        var yaw: Float = 0.0
        var pitch: Float = 0.0
        var crossSlope: Float = 0.0
        var courseDistance: Float = 0.0
        var side: Float = 1.0
        var lateralDist: Float = 20.0
        var speed: Float = 0.0
        var stridePhase: Double = 0.0
        var gaitBlend: Float = 0.0
        var runBlend: Float = 0.0
        var turnBias: Float = 0.0
        var lookYaw: Float = 0.0
        var alertLevel: Float = 0.0
        var headPitch: Float = 0.0
        var stateTimer: Float = 0.0
        var blockedTimer: Float = 0.0
        var pathTimeShift: Double = 0.0
        var waterDepth: Float = 0.0
        var waterSurfaceY: Float = 0.0
        var smoothWadeFrac: Float = 0.0
        var smoothSnoutClearance: Float = 0.0
        var steerYaw: Float = 0.0
        var hasSteerYaw: Bool = false
        var steerLockTimer: Float = 0.0
        var steerTurnSign: Float = 0.0
        var yawRate: Float = 0.0
        var initialized: Bool = false
    }

    private var statesBySpecies: [WildlifeSpecies: [AnimalState]] = [:]
    private var lastRiderDistBySpecies: [WildlifeSpecies: Float] = [:]
    private var wadingRipplesBySpecies: [WildlifeSpecies: [SIMD4<Float>]] = [:]
    private var rigBoneScratch: [simd_float4x4] = [simd_float4x4](repeating: matrix_identity_float4x4, count: LandAnimalRigSolver.boneCount)

    public init() {}

    public func reset() {
        statesBySpecies.removeAll(keepingCapacity: true)
        lastRiderDistBySpecies.removeAll(keepingCapacity: true)
        wadingRipplesBySpecies.removeAll(keepingCapacity: true)
    }

    public func clear(species: WildlifeSpecies) {
        statesBySpecies.removeValue(forKey: species)
        lastRiderDistBySpecies.removeValue(forKey: species)
        wadingRipplesBySpecies.removeValue(forKey: species)
    }

    public func phases(for species: WildlifeSpecies) -> [BehaviorPhase] {
        (statesBySpecies[species] ?? []).map { $0.phase }
    }

    public func waterDepths(for species: WildlifeSpecies) -> [Float] {
        (statesBySpecies[species] ?? []).map { $0.waterDepth }
    }

    /// Collects active waterline splash/wake circles `(worldX, waterY, worldZ, radius)` for all visible wading animals,
    /// prioritizing the nearest waders to `riderPos` when more than `maxCount` are active.
    public func collectWadingRipples(near riderPos: SIMD3<Float>? = nil, into out: inout [SIMD4<Float>], maxCount: Int = 16) {
        out.removeAll(keepingCapacity: true)
        guard maxCount > 0 else { return }
        for species in WildlifeSpecies.allCases where species.isDynamicGroundWalker {
            guard let list = wadingRipplesBySpecies[species], !list.isEmpty else { continue }
            out.append(contentsOf: list)
        }
        if out.count > maxCount {
            if let rp = riderPos {
                out.sort { a, b in
                    let da = (a.x - rp.x) * (a.x - rp.x) + (a.z - rp.z) * (a.z - rp.z)
                    let db = (b.x - rp.x) * (b.x - rp.x) + (b.z - rp.z) * (b.z - rp.z)
                    return da < db
                }
            }
            out.removeSubrange(maxCount...)
        }
    }

    /// Advances visible land animals in real time (`dt`), applying curiosity head-tracking, fear-triggered fleeing
    /// across live dry 3D terrain, smooth walk <-> run/gallop transitions, and calm post-escape recovery.
    public func step(
        species: WildlifeSpecies,
        plans: [GroundWalkPlan],
        course: Course,
        terrainQuery: WildlifeTerrainQuery?,
        riderPos: SIMD3<Float>,
        riderDist: Float,
        riderSpeed: Float,
        worldTime: Double,
        dt: Float,
        minDist: Float,
        maxDist: Float,
        density: Float = 1.0,
        into outInstances: inout [WildlifeInstance]
    ) {
        var unusedBones: [simd_float4x4] = []
        stepWithRig(
            species: species, plans: plans, course: course, terrainQuery: terrainQuery,
            riderPos: riderPos, riderDist: riderDist, riderSpeed: riderSpeed,
            worldTime: worldTime, dt: dt, minDist: minDist, maxDist: maxDist,
            density: density, into: &outInstances, outRigBones: &unusedBones, emitRigBones: false
        )
    }

    /// Advances visible land animals in real time (`dt`) and writes both `outInstances` AND their 25-bone
    /// biomechanical GPU skinning matrices (`outRigBones`, 25 `simd_float4x4` per emitted instance).
    public func stepWithRig(
        species: WildlifeSpecies,
        plans: [GroundWalkPlan],
        course: Course,
        terrainQuery: WildlifeTerrainQuery?,
        riderPos: SIMD3<Float>,
        riderDist: Float,
        riderSpeed: Float,
        worldTime: Double,
        dt: Float,
        minDist: Float,
        maxDist: Float,
        density: Float = 1.0,
        into outInstances: inout [WildlifeInstance],
        outRigBones: inout [simd_float4x4],
        emitRigBones: Bool = true,
        applyRigidSideSlopeSink: Bool = false
    ) {
        outInstances.removeAll(keepingCapacity: true)
        if emitRigBones {
            outRigBones.removeAll(keepingCapacity: true)
        }
        guard !plans.isEmpty, let spec = species.groundWalkSpec else {
            wadingRipplesBySpecies.removeValue(forKey: species)
            return
        }
        if density <= 0.005 {
            clear(species: species)
            return
        }

        var states = statesBySpecies[species] ?? []
        if states.count != plans.count {
            states = [AnimalState](repeating: AnimalState(), count: plans.count)
        }
        var wadingRipples = wadingRipplesBySpecies.removeValue(forKey: species) ?? []
        wadingRipples.removeAll(keepingCapacity: true)

        // Detect large timeline scrubs independently per species so every species resets cleanly
        let didScrub: Bool
        if let prevD = lastRiderDistBySpecies[species], abs(riderDist - prevD) > 220.0 {
            didScrub = true
        } else {
            didScrub = false
        }
        lastRiderDistBySpecies[species] = riderDist

        let clampedDt = max(0.0, min(0.1, dt))
        let totalCourseDist = Float(course.totalDistance)
        let scanMin = minDist - 160.0
        let scanMax = maxDist + 160.0

        var lo = 0, hi = plans.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if plans[mid].courseDistance < scanMin { lo = mid + 1 } else { hi = mid }
        }

        var idx = lo
        while idx < plans.count && plans[idx].courseDistance <= scanMax {
            let plan = plans[idx]
            if plan.densityThreshold > density {
                states[idx].initialized = false
                idx += 1
                continue
            }
            if plan.maxCourseDistance + 60.0 < minDist || plan.minCourseDistance - 60.0 > maxDist {
                states[idx].initialized = false
                idx += 1
                continue
            }

            var st = states[idx]
            if !st.initialized || didScrub {
                let resetEval = WildlifeGroundWalkerEvaluator.evaluatePlanWithSlope(plan, at: worldTime)
                st = Self.makeInitialState(from: resetEval.instance, crossSlope: resetEval.crossSlope, plan: plan, course: course)
            } else if riderDist < plan.minCourseDistance - 150.0 && plan.minCourseDistance > maxDist && st.phase != .roaming {
                // Scrubbed far upstream before this animal's territory (and strictly out of view): reset smoothly to roaming
                let resetEval = WildlifeGroundWalkerEvaluator.evaluatePlanWithSlope(plan, at: worldTime)
                st = Self.makeInitialState(from: resetEval.instance, crossSlope: resetEval.crossSlope, plan: plan, course: course)
            }

            // Pause the animal's local path clock while curious/fleeing/returning so its home target
            // waits right where it left off instead of drifting away and forcing an unnatural teleport!
            if st.phase != .roaming {
                st.pathTimeShift -= Double(clampedDt)
            }
            let effectivePlanTime = max(0.0, worldTime + st.pathTimeShift)
            let homeEval = WildlifeGroundWalkerEvaluator.evaluatePlanWithSlope(plan, at: effectivePlanTime)
            let homeInst = homeEval.instance
            let homeCrossSlope = homeEval.crossSlope

            // Relative geometry to cyclist in world XZ
            let toRiderXZ = SIMD2<Float>(riderPos.x - st.position.x, riderPos.z - st.position.z)
            let distToRider = simd_length(toRiderXZ)
            let toRiderDir = distToRider > 1e-3 ? (toRiderXZ / distToRider) : SIMD2<Float>(0, -1)
            let fwdXZ = SIMD2<Float>(sin(st.yaw), -cos(st.yaw))
            let rightXZ = SIMD2<Float>(cos(st.yaw), sin(st.yaw))
            let relAngle = atan2(simd_dot(toRiderDir, rightXZ), simd_dot(toRiderDir, fwdXZ))
            let clampedLook = Self.clampLookYawForTrees(
                max(-spec.maxLookYaw, min(spec.maxLookYaw, relAngle)),
                currentLookYaw: st.lookYaw,
                species: species,
                positionXZ: SIMD2<Float>(st.position.x, st.position.z),
                yaw: st.yaw,
                turnBias: st.turnBias * st.gaitBlend,
                scale: plan.scale,
                courseD: st.courseDistance,
                trees: terrainQuery?.treeFootprints ?? []
            )

            // Approach-aware flight initiation (shared with `evaluateSnapshotWithRig` via `shouldTriggerFlee`):
            // 1. Direct proximity (`distToRider < effectiveFleeDist`) always triggers flight.
            // 2. For non-bear animals inside the roadside threat band (`st.lateralDist < spec.fleeDistance * 0.92`),
            //    an actively approaching cyclist triggers flight earlier (~30–37° off-axis, plus looming bonus),
            //    capped strictly inside `safeDistance` and disabled during `.returning` to prevent flee/return cycling.
            let aheadDist = st.courseDistance - riderDist
            let shouldFlee = Self.shouldTriggerFlee(
                species: species,
                spec: spec,
                distToRider: distToRider,
                aheadDist: aheadDist,
                lateralDist: st.lateralDist,
                riderSpeed: riderSpeed,
                allowForwardZone: st.phase != .returning
            )
            let curiousEnterDist = spec.curiousDistance
            let curiousExitDist = spec.curiousDistance * 1.18

            // State machine transitions
            let prevPhase = st.phase
            switch st.phase {
            case .roaming:
                if shouldFlee {
                    st.phase = .fleeing
                    st.stateTimer = 0.0
                } else if distToRider < curiousEnterDist && (abs(relAngle) < 2.5 || distToRider < curiousEnterDist * 0.72) {
                    st.phase = .curious
                    st.stateTimer = 0.0
                }
            case .curious:
                if shouldFlee {
                    st.phase = .fleeing
                    st.stateTimer = 0.0
                } else if distToRider > curiousExitDist {
                    let homeDistXZ = hypot(homeInst.positionAndScale.x - st.position.x, homeInst.positionAndScale.z - st.position.z)
                    let homeYawErr = abs(atan2(sin(homeInst.motionParams.x - st.yaw), cos(homeInst.motionParams.x - st.yaw)))
                    if homeDistXZ > 0.35 || homeYawErr > 0.25 {
                        st.phase = .returning
                        // Skip the 2.5s post-flee cautious pause since this animal was only watching/approaching
                        st.stateTimer = 2.5
                    } else {
                        st.phase = .roaming
                        st.stateTimer = 0.0
                    }
                }
            case .fleeing:
                if (distToRider >= spec.safeDistance && st.stateTimer >= spec.minFleeDuration) || st.stateTimer >= 12.0 {
                    st.phase = .returning
                    // If finishing flight mid-stream, skip the 2.5s stationary pause so the animal wades smoothly to dry ground
                    st.stateTimer = st.waterDepth > 0.12 ? 2.5 : 0.0
                }
            case .returning:
                if shouldFlee {
                    st.phase = .fleeing
                    st.stateTimer = 0.0
                } else {
                    let homeDistXZ = hypot(homeInst.positionAndScale.x - st.position.x, homeInst.positionAndScale.z - st.position.z)
                    let homeYawErr = abs(atan2(sin(homeInst.motionParams.x - st.yaw), cos(homeInst.motionParams.x - st.yaw)))
                    if (st.stateTimer >= 2.6 && homeDistXZ < 0.12 && homeYawErr < 0.18) || (st.blockedTimer >= 6.0 && homeDistXZ < 2.2 && homeYawErr < 0.28) {
                        st.phase = .roaming
                        st.stateTimer = 0.0
                        st.blockedTimer = 0.0
                    }
                }
            }

            if st.phase != prevPhase {
                st.hasSteerYaw = false
                st.steerLockTimer = 0.0
                st.steerTurnSign = 0.0
            }
            st.stateTimer += clampedDt
            let dampSlow = 1.0 - exp(-clampedDt * 3.5)
            let dampMed  = 1.0 - exp(-clampedDt * 5.2)
            let dampFast = 1.0 - exp(-clampedDt * 7.5)

            // Per-state locomotion & pose update
            switch st.phase {
            case .roaming:
                // Smoothly track home terrain-walking plan: pivot in place while path clock pauses if heading
                // is off by >0.28 rad, and scale forward catch-up by max(0, cos(travelErr)) so animals never crab-walk!
                let dxHome = homeInst.positionAndScale.x - st.position.x
                let dzHome = homeInst.positionAndScale.z - st.position.z
                let distErr = hypot(dxHome, dzHome)
                let homePhase = Double(homeInst.motionParams.z)
                let homeGait = homeInst.behaviorParams.w
                let maxCatchupYawRate = max(0.45, min(plan.maxTurnYawRate * 2.4, spec.maxFleeTurnRate))
                let maxCatchupYawStep = maxCatchupYawRate * clampedDt
                let desiredYaw = distErr > 0.40 ? atan2(dxHome, -dzHome) : homeInst.motionParams.x
                let yawErr = atan2(sin(desiredYaw - st.yaw), cos(desiredYaw - st.yaw))
                var catchupTurnBiasOverride: Float? = nil
                if clampedDt > 0.0 && abs(yawErr) > 0.28 {
                    // Hold path clock while turning smoothly in place toward desired heading (zero sideways slide!)
                    st.pathTimeShift -= Double(clampedDt)
                    let safeYawErr = Self.pickTrunkClearPivotDelta(
                        rawDelta: yawErr,
                        species: species,
                        positionXZ: SIMD2<Float>(st.position.x, st.position.z),
                        yaw: st.yaw,
                        scale: plan.scale,
                        courseD: st.courseDistance,
                        trees: terrainQuery?.treeFootprints ?? []
                    )
                    let appliedYaw = max(-maxCatchupYawStep, min(maxCatchupYawStep, safeYawErr))
                    st.yaw = atan2(sin(st.yaw + appliedYaw), cos(st.yaw + appliedYaw))
                    let pivotYawRate = appliedYaw / max(1e-4, clampedDt)
                    catchupTurnBiasOverride = max(-1.0, min(1.0, pivotYawRate * 0.55))
                    let angBlend = min(1.0, clampedDt * 4.5)
                    st.pitch = st.pitch + (homeInst.motionParams.y - st.pitch) * angBlend
                    st.crossSlope = st.crossSlope + (homeCrossSlope - st.crossSlope) * angBlend
                    Self.advanceStridePhase(state: &st, distStep: 0.0, absYawDelta: abs(appliedYaw), spec: spec, plan: plan)
                    let turnSpeed = abs(appliedYaw) * plan.turnRefRadius / max(1e-4, clampedDt)
                    let targetTurnGait = Self.smoothstep01(0.0, 0.36, turnSpeed / max(0.2, spec.cruiseSpeed))
                    st.gaitBlend += (targetTurnGait - st.gaitBlend) * dampMed
                } else if distErr < 0.025 || clampedDt <= 0.0 || (!plan.isWalking && distErr < 0.25) {
                    if distErr < 0.025 || clampedDt <= 0.0 {
                        st.position = SIMD3<Float>(homeInst.positionAndScale.x, homeInst.positionAndScale.y, homeInst.positionAndScale.z)
                        st.pitch = homeInst.motionParams.y
                        st.crossSlope = homeCrossSlope
                        st.courseDistance = homeInst.motionParams.w
                    }
                    if clampedDt <= 0.0 {
                        st.yaw = homeInst.motionParams.x
                        st.stridePhase = homePhase
                        st.gaitBlend = homeGait
                    } else {
                        let appliedYaw = max(-maxCatchupYawStep, min(maxCatchupYawStep, yawErr))
                        st.yaw = atan2(sin(st.yaw + appliedYaw), cos(st.yaw + appliedYaw))
                        if !plan.isWalking && distErr >= 0.025 {
                            Self.advanceStridePhase(state: &st, distStep: 0.0, absYawDelta: abs(appliedYaw), spec: spec, plan: plan)
                            st.gaitBlend += (0.0 - st.gaitBlend) * dampFast
                        } else {
                            let phaseDiff = atan2(sin(homePhase - st.stridePhase), cos(homePhase - st.stridePhase))
                            if abs(phaseDiff) < 0.04 {
                                st.stridePhase = homePhase
                            } else {
                                let phaseBlend = min(1.0, Double(clampedDt) * 6.0)
                                var pNext = (st.stridePhase + phaseDiff * phaseBlend).truncatingRemainder(dividingBy: 2.0 * Double.pi)
                                if pNext < 0 { pNext += 2.0 * Double.pi }
                                st.stridePhase = pNext
                            }
                            st.gaitBlend += (homeGait - st.gaitBlend) * dampFast
                        }
                    }
                } else {
                    let prevPos = st.position
                    let targetP = SIMD3<Float>(homeInst.positionAndScale.x, homeInst.positionAndScale.y, homeInst.positionAndScale.z)
                    let travelYaw = atan2(dxHome, -dzHome)
                    let travelErr = atan2(sin(travelYaw - st.yaw), cos(travelYaw - st.yaw))
                    let forwardFactor: Float = abs(travelErr) <= 0.38 ? max(0.0, cos(travelErr)) : 0.0
                    let maxCatchupStep = max(0.03, max(plan.cruiseSpeed, spec.cruiseSpeed) * 1.35 * clampedDt)
                    let posBlend = min(1.0, maxCatchupStep / max(1e-4, distErr)) * forwardFactor
                    let angBlend = min(1.0, clampedDt * 4.5)
                    st.position = st.position + (targetP - st.position) * posBlend
                    let appliedYaw = max(-maxCatchupYawStep, min(maxCatchupYawStep, yawErr))
                    st.yaw = atan2(sin(st.yaw + appliedYaw), cos(st.yaw + appliedYaw))
                    if abs(appliedYaw) > 0.002 {
                        let catchupYawRate = appliedYaw / max(1e-4, clampedDt)
                        catchupTurnBiasOverride = max(-1.0, min(1.0, catchupYawRate * 0.55))
                    }
                    st.pitch = st.pitch + (homeInst.motionParams.y - st.pitch) * angBlend
                    st.crossSlope = st.crossSlope + (homeCrossSlope - st.crossSlope) * angBlend
                    st.courseDistance = st.courseDistance + (homeInst.motionParams.w - st.courseDistance) * posBlend
                    // Advance stride phase physically from actual catch-up motion (zero foot slip or leg pop!)
                    let catchupDist = hypot(st.position.x - prevPos.x, st.position.z - prevPos.z)
                    Self.advanceStridePhase(state: &st, distStep: catchupDist, absYawDelta: abs(appliedYaw), spec: spec, plan: plan)
                    let catchupSpeed = catchupDist / max(1e-4, clampedDt)
                    let targetCatchupGait = max(homeGait * forwardFactor, Self.smoothstep01(0.0, 0.36, catchupSpeed / max(0.2, spec.cruiseSpeed)))
                    st.gaitBlend += (targetCatchupGait - st.gaitBlend) * dampMed
                }
                // Keep live lateral terrain coordinates strictly synchronized while roaming along walking loops
                // so transitioning to `.curious` or `.fleeing` starts from the animal's exact live spot (never a stale spawn lat!)
                let roamS = course.sample(atDistance: Double(max(0.0, min(totalCourseDist, st.courseDistance))))
                let roamSignedLat = simd_dot(st.position - roamS.position, roamS.right)
                st.side = roamSignedLat >= 0 ? 1.0 : -1.0
                st.lateralDist = max(3.0, abs(roamSignedLat))
                let targetRoamTurnBias = catchupTurnBiasOverride ?? homeInst.behaviorParams.z
                st.turnBias += (targetRoamTurnBias - st.turnBias) * dampMed
                st.speed = plan.isWalking ? (plan.cruiseSpeed * st.gaitBlend) : 0.0
                st.runBlend += (0.0 - st.runBlend) * dampMed
                st.lookYaw += (0.0 - st.lookYaw) * dampSlow
                st.alertLevel += (0.0 - st.alertLevel) * dampSlow
                st.headPitch += (0.0 - st.headPitch) * dampSlow
                st.waterDepth = 0.0
                st.waterSurfaceY = 0.0
                st.smoothWadeFrac += (0.0 - st.smoothWadeFrac) * dampMed
                st.smoothSnoutClearance += (0.0 - st.smoothSnoutClearance) * dampMed
                st.hasSteerYaw = false
                st.steerLockTimer = 0.0
                st.steerTurnSign = 0.0
                st.yawRate = 0.0

            case .curious:
                // Slow/pause calmly in place, lift head out of grazing, and smoothly turn head/neck to watch the cyclist!
                // Apex-predator Grizzly Bears are not easily spooked: bold individuals (~61%) turn and lumber
                // several paces toward the approaching cyclist before stopping safely clear of the road to watch!
                let isBoldApproachingBear =
                    plan.isBoldGrizzly &&
                    aheadDist > 5.0 &&
                    distToRider > 16.0 &&
                    distToRider < 64.0 &&
                    st.lateralDist > 12.0
                let targetSpeed: Float
                if isBoldApproachingBear {
                    targetSpeed = spec.cruiseSpeed * 0.90
                } else if species == .brachiosaurus && plan.isWalking {
                    targetSpeed = plan.cruiseSpeed * 0.25
                } else {
                    targetSpeed = 0.0
                }
                let maxWadeD = spec.maxFleeWaterDepth * plan.scale
                let curWadeFrac = (maxWadeD > 0.01 && st.waterDepth > 0.04) ? min(1.0, st.waterDepth / maxWadeD) : 0.0
                let curDrag: Float = (species == .brachiosaurus) ? (1.0 - 0.28 * curWadeFrac) : (1.0 - 0.48 * curWadeFrac)
                st.speed += (targetSpeed * curDrag - st.speed) * dampSlow
                st.runBlend += (0.0 - st.runBlend) * dampMed

                if st.speed > 0.04, let query = terrainQuery {
                    let curiousMaxWater: Float = isBoldApproachingBear ? (0.35 * plan.scale) : 0.0
                    let moved = Self.advanceOnTerrain(
                        species: species,
                        state: &st,
                        targetDirXZ: isBoldApproachingBear ? toRiderDir : fwdXZ,
                        maxTurnRate: isBoldApproachingBear ? 1.15 : 0.25,
                        maxSlope: spec.maxSlope,
                        maxWaterDepth: curiousMaxWater,
                        waterAvoidanceWeight: 2.2,
                        spec: spec,
                        plan: plan,
                        course: course,
                        totalCourseDist: totalCourseDist,
                        query: query,
                        dt: clampedDt
                    )
                    if !moved {
                        st.speed += (0.0 - st.speed) * dampFast
                    }
                } else {
                    st.turnBias += (0.0 - st.turnBias) * dampMed
                }

                let liveCurWadeFrac = (maxWadeD > 0.01 && st.waterDepth > 0.04) ? min(1.0, st.waterDepth / maxWadeD) : 0.0
                st.smoothWadeFrac += (liveCurWadeFrac - st.smoothWadeFrac) * dampMed
                let speedFrac = st.speed / max(0.2, spec.cruiseSpeed)
                let targetGait = Self.smoothstep01(0.0, 0.36, speedFrac)
                st.gaitBlend += (targetGait - st.gaitBlend) * dampMed
                let lookDamp = (species == .brachiosaurus && abs(clampedLook) < abs(st.lookYaw) - 0.05) ? dampFast : dampMed
                st.lookYaw += (clampedLook - st.lookYaw) * lookDamp
                st.alertLevel += (1.0 - st.alertLevel) * dampMed
                let targetCuriousHeadPitch = isBoldApproachingBear ? 0.04 : spec.curiousHeadPitch
                st.headPitch += (targetCuriousHeadPitch - st.headPitch) * dampSlow

            case .fleeing:
                // Steer directly away from both cyclist and road across verified terrain, wading through water up to
                // species-appropriate depth so large animals trapped between road and river calmly wade instead of twitching!
                let refS = course.sample(atDistance: Double(max(5.0, min(totalCourseDist - 5.0, st.courseDistance))))
                let outwardRoadXZ = simd_normalize(SIMD2<Float>(refS.right.x, refS.right.z)) * st.side
                let awayRiderXZ = -toRiderDir
                let rawEscape = awayRiderXZ * 0.62 + outwardRoadXZ * 0.72
                let escapeDir = simd_length(rawEscape) > 1e-3 ? simd_normalize(rawEscape) : outwardRoadXZ

                let maxWadeD = spec.maxFleeWaterDepth * plan.scale
                let preWadeFrac = (maxWadeD > 0.01 && st.waterDepth > 0.04) ? min(1.0, st.waterDepth / maxWadeD) : 0.0
                let dragFactor: Float = (species == .brachiosaurus) ? (1.0 - 0.28 * preWadeFrac) : (1.0 - 0.48 * preWadeFrac)
                let accelRate: Float = (species == .brachiosaurus) ? 2.8 : 5.8
                let speedDamp = 1.0 - exp(-clampedDt * accelRate)
                st.speed += (spec.runSpeed * dragFactor - st.speed) * speedDamp

                var movedFlee = true
                if let query = terrainQuery {
                    let waterWeight: Float = (species == .brachiosaurus) ? 0.55 : (species == .triceratops ? 0.72 : 1.05)
                    movedFlee = Self.advanceOnTerrain(
                        species: species,
                        state: &st,
                        targetDirXZ: escapeDir,
                        maxTurnRate: spec.maxFleeTurnRate,
                        maxSlope: spec.fleeMaxSlope,
                        maxWaterDepth: maxWadeD,
                        waterAvoidanceWeight: waterWeight,
                        spec: spec,
                        plan: plan,
                        course: course,
                        totalCourseDist: totalCourseDist,
                        query: query,
                        dt: clampedDt
                    )
                    if !movedFlee {
                        // Boxed against steep cliff, tree, or over-deep water: stop warily and relax turnBias
                        // without ramping gaitBlend (prevents a blocked animal from swinging its tail into a trunk).
                        st.speed += (0.0 - st.speed) * dampFast
                        st.turnBias += (0.0 - st.turnBias) * dampFast
                    }
                } else {
                    // Fallback terrain-free flee if no terrain query is provided
                    let desiredYaw = atan2(escapeDir.x, -escapeDir.y)
                    let maxStepYaw = spec.maxFleeTurnRate * clampedDt
                    let dYaw = max(-maxStepYaw, min(maxStepYaw, atan2(sin(desiredYaw - st.yaw), cos(desiredYaw - st.yaw))))
                    st.yaw = atan2(sin(st.yaw + dYaw), cos(st.yaw + dYaw))
                    let liveFwd = SIMD2<Float>(sin(st.yaw), -cos(st.yaw))
                    st.position.x += liveFwd.x * st.speed * clampedDt
                    st.position.z += liveFwd.y * st.speed * clampedDt
                    Self.advanceStridePhase(state: &st, distStep: st.speed * clampedDt, absYawDelta: abs(dYaw), spec: spec, plan: plan)
                }

                let liveWadeFrac = (maxWadeD > 0.01 && st.waterDepth > 0.04) ? min(1.0, st.waterDepth / maxWadeD) : 0.0
                st.smoothWadeFrac += (liveWadeFrac - st.smoothWadeFrac) * dampMed
                let runDrag: Float = (species == .brachiosaurus) ? (1.0 - 0.35 * liveWadeFrac) : (1.0 - 0.65 * liveWadeFrac)
                let walkFrac = movedFlee ? Self.smoothstep01(0.0, 0.36, st.speed / max(0.2, spec.cruiseSpeed)) : 0.0
                let targetRun = movedFlee ? Self.smoothstep01(spec.cruiseSpeed * 1.05, spec.runSpeed * 0.82, st.speed) * runDrag : 0.0
                st.gaitBlend += (walkFrac - st.gaitBlend) * dampFast
                st.runBlend += (targetRun - st.runBlend) * dampMed
                st.lookYaw += (0.0 - st.lookYaw) * dampMed
                st.alertLevel += (1.0 - st.alertLevel) * dampFast
                st.headPitch += ((species == .walkingBird ? -0.14 : 0.08) - st.headPitch) * dampMed

            case .returning:
                let maxWadeD = spec.maxFleeWaterDepth * plan.scale
                if st.stateTimer < 2.5 {
                    // Post-escape cautious pause: decelerate smoothly & glance back at the cyclist!
                    st.speed += (0.0 - st.speed) * dampMed
                    var movedPause = false
                    if st.speed > 0.05, let query = terrainQuery {
                        movedPause = Self.advanceOnTerrain(
                            species: species,
                            state: &st,
                            targetDirXZ: fwdXZ,
                            maxTurnRate: 0.4,
                            maxSlope: spec.fleeMaxSlope,
                            maxWaterDepth: maxWadeD,
                            waterAvoidanceWeight: 0.9,
                            spec: spec,
                            plan: plan,
                            course: course,
                            totalCourseDist: totalCourseDist,
                            query: query,
                            dt: clampedDt
                        )
                        if !movedPause {
                            st.speed += (0.0 - st.speed) * dampFast
                            st.turnBias += (0.0 - st.turnBias) * dampFast
                        }
                    } else {
                        st.turnBias += (0.0 - st.turnBias) * dampMed
                    }
                    let liveWadeFrac = (maxWadeD > 0.01 && st.waterDepth > 0.04) ? min(1.0, st.waterDepth / maxWadeD) : 0.0
                    st.smoothWadeFrac += (liveWadeFrac - st.smoothWadeFrac) * dampMed
                    let targetGait = movedPause ? Self.smoothstep01(0.0, 0.36, st.speed / max(0.2, spec.cruiseSpeed)) : 0.0
                    st.gaitBlend += (targetGait - st.gaitBlend) * dampMed
                    st.runBlend += (0.0 - st.runBlend) * dampMed
                    st.lookYaw += (clampedLook - st.lookYaw) * dampSlow
                    st.alertLevel += (0.85 - st.alertLevel) * dampSlow
                    st.headPitch += (spec.curiousHeadPitch * 0.65 - st.headPitch) * dampSlow
                } else {
                    // Calmly walk back toward waiting home spot (wading cleanly back across streams if needed),
                    // then pivot cleanly in place to match home path heading!
                    let toHomeXZ = SIMD2<Float>(homeInst.positionAndScale.x - st.position.x, homeInst.positionAndScale.z - st.position.z)
                    let homeDist = simd_length(toHomeXZ)
                    var turnStepSpeed: Float = 0.0
                    var blockedReturnStep = false
                    st.runBlend += (0.0 - st.runBlend) * dampMed

                    if homeDist > 0.06, let query = terrainQuery {
                        let homeDir = toHomeXZ / homeDist
                        let homeDirYaw = atan2(homeDir.x, -homeDir.y)
                        let dirErr = atan2(sin(homeDirYaw - st.yaw), cos(homeDirYaw - st.yaw))
                        let preWadeFrac = (maxWadeD > 0.01 && st.waterDepth > 0.04) ? min(1.0, st.waterDepth / maxWadeD) : 0.0
                        let retDrag: Float = (species == .brachiosaurus) ? (1.0 - 0.25 * preWadeFrac) : (1.0 - 0.42 * preWadeFrac)
                        let returnCruise = max(plan.cruiseSpeed, spec.cruiseSpeed) * 1.30 * retDrag
                        let rawWalkSpeed = min(returnCruise, max(0.18, homeDist * 0.85))
                        let targetWalkSpeed = rawWalkSpeed * max(0.18, cos(dirErr))
                        st.speed += (targetWalkSpeed - st.speed) * dampSlow
                        let moved = Self.advanceOnTerrain(
                            species: species,
                            state: &st,
                            targetDirXZ: homeDir,
                            maxTurnRate: min(1.25, max(0.35, spec.maxFleeTurnRate * 0.65)),
                            maxSlope: spec.fleeMaxSlope,
                            maxWaterDepth: maxWadeD,
                            waterAvoidanceWeight: 0.65,
                            spec: spec,
                            plan: plan,
                            course: course,
                            totalCourseDist: totalCourseDist,
                            query: query,
                            dt: clampedDt
                        )
                        if moved {
                            st.blockedTimer = 0.0
                        } else {
                            blockedReturnStep = true
                            st.speed += (0.0 - st.speed) * dampFast
                            st.turnBias += (0.0 - st.turnBias) * dampFast
                            st.blockedTimer += clampedDt
                        }
                    } else {
                        // Arrived at waiting home spot: stop forward walk and smoothly pivot in place to home path yaw
                        // before switching to `.roaming`, preventing any post-return crab-walk!
                        st.speed += (0.0 - st.speed) * dampFast
                        let rawAlignErr = atan2(sin(homeInst.motionParams.x - st.yaw), cos(homeInst.motionParams.x - st.yaw))
                        let alignYawErr = Self.pickTrunkClearPivotDelta(
                            rawDelta: rawAlignErr,
                            species: species,
                            positionXZ: SIMD2<Float>(st.position.x, st.position.z),
                            yaw: st.yaw,
                            scale: plan.scale,
                            courseD: st.courseDistance,
                            trees: terrainQuery?.treeFootprints ?? []
                        )
                        if abs(rawAlignErr) > 0.20 && abs(alignYawErr) < 1e-4 {
                            // Both rotation arcs are blocked by trunks: hold calmly without swinging head/tail through wood
                            st.blockedTimer += clampedDt
                        } else {
                            st.blockedTimer = 0.0
                        }
                        let alignRate = min(1.35, max(0.45, spec.maxFleeTurnRate * 0.72))
                        let appliedYaw = max(-alignRate * clampedDt, min(alignRate * clampedDt, alignYawErr))
                        st.yaw = atan2(sin(st.yaw + appliedYaw), cos(st.yaw + appliedYaw))
                        let angBlend = min(1.0, clampedDt * 4.5)
                        st.pitch = st.pitch + (homeInst.motionParams.y - st.pitch) * angBlend
                        st.crossSlope = st.crossSlope + (homeCrossSlope - st.crossSlope) * angBlend
                        Self.advanceStridePhase(state: &st, distStep: 0.0, absYawDelta: abs(appliedYaw), spec: spec, plan: plan)
                        let yawRateNow = appliedYaw / max(1e-4, clampedDt)
                        turnStepSpeed = abs(yawRateNow) * plan.turnRefRadius
                        let targetTurnBias = max(-1.0, min(1.0, yawRateNow * 0.55))
                        st.turnBias += (targetTurnBias - st.turnBias) * dampMed
                    }

                    // Out-of-view escape hatch: only re-seed once BOTH current and home positions are strictly
                    // outside the behind-rider render window so a visible (or glance-back) animal can never pop or teleport!
                    let behindRenderWindow = st.courseDistance < minDist && plan.maxCourseDistance < minDist
                    if behindRenderWindow && ((st.blockedTimer >= 4.0 && distToRider > 85.0) || (st.stateTimer >= 18.0 && distToRider > 120.0)) {
                        let freshEval = WildlifeGroundWalkerEvaluator.evaluatePlanWithSlope(plan, at: worldTime)
                        st = Self.makeInitialState(from: freshEval.instance, crossSlope: freshEval.crossSlope, plan: plan, course: course)
                    } else {
                        let liveWadeFrac = (maxWadeD > 0.01 && st.waterDepth > 0.04) ? min(1.0, st.waterDepth / maxWadeD) : 0.0
                        st.smoothWadeFrac += (liveWadeFrac - st.smoothWadeFrac) * dampMed
                        let effectiveStepSpeed = blockedReturnStep ? 0.0 : max(st.speed, turnStepSpeed)
                        let targetGait = Self.smoothstep01(0.0, 0.36, effectiveStepSpeed / max(0.2, spec.cruiseSpeed))
                        st.gaitBlend += (targetGait - st.gaitBlend) * dampMed
                        st.lookYaw += (0.0 - st.lookYaw) * dampSlow
                        st.alertLevel += (0.0 - st.alertLevel) * dampSlow
                        st.headPitch += (0.0 - st.headPitch) * dampSlow
                    }
                }
            }

            states[idx] = st

            if st.courseDistance >= minDist && st.courseDistance <= maxDist {
                if st.waterDepth > 0.05 {
                    let moveScale: Float = 0.78 + 0.36 * min(1.0, st.speed / max(0.3, spec.cruiseSpeed))
                    let waterY = st.waterSurfaceY
                    if species == .brachiosaurus || species == .triceratops {
                        let halfWB = spec.wheelbase * 0.46 * plan.scale
                        let wFwd = SIMD2<Float>(sin(st.yaw), -cos(st.yaw))
                        let r = max(0.55, spec.halfStanceX * plan.scale * 0.92) * moveScale
                        wadingRipples.append(SIMD4<Float>(st.position.x + wFwd.x * halfWB, waterY, st.position.z + wFwd.y * halfWB, r))
                        wadingRipples.append(SIMD4<Float>(st.position.x - wFwd.x * halfWB, waterY, st.position.z - wFwd.y * halfWB, r))
                    } else {
                        let r = max(0.45, spec.wheelbase * plan.scale * 0.62) * moveScale
                        wadingRipples.append(SIMD4<Float>(st.position.x, waterY, st.position.z, r))
                    }
                }
                var inst = Self.makeInstance(state: st, plan: plan)
                if applyRigidSideSlopeSink {
                    let extraSink = (abs(tan(st.crossSlope)) * spec.halfStanceX * 0.55 + spec.halfStanceX * 0.06) * plan.scale
                    inst.positionAndScale.y -= extraSink
                }
                outInstances.append(inst)
                if emitRigBones {
                    let animSeed = inst.behaviorParams.y * 9.37 + inst.behaviorParams.x * 17.13
                    let footYOverrides = Self.sampleFootGroundYOverrides(
                        species: species,
                        pos: st.position,
                        yaw: st.yaw,
                        pitch: st.pitch,
                        crossSlope: st.crossSlope,
                        scale: plan.scale,
                        courseDist: st.courseDistance,
                        spec: spec,
                        course: course,
                        terrainQuery: terrainQuery
                    )
                    var minSnoutLocalY: Float? = nil
                    if let query = terrainQuery,
                       (st.phase != .roaming || st.waterDepth > 0.01),
                       let def = LandAnimalRigSolver.skeletonDef(for: species),
                       !def.isBiped, def.gaitModel != .elephantGiraffe {
                        let safeScale = max(0.25, plan.scale)
                        let snoutReach = abs(def.snoutPos.z) * safeScale
                        let sFwd = SIMD2<Float>(sin(st.yaw), -cos(st.yaw))
                        let snoutXZ = SIMD2<Float>(st.position.x + sFwd.x * snoutReach, st.position.z + sFwd.y * snoutReach)
                        var highestWaterY: Float? = st.waterDepth > 0.01 ? st.waterSurfaceY : nil
                        if let evalWorld = query.evaluateWorldPoint {
                            let sRef = course.sample(atDistance: Double(max(0.0, min(totalCourseDist, st.courseDistance))))
                            let evSn = evalWorld(sRef, snoutXZ)
                            if evSn.waterDepth > 0.01 {
                                let snW = evSn.position.y + evSn.waterDepth
                                highestWaterY = highestWaterY.map { max($0, snW) } ?? snW
                            }
                        }
                        if let swY = highestWaterY {
                            st.smoothSnoutClearance += (1.0 - st.smoothSnoutClearance) * dampMed
                            let localWaterY = (swY - st.position.y) / safeScale
                            // Immediate hard floor (+0.02 m) keeps snout dry on sudden drops; comfort margin (+0.26 m) ramps smoothly
                            minSnoutLocalY = localWaterY + 0.02 + 0.26 * st.smoothSnoutClearance
                        } else {
                            st.smoothSnoutClearance += (0.0 - st.smoothSnoutClearance) * dampMed
                        }
                        states[idx].smoothSnoutClearance = st.smoothSnoutClearance
                    }
                    let poseIn = LandAnimalPoseInput(
                        worldTime: worldTime,
                        animSeed: animSeed,
                        stridePhase: Float(st.stridePhase),
                        gaitBlend: st.gaitBlend,
                        runBlend: st.runBlend,
                        turnBias: st.turnBias,
                        terrainPitch: st.pitch,
                        terrainCrossSlope: st.crossSlope,
                        lookYaw: st.lookYaw,
                        alertLevel: st.alertLevel,
                        headPitch: st.headPitch,
                        walkDuty: spec.duty,
                        runDuty: spec.runDuty,
                        swingAmp: spec.swingAmp,
                        runStrideBoost: spec.runStrideBoost,
                        footGroundYOverrides: footYOverrides,
                        wadeDepthNorm: st.smoothWadeFrac,
                        minSnoutLocalY: minSnoutLocalY
                    )
                    LandAnimalRigSolver.solveRig(species: species, input: poseIn, into: &rigBoneScratch)
                    outRigBones.append(contentsOf: rigBoneScratch)
                }
            }
            idx += 1
        }

        statesBySpecies[species] = states
        wadingRipplesBySpecies[species] = wadingRipples
    }

    /// Pure deterministic evaluator for offline snapshots (captures curiosity head-tracking & fleeing poses cleanly).
    public static func evaluateSnapshot(
        species: WildlifeSpecies,
        plans: [GroundWalkPlan],
        course: Course,
        terrainQuery: WildlifeTerrainQuery?,
        riderPos: SIMD3<Float>,
        riderSpeed: Float,
        worldTime: Double,
        minDist: Float,
        maxDist: Float,
        density: Float = 1.0,
        into outInstances: inout [WildlifeInstance]
    ) {
        var unusedBones: [simd_float4x4] = []
        evaluateSnapshotWithRig(
            species: species, plans: plans, course: course, terrainQuery: terrainQuery,
            riderPos: riderPos, riderSpeed: riderSpeed, worldTime: worldTime,
            minDist: minDist, maxDist: maxDist, density: density,
            into: &outInstances, outRigBones: &unusedBones, emitRigBones: false
        )
    }

    /// Shared approach-aware flight decision used by both live simulation (`stepWithRig`) and offline snapshots.
    /// - `allowForwardZone`: true for `.roaming`/`.curious` and snapshots; false for `.returning` so a boxed-in
    ///   animal near the corridor edge cannot cycle `.fleeing -> .returning -> .fleeing`.
    internal static func shouldTriggerFlee(
        species: WildlifeSpecies,
        spec: WildlifeGroundWalkSpec,
        distToRider: Float,
        aheadDist: Float,
        lateralDist: Float,
        riderSpeed: Float,
        allowForwardZone: Bool = true
    ) -> Bool {
        let isApproaching = aheadDist >= -6.0
        let loomingBonus = isApproaching ? min(14.0, max(0.0, riderSpeed) * spec.speedFearFactor) : 0.0
        let effectiveFleeDist = spec.fleeDistance + loomingBonus
        if distToRider < effectiveFleeDist {
            return true
        }
        guard allowForwardZone,
              species != .bear,
              riderSpeed > 1.5,
              aheadDist > 4.0,
              lateralDist < spec.fleeDistance * 0.92 else {
            return false
        }
        let rawForwardLimit = max(effectiveFleeDist * 0.85, lateralDist * 1.35 + loomingBonus)
        // Cap forward reach strictly inside `safeDistance` so a fleeing animal never exits `.fleeing`
        // while still inside the forward trigger zone.
        let safeForwardSq = spec.safeDistance * spec.safeDistance - lateralDist * lateralDist
        guard safeForwardSq > 16.0 else { return false }
        let safeForwardCap = max(4.0, sqrt(safeForwardSq) - 2.0)
        return aheadDist < min(rawForwardLimit, safeForwardCap)
    }

    /// Pure deterministic evaluator for offline snapshots writing both `outInstances` AND 25-bone rig skinning matrices.
    public static func evaluateSnapshotWithRig(
        species: WildlifeSpecies,
        plans: [GroundWalkPlan],
        course: Course,
        terrainQuery: WildlifeTerrainQuery?,
        riderPos: SIMD3<Float>,
        riderSpeed: Float,
        worldTime: Double,
        minDist: Float,
        maxDist: Float,
        density: Float = 1.0,
        into outInstances: inout [WildlifeInstance],
        outRigBones: inout [simd_float4x4],
        emitRigBones: Bool = true,
        applyRigidSideSlopeSink: Bool = false
    ) {
        outInstances.removeAll(keepingCapacity: true)
        if emitRigBones {
            outRigBones.removeAll(keepingCapacity: true)
        }
        guard !plans.isEmpty, density > 0.005, let spec = species.groundWalkSpec else { return }

        let scanMin = minDist - 160.0
        let scanMax = maxDist + 160.0
        var lo = 0, hi = plans.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if plans[mid].courseDistance < scanMin { lo = mid + 1 } else { hi = mid }
        }

        var rigScratch = [simd_float4x4](repeating: matrix_identity_float4x4, count: LandAnimalRigSolver.boneCount)
        var idx = lo
        while idx < plans.count && plans[idx].courseDistance <= scanMax {
            let plan = plans[idx]
            if plan.densityThreshold > density {
                idx += 1
                continue
            }
            if plan.maxCourseDistance >= minDist && plan.minCourseDistance <= maxDist {
                let eval = WildlifeGroundWalkerEvaluator.evaluatePlanWithSlope(plan, at: worldTime)
                var inst = eval.instance
                var crossSlope = eval.crossSlope
                let pos = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                let toRiderXZ = SIMD2<Float>(riderPos.x - pos.x, riderPos.z - pos.z)
                let distToRider = simd_length(toRiderXZ)
                if distToRider < spec.curiousDistance {
                    let toRiderDir = distToRider > 1e-3 ? (toRiderXZ / distToRider) : SIMD2<Float>(0, -1)
                    let yaw = inst.motionParams.x
                    let fwdXZ = SIMD2<Float>(sin(yaw), -cos(yaw))
                    let rightXZ = SIMD2<Float>(cos(yaw), sin(yaw))
                    let relAngle = atan2(simd_dot(toRiderDir, rightXZ), simd_dot(toRiderDir, fwdXZ))
                    let refS = course.sample(atDistance: Double(inst.motionParams.w))
                    let signedLat = simd_dot(pos - refS.position, refS.right)
                    let aheadDist = simd_dot(pos - riderPos, refS.tangent)

                    if Self.shouldTriggerFlee(
                        species: species,
                        spec: spec,
                        distToRider: distToRider,
                        aheadDist: aheadDist,
                        lateralDist: abs(signedLat),
                        riderSpeed: riderSpeed,
                        allowForwardZone: true
                    ) {
                        // Show fleeing run pose angled away from cyclist & road — but retain the verified walking
                        // heading if rotating to the escape yaw would place head/frill/tail into a nearby tree.
                        let side: Float = signedLat >= 0 ? 1.0 : -1.0
                        let outwardXZ = simd_normalize(SIMD2<Float>(refS.right.x, refS.right.z)) * side
                        let esc = simd_normalize((-toRiderDir) * 0.6 + outwardXZ * 0.7)
                        let newYaw = atan2(esc.x, -esc.y)
                        let trees = terrainQuery?.treeFootprints ?? []
                        let pXZ = SIMD2<Float>(pos.x, pos.z)
                        let dY = atan2(sin(newYaw - yaw), cos(newYaw - yaw))
                        let p0 = inst.motionParams.y
                        let c0 = crossSlope
                        let newPitch = p0 * cos(dY) + c0 * sin(dY)
                        let newCross = -p0 * sin(dY) + c0 * cos(dY)
                        let maxSlopeReach: Float = (species == .brachiosaurus) ? 0.35 : 0.18
                        let escSlopeReach = min(maxSlopeReach, max(0.0, -newPitch) * 1.45 + abs(newCross) * 0.45) * inst.positionAndScale.w
                        let escHeadExtend: Float = (species == .brachiosaurus)
                            ? min(1.80, max(0.0, -newPitch) * 6.5) * inst.positionAndScale.w
                            : 0.0
                        let escHeadLatPad: Float = (species == .brachiosaurus)
                            ? min(0.45, abs(newCross) * 1.75) * inst.positionAndScale.w
                            : 0.0
                        let escapeYawClear = WildlifeSystem.isPoseClearOfTrees(
                            pXZ,
                            yaw: newYaw,
                            species: species,
                            scale: inst.positionAndScale.w,
                            courseD: inst.motionParams.w,
                            treeFootprints: trees,
                            slopeReach: escSlopeReach,
                            headDownhillExtend: escHeadExtend,
                            headSlopeLatPad: escHeadLatPad
                        )
                        let allowFullGait: Bool
                        if escapeYawClear {
                            inst.motionParams.x = newYaw
                            inst.motionParams.y = newPitch
                            crossSlope = newCross
                            allowFullGait = true
                        } else {
                            // Retain verified heading; only force full-gait tail/head sway if the retained pose also clears nearby trees
                            let retSlopeReach = min(maxSlopeReach, max(0.0, -p0) * 1.45 + abs(c0) * 0.45) * inst.positionAndScale.w
                            let retHeadExtend: Float = (species == .brachiosaurus)
                                ? min(1.80, max(0.0, -p0) * 6.5) * inst.positionAndScale.w
                                : 0.0
                            let retHeadLatPad: Float = (species == .brachiosaurus)
                                ? min(0.45, abs(c0) * 1.75) * inst.positionAndScale.w
                                : 0.0
                            allowFullGait = WildlifeSystem.isPoseClearOfTrees(
                                pXZ,
                                yaw: yaw,
                                species: species,
                                scale: inst.positionAndScale.w,
                                courseD: inst.motionParams.w,
                                treeFootprints: trees,
                                slopeReach: retSlopeReach,
                                headDownhillExtend: retHeadExtend,
                                headSlopeLatPad: retHeadLatPad
                            )
                        }
                        // Neutralize stale walking/turnaround turnBias so fleeing snapshots never
                        // amplify an inherited tail/neck bend into a nearby trunk or conifer branch.
                        inst.behaviorParams.z = 0.0
                        if allowFullGait {
                            inst.behaviorParams.w = 1.0 // full gait
                            inst.poseParams = SIMD4<Float>(0.0, 1.0, 0.85, species == .walkingBird ? -0.14 : 0.08)
                        } else {
                            let safeRun: Float = (inst.behaviorParams.w > 0.5) ? 0.85 : 0.0
                            inst.poseParams = SIMD4<Float>(0.0, 1.0, safeRun, species == .walkingBird ? -0.14 : 0.08)
                        }
                    } else {
                        // Curious watching pose: turns head smoothly toward cyclist (clamped clear of nearby trees)!
                        let alertFade = 1.0 - smoothstep01(spec.curiousDistance * 0.65, spec.curiousDistance, distToRider)
                        let rawLookYaw = max(-spec.maxLookYaw, min(spec.maxLookYaw, relAngle)) * alertFade
                        let lookYaw = Self.clampLookYawForTrees(
                            rawLookYaw,
                            currentLookYaw: 0.0,
                            species: species,
                            positionXZ: SIMD2<Float>(pos.x, pos.z),
                            yaw: yaw,
                            turnBias: inst.behaviorParams.z * inst.behaviorParams.w,
                            scale: inst.positionAndScale.w,
                            courseD: inst.motionParams.w,
                            trees: terrainQuery?.treeFootprints ?? []
                        )
                        inst.poseParams = SIMD4<Float>(lookYaw, alertFade, 0.0, spec.curiousHeadPitch * alertFade)
                    }
                }
                if inst.motionParams.w >= minDist && inst.motionParams.w <= maxDist {
                    if applyRigidSideSlopeSink {
                        let extraSink = (abs(tan(crossSlope)) * spec.halfStanceX * 0.55 + spec.halfStanceX * 0.06) * inst.positionAndScale.w
                        inst.positionAndScale.y -= extraSink
                    }
                    outInstances.append(inst)
                    if emitRigBones {
                        let animSeed = inst.behaviorParams.y * 9.37 + inst.behaviorParams.x * 17.13
                        let footYOverrides = Self.sampleFootGroundYOverrides(
                            species: species,
                            pos: pos,
                            yaw: inst.motionParams.x,
                            pitch: inst.motionParams.y,
                            crossSlope: crossSlope,
                            scale: inst.positionAndScale.w,
                            courseDist: inst.motionParams.w,
                            spec: spec,
                            course: course,
                            terrainQuery: terrainQuery
                        )
                        let poseIn = LandAnimalPoseInput(
                            worldTime: worldTime,
                            animSeed: animSeed,
                            stridePhase: inst.motionParams.z,
                            gaitBlend: inst.behaviorParams.w,
                            runBlend: inst.poseParams.z,
                            turnBias: inst.behaviorParams.z,
                            terrainPitch: inst.motionParams.y,
                            terrainCrossSlope: crossSlope,
                            lookYaw: inst.poseParams.x,
                            alertLevel: inst.poseParams.y,
                            headPitch: inst.poseParams.w,
                            walkDuty: spec.duty,
                            runDuty: spec.runDuty,
                            swingAmp: spec.swingAmp,
                            runStrideBoost: spec.runStrideBoost,
                            footGroundYOverrides: footYOverrides
                        )
                        LandAnimalRigSolver.solveRig(species: species, input: poseIn, into: &rigScratch)
                        outRigBones.append(contentsOf: rigScratch)
                    }
                }
            }
            idx += 1
        }
    }

    /// Samples exact 3D terrain heights directly underneath all 4 (or 2) individual feet so every paw/hoof
    /// plants dead-flush even on convex roadside embankment crests, hillocks, and concave hollows.
    internal static func sampleFootGroundYOverrides(
        species: WildlifeSpecies,
        pos: SIMD3<Float>,
        yaw: Float,
        pitch: Float,
        crossSlope: Float,
        scale: Float,
        courseDist: Float,
        spec: WildlifeGroundWalkSpec,
        course: Course,
        terrainQuery: WildlifeTerrainQuery?
    ) -> SIMD4<Float>? {
        guard let query = terrainQuery,
              let def = LandAnimalRigSolver.skeletonDef(for: species) else { return nil }
        let totalCourseDist = Float(course.totalDistance)
        guard totalCourseDist > 30.0 else { return nil }

        let dClamped = max(12.0, min(totalCourseDist - 12.0, courseDist))
        let s0 = course.sample(atDistance: Double(dClamped))
        let signedLat = simd_dot(pos - s0.position, s0.right)
        let side: Float = signedLat >= 0 ? 1.0 : -1.0
        let latClamped = max(4.5, min(145.0, abs(signedLat)))

        let p0 = query.evaluate(s0, side, latClamped).position
        let dStep: Float = (dClamped + 2.0 <= totalCourseDist - 8.0) ? 2.0 : -2.0
        let pD = query.evaluate(course.sample(atDistance: Double(dClamped + dStep)), side, latClamped).position
        let pL = query.evaluate(s0, side, min(148.0, latClamped + 2.0)).position

        let u = SIMD2<Float>(pD.x - p0.x, pD.z - p0.z)
        let v = SIMD2<Float>(pL.x - p0.x, pL.z - p0.z)
        let det = u.x * v.y - u.y * v.x
        guard abs(det) > 0.15 else { return nil }

        let safeScale = max(0.25, scale)
        let cosY = cos(yaw)
        let sinY = sin(yaw)
        let slopeFwd = tan(max(-0.55, min(0.55, pitch)))
        let slopeRight = tan(max(-0.52, min(0.52, crossSlope)))
        let refLimbH = max(0.25, def.forelimb.root.y)
        let maxAbsY = refLimbH * 0.55
        let maxXZErr = max(1.6, safeScale * 1.35)

        func sampleOneFoot(lx: Float, lz: Float) -> Float {
            let planeFallback = max(-maxAbsY, min(maxAbsY, -lz * slopeFwd + lx * slopeRight))
            let wx = pos.x + (lx * cosY - lz * sinY) * safeScale
            let wz = pos.z + (lx * sinY + lz * cosY) * safeScale
            let dx = wx - p0.x
            let dz = wz - p0.z
            let alphaD = (dx * v.y - dz * v.x) / det
            let alphaL = (u.x * dz - u.y * dx) / det
            let fD = max(8.0, min(totalCourseDist - 8.0, dClamped + alphaD * dStep))
            let fLat = max(3.0, min(148.0, latClamped + alphaL * 2.0))
            let ev = query.evaluate(course.sample(atDistance: Double(fD)), side, fLat)
            if hypot(ev.position.x - wx, ev.position.z - wz) > maxXZErr {
                return planeFallback
            }
            let localY = (ev.position.y - spec.footSink - pos.y) / safeScale
            return max(-maxAbsY, min(maxAbsY, localY))
        }

        let ff = def.forelimb.foot
        let lfY = sampleOneFoot(lx: -ff.x, lz: ff.z)
        let rfY = sampleOneFoot(lx:  ff.x, lz: ff.z)
        if def.isBiped {
            return SIMD4<Float>(lfY, rfY, 0.0, 0.0)
        }
        let hf = def.hindlimb.foot
        let lrY = sampleOneFoot(lx: -hf.x, lz: hf.z)
        let rrY = sampleOneFoot(lx:  hf.x, lz: hf.z)
        return SIMD4<Float>(lfY, rfY, lrY, rrY)
    }

    private static func makeInitialState(from inst: WildlifeInstance, crossSlope: Float, plan: GroundWalkPlan, course: Course) -> AnimalState {
        let pos = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
        let d = inst.motionParams.w
        let s = course.sample(atDistance: Double(max(0.0, min(Float(course.totalDistance), d))))
        let signedLat = simd_dot(pos - s.position, s.right)
        var st = AnimalState()
        st.phase = .roaming
        st.position = pos
        st.yaw = inst.motionParams.x
        st.pitch = inst.motionParams.y
        st.crossSlope = crossSlope
        st.courseDistance = d
        st.side = signedLat >= 0 ? 1.0 : -1.0
        st.lateralDist = max(3.0, abs(signedLat))
        st.speed = plan.isWalking ? (plan.cruiseSpeed * inst.behaviorParams.w) : 0.0
        st.stridePhase = Double(inst.motionParams.z)
        st.gaitBlend = inst.behaviorParams.w
        st.turnBias = inst.behaviorParams.z
        st.initialized = true
        return st
    }

    /// When pivoting in place toward a target yaw, chooses the complementary rotation direction if the
    /// shorter arc would sweep an elongated giant's neck, head, or tail through a nearby tree trunk.
    /// Returns `0` when both rotation arcs are blocked so the animal never rotates through solid trunks.
    private static func pickTrunkClearPivotDelta(
        rawDelta: Float,
        species: WildlifeSpecies,
        positionXZ pXZ: SIMD2<Float>,
        yaw: Float,
        scale sc: Float,
        courseD: Float,
        trees: [WildlifeTreeFootprint]
    ) -> Float {
        guard (species == .brachiosaurus || species == .triceratops || species == .bear || species == .stag || species == .ibex),
              abs(rawDelta) > 0.04,
              !trees.isEmpty else {
            return rawDelta
        }
        let zones = species.longitudinalTreeZones(scale: sc)
        let loD = courseD - 72.0, hiD = courseD + 72.0
        var tLo = 0, tHi = trees.count
        while tLo < tHi {
            let mid = (tLo + tHi) >> 1
            if trees[mid].courseDistance < loD { tLo = mid + 1 } else { tHi = mid }
        }
        let tailRootZ: Float = (species == .brachiosaurus) ? (2.95 * sc) : ((species == .triceratops) ? (2.02 * sc) : 0.0)
        let maxTailLen: Float = (species == .brachiosaurus) ? (7.50 * sc) : ((species == .triceratops) ? (3.16 * sc) : 1.0)
        func arcClearsTrunks(_ delta: Float, padScale: Float) -> Bool {
            let steps = max(1, Int(ceil(abs(delta) / 0.18)))
            let pivotBendMag: Float = (species == .triceratops) ? 0.70 : 0.62
            let turnBend: Float = (delta > 0 ? 1.0 : -1.0) * pivotBendMag
            for sIdx in 1...steps {
                let y = yaw + delta * (Float(sIdx) / Float(steps))
                let fwd = SIMD2<Float>(sin(y), -cos(y))
                let right = SIMD2<Float>(cos(y), sin(y))
                let tailRoot = pXZ - fwd * tailRootZ
                var idx = tLo
                while idx < trees.count && trees[idx].courseDistance <= hiD {
                    let tree = trees[idx]
                    let dx0 = pXZ.x - tree.x, dz0 = pXZ.y - tree.z
                    if dx0 * dx0 + dz0 * dz0 < 625.0 {
                        var prevStraightTail = tailRoot
                        for z in zones {
                            let zp = pXZ + z.worldOffset(forward: fwd, right: right)
                            var r = (padScale >= 0.999) ? z.clearanceRadius(for: tree) : (tree.trunkRadius + z.trunkPadding * padScale)
                            if padScale < 0.999, let gp = z.groundPadding {
                                r = max(r, tree.groundRadius + gp * padScale)
                            }
                            if hypot(zp.x - tree.x, zp.y - tree.z) < r { return false }
                            // Continuous straight-tail capsule coverage
                            if tailRootZ > 0.0 && z.forwardOffset < -tailRootZ {
                                let tailLen = -z.forwardOffset - tailRootZ
                                let frac = min(1.0, tailLen / max(0.5, maxTailLen))
                                let rSegBase = tree.trunkRadius + (0.35 - 0.10 * frac) * sc
                                let rSeg = (z.groundPadding != nil)
                                    ? max(rSegBase, tree.groundRadius + z.groundPadding! * padScale)
                                    : rSegBase
                                let sSeg = zp - prevStraightTail
                                let sLenSq = sSeg.x * sSeg.x + sSeg.y * sSeg.y
                                let sProj = sLenSq > 1e-6
                                    ? max(0.0, min(1.0, ((tree.x - prevStraightTail.x) * sSeg.x + (tree.z - prevStraightTail.y) * sSeg.y) / sLenSq))
                                    : 1.0
                                let sClosest = prevStraightTail + sSeg * sProj
                                if hypot(sClosest.x - tree.x, sClosest.y - tree.z) < rSeg { return false }
                                prevStraightTail = zp
                            }
                        }
                        if tailRootZ > 0.0 {
                            let sector = WildlifeSystem.sweptTailSectorDistance(
                                tailRoot: tailRoot, fwd: fwd, right: right, yaw: y,
                                species: species, scale: sc, maxTailLen: maxTailLen,
                                turnBend: turnBend, waveMul: 1.0, turnMul: 1.0,
                                treeX: tree.x, treeZ: tree.z
                            )
                            let tailThick = (0.45 - 0.12 * sector.frac) * sc * max(0.85, padScale)
                            let rSector = max(tree.trunkRadius + tailThick, tree.groundRadius + tailThick)
                            if sector.distance < rSector { return false }
                        }
                    }
                    idx += 1
                }
            }
            return true
        }
        if arcClearsTrunks(rawDelta, padScale: 1.0) { return rawDelta }
        let altDelta = rawDelta > 0 ? (rawDelta - 2.0 * .pi) : (rawDelta + 2.0 * .pi)
        if arcClearsTrunks(altDelta, padScale: 1.0) { return altDelta }
        // Retry with tight solid-trunk clearance (preserving Triceratops brow horns & frill) before stopping cleanly
        let retryPadScale: Float = (species == .triceratops) ? 0.68 : 0.45
        if arcClearsTrunks(rawDelta, padScale: retryPadScale) { return rawDelta }
        if arcClearsTrunks(altDelta, padScale: retryPadScale) { return altDelta }
        return 0.0
    }

    /// Clamps curious head/neck `lookYaw` for large quadrupeds when turning from `currentLookYaw` toward
    /// `lookYaw` would place or sweep the head, muzzle, antlers, or neck through a nearby tree trunk or conifer branch.
    private static func clampLookYawForTrees(
        _ lookYaw: Float,
        currentLookYaw: Float,
        species: WildlifeSpecies,
        positionXZ pXZ: SIMD2<Float>,
        yaw: Float,
        turnBias: Float,
        scale sc: Float,
        courseD: Float,
        trees: [WildlifeTreeFootprint]
    ) -> Float {
        guard (species == .brachiosaurus || species == .triceratops || species == .bear || species == .stag || species == .ibex),
              (abs(lookYaw) > 0.03 || abs(currentLookYaw) > 0.03),
              !trees.isEmpty else {
            return lookYaw
        }
        let loD = courseD - 72.0
        let hiD = courseD + 72.0
        var tLo = 0, tHi = trees.count
        while tLo < tHi {
            let mid = (tLo + tHi) >> 1
            if trees[mid].courseDistance < loD { tLo = mid + 1 } else { tHi = mid }
        }
        let fwdXZ = SIMD2<Float>(sin(yaw), -cos(yaw))
        let bendBias = turnBias * (species == .brachiosaurus ? 0.34 : 0.24)
        func clearsTrunks(_ look: Float) -> Bool {
            let totalLook = look + bendBias
            var idx = tLo
            while idx < trees.count && trees[idx].courseDistance <= hiD {
                let tree = trees[idx]
                let dx0 = pXZ.x - tree.x, dz0 = pXZ.y - tree.z
                if dx0 * dx0 + dz0 * dz0 < 625.0 {
                    switch species {
                    case .brachiosaurus:
                        let basePt = pXZ + fwdXZ * (2.70 * sc)
                        let midDir = SIMD2<Float>(sin(yaw + totalLook * 0.45), -cos(yaw + totalLook * 0.45))
                        let headDirA = SIMD2<Float>(sin(yaw + totalLook * 0.62), -cos(yaw + totalLook * 0.62))
                        let headDirB = SIMD2<Float>(sin(yaw + totalLook * 0.85), -cos(yaw + totalLook * 0.85))
                        let neckPt = basePt + midDir * (2.10 * sc)
                        let headPtA = basePt + headDirA * (4.45 * sc)
                        let headPtB = basePt + headDirB * (4.45 * sc)
                        if hypot(neckPt.x - tree.x, neckPt.y - tree.z) < tree.trunkRadius + 0.90 * sc ||
                           hypot(headPtA.x - tree.x, headPtA.y - tree.z) < tree.trunkRadius + 1.05 * sc ||
                           hypot(headPtB.x - tree.x, headPtB.y - tree.z) < tree.trunkRadius + 1.05 * sc {
                            return false
                        }
                    case .triceratops:
                        let basePt = pXZ + fwdXZ * (1.88 * sc)
                        let headDir = SIMD2<Float>(sin(yaw + totalLook), -cos(yaw + totalLook))
                        let headRight = SIMD2<Float>(cos(yaw + totalLook), sin(yaw + totalLook))
                        let snoutPt = basePt + headDir * (1.85 * sc)
                        let frillPt = basePt + headDir * (0.40 * sc)
                        let frillTipL = basePt - headDir * (0.04 * sc) - headRight * (1.39 * sc)
                        let frillTipR = basePt - headDir * (0.04 * sc) + headRight * (1.39 * sc)
                        let snoutClear = max(tree.trunkRadius + 0.94 * sc, tree.groundRadius + 0.65 * sc)
                        let frillClear = max(tree.trunkRadius + 1.52 * sc, tree.groundRadius + 0.52 * sc)
                        let tipClear = max(tree.trunkRadius + 0.35 * sc, tree.groundRadius + 0.35 * sc)
                        if hypot(snoutPt.x - tree.x, snoutPt.y - tree.z) < snoutClear ||
                           hypot(frillPt.x - tree.x, frillPt.y - tree.z) < frillClear ||
                           hypot(frillTipL.x - tree.x, frillTipL.y - tree.z) < tipClear ||
                           hypot(frillTipR.x - tree.x, frillTipR.y - tree.z) < tipClear {
                            return false
                        }
                    case .bear:
                        let basePt = pXZ + fwdXZ * (0.86 * sc)
                        let headDir = SIMD2<Float>(sin(yaw + totalLook), -cos(yaw + totalLook))
                        let midHeadPt = basePt + headDir * (0.48 * sc)
                        let snoutPt = basePt + headDir * (0.78 * sc)
                        let headClear = max(tree.trunkRadius + 0.36 * sc, tree.groundRadius + 0.25 * sc)
                        if hypot(midHeadPt.x - tree.x, midHeadPt.y - tree.z) < headClear ||
                           hypot(snoutPt.x - tree.x, snoutPt.y - tree.z) < headClear {
                            return false
                        }
                    case .stag:
                        let basePt = pXZ + fwdXZ * (0.62 * sc)
                        let headDir = SIMD2<Float>(sin(yaw + totalLook), -cos(yaw + totalLook))
                        let headRight = SIMD2<Float>(cos(yaw + totalLook), sin(yaw + totalLook))
                        let snoutPt = basePt + headDir * (0.72 * sc)
                        let antlerL = basePt + headDir * (0.28 * sc) - headRight * (0.50 * sc)
                        let antlerR = basePt + headDir * (0.28 * sc) + headRight * (0.50 * sc)
                        let snoutClear = max(tree.trunkRadius + 0.30 * sc, tree.groundRadius + 0.15 * sc)
                        let antlerClear = max(tree.trunkRadius + 0.22 * sc, tree.groundRadius + 0.15 * sc)
                        if hypot(snoutPt.x - tree.x, snoutPt.y - tree.z) < snoutClear ||
                           hypot(antlerL.x - tree.x, antlerL.y - tree.z) < antlerClear ||
                           hypot(antlerR.x - tree.x, antlerR.y - tree.z) < antlerClear {
                            return false
                        }
                    case .ibex:
                        let basePt = pXZ + fwdXZ * (0.46 * sc)
                        let headDir = SIMD2<Float>(sin(yaw + totalLook), -cos(yaw + totalLook))
                        let snoutPt = basePt + headDir * (0.46 * sc)
                        let snoutClear = max(tree.trunkRadius + 0.28 * sc, tree.groundRadius + 0.15 * sc)
                        if hypot(snoutPt.x - tree.x, snoutPt.y - tree.z) < snoutClear {
                            return false
                        }
                    default:
                        break
                    }
                }
                idx += 1
            }
            return true
        }
        func sweepClearsTrunks(from startLook: Float, to endLook: Float) -> Bool {
            let span = abs(endLook - startLook)
            let steps = max(1, Int(ceil(span / 0.16)))
            for sIdx in 1...steps {
                let frac = Float(sIdx) / Float(steps)
                if !clearsTrunks(startLook + (endLook - startLook) * frac) {
                    return false
                }
            }
            return true
        }
        if sweepClearsTrunks(from: currentLookYaw, to: lookYaw) { return lookYaw }
        // Stop cleanly on the trunk-clear side of the sweep rather than swinging the neck/head through a trunk
        for frac: Float in [0.75, 0.50, 0.25, 0.0] {
            let cand = currentLookYaw + (lookYaw - currentLookYaw) * frac
            if sweepClearsTrunks(from: currentLookYaw, to: cand) {
                return cand
            }
        }
        return clearsTrunks(0.0) ? 0.0 : currentLookYaw
    }

    /// Smooth soft-repulsion penalty for a steering ray `from -> to` passing near tree footprints.
    /// Returns `0` outside the soft margin or when moving strictly away from a nearby tree,
    /// rises smoothly toward the hard clearance boundary, and caps below the turn-lock hysteresis.
    public static func treeProximityPenalty(
        from startXZ: SIMD2<Float>,
        to targetXZ: SIMD2<Float>,
        trees: [WildlifeTreeFootprint],
        species: WildlifeSpecies,
        scale: Float,
        nearCourseD candD: Float
    ) -> Float {
        guard !trees.isEmpty else { return 0.0 }
        var tLo = 0, tHi = trees.count
        let minTreeD = candD - 72.0
        while tLo < tHi {
            let mid = (tLo + tHi) >> 1
            if trees[mid].courseDistance < minTreeD { tLo = mid + 1 } else { tHi = mid }
        }
        let maxTreeD = candD + 72.0
        let ab = targetXZ - startXZ
        let abLenSq = simd_dot(ab, ab)
        let softMargin: Float = (species == .brachiosaurus) ? 2.4 : 1.3
        var barrier: Float = 0.0
        var tIdx = tLo
        while tIdx < trees.count && trees[tIdx].courseDistance <= maxTreeD {
            let tree = trees[tIdx]
            let minClear = species.treeClearanceRadius(for: tree, scale: scale)
            if minClear > 0.01 {
                let c = SIMD2<Float>(tree.x, tree.z)
                let startDist = simd_length(c - startXZ)
                let projT: Float = abLenSq > 1e-6 ? max(0.0, min(1.0, simd_dot(c - startXZ, ab) / abLenSq)) : 1.0
                let closest = startXZ + ab * projT
                let segDist = simd_length(c - closest)
                // Do not penalize a ray that starts near a tree and moves strictly away from it.
                if segDist < minClear + softMargin && (startDist >= minClear + softMargin || segDist < startDist - 0.02) {
                    let rim = 1.0 - Self.smoothstep01(minClear, minClear + softMargin, segDist)
                    barrier += rim * rim * 0.85
                }
            }
            tIdx += 1
        }
        return min(1.35, barrier)
    }

    @discardableResult
    private static func advanceOnTerrain(
        species: WildlifeSpecies,
        state st: inout AnimalState,
        targetDirXZ: SIMD2<Float>,
        maxTurnRate: Float,
        maxSlope: Float,
        maxWaterDepth: Float,
        waterAvoidanceWeight: Float,
        spec: WildlifeGroundWalkSpec,
        plan: GroundWalkPlan,
        course: Course,
        totalCourseDist: Float,
        query: WildlifeTerrainQuery,
        dt: Float
    ) -> Bool {
        guard dt > 1e-6 else { return true }
        let fleeMaxLat = min(135.0, spec.maxLat + 24.0)
        let fleeMaxRelH = spec.maxRelH + 14.0
        let canUseWetBank = maxWaterDepth > 0.01 || st.waterDepth > 0.02
        // Hard-cap at maxWaterDepth when below it (zero ratchet); if already deeper (e.g. after phase change), allow staying at or below current depth.
        let allowedWaterDepth: Float = (st.waterDepth > maxWaterDepth) ? st.waterDepth : maxWaterDepth

        // 1. Project `st.position.xz` accurately into native terrain `(dHere, latHere)` via 2 Newton-Jacobian iterations
        //    so fleeing/curious steps ALWAYS originate from the animal's exact live world XZ (zero frame-1 teleport!).
        var dHere = max(18.0, min(totalCourseDist - 18.0, st.courseDistance))
        let sInit = course.sample(atDistance: Double(dHere))
        let initSignedLat = simd_dot(st.position - sInit.position, sInit.right)
        if abs(initSignedLat) > 1.0 {
            st.side = initSignedLat >= 0 ? 1.0 : -1.0
        }
        var latHere = max(3.5, min(fleeMaxLat, abs(initSignedLat) > 1.0 ? abs(initSignedLat) : st.lateralDist))

        var pHere = SIMD3<Float>.zero
        var dStepRef: Float = 2.0
        var uVec = SIMD2<Float>.zero
        var vVec = SIMD2<Float>.zero
        var detUV: Float = 0.0

        for iter in 0..<3 {
            let sCur = course.sample(atDistance: Double(dHere))
            pHere = query.evaluate(sCur, st.side, latHere).position
            dStepRef = (dHere + 2.0 <= totalCourseDist - 12.0) ? 2.0 : -2.0
            let pPlusD = query.evaluate(course.sample(atDistance: Double(dHere + dStepRef)), st.side, latHere).position
            let pPlusLat = query.evaluate(sCur, st.side, min(fleeMaxLat + 2.0, latHere + 2.0)).position
            uVec = SIMD2<Float>(pPlusD.x - pHere.x, pPlusD.z - pHere.z)
            vVec = SIMD2<Float>(pPlusLat.x - pHere.x, pPlusLat.z - pHere.z)
            detUV = uVec.x * vVec.y - uVec.y * vVec.x
            // Guard against inner-hairpin coordinate folding where the (d, lat) Jacobian degenerates
            guard simd_length(uVec) > 0.35 && simd_length(vVec) > 0.35 && abs(detUV) > 0.20 else { return false }

            let errX = st.position.x - pHere.x
            let errZ = st.position.z - pHere.z
            if hypot(errX, errZ) < 0.02 || iter == 2 { break }
            let alphaD = (errX * vVec.y - errZ * vVec.x) / detUV
            let alphaL = (uVec.x * errZ - uVec.y * errX) / detUV
            dHere = max(18.0, min(totalCourseDist - 18.0, dHere + max(-6.0, min(6.0, alphaD * dStepRef))))
            latHere = max(3.5, min(fleeMaxLat, latHere + max(-6.0, min(6.0, alphaL * 2.0))))
        }

        // Never advance if native terrain coordinates cannot represent `st.position` cleanly (prevents any snap!)
        guard hypot(pHere.x - st.position.x, pHere.z - st.position.z) < 0.65 else { return false }
        let minAllowedLat = min(spec.minRoadLat, latHere)

        func worldOffsetToDL(dx: Float, dz: Float) -> (d: Float, lat: Float) {
            let alphaD = (dx * vVec.y - dz * vVec.x) / detUV
            let alphaL = (uVec.x * dz - uVec.y * dx) / detUV
            return (dHere + alphaD * dStepRef, latHere + alphaL * 2.0)
        }

        let longitudinalZones = species.longitudinalTreeZones(scale: plan.scale)

        func isLongitudinalPoseClear(
            at candXZ: SIMD2<Float>,
            yaw candYaw: Float,
            from prevXZ: SIMD2<Float>,
            prevYaw: Float,
            nearCourseD candD: Float,
            trunksOnly: Bool = false,
            trunkPaddingScale: Float = 1.0,
            turnBend: Float = 0.0,
            checkHeadBend: Bool = false,
            checkTailBend: Bool = true
        ) -> Bool {
            guard !query.treeFootprints.isEmpty && !longitudinalZones.isEmpty else { return true }
            let trees = query.treeFootprints
            var tLo = 0, tHi = trees.count
            let minTreeD = candD - 72.0
            while tLo < tHi {
                let mid = (tLo + tHi) >> 1
                if trees[mid].courseDistance < minTreeD { tLo = mid + 1 } else { tHi = mid }
            }
            let maxTreeD = candD + 72.0
            let curFwd = SIMD2<Float>(sin(prevYaw), -cos(prevYaw))
            let curRight = SIMD2<Float>(cos(prevYaw), sin(prevYaw))
            let candFwd = SIMD2<Float>(sin(candYaw), -cos(candYaw))
            let candRight = SIMD2<Float>(cos(candYaw), sin(candYaw))
            let neckRootZ: Float
            switch species {
            case .brachiosaurus: neckRootZ = 2.70 * plan.scale
            case .triceratops:   neckRootZ = 1.88 * plan.scale
            case .bear:          neckRootZ = 0.86 * plan.scale
            case .stag:          neckRootZ = 0.62 * plan.scale
            case .ibex:          neckRootZ = 0.46 * plan.scale
            default:             neckRootZ = 0.0
            }
            let headBendScale: Float = (species == .brachiosaurus) ? 0.36 : 0.31
            let headLookScale: Float = (species == .brachiosaurus) ? 0.78 : 0.92
            let headAng = turnBend * headBendScale + st.lookYaw * headLookScale
            let curHeadAng = st.turnBias * headBendScale + st.lookYaw * headLookScale
            let hasHeadBend = checkHeadBend && neckRootZ > 0.0 && (abs(headAng) > 0.05 || abs(curHeadAng) > 0.05)
            let tailRootZ: Float = (species == .brachiosaurus) ? (2.95 * plan.scale) : ((species == .triceratops) ? (2.02 * plan.scale) : 0.0)
            let maxTailLen: Float = (species == .brachiosaurus) ? (7.50 * plan.scale) : ((species == .triceratops) ? (3.16 * plan.scale) : 1.0)
            let hasTailBend = checkTailBend && tailRootZ > 0.0
            var tIdx = tLo
            while tIdx < trees.count && trees[tIdx].courseDistance <= maxTreeD {
                let tree = trees[tIdx]
                let dx0 = candXZ.x - tree.x
                let dz0 = candXZ.y - tree.z
                if dx0 * dx0 + dz0 * dz0 < 625.0 {
                    let candTailRoot = candXZ - candFwd * tailRootZ
                    let curTailRoot = prevXZ - curFwd * tailRootZ
                    var prevStraightCandTail = candTailRoot
                    var prevStraightCurTail = curTailRoot
                    for zone in longitudinalZones {
                        var r = trunksOnly ? (tree.trunkRadius + zone.trunkPadding * trunkPaddingScale) : zone.clearanceRadius(for: tree)
                        if trunksOnly && (species == .triceratops || (species == .brachiosaurus && zone.forwardOffset <= 2.0 * plan.scale)), let gp = zone.groundPadding {
                            let padMul: Float
                            if species == .brachiosaurus {
                                padMul = max(0.80, trunkPaddingScale)
                            } else if zone.forwardOffset > 2.5 * plan.scale {
                                padMul = max(0.92, trunkPaddingScale)
                            } else {
                                padMul = trunkPaddingScale
                            }
                            r = max(r, tree.groundRadius + gp * padMul)
                        }
                        let candZPos = candXZ + zone.worldOffset(forward: candFwd, right: candRight)
                        let candZDist = hypot(candZPos.x - tree.x, candZPos.y - tree.z)
                        if candZDist < r {
                            let curZPos = prevXZ + zone.worldOffset(forward: curFwd, right: curRight)
                            let curZDist = hypot(curZPos.x - tree.x, curZPos.y - tree.z)
                            let escaping = (curZDist < r) && (candZDist > curZDist + 0.001)
                            if !escaping {
                                return false
                            }
                        }
                        // Continuous straight/relaxed tail capsule check (prevents post-turn relaxation inside trunks/conifers)
                        if tailRootZ > 0.0 && zone.forwardOffset < -tailRootZ {
                            let tailLen = -zone.forwardOffset - tailRootZ
                            let frac = min(1.0, tailLen / max(0.5, maxTailLen))
                            let rStraightSegBase = tree.trunkRadius + (0.35 - 0.10 * frac) * plan.scale
                            let rStraightSeg: Float
                            if let gp = zone.groundPadding {
                                let pad = trunksOnly ? (gp * max(0.80, trunkPaddingScale)) : gp
                                rStraightSeg = max(rStraightSegBase, tree.groundRadius + pad)
                            } else {
                                rStraightSeg = rStraightSegBase
                            }
                            let curZPos = prevXZ + zone.worldOffset(forward: curFwd, right: curRight)
                            let sSeg = candZPos - prevStraightCandTail
                            let sLenSq = sSeg.x * sSeg.x + sSeg.y * sSeg.y
                            let sProj = sLenSq > 1e-6
                                ? max(0.0, min(1.0, ((tree.x - prevStraightCandTail.x) * sSeg.x + (tree.z - prevStraightCandTail.y) * sSeg.y) / sLenSq))
                                : 1.0
                            let sClosest = prevStraightCandTail + sSeg * sProj
                            let straightSegDist = hypot(sClosest.x - tree.x, sClosest.y - tree.z)
                            if straightSegDist < rStraightSeg {
                                let pSeg = curZPos - prevStraightCurTail
                                let pLenSq = pSeg.x * pSeg.x + pSeg.y * pSeg.y
                                let pProj = pLenSq > 1e-6
                                    ? max(0.0, min(1.0, ((tree.x - prevStraightCurTail.x) * pSeg.x + (tree.z - prevStraightCurTail.y) * pSeg.y) / pLenSq))
                                    : 1.0
                                let pClosest = prevStraightCurTail + pSeg * pProj
                                let curStraightSegDist = hypot(pClosest.x - tree.x, pClosest.y - tree.z)
                                let escaping = (curStraightSegDist < rStraightSeg) && (straightSegDist > curStraightSegDist + 0.001)
                                if !escaping {
                                    return false
                                }
                            }
                            prevStraightCandTail = candZPos
                            prevStraightCurTail = curZPos
                        }
                        // Account for animated neck/head yaw bend into turns + residual lookYaw (matches LandAnimalRigSolver)
                        if hasHeadBend && (zone.forwardOffset > neckRootZ || ((species == .triceratops || species == .stag) && abs(zone.lateralOffset) > 0.1)) {
                            let neckLen = zone.forwardOffset - neckRootZ
                            let candHeadDir = SIMD2<Float>(sin(candYaw + headAng), -cos(candYaw + headAng))
                            let candHeadRight = SIMD2<Float>(cos(candYaw + headAng), sin(candYaw + headAng))
                            let curHeadDir = SIMD2<Float>(sin(prevYaw + curHeadAng), -cos(prevYaw + curHeadAng))
                            let curHeadRight = SIMD2<Float>(cos(prevYaw + curHeadAng), sin(prevYaw + curHeadAng))
                            let candCurvedHead = (candXZ + candFwd * neckRootZ) + candHeadDir * neckLen + candHeadRight * zone.lateralOffset
                            let rHeadBase = tree.trunkRadius + zone.trunkPadding
                            let rHead: Float
                            if !trunksOnly && (zone.groundPadding != nil || zone.canopyPadding != nil) {
                                rHead = max(rHeadBase, zone.clearanceRadius(for: tree))
                            } else if trunksOnly && species != .brachiosaurus, let gp = zone.groundPadding {
                                let headGroundScale = (species == .triceratops) ? max(0.85, trunkPaddingScale) : trunkPaddingScale
                                rHead = max(rHeadBase, tree.groundRadius + gp * headGroundScale)
                            } else {
                                rHead = rHeadBase
                            }
                            let headDist = hypot(candCurvedHead.x - tree.x, candCurvedHead.y - tree.z)
                            if headDist < rHead {
                                let curCurvedHead = (prevXZ + curFwd * neckRootZ) + curHeadDir * neckLen + curHeadRight * zone.lateralOffset
                                let curHeadDist = hypot(curCurvedHead.x - tree.x, curCurvedHead.y - tree.z)
                                let escaping = (curHeadDist < rHead) && (headDist > curHeadDist + 0.001)
                                if !escaping {
                                    return false
                                }
                            }
                        }
                    }
                    // Downhill running forward reach for Brachiosaurus high head (uses candidate heading slope)
                    let dCandYaw = candYaw - prevYaw
                    let candPitch = st.pitch * cos(dCandYaw) + st.crossSlope * sin(dCandYaw)
                    let candCross = -st.pitch * sin(dCandYaw) + st.crossSlope * cos(dCandYaw)
                    if species == .brachiosaurus {
                        let candHeadExt = min(1.80, max(0.0, -candPitch) * 6.5) * plan.scale
                        let candHeadLatPad = min(0.45, abs(candCross) * 1.75) * plan.scale
                        if candHeadExt > 0.05 || candHeadLatPad > 0.05 {
                            let extDir = hasHeadBend ? SIMD2<Float>(sin(candYaw + headAng), -cos(candYaw + headAng)) : candFwd
                            let candExtPt = (candXZ + candFwd * neckRootZ) + extDir * (7.0 * plan.scale - neckRootZ + candHeadExt)
                            let rExt = tree.trunkRadius + (1.15 * plan.scale + candHeadLatPad) * (trunksOnly ? trunkPaddingScale : 1.0)
                            let candExtDist = hypot(candExtPt.x - tree.x, candExtPt.y - tree.z)
                            if candExtDist < rExt {
                                let curHeadExt = min(1.80, max(0.0, -st.pitch) * 6.5) * plan.scale
                                let curExtDir = hasHeadBend ? SIMD2<Float>(sin(prevYaw + curHeadAng), -cos(prevYaw + curHeadAng)) : curFwd
                                let curExtPt = (prevXZ + curFwd * neckRootZ) + curExtDir * (7.0 * plan.scale - neckRootZ + curHeadExt)
                                let curExtDist = hypot(curExtPt.x - tree.x, curExtPt.y - tree.z)
                                let escaping = (curExtDist < rExt) && (candExtDist > curExtDist + 0.001)
                                if !escaping {
                                    return false
                                }
                            }
                        }
                    }
                    // Swept 2D polar-sector tail clearance covering the entire wedge between straight and
                    // turn-bent tail (all intermediate bend angles, gait-driven traveling wave, and distal tip arc)
                    if hasTailBend {
                        let maxSlopeReach: Float = (species == .brachiosaurus) ? 0.35 : 0.18
                        let candSlopeReach = min(maxSlopeReach, max(0.0, -candPitch) * 1.45 + abs(candCross) * 0.45) * plan.scale
                        let curSlopeReach = min(maxSlopeReach, max(0.0, -st.pitch) * 1.45 + abs(st.crossSlope) * 0.45) * plan.scale
                        let candSector = WildlifeSystem.sweptTailSectorDistance(
                            tailRoot: candTailRoot, fwd: candFwd, right: candRight, yaw: candYaw,
                            species: species, scale: plan.scale, maxTailLen: maxTailLen,
                            turnBend: turnBend, waveMul: 1.0, turnMul: 1.0, slopeReach: candSlopeReach,
                            treeX: tree.x, treeZ: tree.z
                        )
                        let tailThick = (0.45 - 0.12 * candSector.frac) * plan.scale
                        let rSector = max(tree.trunkRadius + tailThick, tree.groundRadius + tailThick)
                        if candSector.distance < rSector {
                            let curWaveMul: Float = 0.45 + 0.55 * st.gaitBlend
                            let curSector = WildlifeSystem.sweptTailSectorDistance(
                                tailRoot: curTailRoot, fwd: curFwd, right: curRight, yaw: prevYaw,
                                species: species, scale: plan.scale, maxTailLen: maxTailLen,
                                turnBend: st.turnBias, waveMul: curWaveMul, turnMul: st.gaitBlend, slopeReach: curSlopeReach,
                                treeX: tree.x, treeZ: tree.z
                            )
                            let escaping = (curSector.distance < rSector) && (candSector.distance > curSector.distance + 0.001)
                            if !escaping {
                                return false
                            }
                        }
                    }
                }
                tIdx += 1
            }
            return true
        }

        func evalTerrainDL(
            _ candD: Float,
            _ candLat: Float,
            headingYaw: Float? = nil,
            checkLongitudinal: Bool = true
        ) -> (pos: SIMD3<Float>, d: Float, lat: Float, slope: Float, waterDepth: Float)? {
            guard candD >= 18.0 && candD <= totalCourseDist - 18.0 && candLat >= minAllowedLat && candLat <= fleeMaxLat else {
                return nil
            }
            if query.bridgeCrossings.contains(where: { abs($0.courseDist - candD) < $0.halfSpan + 16.0 }) {
                return nil
            }
            let s = course.sample(atDistance: Double(candD))
            let ev = query.evaluate(s, st.side, candLat)
            if canUseWetBank {
                guard ev.waterDepth <= allowedWaterDepth else { return nil }
            } else {
                guard !ev.isWetOrWater else { return nil }
            }
            // Allow stepping down/up natural valley riverbanks (relH < 6.0m or actually in water) while keeping steep upland gullies blocked
            let onRiverBankOrWater = ev.waterDepth > 0.0 || st.waterDepth > 0.02 || (ev.isWetOrWater && ev.relH < 6.0)
            let effectiveMaxSlope: Float = (canUseWetBank && onRiverBankOrWater)
                ? max(maxSlope, min(0.75, maxSlope + 0.28))
                : maxSlope
            guard ev.slope <= effectiveMaxSlope && ev.relH <= fleeMaxRelH else { return nil }
            let evXZ = SIMD2<Float>(ev.position.x, ev.position.z)
            // Verify road clearance at candD and ±12m to protect the road apex and inside of tight bends
            // (if animal started slightly inside clearance, still allow stepping strictly AWAY from road!)
            let curRoadDist = simd_distance(SIMD2<Float>(st.position.x, st.position.z), SIMD2<Float>(s.position.x, s.position.z))
            let reqClearance = min(spec.minRoadClearance, max(5.0, curRoadDist - 0.05))
            if simd_distance(evXZ, SIMD2<Float>(s.position.x, s.position.z)) < reqClearance { return nil }
            let sPrev = course.sample(atDistance: Double(max(5.0, candD - 12.0)))
            if simd_distance(evXZ, SIMD2<Float>(sPrev.position.x, sPrev.position.z)) < reqClearance { return nil }
            let sNext = course.sample(atDistance: Double(min(totalCourseDist - 5.0, candD + 12.0)))
            if simd_distance(evXZ, SIMD2<Float>(sNext.position.x, sNext.position.z)) < reqClearance { return nil }

            // Steer cleanly around large river/bank boulders (skipping small cobbles large species step over;
            // ±72m course-distance window covers even wide lateral hairpin bends cleanly).
            if !query.obstacleFootprints.isEmpty {
                let footprints = query.obstacleFootprints
                let minBlockingR = max(0.38, spec.halfStanceX * plan.scale * 0.45)
                var oLo = 0, oHi = footprints.count
                let minObsD = candD - 72.0
                while oLo < oHi {
                    let mid = (oLo + oHi) >> 1
                    if footprints[mid].w < minObsD { oLo = mid + 1 } else { oHi = mid }
                }
                let maxObsD = candD + 72.0
                var oIdx = oLo
                while oIdx < footprints.count && footprints[oIdx].w <= maxObsD {
                    let obs = footprints[oIdx]
                    if obs.z >= minBlockingR {
                        let minClear = obs.z * 0.78 + spec.halfStanceX * plan.scale * 0.45
                        let candObsDist = hypot(evXZ.x - obs.x, evXZ.y - obs.y)
                        if candObsDist < minClear {
                            let curObsDist = hypot(st.position.x - obs.x, st.position.z - obs.y)
                            if candObsDist <= curObsDist + 0.001 {
                                return nil
                            }
                        }
                    }
                    oIdx += 1
                }
            }
            // Steer cleanly around trees: segment-to-circle non-penetration guarantees probe rays and steps
            // never tunnel through trunks or branches (while still permitting an escape step strictly away
            // if an animal somehow started slightly inside clearance).
            if !query.treeFootprints.isEmpty {
                let trees = query.treeFootprints
                var tLo = 0, tHi = trees.count
                let minTreeD = candD - 72.0
                while tLo < tHi {
                    let mid = (tLo + tHi) >> 1
                    if trees[mid].courseDistance < minTreeD { tLo = mid + 1 } else { tHi = mid }
                }
                let maxTreeD = candD + 72.0
                let startXZ = SIMD2<Float>(st.position.x, st.position.z)
                let ab = evXZ - startXZ
                let abLenSq = simd_dot(ab, ab)
                var tIdx = tLo
                while tIdx < trees.count && trees[tIdx].courseDistance <= maxTreeD {
                    let tree = trees[tIdx]
                    let minClear = species.treeClearanceRadius(for: tree, scale: plan.scale)
                    if minClear > 0.01 {
                        let c = SIMD2<Float>(tree.x, tree.z)
                        let projT: Float = abLenSq > 1e-6 ? max(0.0, min(1.0, simd_dot(c - startXZ, ab) / abLenSq)) : 1.0
                        let closest = startXZ + ab * projT
                        let segDist = simd_length(c - closest)
                        if segDist < minClear {
                            let startDist = simd_length(c - startXZ)
                            let endDist = simd_length(c - evXZ)
                            let isEscapingOutward = (startDist < minClear) && (endDist > startDist + 0.001) && (projT <= 0.05)
                            if !isEscapingOutward {
                                return nil
                            }
                        }
                    }
                    tIdx += 1
                }
                if checkLongitudinal, let yaw = headingYaw {
                    if !isLongitudinalPoseClear(at: evXZ, yaw: yaw, from: startXZ, prevYaw: st.yaw, nearCourseD: candD) {
                        return nil
                    }
                }
            }
            return (ev.position, candD, candLat, ev.slope, ev.waterDepth)
        }

        // Probe an 11-ray ±112° fan PLUS the previously committed steering heading with depth-rim cushioning
        // and directional hysteresis: open dry-ground rays relaxing toward the target are unpenalized (zero stale
        // heading lock), while flips across the target or rebounds into a depth rim/obstacle are damped!
        st.steerLockTimer = max(0.0, st.steerLockTimer - dt)
        if st.steerLockTimer <= 0.0 {
            st.steerTurnSign = 0.0
        }
        let targetBaseYaw = atan2(targetDirXZ.x, -targetDirXZ.y)
        let committedOff: Float = st.hasSteerYaw
            ? atan2(sin(st.steerYaw - targetBaseYaw), cos(st.steerYaw - targetBaseYaw))
            : 0.0
        let baseProbeDist = max(2.2, min(4.2, st.speed * 0.60))
        let probeDist: Float = (species == .brachiosaurus && !query.treeFootprints.isEmpty)
            ? max(baseProbeDist, min(5.0, spec.wheelbase * plan.scale * 1.10))
            : baseProbeDist
        let angleOffsets: [Float] = [0.0, 0.32, -0.32, 0.65, -0.65, 1.05, -1.05, 1.48, -1.48, 1.95, -1.95]
        let rearEscapeOffsets: [Float] = [2.35, -2.35, 2.75, -2.75, .pi]
        let shortEscapeOffsets: [Float] = [0.0, 0.45, -0.45, 0.90, -0.90, 1.35, -1.35, 1.80, -1.80, 2.25, -2.25, 2.70, -2.70, .pi]
        let startPosXZ = SIMD2<Float>(st.position.x, st.position.z)

        func scoreCandidate(
            _ candDir: SIMD2<Float>,
            isCommitted: Bool,
            rayProbeDist: Float,
            checkLongitudinal: Bool
        ) -> Float? {
            let candYaw = atan2(candDir.x, -candDir.y)
            let signedTurn = atan2(sin(candYaw - st.yaw), cos(candYaw - st.yaw))
            var turnSweepPenalty: Float = 0.0
            let sweepMinTurn: Float = (species == .brachiosaurus) ? 0.25 : 0.90
            if (species == .brachiosaurus || species == .triceratops) && !longitudinalZones.isEmpty && abs(signedTurn) > sweepMinTurn {
                // Strongly prefer turning away from nearby trunks rather than sweeping neck/tail through a trunk,
                // without hard-blocking escape routes when completely surrounded.
                let sweepSteps = max(1, Int(ceil(abs(signedTurn) / 0.25)))
                for sIdx in 1...sweepSteps {
                    let frac = Float(sIdx) / Float(sweepSteps + 1)
                    let sweepYaw = atan2(sin(st.yaw + signedTurn * frac), cos(st.yaw + signedTurn * frac))
                    if !isLongitudinalPoseClear(at: startPosXZ, yaw: sweepYaw, from: startPosXZ, prevYaw: st.yaw, nearCourseD: dHere, trunksOnly: true) {
                        turnSweepPenalty = (species == .brachiosaurus) ? 9.0 : 6.0
                        break
                    }
                }
            }
            let targetDL = worldOffsetToDL(dx: (st.position.x - pHere.x) + candDir.x * rayProbeDist,
                                           dz: (st.position.z - pHere.z) + candDir.y * rayProbeDist)
            guard let probe = evalTerrainDL(targetDL.d, targetDL.lat, headingYaw: candYaw, checkLongitudinal: checkLongitudinal) else { return nil }
            let midDL = worldOffsetToDL(dx: (st.position.x - pHere.x) + candDir.x * (rayProbeDist * 0.5),
                                        dz: (st.position.z - pHere.z) + candDir.y * (rayProbeDist * 0.5))
            guard let midProbe = evalTerrainDL(midDL.d, midDL.lat, headingYaw: candYaw, checkLongitudinal: checkLongitudinal) else { return nil }
            let effDepth = max(probe.waterDepth, midProbe.waterDepth)
            let effSlope = max(probe.slope, midProbe.slope)
            let lookEndXZ = SIMD2<Float>(
                st.position.x + candDir.x * (rayProbeDist + 2.0),
                st.position.z + candDir.y * (rayProbeDist + 2.0)
            )
            let treeBarrier = Self.treeProximityPenalty(
                from: startPosXZ,
                to: lookEndXZ,
                trees: query.treeFootprints,
                species: species,
                scale: plan.scale,
                nearCourseD: probe.d
            )
            let candOff = atan2(sin(candYaw - targetBaseYaw), cos(candYaw - targetBaseYaw))
            let angFromTarget = abs(candOff)
            let turnFromCurrent = abs(signedTurn)
            let depthNorm = maxWaterDepth > 0.01 ? min(1.5, effDepth / maxWaterDepth) : 0.0
            let rimT = Self.smoothstep01(0.70, 1.0, depthNorm)
            let depthBarrier = rimT * rimT * 2.2
            var switchCost: Float = 0.0
            if st.hasSteerYaw && !isCommitted {
                let relaxesTowardTarget =
                    depthBarrier < 0.05 &&
                    treeBarrier < 0.05 &&
                    st.steerLockTimer <= 0.0 &&
                    candOff * committedOff >= 0.0 &&
                    abs(candOff) < abs(committedOff) - 1e-3
                if !relaxesTowardTarget {
                    let switchAng = abs(atan2(sin(candYaw - st.steerYaw), cos(candYaw - st.steerYaw)))
                    switchCost = min(1.0, switchAng / 0.40) * 0.95
                }
            }
            if st.steerLockTimer > 0.0 && st.steerTurnSign != 0.0 && (signedTurn * st.steerTurnSign) < -0.02 {
                // Strongly prefer continuing the active turn direction while a viable same-side escape exists,
                // while still allowing an opposite-side override if the same side is completely blocked.
                switchCost += 2.40
            }
            return angFromTarget * 1.35 + effSlope * 1.65 + depthNorm * waterAvoidanceWeight + depthBarrier + treeBarrier + turnSweepPenalty + turnFromCurrent * 0.25 + switchCost
        }

        var bestDir: SIMD2<Float>? = nil
        var bestScore: Float = Float.greatestFiniteMagnitude
        var usedEmergencyFallback = false
        if st.hasSteerYaw {
            let committedDir = SIMD2<Float>(sin(st.steerYaw), -cos(st.steerYaw))
            if let s = scoreCandidate(committedDir, isCommitted: true, rayProbeDist: probeDist, checkLongitudinal: true) {
                bestScore = s
                bestDir = committedDir
            }
        }
        for angOff in angleOffsets {
            let c = cos(angOff), s = sin(angOff)
            let candDir = SIMD2<Float>(targetDirXZ.x * c - targetDirXZ.y * s, targetDirXZ.x * s + targetDirXZ.y * c)
            if let score = scoreCandidate(candDir, isCommitted: false, rayProbeDist: probeDist, checkLongitudinal: true), score < bestScore {
                bestScore = score
                bestDir = candDir
            }
        }
        // If forward ±112° fan is blocked near trees (e.g., two trees forming a V-wedge), probe rearward escape rays
        if bestDir == nil && !query.treeFootprints.isEmpty {
            let trees = query.treeFootprints
            var tLo = 0, tHi = trees.count
            let minTreeD = dHere - 72.0, maxTreeD = dHere + 72.0
            while tLo < tHi {
                let mid = (tLo + tHi) >> 1
                if trees[mid].courseDistance < minTreeD { tLo = mid + 1 } else { tHi = mid }
            }
            var hasNearbyTree = false
            var tIdx = tLo
            let nearbyTreeSq: Float = (species == .brachiosaurus) ? 625.0 : 324.0
            while tIdx < trees.count && trees[tIdx].courseDistance <= maxTreeD {
                let dx = trees[tIdx].x - startPosXZ.x
                let dz = trees[tIdx].z - startPosXZ.y
                if dx * dx + dz * dz < nearbyTreeSq {
                    hasNearbyTree = true
                    break
                }
                tIdx += 1
            }
            if hasNearbyTree {
                for angOff in rearEscapeOffsets {
                    let c = cos(angOff), s = sin(angOff)
                    let candDir = SIMD2<Float>(targetDirXZ.x * c - targetDirXZ.y * s, targetDirXZ.x * s + targetDirXZ.y * c)
                    if let score = scoreCandidate(candDir, isCommitted: false, rayProbeDist: probeDist, checkLongitudinal: true), score < bestScore {
                        bestScore = score
                        bestDir = candDir
                    }
                }
                // Short-probe full-360° fallback preserving longitudinal trunk clearance first, then center-only un-wedge if completely pocketed
                if bestDir == nil {
                    let shortProbeDist = max(1.5, probeDist * 0.52)
                    for angOff in shortEscapeOffsets {
                        let c = cos(angOff), s = sin(angOff)
                        let candDir = SIMD2<Float>(targetDirXZ.x * c - targetDirXZ.y * s, targetDirXZ.x * s + targetDirXZ.y * c)
                        if let score = scoreCandidate(candDir, isCommitted: false, rayProbeDist: shortProbeDist, checkLongitudinal: true), score < bestScore {
                            bestScore = score
                            bestDir = candDir
                        }
                    }
                    if bestDir == nil {
                        usedEmergencyFallback = true
                        for angOff in shortEscapeOffsets {
                            let c = cos(angOff), s = sin(angOff)
                            let candDir = SIMD2<Float>(targetDirXZ.x * c - targetDirXZ.y * s, targetDirXZ.x * s + targetDirXZ.y * c)
                            if let score = scoreCandidate(candDir, isCommitted: false, rayProbeDist: shortProbeDist, checkLongitudinal: false), score < bestScore {
                                bestScore = score
                                bestDir = candDir
                            }
                        }
                    }
                }
            }
        }
        guard let chosenDir = bestDir else { return false }

        // Smoothly steer heading toward chosenDir with inertial yaw-rate damping (eliminates bang-bang twitching!)
        let targetYaw = atan2(chosenDir.x, -chosenDir.y)
        let rawDelta = atan2(sin(targetYaw - st.yaw), cos(targetYaw - st.yaw))
        let turnSign: Float = abs(rawDelta) > 0.05 ? (rawDelta > 0.0 ? 1.0 : -1.0) : 0.0
        if st.hasSteerYaw {
            let steerShift = abs(atan2(sin(targetYaw - st.steerYaw), cos(targetYaw - st.steerYaw)))
            if turnSign != 0.0 && (steerShift > 0.14 || (st.steerTurnSign != 0.0 && turnSign != st.steerTurnSign)) {
                st.steerLockTimer = 0.70
                st.steerTurnSign = turnSign
            }
        } else if abs(rawDelta) > 0.14 {
            st.steerLockTimer = 0.70
            st.steerTurnSign = rawDelta > 0.0 ? 1.0 : -1.0
        }
        st.steerYaw = targetYaw
        st.hasSteerYaw = true
        // Critically damped (zeta ~ 1.025) yaw-rate controller scaled to species agility:
        // brisk escape turns for nimble deer/ibex, heavy smooth inertia for dinosaurs, zero overshoot settling.
        let yawKp = max(2.4, maxTurnRate * 2.2)
        let desiredYawRate = max(-maxTurnRate, min(maxTurnRate, rawDelta * yawKp))
        let yawDamp = 1.0 - exp(-dt * (yawKp * 4.2))
        st.yawRate += (desiredYawRate - st.yawRate) * yawDamp
        let maxDelta = maxTurnRate * dt
        let appliedDelta = max(-maxDelta, min(maxDelta, st.yawRate * dt))
        let candYaw = atan2(sin(st.yaw + appliedDelta), cos(st.yaw + appliedDelta))

        let liveFwd = SIMD2<Float>(sin(candYaw), -cos(candYaw))
        let stepDist = st.speed * dt
        let liveDL = worldOffsetToDL(dx: (st.position.x - pHere.x) + liveFwd.x * stepDist,
                                     dz: (st.position.z - pHere.z) + liveFwd.y * stepDist)
        let candTurnRate = appliedDelta / dt
        let candTargetTurnBias = max(-1.0, min(1.0, candTurnRate / max(0.25, maxTurnRate * 0.75)))
        let candTurnBias = st.turnBias + (candTargetTurnBias - st.turnBias) * (1.0 - exp(-dt * 6.0))
        let effTurnBend = abs(candTurnBias) >= abs(st.turnBias) ? candTurnBias : st.turnBias

        let emergencyPadScale: Float = (species == .brachiosaurus) ? 0.72 : 0.22
        let checkStepTailBend = usedEmergencyFallback || species == .brachiosaurus || species == .triceratops
        let stepPadScale: Float = usedEmergencyFallback ? emergencyPadScale : 1.0
        let nextGround: (pos: SIMD3<Float>, d: Float, lat: Float, slope: Float, waterDepth: Float)
        if let g = evalTerrainDL(liveDL.d, liveDL.lat, headingYaw: candYaw, checkLongitudinal: !usedEmergencyFallback),
           isLongitudinalPoseClear(at: SIMD2<Float>(g.pos.x, g.pos.z), yaw: candYaw, from: startPosXZ, prevYaw: st.yaw, nearCourseD: g.d, trunksOnly: usedEmergencyFallback, trunkPaddingScale: stepPadScale, turnBend: effTurnBend, checkHeadBend: true, checkTailBend: checkStepTailBend) {
            nextGround = g
        } else if abs(rawDelta) <= 0.35 {
            // Almost aligned with `chosenDir` (<= 20°): step along verified `chosenDir` along the contour boundary
            let altDL = worldOffsetToDL(dx: (st.position.x - pHere.x) + chosenDir.x * stepDist,
                                        dz: (st.position.z - pHere.z) + chosenDir.y * stepDist)
            guard let gAlt = evalTerrainDL(altDL.d, altDL.lat, headingYaw: candYaw, checkLongitudinal: !usedEmergencyFallback),
                  isLongitudinalPoseClear(at: SIMD2<Float>(gAlt.pos.x, gAlt.pos.z), yaw: candYaw, from: startPosXZ, prevYaw: st.yaw, nearCourseD: gAlt.d, trunksOnly: usedEmergencyFallback, trunkPaddingScale: stepPadScale, turnBend: effTurnBend, checkHeadBend: true, checkTailBend: checkStepTailBend) else {
                return false
            }
            nextGround = gAlt
        } else {
            // Obstacle lies ahead along `liveFwd` while still turning toward `chosenDir`: pivot cleanly in place
            // instead of crab-walking sideways/backwards along `chosenDir` — preserving full longitudinal clearance
            // (woody conifer boughs, frill tips, brow horns, relaxed tail envelope, and curved head/tail turn bend) on
            // normal & rearward pivots while allowing tight trunk-safe un-wedging only during emergency escapes.
            let pivotPadScale: Float = usedEmergencyFallback
                ? ((species == .brachiosaurus) ? 0.35 : 0.22)
                : 1.0
            if !isLongitudinalPoseClear(at: startPosXZ, yaw: candYaw, from: startPosXZ, prevYaw: st.yaw, nearCourseD: dHere, trunksOnly: usedEmergencyFallback, trunkPaddingScale: pivotPadScale, turnBend: effTurnBend, checkHeadBend: true) {
                return false
            }
            st.yaw = candYaw
            let p0 = st.pitch
            let c0 = st.crossSlope
            let maxCross = min(0.45, spec.maxPitch * 1.35)
            st.pitch = max(-spec.maxPitch, min(spec.maxPitch, p0 * cos(appliedDelta) + c0 * sin(appliedDelta)))
            st.crossSlope = max(-maxCross, min(maxCross, -p0 * sin(appliedDelta) + c0 * cos(appliedDelta)))
            st.speed += (min(st.speed, spec.cruiseSpeed * 0.45) - st.speed) * (1.0 - exp(-dt * 5.0))
            st.turnBias = candTurnBias
            advanceStridePhase(state: &st, distStep: 0.0, absYawDelta: abs(appliedDelta), spec: spec, plan: plan)
            return true
        }

        // Guard against stepping into a folded inner-bend region where the local (d, lat) Jacobian would degenerate
        let nextDStepRef: Float = (nextGround.d + 2.0 <= totalCourseDist - 12.0) ? 2.0 : -2.0
        let nextPlusD = query.evaluate(course.sample(atDistance: Double(nextGround.d + nextDStepRef)), st.side, nextGround.lat).position
        if hypot(nextPlusD.x - nextGround.pos.x, nextPlusD.z - nextGround.pos.z) <= 0.35 {
            return false
        }

        let groundedY = nextGround.pos.y - spec.footSink
        let nextPos = SIMD3<Float>(nextGround.pos.x, groundedY, nextGround.pos.z)

        // Hard physical continuity invariant: never allow a single frame to teleport or crab-walk an animal!
        let actualDX = nextPos.x - st.position.x
        let actualDZ = nextPos.z - st.position.z
        let actualStep = hypot(actualDX, actualDZ)
        let maxPhysicalStep = max(0.25, stepDist * 2.1 + 0.12)
        guard actualStep <= maxPhysicalStep && abs(nextPos.y - st.position.y) <= max(0.35, actualStep * 1.45 + 0.12) else {
            return false
        }
        if actualStep > 0.02 {
            let travelYaw = atan2(actualDX, -actualDZ)
            let headingDiff = abs(atan2(sin(travelYaw - candYaw), cos(travelYaw - candYaw)))
            if headingDiff > 0.42 {
                // Local Jacobian nonlinearity pushed a slow step sideways: pivot smoothly in place if trunk-clear
                // (returning `false` if the pivot itself is blocked so callers increment `blockedTimer`).
                if abs(appliedDelta) > 1e-4,
                   isLongitudinalPoseClear(at: startPosXZ, yaw: candYaw, from: startPosXZ, prevYaw: st.yaw, nearCourseD: dHere, trunksOnly: usedEmergencyFallback, trunkPaddingScale: stepPadScale, turnBend: effTurnBend, checkHeadBend: true) {
                    st.yaw = candYaw
                    let p0 = st.pitch
                    let c0 = st.crossSlope
                    let maxCross = min(0.45, spec.maxPitch * 1.35)
                    st.pitch = max(-spec.maxPitch, min(spec.maxPitch, p0 * cos(appliedDelta) + c0 * sin(appliedDelta)))
                    st.crossSlope = max(-maxCross, min(maxCross, -p0 * sin(appliedDelta) + c0 * cos(appliedDelta)))
                    st.speed += (min(st.speed, spec.cruiseSpeed * 0.45) - st.speed) * (1.0 - exp(-dt * 5.0))
                    st.turnBias = candTurnBias
                    advanceStridePhase(state: &st, distStep: 0.0, absYawDelta: abs(appliedDelta), spec: spec, plan: plan)
                    return true
                }
                return false
            }
        }

        st.yaw = candYaw

        // Compute exact live terrain pitch & cross-slope at nextGround from local 2D terrain gradient
        let nextS = course.sample(atDistance: Double(nextGround.d))
        let nextPlusLat = query.evaluate(nextS, st.side, min(fleeMaxLat, nextGround.lat + 1.6)).position
        let uG = SIMD2<Float>(nextPlusD.x - nextGround.pos.x, nextPlusD.z - nextGround.pos.z)
        let vG = SIMD2<Float>(nextPlusLat.x - nextGround.pos.x, nextPlusLat.z - nextGround.pos.z)
        let detG = uG.x * vG.y - uG.y * vG.x
        let maxCross = min(0.45, spec.maxPitch * 1.35)
        let pitchTarget: Float
        let crossTarget: Float
        if abs(detG) > 0.15 {
            let duY = nextPlusD.y - nextGround.pos.y
            let dvY = nextPlusLat.y - nextGround.pos.y
            let gx = (duY * vG.y - dvY * uG.y) / detG
            let gz = (uG.x * dvY - vG.x * duY) / detG
            let liveRight = SIMD2<Float>(cos(st.yaw), sin(st.yaw))
            pitchTarget = max(-spec.maxPitch, min(spec.maxPitch, atan(gx * liveFwd.x + gz * liveFwd.y)))
            crossTarget = max(-maxCross, min(maxCross, atan(gx * liveRight.x + gz * liveRight.y)))
        } else {
            pitchTarget = max(-spec.maxPitch, min(spec.maxPitch, atan2(groundedY - st.position.y, max(0.05, stepDist))))
            crossTarget = st.crossSlope
        }

        st.position = nextPos
        st.courseDistance = nextGround.d
        st.lateralDist = nextGround.lat
        st.waterDepth = nextGround.waterDepth
        st.waterSurfaceY = nextGround.waterDepth > 0.01 ? (nextGround.pos.y + nextGround.waterDepth) : 0.0
        let pitchDamp = 1.0 - exp(-dt * 5.0)
        st.pitch += (pitchTarget - st.pitch) * pitchDamp
        st.crossSlope += (crossTarget - st.crossSlope) * pitchDamp

        let yawRate = appliedDelta / dt
        let targetTurnBias = max(-1.0, min(1.0, yawRate / max(0.25, maxTurnRate * 0.75)))
        let turnDamp = 1.0 - exp(-dt * 6.0)
        st.turnBias += (targetTurnBias - st.turnBias) * turnDamp

        advanceStridePhase(state: &st, distStep: actualStep, absYawDelta: abs(appliedDelta), spec: spec, plan: plan)
        return true
    }

    private static func advanceStridePhase(
        state st: inout AnimalState,
        distStep: Float,
        absYawDelta: Float,
        spec: WildlifeGroundWalkSpec,
        plan: GroundWalkPlan
    ) {
        let liveDuty = spec.duty + (spec.runDuty - spec.duty) * st.runBlend
        let liveSwingAmp = spec.swingAmp * (1.0 + spec.runStrideBoost * st.runBlend)
        let turnStep = absYawDelta * plan.turnFootRadius * 0.75
        let effectiveDist = Double(distStep + turnStep)
        let radPerMeter = (Double.pi * Double(liveDuty)) / max(0.05, Double(liveSwingAmp * plan.scale))
        st.stridePhase = (st.stridePhase + effectiveDist * radPerMeter).truncatingRemainder(dividingBy: 2.0 * Double.pi)
        if st.stridePhase < 0 { st.stridePhase += 2.0 * Double.pi }
    }

    private static func makeInstance(state st: AnimalState, plan: GroundWalkPlan) -> WildlifeInstance {
        var inst = WildlifeInstance(
            position: st.position,
            scale: plan.scale,
            yaw: st.yaw,
            orbitOrWalk: st.pitch,
            phase: Float(st.stridePhase),
            courseDistance: st.courseDistance,
            densityThreshold: plan.densityThreshold,
            hueShift: plan.hueShift,
            animSpeed: st.turnBias,
            isPrehistoric: false,
            poseParams: SIMD4<Float>(st.lookYaw, st.alertLevel, st.runBlend, st.headPitch)
        )
        inst.behaviorParams.w = st.gaitBlend
        return inst
    }

    private static func smoothstep01(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - edge0) / max(1e-5, edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    private static func lerpAngle(_ a: Float, _ b: Float, _ t: Float) -> Float {
        let diff = atan2(sin(b - a), cos(b - a))
        return a + diff * t
    }
}

// MARK: - File-Private Helpers

private func hash21(_ x: Float, _ y: Float) -> Float {
    let s = sin(x * 127.1 + y * 311.7) * 43758.5453123
    return s - floor(s)
}

private func vanDerCorput(_ n: Int) -> Float {
    var x = n
    var result: Float = 0.0
    var base: Float = 0.5
    while x > 0 {
        if (x & 1) != 0 { result += base }
        x >>= 1
        base *= 0.5
    }
    return result
}
