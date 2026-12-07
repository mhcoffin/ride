import Foundation
import simd

/// Grouping categories for wildlife & future whimsical encounters in Settings.
public enum WildlifeCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case mammals
    case birds
    case prehistoric

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mammals: return "Animals"
        case .birds: return "Birds"
        case .prehistoric: return "Prehistoric"
        }
    }

    public var iconName: String {
        switch self {
        case .mammals: return "pawprint.fill"
        case .birds: return "bird.fill"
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
        }
    }

    public var category: WildlifeCategory {
        switch self {
        case .stag, .ibex, .bear: return .mammals
        case .eagle, .roostedBird, .walkingBird: return .birds
        case .brachiosaurus, .triceratops, .pterodactyl: return .prehistoric
        }
    }

    public var defaultDensity: Double { 0.60 }

    public var isPrehistoric: Bool {
        category == .prehistoric
    }

    public var isFlying: Bool {
        self == .eagle || self == .pterodactyl
    }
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

/// 48-byte GPU per-instance payload shared with `wildlifeVertex` / `shadowWildlifeVertex`.
public struct WildlifeInstance {
    public var positionAndScale: SIMD4<Float> // xyz = world anchor pos, w = uniform scale
    public var motionParams: SIMD4<Float>     // x = baseYaw, y = orbitRadiusOrWalkAmp, z = phase, w = courseDistance
    public var behaviorParams: SIMD4<Float>   // x = densityThreshold (0.01..1.0), y = hueShift (-1..1), z = animSpeed, w = isPrehistoric (0/1)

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
        isPrehistoric: Bool
    ) {
        self.positionAndScale = SIMD4<Float>(position.x, position.y, position.z, scale)
        self.motionParams = SIMD4<Float>(yaw, orbitOrWalk, phase, courseDistance)
        self.behaviorParams = SIMD4<Float>(densityThreshold, hueShift, animSpeed, isPrehistoric ? 1.0 : 0.0)
    }
}

/// Reusable high-detail smooth-shaded archetype meshes built once at renderer startup.
public struct WildlifeArchetypeMeshes {
    public let meshes: [WildlifeSpecies: [RideVertex]]
}

/// Per-course distance-sorted wildlife instance buckets for instant GPU density filtering.
public struct WildlifeCourseData {
    public let instances: [WildlifeSpecies: [WildlifeInstance]]

    public var totalCount: Int {
        instances.values.reduce(0) { $0 + $1.count }
    }
}

/// Evaluates terrain height & suitability at a point off-road for terrain-agnostic wildlife placement.
public struct WildlifeTerrainQuery {
    public let evaluate: (_ sample: CourseSample, _ side: Float, _ lat: Float) -> (position: SIMD3<Float>, relH: Float, isWetOrWater: Bool, slope: Float)
    public let bridgeCrossings: [AlpineBridgeCrossing]
    public let tarns: [AlpineTarn]
    public let hasRoadsidePosts: Bool
}

public enum WildlifeSystem {
    private static let matWildlife = RideMaterialID.wildlife.rawValue

    // Surface finish hints in `extra.y`
    private static let finFur: Float     = 0.0
    private static let finReptile: Float = 0.35
    private static let finFeather: Float = 0.70
    private static let finHorn: Float    = 1.00

    // Animation mode hints in `extra.w`
    private static let animQuadruped: Float  = 0.0
    private static let animFlyer: Float      = 1.0
    private static let animRoosted: Float    = 2.0
    private static let animWalkBird: Float   = 3.0
    private static let animSauropod: Float   = 4.0

    // MARK: - Build All 9 Anatomically Sculpted Archetype Meshes (Once at Startup)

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
        return WildlifeArchetypeMeshes(meshes: map)
    }

    // MARK: - Terrain-Aware Wildlife & Prehistoric Encounter Placement

    public static func populate(course: Course, query: WildlifeTerrainQuery) -> WildlifeCourseData {
        let totalDist = course.totalDistance
        guard totalDist > 30 else { return WildlifeCourseData(instances: [:]) }

        var buckets: [WildlifeSpecies: [WildlifeInstance]] = [:]
        for sp in WildlifeSpecies.allCases { buckets[sp] = [] }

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

        // Helper: find the flattest contour-aligned oval stroll around (d, side, lat) that stays dry, gentle & clear of the road.
        // Probes multiple contour angles & stepped walk radii, samples 8 perimeter points around each candidate ellipse,
        // rejects curve-distorted road-frame footprints, and bounds the elevation span across all 9 samples (center + 8 perimeter).
        func verifyContourWalk(
            dCenter: Double,
            side: Float,
            lat: Float,
            anchorY: Float,
            desiredAmp: Float,
            maxSlope: Float,
            maxVertSpan: Float,
            minRoadLat: Float
        ) -> (walkAmp: Float, contourYaw: Float?, minOvalY: Float) {
            guard desiredAmp > 0.15 else { return (0.0, nil, anchorY) }
            let ampCandidates: [Float] = [desiredAmp, desiredAmp * 0.68, desiredAmp * 0.45, 2.4]
            let angleCandidates: [Float] = [0.0, 0.32, -0.32, 0.65, -0.65, 1.00, -1.00, 1.35, -1.35]

            for amp in ampCandidates where amp >= 1.15 && amp <= desiredAmp + 0.01 {
                let halfWid = amp * 0.28
                var bestYaw: Float? = nil
                var bestSpan: Float = .greatestFiniteMagnitude
                var bestMinY: Float = anchorY

                for theta in angleCandidates {
                    let cosT = cos(theta)
                    let sinT = sin(theta)
                    var valid = true
                    var minY = anchorY
                    var maxY = anchorY
                    var posMajorPos = SIMD3<Float>.zero
                    var negMajorPos = SIMD3<Float>.zero
                    var posMinorPos = SIMD3<Float>.zero
                    var negMinorPos = SIMD3<Float>.zero

                    // Sample 8 evenly spaced points around the ellipse perimeter (ang = 0, pi/4, ..., 7pi/4)
                    for k in 0..<8 {
                        let a = Float(k) * (.pi * 0.25)
                        let u = cos(a) * amp       // along major axis
                        let v = sin(a) * halfWid   // along minor axis
                        let dd = Double(cosT * u - sinT * v)
                        let dl = sinT * u + cosT * v
                        let sampleLat = lat + dl
                        let sampleD = dCenter + dd
                        if sampleLat < minRoadLat || sampleD < 12.0 || sampleD > totalDist - 12.0 {
                            valid = false
                            break
                        }
                        let r = query.evaluate(course.sample(atDistance: sampleD), side, sampleLat)
                        if r.isWetOrWater || r.slope > maxSlope {
                            valid = false
                            break
                        }
                        minY = min(minY, r.position.y)
                        maxY = max(maxY, r.position.y)
                        if k == 0 { posMajorPos = r.position }
                        else if k == 2 { posMinorPos = r.position }
                        else if k == 4 { negMajorPos = r.position }
                        else if k == 6 { negMinorPos = r.position }
                    }
                    guard valid else { continue }

                    let spanY = maxY - minY
                    guard spanY <= maxVertSpan, spanY < bestSpan else { continue }

                    // Reject tight inner/outer curves where road-frame (dd, dl) distorts world-space loop dimensions by >15%
                    let majorDelta = posMajorPos - negMajorPos
                    let majorLen = hypot(majorDelta.x, majorDelta.z)
                    let minorDelta = posMinorPos - negMinorPos
                    let minorLen = hypot(minorDelta.x, minorDelta.z)
                    guard majorLen >= amp * 1.70 && majorLen <= amp * 2.30,
                          minorLen >= halfWid * 1.50 && minorLen <= halfWid * 2.50 else { continue }

                    // Animal meshes face -Z at yaw = 0, so rotP(0,0,-1) = (sin(yaw), 0, -cos(yaw));
                    // yaw = atan2(dx, -dz) points the nose exactly along -major -> +major.
                    bestSpan = spanY
                    bestMinY = minY
                    bestYaw = atan2(majorDelta.x, -majorDelta.z)
                }

                if let yaw = bestYaw {
                    return (amp, yaw, bestMinY)
                }
            }
            return (0.0, nil, anchorY)
        }

        // 3. Iconic Brachiosaurus Encounters Beside Alpine Tarns (Scenic Glacial Lake Browsers & Walkers!)
        for (idx, tarn) in query.tarns.enumerated() {
            let d = max(25.0, min(Float(totalDist - 25.0), tarn.courseDist + 14.0))
            let s = course.sample(atDistance: Double(d))
            // Stand or slowly stroll along the scenic far shore or meadow edge beside the glacial lake
            let shoreLat: Float = 26.0 + tarn.radiusAcross * 1.15
            let res = query.evaluate(s, tarn.side, shoreLat)
            if !res.isWetOrWater && res.slope < 0.38 {
                let roadYaw = atan2(s.tangent.x, -s.tangent.z)
                let desiredWalk: Float = 5.8 + hash21(Float(idx) * 4.1, 11.3) * 3.4
                let walkCheck = verifyContourWalk(
                    dCenter: Double(d),
                    side: tarn.side,
                    lat: shoreLat,
                    anchorY: res.position.y,
                    desiredAmp: desiredWalk,
                    maxSlope: 0.38,
                    maxVertSpan: 0.62,
                    minRoadLat: 16.0
                )
                let finalYaw = walkCheck.contourYaw ?? (roadYaw + (tarn.side > 0 ? -.pi * 0.55 : .pi * 0.55))
                let groundedY = walkCheck.walkAmp > 0 ? (walkCheck.minOvalY - 0.12) : (res.position.y - 0.18)
                buckets[.brachiosaurus]?.append(WildlifeInstance(
                    position: SIMD3<Float>(res.position.x, groundedY, res.position.z),
                    scale: 1.05 + hash21(Float(idx) * 2.9, 4.1) * 0.25,
                    yaw: finalYaw,
                    orbitOrWalk: walkCheck.walkAmp,
                    phase: Float(idx) * 2.1,
                    courseDistance: d,
                    densityThreshold: nextThreshold(for: .brachiosaurus, seed: Float(idx) * 9.3, priorityBoost: 0.22),
                    hueShift: (hash21(Float(idx), 6.7) - 0.5) * 1.2,
                    animSpeed: 0.66 + hash21(Float(idx) * 3.3, 8.1) * 0.20,
                    isPrehistoric: true
                ))
            }
        }

        // 4. Scenic Ground Wildlife & Dinosaurs Along the Entire Course (Every ~52m, density-gated!)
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
                let walkAmp: Float
                let maxSlope: Float
                if hKind < 0.24 {
                    species = .stag
                    lat = 10.0 + hLat * 24.0
                    scale = 1.02 + hHue * 0.24
                    walkAmp = hYaw > 0.42 ? (3.2 + hHue * 2.2) : 0.0
                    maxSlope = 0.34
                } else if hKind < 0.40 {
                    species = .ibex
                    lat = 14.0 + hLat * 28.0
                    scale = 0.96 + hHue * 0.22
                    walkAmp = 0.0
                    maxSlope = 0.56
                } else if hKind < 0.54 {
                    species = .walkingBird
                    lat = 6.8 + hLat * 7.5
                    scale = 1.05 + hHue * 0.25
                    walkAmp = 1.8 + hHue * 1.0
                    maxSlope = 0.28
                } else if hKind < 0.66 {
                    species = .bear
                    lat = 13.0 + hLat * 24.0
                    scale = 1.05 + hHue * 0.24
                    walkAmp = 3.6 + hHue * 2.2
                    maxSlope = 0.34
                } else if hKind < 0.84 {
                    species = .triceratops
                    lat = 16.0 + hLat * 28.0
                    scale = 0.95 + hHue * 0.32
                    walkAmp = hYaw > 0.32 ? (4.2 + hHue * 2.6) : 0.0
                    maxSlope = 0.30
                } else {
                    species = .brachiosaurus
                    lat = 24.0 + hLat * 34.0
                    scale = 0.95 + hHue * 0.35
                    // Let terrain contour verification decide which Brachiosaurus take majestic strolls vs browse in place!
                    walkAmp = 5.8 + hHue * 3.2
                    maxSlope = 0.38
                }

                // Try chosen side, fall back to opposite side if water/cliff
                var chosenRes = query.evaluate(s, side, lat)
                var chosenSide = side
                if chosenRes.isWetOrWater || chosenRes.slope > maxSlope || chosenRes.relH > 26.0 {
                    let alt = query.evaluate(s, -side, lat)
                    if !alt.isWetOrWater && alt.slope <= maxSlope && alt.relH <= 26.0 {
                        chosenRes = alt
                        chosenSide = -side
                    }
                }

                if !chosenRes.isWetOrWater && chosenRes.slope <= maxSlope && chosenRes.relH <= 26.0 {
                    let roadYaw = atan2(s.tangent.x, -s.tangent.z)
                    let minClearLat: Float = (species == .brachiosaurus) ? 16.0 : ((species == .triceratops) ? 11.0 : 6.6)
                    let maxWalkSpan: Float = (species == .brachiosaurus) ? 0.62 : ((species == .triceratops) ? 0.34 : ((species == .walkingBird) ? 0.10 : 0.24))
                    let walkCheck = verifyContourWalk(
                        dCenter: d,
                        side: chosenSide,
                        lat: lat,
                        anchorY: chosenRes.position.y,
                        desiredAmp: walkAmp,
                        maxSlope: maxSlope,
                        maxVertSpan: maxWalkSpan,
                        minRoadLat: minClearLat
                    )
                    let baseYaw = walkCheck.contourYaw ?? (roadYaw + (hYaw - 0.5) * .pi * 1.4)
                    let staticSinkY: Float = (species == .walkingBird) ? -0.04 : ((species == .brachiosaurus) ? -0.18 : -0.12)
                    let walkSinkY: Float = (species == .walkingBird) ? -0.03 : ((species == .brachiosaurus) ? -0.12 : -0.07)
                    let groundedY = walkCheck.walkAmp > 0 ? (walkCheck.minOvalY + walkSinkY) : (chosenRes.position.y + staticSinkY)
                    let animSpd: Float = (species == .brachiosaurus) ? (0.66 + hLat * 0.22) : (0.85 + hLat * 0.35)
                    let thresh = nextThreshold(for: species, seed: seed * 3.1, priorityBoost: (species == .stag || species == .triceratops || species == .brachiosaurus) ? 0.08 : 0.0)
                    let leaderPos = SIMD3<Float>(chosenRes.position.x, groundedY, chosenRes.position.z)
                    buckets[species]?.append(WildlifeInstance(
                        position: leaderPos,
                        scale: scale,
                        yaw: baseYaw,
                        orbitOrWalk: walkCheck.walkAmp,
                        phase: seed * 2.17,
                        courseDistance: df,
                        densityThreshold: thresh,
                        hueShift: (hHue - 0.5) * 1.6,
                        animSpeed: animSpd,
                        isPrehistoric: species.isPrehistoric
                    ))

                    // Occasionally spawn a companion: if the leader walks, trail single-file on the exact same verified loop at a phase offset
                    // (same center, yaw & speed so companions never walk through each other!); if stationary, stand nearby.
                    if (species == .stag || species == .walkingBird || species == .ibex) && hYaw > 0.62 {
                        if walkCheck.walkAmp > 0.15 {
                            buckets[species]?.append(WildlifeInstance(
                                position: leaderPos,
                                scale: scale * 0.86,
                                yaw: baseYaw,
                                orbitOrWalk: walkCheck.walkAmp,
                                phase: seed * 2.17 + 2.6,
                                courseDistance: df,
                                densityThreshold: min(0.98, thresh + 0.18),
                                hueShift: (hHue - 0.3) * 1.4,
                                animSpeed: animSpd,
                                isPrehistoric: false
                            ))
                        } else {
                            let compLat = lat + (species == .walkingBird ? 1.8 : 4.6)
                            let compD = min(totalDist - 15.0, d + 4.5)
                            let compS = course.sample(atDistance: compD)
                            let compRes = query.evaluate(compS, chosenSide, compLat)
                            if !compRes.isWetOrWater && compRes.slope <= maxSlope {
                                buckets[species]?.append(WildlifeInstance(
                                    position: SIMD3<Float>(compRes.position.x, compRes.position.y + staticSinkY, compRes.position.z),
                                    scale: scale * 0.86,
                                    yaw: baseYaw + 0.65,
                                    orbitOrWalk: 0.0,
                                    phase: seed * 2.17 + 1.8,
                                    courseDistance: Float(compD),
                                    densityThreshold: min(0.98, thresh + 0.18),
                                    hueShift: (hHue - 0.3) * 1.4,
                                    animSpeed: 0.90 + hSide * 0.25,
                                    isPrehistoric: false
                                ))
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

        // Ensure every species bucket is strictly sorted by courseDistance for binary-search windowing!
        for sp in WildlifeSpecies.allCases {
            buckets[sp]?.sort { $0.motionParams.w < $1.motionParams.w }
        }
        return WildlifeCourseData(instances: buckets)
    }

    // MARK: - 1. Red Deer Stag (Chestnut Coat, Graceful Neck, Branching Crown Antlers)

    private static func buildRedDeerStagMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let coatDark  = SIMD4<Float>(0.36, 0.22, 0.12, 1.0)
        let coatWarm  = SIMD4<Float>(0.50, 0.33, 0.19, 1.0)
        let rumpCream = SIMD4<Float>(0.80, 0.74, 0.62, 1.0)
        let hoofCol   = SIMD4<Float>(0.13, 0.12, 0.11, 1.0)
        let antlerCol = SIMD4<Float>(0.76, 0.70, 0.58, 1.0)
        let noseCol   = SIMD4<Float>(0.14, 0.12, 0.12, 1.0)

        // Athletic sculpted torso (tail -> rump -> loin -> deep ribcage -> chest)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.18,  0.76), 0.14, 0.14, rumpCream, finFur, 0.85, 0, 0),
                (SIMD3<Float>(0, 1.24,  0.54), 0.24, 0.24, coatWarm,  finFur, 0.95, 0, 0),
                (SIMD3<Float>(0, 1.20,  0.14), 0.22, 0.24, coatWarm,  finFur, 0.92, 0, 0),
                (SIMD3<Float>(0, 1.23, -0.34), 0.25, 0.30, coatDark,  finFur, 0.96, 0, 0),
                (SIMD3<Float>(0, 1.30, -0.64), 0.22, 0.27, coatDark,  finFur, 0.95, 0, 0),
                (SIMD3<Float>(0, 1.32, -0.78), 0.13, 0.17, coatDark,  finFur, 0.85, 0, 0)
            ],
            sides: 12, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )

        // Graceful arched neck -> head -> muzzle (channel 2.0, weight 0..1)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.32, -0.56), 0.14, 0.17, coatDark, finFur, 0.90, 2, 0.05),
                (SIMD3<Float>(0, 1.56, -0.76), 0.11, 0.14, coatDark, finFur, 0.95, 2, 0.42),
                (SIMD3<Float>(0, 1.82, -0.92), 0.09, 0.11, coatWarm, finFur, 1.00, 2, 0.78),
                (SIMD3<Float>(0, 1.94, -1.04), 0.095, 0.105, coatWarm, finFur, 1.02, 2, 0.92),
                (SIMD3<Float>(0, 1.88, -1.24), 0.055, 0.062, coatWarm, finFur, 1.00, 2, 1.00),
                (SIMD3<Float>(0, 1.86, -1.32), 0.036, 0.040, noseCol,  finHorn, 0.95, 2, 1.00)
            ],
            sides: 10, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
        )

        // Alert ears + eyes + branching multi-tined stag antlers (channel 2.0, weight 0.96)
        addEyePair(
            xOffset: 0.088, y: 1.94, z: -1.07, radius: 0.022,
            chan: 2, w: 0.93, animMode: animQuadruped, into: &out
        )
        for side: Float in [-1, 1] {
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.07, 1.97, -0.97),
                to:   SIMD3<Float>(side * 0.18, 2.11, -0.94),
                r0: 0.028, r1: 0.010, sides: 6, color: coatWarm, finish: finFur, chan: 2, w0: 0.94, w1: 0.98, animMode: animQuadruped, into: &out
            )
            // Main antler beam sweeping up & back
            let a0 = SIMD3<Float>(side * 0.05, 2.01, -0.98)
            let a1 = SIMD3<Float>(side * 0.22, 2.24, -0.96)
            let a2 = SIMD3<Float>(side * 0.36, 2.48, -0.84)
            let a3 = SIMD3<Float>(side * 0.42, 2.66, -0.78)
            addSimpleLimb(from: a0, to: a1, r0: 0.022, r1: 0.017, sides: 6, color: antlerCol, finish: finHorn, chan: 2, w0: 0.95, w1: 0.98, animMode: animQuadruped, into: &out)
            addSimpleLimb(from: a1, to: a2, r0: 0.017, r1: 0.013, sides: 6, color: antlerCol, finish: finHorn, chan: 2, w0: 0.98, w1: 1.00, animMode: animQuadruped, into: &out)
            addSimpleLimb(from: a2, to: a3, r0: 0.012, r1: 0.006, sides: 5, color: antlerCol, finish: finHorn, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out)
            // Brow tine + bez tine + crown fork
            addSimpleLimb(from: a1, to: a1 + SIMD3<Float>(side * 0.06, 0.14, -0.18), r0: 0.012, r1: 0.005, sides: 5, color: antlerCol, finish: finHorn, chan: 2, w0: 0.98, w1: 1.00, animMode: animQuadruped, into: &out)
            addSimpleLimb(from: a2, to: a2 + SIMD3<Float>(side * 0.14, 0.18, -0.12), r0: 0.011, r1: 0.005, sides: 5, color: antlerCol, finish: finHorn, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out)
            addSimpleLimb(from: a2, to: a2 + SIMD3<Float>(side * -0.06, 0.22, 0.08), r0: 0.010, r1: 0.005, sides: 5, color: antlerCol, finish: finHorn, chan: 2, w0: 1.00, w1: 1.00, animMode: animQuadruped, into: &out)
        }

        // Four slender articulated deer legs + hooves
        for side: Float in [-1, 1] {
            // Front leg
            let fChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.16, 1.15, -0.44), 0.085, 0.095, coatDark, finFur, 0.85, fChan, 0.0),
                    (SIMD3<Float>(side * 0.16, 0.64, -0.42), 0.044, 0.048, coatWarm, finFur, 0.90, fChan, 0.50),
                    (SIMD3<Float>(side * 0.16, 0.10, -0.44), 0.032, 0.034, coatWarm, finFur, 0.92, fChan, 0.92),
                    (SIMD3<Float>(side * 0.16, 0.00, -0.45), 0.038, 0.044, hoofCol,  finHorn, 0.70, fChan, 1.00)
                ],
                sides: 8, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
            )
            // Rear leg (classic angled hock)
            let rChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.17, 1.16, 0.50), 0.115, 0.135, coatWarm, finFur, 0.86, rChan, 0.0),
                    (SIMD3<Float>(side * 0.17, 0.66, 0.62), 0.052, 0.062, coatWarm, finFur, 0.90, rChan, 0.48),
                    (SIMD3<Float>(side * 0.17, 0.10, 0.52), 0.034, 0.038, coatWarm, finFur, 0.92, rChan, 0.92),
                    (SIMD3<Float>(side * 0.17, 0.00, 0.50), 0.038, 0.044, hoofCol,  finHorn, 0.70, rChan, 1.00)
                ],
                sides: 8, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
            )
        }

        // Short cream deer tail
        addSimpleLimb(
            from: SIMD3<Float>(0, 1.24, 0.74),
            to:   SIMD3<Float>(0, 1.06, 0.84),
            r0: 0.045, r1: 0.018, sides: 6, color: rumpCream, finish: finFur, chan: -2, w0: 0.2, w1: 1.0, animMode: animQuadruped, into: &out
        )
        return out
    }

    // MARK: - 2. Alpine Ibex (Stocky Mountain Goat with Sweeping Curved Horns)

    private static func buildAlpineIbexMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let coatGrey  = SIMD4<Float>(0.46, 0.43, 0.38, 1.0)
        let coatDark  = SIMD4<Float>(0.26, 0.23, 0.20, 1.0)
        let hornCol   = SIMD4<Float>(0.28, 0.25, 0.22, 1.0)
        let hoofCol   = SIMD4<Float>(0.12, 0.11, 0.10, 1.0)

        // Stocky muscular mountain-goat torso
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.84,  0.54), 0.13, 0.13, coatGrey, finFur, 0.86, 0, 0),
                (SIMD3<Float>(0, 0.88,  0.34), 0.21, 0.22, coatGrey, finFur, 0.95, 0, 0),
                (SIMD3<Float>(0, 0.86,  0.00), 0.21, 0.23, coatGrey, finFur, 0.94, 0, 0),
                (SIMD3<Float>(0, 0.91, -0.34), 0.23, 0.25, coatDark, finFur, 0.96, 0, 0),
                (SIMD3<Float>(0, 0.94, -0.54), 0.15, 0.18, coatDark, finFur, 0.90, 0, 0)
            ],
            sides: 11, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )

        // Thick neck, bearded head & muzzle
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.94, -0.44), 0.13, 0.15, coatDark, finFur, 0.92, 2, 0.10),
                (SIMD3<Float>(0, 1.15, -0.60), 0.10, 0.12, coatGrey, finFur, 0.98, 2, 0.55),
                (SIMD3<Float>(0, 1.24, -0.72), 0.088, 0.095, coatGrey, finFur, 1.02, 2, 0.88),
                (SIMD3<Float>(0, 1.17, -0.90), 0.048, 0.056, coatDark, finFur, 0.98, 2, 1.00)
            ],
            sides: 9, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
        )
        // Goat chin beard + alert eyes
        addSimpleLimb(from: SIMD3<Float>(0, 1.14, -0.82), to: SIMD3<Float>(0, 1.01, -0.84), r0: 0.032, r1: 0.010, sides: 6, color: coatDark, finish: finFur, chan: 2, w0: 0.95, w1: 1.0, animMode: animQuadruped, into: &out)
        addEyePair(
            xOffset: 0.080, y: 1.24, z: -0.75, radius: 0.020,
            chan: 2, w: 0.90, animMode: animQuadruped, into: &out
        )

        // Iconic sweeping backward-curved Alpine Ibex horns!
        for side: Float in [-1, 1] {
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.04, 1.30, -0.68), 0.034, 0.038, hornCol, finHorn, 0.92, 2, 0.94),
                    (SIMD3<Float>(side * 0.11, 1.54, -0.58), 0.030, 0.034, hornCol, finHorn, 0.98, 2, 0.98),
                    (SIMD3<Float>(side * 0.19, 1.66, -0.34), 0.024, 0.028, hornCol, finHorn, 1.00, 2, 1.00),
                    (SIMD3<Float>(side * 0.24, 1.56, -0.10), 0.015, 0.018, hornCol, finHorn, 1.00, 2, 1.00),
                    (SIMD3<Float>(side * 0.26, 1.40,  0.04), 0.007, 0.008, hornCol, finHorn, 0.95, 2, 1.00)
                ],
                sides: 7, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
            )
        }

        // Sturdy climbing legs
        for side: Float in [-1, 1] {
            let fChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.14, 0.80, -0.34), 0.074, 0.080, coatDark, finFur, 0.86, fChan, 0.0),
                    (SIMD3<Float>(side * 0.14, 0.42, -0.33), 0.044, 0.048, coatDark, finFur, 0.90, fChan, 0.52),
                    (SIMD3<Float>(side * 0.14, 0.00, -0.35), 0.040, 0.044, hoofCol,  finHorn, 0.70, fChan, 1.00)
                ],
                sides: 7, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
            )
            let rChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.15, 0.82, 0.36), 0.095, 0.108, coatGrey, finFur, 0.86, rChan, 0.0),
                    (SIMD3<Float>(side * 0.15, 0.44, 0.44), 0.048, 0.056, coatDark, finFur, 0.90, rChan, 0.50),
                    (SIMD3<Float>(side * 0.15, 0.00, 0.36), 0.040, 0.044, hoofCol,  finHorn, 0.70, rChan, 1.00)
                ],
                sides: 7, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
            )
        }
        return out
    }

    // MARK: - 3. Brown Bear (Hump-Shouldered Grizzly / Alpine Bear)

    private static func buildBrownBearMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let furDark  = SIMD4<Float>(0.22, 0.14, 0.09, 1.0)
        let furMid   = SIMD4<Float>(0.34, 0.22, 0.14, 1.0)
        let snoutCol = SIMD4<Float>(0.44, 0.33, 0.23, 1.0)
        let noseCol  = SIMD4<Float>(0.10, 0.09, 0.09, 1.0)

        // Heavy barrel torso with signature grizzly shoulder hump
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.92,  0.96), 0.24, 0.24, furDark, finFur, 0.82, 0, 0),
                (SIMD3<Float>(0, 1.04,  0.66), 0.40, 0.40, furMid,  finFur, 0.94, 0, 0),
                (SIMD3<Float>(0, 1.06,  0.14), 0.44, 0.45, furMid,  finFur, 0.96, 0, 0),
                (SIMD3<Float>(0, 1.20, -0.42), 0.46, 0.50, furDark, finFur, 1.00, 0, 0), // grizzly hump!
                (SIMD3<Float>(0, 1.14, -0.78), 0.34, 0.36, furDark, finFur, 0.94, 0, 0)
            ],
            sides: 12, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )

        // Broad bear head, tapered snout & round ears
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.08, -0.74), 0.26, 0.26, furDark,  finFur, 0.92, 2, 0.15),
                (SIMD3<Float>(0, 1.06, -1.04), 0.22, 0.21, furMid,   finFur, 0.98, 2, 0.65),
                (SIMD3<Float>(0, 0.99, -1.28), 0.12, 0.11, snoutCol, finFur, 1.00, 2, 0.92),
                (SIMD3<Float>(0, 0.97, -1.38), 0.065, 0.060, noseCol, finHorn, 0.95, 2, 1.00)
            ],
            sides: 10, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
        )
        for side: Float in [-1, 1] {
            addSimpleLimb(from: SIMD3<Float>(side * 0.15, 1.22, -0.96), to: SIMD3<Float>(side * 0.19, 1.32, -0.95), r0: 0.065, r1: 0.045, sides: 7, color: furDark, finish: finFur, chan: 2, w0: 0.72, w1: 0.80, animMode: animQuadruped, into: &out)
        }
        addEyePair(
            xOffset: 0.145, y: 1.08, z: -1.14, radius: 0.028,
            chan: 2, w: 0.76, animMode: animQuadruped, into: &out
        )

        // Four powerful heavy legs & broad paws
        for side: Float in [-1, 1] {
            let fChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.29, 0.96, -0.50), 0.18, 0.20, furDark, finFur, 0.82, fChan, 0.0),
                    (SIMD3<Float>(side * 0.29, 0.46, -0.52), 0.13, 0.14, furDark, finFur, 0.88, fChan, 0.55),
                    (SIMD3<Float>(side * 0.29, 0.09, -0.55), 0.12, 0.15, furDark, finFur, 0.80, fChan, 0.95),
                    (SIMD3<Float>(side * 0.29, 0.00, -0.60), 0.11, 0.16, noseCol, finHorn, 0.65, fChan, 1.00)
                ],
                sides: 9, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
            )
            let rChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.30, 0.96, 0.62), 0.20, 0.22, furMid,  finFur, 0.84, rChan, 0.0),
                    (SIMD3<Float>(side * 0.30, 0.48, 0.68), 0.14, 0.15, furDark, finFur, 0.88, rChan, 0.55),
                    (SIMD3<Float>(side * 0.30, 0.09, 0.60), 0.12, 0.15, furDark, finFur, 0.80, rChan, 0.95),
                    (SIMD3<Float>(side * 0.30, 0.00, 0.56), 0.11, 0.16, noseCol, finHorn, 0.65, rChan, 1.00)
                ],
                sides: 9, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
            )
        }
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

    // MARK: - 6. Walking Alpine Grouse / Wild Turkey (Strutting & Head-Bobbing!)

    private static func buildWalkingGrouseMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let plumBrown = SIMD4<Float>(0.34, 0.25, 0.17, 1.0)
        let plumDark  = SIMD4<Float>(0.18, 0.15, 0.13, 1.0)
        let wattleRed = SIMD4<Float>(0.76, 0.20, 0.16, 1.0)
        let beakCol   = SIMD4<Float>(0.72, 0.62, 0.32, 1.0)

        // Plump ground-bird body + bobbing neck & head
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 0.36,  0.34), 0.10, 0.10, plumDark,  finFeather, 0.88, -2, 0.3),
                (SIMD3<Float>(0, 0.42,  0.14), 0.21, 0.19, plumBrown, finFeather, 0.96, 0, 0),
                (SIMD3<Float>(0, 0.44, -0.10), 0.20, 0.19, plumBrown, finFeather, 1.00, 0, 0),
                (SIMD3<Float>(0, 0.56, -0.26), 0.085, 0.09, plumDark, finFeather, 1.00, 2, 0.45),
                (SIMD3<Float>(0, 0.72, -0.32), 0.068, 0.072, wattleRed, finFeather, 1.02, 2, 0.88),
                (SIMD3<Float>(0, 0.70, -0.44), 0.022, 0.022, beakCol, finHorn, 1.00, 2, 1.00)
            ],
            sides: 10, animMode: animWalkBird, capStart: true, capEnd: true, into: &out
        )
        // Raised fanned tail plumage
        addSimpleLimb(
            from: SIMD3<Float>(0, 0.40, 0.28),
            to:   SIMD3<Float>(0, 0.66, 0.50),
            r0: 0.085, r1: 0.145, sides: 7, color: plumDark, finish: finFeather, chan: -2, w0: 0.2, w1: 1.0, animMode: animWalkBird, into: &out
        )
        // Animated strutting legs
        for side: Float in [-1, 1] {
            let chan: Float = side < 0 ? 1 : -1
            addSimpleLimb(
                from: SIMD3<Float>(side * 0.08, 0.28, 0.02),
                to:   SIMD3<Float>(side * 0.08, 0.00, 0.00),
                r0: 0.026, r1: 0.016, sides: 6, color: beakCol, finish: finHorn, chan: chan, w0: 0.0, w1: 1.0, animMode: animWalkBird, into: &out
            )
        }
        return out
    }

    // MARK: - 7. Towering Brachiosaurus (13m Tall Gentle Sauropod Giant — Sculpted & Articulated!)

    private static func buildBrachiosaurusMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        // Weathered natural earthy-saurian palette (sage-olive spine, warm sandstone-taupe flanks, dusty-cream belly)
        let hideSpine = SIMD4<Float>(0.36, 0.40, 0.32, 1.0)
        let hideTop   = SIMD4<Float>(0.44, 0.47, 0.38, 1.0)
        let hideMid   = SIMD4<Float>(0.55, 0.53, 0.44, 1.0)
        let hideBelly = SIMD4<Float>(0.68, 0.63, 0.52, 1.0)
        let footPad   = SIMD4<Float>(0.33, 0.31, 0.26, 1.0)
        let nailCol   = SIMD4<Float>(0.58, 0.53, 0.43, 1.0)

        // Iconic sloped-back Brachiosaurus torso (deep chest & tall front shoulders sloping back to muscular hips)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 3.60,  3.10), 0.74, 0.78, hideMid,   finReptile, 0.84, -2, 0.05),
                (SIMD3<Float>(0, 4.18,  1.95), 1.36, 1.52, hideMid,   finReptile, 0.93, 0, 0),
                (SIMD3<Float>(0, 4.58,  0.85), 1.56, 1.80, hideMid,   finReptile, 0.97, 0, 0),
                (SIMD3<Float>(0, 4.82, -0.35), 1.62, 1.94, hideMid,   finReptile, 0.99, 0, 0),
                (SIMD3<Float>(0, 5.40, -1.65), 1.66, 2.04, hideTop,   finReptile, 1.00, 0, 0), // tall front shoulders!
                (SIMD3<Float>(0, 5.58, -2.95), 1.16, 1.42, hideTop,   finReptile, 0.95, 0, 0)
            ],
            sides: 16, animMode: animSauropod, capStart: true, capEnd: true, into: &out
        )

        // Sculpted dorsal dermal ridge along back & shoulders (breaks up smooth tubular silhouette!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 4.30,  2.80), 0.16, 0.22, hideSpine, finReptile, 0.92, -2, 0.04),
                (SIMD3<Float>(0, 5.55,  1.80), 0.22, 0.30, hideSpine, finReptile, 0.96, 0, 0),
                (SIMD3<Float>(0, 6.45,  0.10), 0.25, 0.34, hideSpine, finReptile, 1.00, 0, 0),
                (SIMD3<Float>(0, 7.22, -1.60), 0.28, 0.36, hideSpine, finReptile, 1.02, 0, 0),
                (SIMD3<Float>(0, 6.82, -2.75), 0.20, 0.26, hideSpine, finReptile, 0.96, 2, 0.02)
            ],
            sides: 8, animMode: animSauropod, capStart: true, capEnd: true, into: &out
        )

        // Soaring 7.5-meter S-curved neck + iconic domed Brachiosaurus nasal crest head! (channel 2.0)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0,  5.55, -2.65), 0.94, 1.08, hideTop,   finReptile, 0.93, 2, 0.00),
                (SIMD3<Float>(0,  7.20, -3.70), 0.69, 0.78, hideTop,   finReptile, 0.96, 2, 0.24),
                (SIMD3<Float>(0,  9.15, -4.65), 0.51, 0.58, hideMid,   finReptile, 0.98, 2, 0.52),
                (SIMD3<Float>(0, 11.05, -5.45), 0.38, 0.44, hideMid,   finReptile, 1.00, 2, 0.78),
                (SIMD3<Float>(0, 12.25, -5.95), 0.33, 0.40, hideTop,   finReptile, 1.02, 2, 0.92),
                (SIMD3<Float>(0, 12.64, -6.38), 0.35, 0.48, hideSpine, finReptile, 1.04, 2, 0.97), // domed nasal crest!
                (SIMD3<Float>(0, 12.22, -7.08), 0.23, 0.21, hideBelly, finReptile, 1.00, 2, 1.00)  // rounded snout
            ],
            sides: 12, animMode: animSauropod, capStart: false, capEnd: true, into: &out
        )

        // Neck dermal crest ridge & lower jaw fullness + glossy eyes
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0,  6.40, -2.92), 0.16, 0.22, hideSpine, finReptile, 0.94, 2, 0.06),
                (SIMD3<Float>(0,  8.15, -3.95), 0.13, 0.18, hideSpine, finReptile, 0.97, 2, 0.36),
                (SIMD3<Float>(0, 10.10, -4.85), 0.10, 0.15, hideSpine, finReptile, 1.00, 2, 0.65),
                (SIMD3<Float>(0, 11.85, -5.62), 0.08, 0.12, hideSpine, finReptile, 1.02, 2, 0.88)
            ],
            sides: 7, animMode: animSauropod, capStart: true, capEnd: true, into: &out
        )
        // Lower jaw under snout
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 12.06, -6.22), 0.24, 0.16, hideBelly, finReptile, 0.88, 2, 0.95),
                (SIMD3<Float>(0, 11.98, -6.92), 0.18, 0.12, hideBelly, finReptile, 0.92, 2, 1.00)
            ],
            sides: 8, animMode: animSauropod, capStart: true, capEnd: true, into: &out
        )
        addEyePair(
            xOffset: 0.30, y: 12.46, z: -6.48, radius: 0.085,
            chan: 2, w: 0.97, animMode: animSauropod, into: &out
        )

        // Sweeping 8-meter tapering counterbalance tail (channel -2.0)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 3.65,  2.95), 0.76, 0.80, hideMid,   finReptile, 0.88, -2, 0.00),
                (SIMD3<Float>(0, 3.05,  4.80), 0.53, 0.58, hideMid,   finReptile, 0.92, -2, 0.26),
                (SIMD3<Float>(0, 2.55,  6.85), 0.35, 0.38, hideTop,   finReptile, 0.96, -2, 0.56),
                (SIMD3<Float>(0, 2.25,  8.80), 0.19, 0.21, hideTop,   finReptile, 0.98, -2, 0.82),
                (SIMD3<Float>(0, 2.15, 10.45), 0.07, 0.08, hideBelly, finReptile, 1.00, -2, 1.00)
            ],
            sides: 11, animMode: animSauropod, capStart: false, capEnd: true, into: &out
        )

        // Four massive articulated walking pillar legs (front legs longer than rear legs — classic Brachiosaurus!)
        // Rigged on diagonal quadruped walking channels: front ±1, rear ±3, weights 0 (hip/shoulder) -> 1 (foot).
        for side: Float in [-1, 1] {
            let fChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 1.14, 4.55, -1.74), 0.68, 0.74, hideTop,  finReptile, 0.84, fChan, 0.00),
                    (SIMD3<Float>(side * 1.13, 3.10, -1.70), 0.52, 0.56, hideTop,  finReptile, 0.90, fChan, 0.34),
                    (SIMD3<Float>(side * 1.12, 1.65, -1.73), 0.45, 0.48, hideMid,  finReptile, 0.90, fChan, 0.70),
                    (SIMD3<Float>(side * 1.12, 0.42, -1.76), 0.44, 0.48, hideMid,  finReptile, 0.84, fChan, 0.94),
                    (SIMD3<Float>(side * 1.12, 0.00, -1.80), 0.52, 0.56, footPad,  finReptile, 0.72, fChan, 1.00)
                ],
                sides: 11, animMode: animSauropod, capStart: false, capEnd: true, into: &out
            )
            // Front elephantine keratin toenails (move with foot at fChan, w = 1.0)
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
                    (SIMD3<Float>(side * 1.05, 3.72, 1.84), 0.68, 0.76, hideMid,  finReptile, 0.84, rChan, 0.00),
                    (SIMD3<Float>(side * 1.05, 2.55, 2.02), 0.52, 0.58, hideMid,  finReptile, 0.90, rChan, 0.34),
                    (SIMD3<Float>(side * 1.04, 1.35, 1.94), 0.43, 0.47, hideMid,  finReptile, 0.90, rChan, 0.70),
                    (SIMD3<Float>(side * 1.04, 0.38, 1.88), 0.42, 0.46, hideMid,  finReptile, 0.84, rChan, 0.94),
                    (SIMD3<Float>(side * 1.04, 0.00, 1.84), 0.50, 0.54, footPad,  finReptile, 0.72, rChan, 1.00)
                ],
                sides: 11, animMode: animSauropod, capStart: false, capEnd: true, into: &out
            )
            // Rear elephantine keratin toenails (move with foot at rChan, w = 1.0)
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

    // MARK: - 8. Triceratops (Armored Frill, Twin Brow Horns, Nose Horn & Heavy Gait)

    private static func buildTriceratopsMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let hideDark  = SIMD4<Float>(0.40, 0.33, 0.25, 1.0)
        let hideOchre = SIMD4<Float>(0.56, 0.45, 0.32, 1.0)
        let frillCol  = SIMD4<Float>(0.68, 0.38, 0.22, 1.0)
        let hornIvory = SIMD4<Float>(0.88, 0.84, 0.72, 1.0)

        // Heavy armored barrel torso
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.55,  2.10), 0.55, 0.55, hideDark,  finReptile, 0.86, -2, 0.1),
                (SIMD3<Float>(0, 1.92,  1.20), 0.98, 1.05, hideOchre, finReptile, 0.96, 0, 0),
                (SIMD3<Float>(0, 2.04, -0.10), 1.12, 1.18, hideOchre, finReptile, 1.00, 0, 0),
                (SIMD3<Float>(0, 1.88, -1.35), 0.96, 1.04, hideDark,  finReptile, 0.95, 0, 0),
                (SIMD3<Float>(0, 1.74, -2.05), 0.64, 0.70, hideDark,  finReptile, 0.90, 2, 0.15)
            ],
            sides: 12, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )

        // Heavy tapering tail (channel -2)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.55, 2.00), 0.54, 0.54, hideDark,  finReptile, 0.88, -2, 0.0),
                (SIMD3<Float>(0, 1.24, 3.25), 0.34, 0.36, hideOchre, finReptile, 0.94, -2, 0.42),
                (SIMD3<Float>(0, 1.02, 4.45), 0.16, 0.18, hideDark,  finReptile, 0.98, -2, 0.80),
                (SIMD3<Float>(0, 0.96, 5.15), 0.06, 0.07, hideDark,  finReptile, 1.00, -2, 1.00)
            ],
            sides: 9, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
        )

        // Massive head + parrot beak (channel 2)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 1.72, -1.95), 0.62, 0.66, hideDark,  finReptile, 0.92, 2, 0.25),
                (SIMD3<Float>(0, 1.66, -2.65), 0.52, 0.56, hideOchre, finReptile, 0.98, 2, 0.68),
                (SIMD3<Float>(0, 1.44, -3.35), 0.32, 0.34, hideOchre, finReptile, 1.00, 2, 0.92),
                (SIMD3<Float>(0, 1.24, -3.68), 0.14, 0.18, hornIvory, finHorn,    0.96, 2, 1.00)
            ],
            sides: 10, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
        )

        // Iconic broad bony neck frill (flared shield behind the brow with scalloped epoccipital osteoderms!)
        addOrganicLoft(
            stations: [
                (SIMD3<Float>(0, 2.08, -1.80), 1.24, 0.17, frillCol,  finReptile, 0.94, 2, 0.50),
                (SIMD3<Float>(0, 2.66, -1.48), 1.46, 0.16, frillCol,  finReptile, 1.04, 2, 0.58),
                (SIMD3<Float>(0, 3.08, -1.24), 1.06, 0.11, hideOchre, finHorn,    1.06, 2, 0.66)
            ],
            sides: 14, animMode: animQuadruped, capStart: true, capEnd: true, into: &out
        )
        // Scalloped ivory bone studs lining the upper-outer crest of the frill
        for sIdx in -3...3 {
            let frac = Float(sIdx) / 3.0 // -1..1
            let theta = frac * 1.18
            let sx = sin(theta) * 1.38
            let sy = 2.48 + cos(theta) * 0.66
            let sz = -1.44 + cos(theta) * 0.18
            let tip = SIMD3<Float>(sx + sin(theta) * 0.18, sy + cos(theta) * 0.16, sz + 0.08)
            addSimpleLimb(
                from: SIMD3<Float>(sx, sy, sz),
                to: tip,
                r0: 0.068, r1: 0.022, sides: 5, color: hornIvory, finish: finHorn, chan: 2, w0: 0.60, w1: 0.65, animMode: animQuadruped, into: &out
            )
        }

        // Twin long curved brow horns + glossy eyes + stout nose horn!
        addEyePair(
            xOffset: 0.46, y: 1.76, z: -2.66, radius: 0.068,
            chan: 2, w: 0.72, animMode: animQuadruped, into: &out
        )
        for side: Float in [-1, 1] {
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.34, 2.00, -2.42), 0.125, 0.125, hornIvory, finHorn, 0.94, 2, 0.72),
                    (SIMD3<Float>(side * 0.45, 2.14, -3.10), 0.082, 0.082, hornIvory, finHorn, 1.00, 2, 0.88),
                    (SIMD3<Float>(side * 0.48, 2.34, -3.76), 0.026, 0.026, hornIvory, finHorn, 1.04, 2, 1.00)
                ],
                sides: 7, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
            )
        }
        // Nose horn
        addSimpleLimb(
            from: SIMD3<Float>(0, 1.62, -3.28),
            to:   SIMD3<Float>(0, 2.02, -3.48),
            r0: 0.095, r1: 0.020, sides: 7, color: hornIvory, finish: finHorn, chan: 2, w0: 0.92, w1: 1.00, animMode: animQuadruped, into: &out
        )

        // Four stout armored legs
        for side: Float in [-1, 1] {
            let fChan: Float = side < 0 ? 1 : -1
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.84, 1.48, -1.20), 0.36, 0.38, hideDark,  finReptile, 0.84, fChan, 0.0),
                    (SIMD3<Float>(side * 0.92, 0.72, -1.25), 0.25, 0.27, hideOchre, finReptile, 0.90, fChan, 0.55),
                    (SIMD3<Float>(side * 0.88, 0.00, -1.28), 0.27, 0.30, hideDark,  finHorn,    0.72, fChan, 1.00)
                ],
                sides: 9, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
            )
            let rChan: Float = side < 0 ? 3 : -3
            addOrganicLoft(
                stations: [
                    (SIMD3<Float>(side * 0.86, 1.64, 1.25), 0.42, 0.46, hideOchre, finReptile, 0.84, rChan, 0.0),
                    (SIMD3<Float>(side * 0.86, 0.82, 1.42), 0.27, 0.30, hideDark,  finReptile, 0.90, rChan, 0.55),
                    (SIMD3<Float>(side * 0.86, 0.00, 1.28), 0.27, 0.30, hideDark,  finHorn,    0.72, rChan, 1.00)
                ],
                sides: 9, animMode: animQuadruped, capStart: false, capEnd: true, into: &out
            )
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

            // Keep outward geometric winding consistently CCW when viewed from above (+Y)
            // regardless of whether the span walks toward -X (left wing) or +X (right wing / tail).
            let flipWinding = (b.x > a.x)

            func quad(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>, _ n: SIMD3<Float>, _ cA: SIMD4<Float>, _ cB: SIMD4<Float>, _ eA: SIMD4<Float>, _ eB: SIMD4<Float>) {
                let v0 = RideVertex(position: p0, normal: n, color: cA, uv: uvA, extra: eA)
                let v1 = RideVertex(position: p1, normal: n, color: cB, uv: uvB, extra: eB)
                let v2 = RideVertex(position: p2, normal: n, color: cB, uv: uvB, extra: eB)
                let v3 = RideVertex(position: p3, normal: n, color: cA, uv: uvA, extra: eA)
                if flipWinding {
                    out.append(v0); out.append(v2); out.append(v1)
                    out.append(v0); out.append(v3); out.append(v2)
                } else {
                    out.append(v0); out.append(v1); out.append(v2)
                    out.append(v0); out.append(v2); out.append(v3)
                }
            }

            // Single cambered wing surface (leading camber + trailing membrane)
            quad(aL, bL, bMT, aMT, simd_normalize(upN + SIMD3<Float>(0, 0, -0.25)), a.col, b.col, exA, exB)
            quad(aMT, bMT, bT, aT, simd_normalize(upN + SIMD3<Float>(0, 0, 0.18)), a.col, b.col, exA, exB)
        }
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
