import AppKit
import Foundation
import simd

/// A candidate rider-free postcard viewpoint discovered along the ridden course,
/// preferring real wildlife encounters (bears, stags, dinosaurs, ibex, eagles, bird flocks).
public struct WildlifePostcardShot: Identifiable, Equatable, Sendable {
    public let id: Int
    public let species: WildlifeSpecies?
    public let title: String
    public let courseDistanceMeters: Double
    public let approachDistanceMeters: Double
    public let approachTime: TimeInterval
    public let visualTime: Double
    public let subjectWorldPosition: SIMD3<Float>
    public let camera: PostcardCameraOverride

    public var caption: String {
        let distText = courseDistanceMeters >= 1000
            ? String(format: "%.1f km", courseDistanceMeters / 1000.0)
            : "\(Int(courseDistanceMeters.rounded())) m"
        return "\(title) · \(distText) · \(VirtualIslandRoute.islandName)"
    }
}

/// Discovers photogenic wildlife encounters along a ridden course and renders crisp,
/// rider-free 16:9 Metal postcards (reusing the live `MetalRideRenderer` whenever available
/// so shaders, GPU course buffers, and custom PBR wildlife models are reused instantaneously).
@MainActor
public final class RidePostcardRenderer {
    private var fallbackOffscreenRenderer: MetalRideRenderer?

    public init() {}

    /// Evaluates the exact soaring bird 3D world position at `worldTime`, matching `RideShaders.swift` (`mode == 1`).
    nonisolated public static func soaringWorldPosition(
        for inst: WildlifeInstance,
        at worldTime: Double
    ) -> SIMD3<Float> {
        let twoPi: Float = 2.0 * .pi
        let t = Float(worldTime)
        let baseYaw = inst.motionParams.x
        let orbitR = max(8.0, inst.motionParams.y)
        let phase = inst.motionParams.z
        let speed = inst.behaviorParams.z
        let angSpeed = (speed * 7.5) / orbitR
        let orbitAng = (baseYaw + t * angSpeed + phase).truncatingRemainder(dividingBy: twoPi)
        let bobT = (t * 0.55 + phase).truncatingRemainder(dividingBy: twoPi)
        return SIMD3<Float>(
            inst.positionAndScale.x + cos(orbitAng) * orbitR,
            inst.positionAndScale.y + sin(bobT) * 1.4,
            inst.positionAndScale.z + sin(orbitAng) * orbitR
        )
    }

    /// Discovers ranked rider-free wildlife (and fallback scenic) postcard shots along `course`,
    /// preferring encounters within `[0 ... maxDistanceRidden]` and diversifying across species.
    /// Pass `precomputedWildlife` from `MetalRideRenderer.cachedWildlifeData` to avoid rebuilding meshes.
    nonisolated public static func findCandidateShots(
        course: Course,
        style: VisualStyle,
        wildlifeDensities: WildlifeDensitySettings,
        maxDistanceRidden: Double,
        precomputedWildlife: WildlifeCourseData? = nil,
        visualTime: Double = 12.0,
        maxCandidates: Int = 12
    ) -> [WildlifePostcardShot] {
        let wildlifeData: WildlifeCourseData
        if let precomputedWildlife {
            wildlifeData = precomputedWildlife
        } else {
            switch style {
            case .alpineHigh:
                wildlifeData = AlpineHighMeshBuilder.buildCourseData(course: course).wildlife
            case .forestValley:
                wildlifeData = NatureMeshBuilder.buildCourseData(course: course).wildlife
            }
        }

        let riddenLimit = max(150.0, min(course.totalDistance, maxDistanceRidden + 40.0))

        struct RawCandidate {
            let species: WildlifeSpecies
            let priorityTier: Int
            let inRiddenRange: Bool
            let courseDistance: Double
            let worldPos: SIMD3<Float>
            let scale: Float
        }

        var raw: [RawCandidate] = []

        // 1. Dynamic terrain-walking ground wildlife (Brachiosaurus, Triceratops, Brown Bear, Red Deer, Alpine Ibex, Grouse)
        for (species, plans) in wildlifeData.walkerPlans {
            let density = Float(wildlifeDensities[species])
            guard density > 0.005 else { continue }
            let tier = priorityTier(for: species)
            for plan in plans where plan.densityThreshold <= density {
                let inst = WildlifeGroundWalkerEvaluator.evaluatePlan(plan, at: visualTime)
                let dist = Double(inst.motionParams.w)
                guard dist >= 12.0, dist <= course.totalDistance - 15.0 else { continue }
                let pos = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                raw.append(RawCandidate(
                    species: species,
                    priorityTier: tier,
                    inRiddenRange: dist <= riddenLimit,
                    courseDistance: dist,
                    worldPos: pos,
                    scale: inst.positionAndScale.w
                ))
            }
        }

        // 2. Static & soaring wildlife instances (Golden Eagles, Pterodactyls, Vultures, Perched Ravens, etc.)
        for (species, instances) in wildlifeData.instances {
            if species.isDynamicGroundWalker || species.isDynamicFlock { continue }
            let density = Float(wildlifeDensities[species])
            guard density > 0.005 else { continue }
            let tier = priorityTier(for: species)
            let isSoaring = (species == .eagle || species == .pterodactyl || species == .vulture)
            for inst in instances where inst.behaviorParams.x <= density {
                let dist = Double(inst.motionParams.w)
                guard dist >= 12.0, dist <= course.totalDistance - 15.0 else { continue }
                let pos: SIMD3<Float>
                if isSoaring {
                    pos = soaringWorldPosition(for: inst, at: visualTime)
                } else {
                    pos = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                }
                raw.append(RawCandidate(
                    species: species,
                    priorityTier: tier,
                    inRiddenRange: dist <= riddenLimit,
                    courseDistance: dist,
                    worldPos: pos,
                    scale: inst.positionAndScale.w
                ))
            }
        }

        // 3. Flocking birds (Crow Flocks, Mountain Jays, Bluebirds, Alpine Wrens)
        for (species, plans) in wildlifeData.flockPlans {
            let density = Float(wildlifeDensities[species])
            guard density > 0.005 else { continue }
            let tier = priorityTier(for: species)
            var seenFlockIDs = Set<Int>()
            for plan in plans where plan.densityThreshold <= density {
                guard seenFlockIDs.insert(plan.flockID).inserted else { continue }
                let dist = Double(plan.courseDistance)
                guard dist >= 12.0, dist <= course.totalDistance - 15.0 else { continue }
                raw.append(RawCandidate(
                    species: species,
                    priorityTier: tier,
                    inRiddenRange: dist <= riddenLimit,
                    courseDistance: dist,
                    worldPos: plan.perchPosition,
                    scale: plan.scale
                ))
            }
        }

        let inRange = raw.filter(\.inRiddenRange)
        let pool = inRange.isEmpty ? raw : inRange

        let sorted = pool.sorted { a, b in
            if a.priorityTier != b.priorityTier { return a.priorityTier < b.priorityTier }
            return a.courseDistance < b.courseDistance
        }

        // Round-robin by species so Shot 1..N showcase diverse wildlife instead of repeating one species.
        var buckets: [[RawCandidate]] = []
        var bucketIndexBySpecies: [WildlifeSpecies: Int] = [:]
        for item in sorted {
            if let idx = bucketIndexBySpecies[item.species] {
                if buckets[idx].allSatisfy({ abs($0.courseDistance - item.courseDistance) >= 80.0 }) {
                    buckets[idx].append(item)
                }
            } else {
                bucketIndexBySpecies[item.species] = buckets.count
                buckets.append([item])
            }
        }

        var selected: [RawCandidate] = []
        var depth = 0
        while selected.count < maxCandidates {
            var addedAny = false
            for bucket in buckets {
                if depth < bucket.count {
                    selected.append(bucket[depth])
                    addedAny = true
                    if selected.count >= maxCandidates { break }
                }
            }
            if !addedAny { break }
            depth += 1
        }

        var shots: [WildlifePostcardShot] = []
        for (idx, cand) in selected.enumerated() {
            if let shot = buildWildlifeShot(
                id: idx,
                species: cand.species,
                animalPos: cand.worldPos,
                scale: cand.scale,
                courseDistance: cand.courseDistance,
                course: course,
                visualTime: visualTime
            ) {
                shots.append(shot)
            }
        }

        if shots.isEmpty {
            let fallbackFractions: [Double] = [0.35, 0.65, 0.20, 0.80]
            let span = max(60.0, min(course.totalDistance - 40.0, max(maxDistanceRidden, 250.0)))
            for (idx, frac) in fallbackFractions.enumerated() {
                let d = max(20.0, min(course.totalDistance - 40.0, span * frac))
                let camSample = course.sample(atDistance: d)
                let lookSample = course.sample(atDistance: min(course.totalDistance, d + 42.0))
                let eye = camSample.position + SIMD3<Float>(0, 2.35, 0)
                let target = lookSample.position + SIMD3<Float>(0, 2.2, 0)
                shots.append(WildlifePostcardShot(
                    id: idx,
                    species: nil,
                    title: style == .alpineHigh ? "Alpine Overlook" : "Forest Valley Overlook",
                    courseDistanceMeters: d,
                    approachDistanceMeters: d,
                    approachTime: camSample.time,
                    visualTime: visualTime,
                    subjectWorldPosition: target,
                    camera: PostcardCameraOverride(eye: eye, target: target, fovDegrees: 58.0)
                ))
            }
        }

        return shots
    }

    /// Renders a crisp, rider-free 16:9 postcard `NSImage` for the given shot.
    /// Reuses `existingRenderer` (and its already-uploaded course + custom PBR assets) when provided.
    public func renderPostcard(
        shot: WildlifePostcardShot,
        course: Course,
        style: VisualStyle,
        wildlifeDensities: WildlifeDensitySettings,
        ftp: Double,
        existingRenderer: MetalRideRenderer? = nil,
        courseVersion: Int = -999,
        width: Int = 1440,
        height: Int = 860
    ) -> NSImage? {
        let renderer: MetalRideRenderer
        if let existingRenderer {
            renderer = existingRenderer
        } else {
            if fallbackOffscreenRenderer == nil {
                fallbackOffscreenRenderer = MetalRideRenderer(engine: nil)
            }
            guard let fallback = fallbackOffscreenRenderer else { return nil }
            renderer = fallback
        }

        let sample = course.sample(atDistance: shot.approachDistanceMeters)
        let snapshot = RideRenderSnapshot(
            elapsed: shot.approachTime,
            distance: shot.approachDistanceMeters,
            physicalElevation: sample.physicalElevation,
            grade: sample.grade,
            speedMS: 0.0,
            targetWatts: ftp * sample.powerFraction,
            actualWatts: ftp * sample.powerFraction,
            ftp: ftp,
            cadenceRPM: 0.0,
            zone: sample.zone,
            style: style,
            isPaused: true,
            visualTime: shot.visualTime,
            wildlifeDensities: wildlifeDensities,
            sectionMarkerStyle: .roadSign,
            ergControlMode: .strictERG,
            intensityBias: 1.0,
            lookYaw: 0.0,
            customJerseyEnabled: false,
            renderPerformance: .high,
            hideRider: true,
            postcardCameraOverride: shot.camera
        )

        return renderer.renderSnapshot(
            course: course,
            snapshot: snapshot,
            width: width,
            height: height,
            enableTAA: false,
            courseVersion: courseVersion
        )
    }

    /// Encodes an `NSImage` to high-quality JPEG data suitable for saving alongside `.fit` and uploading to Strava.
    nonisolated public static func encodeJPEG(_ image: NSImage, quality: Double = 0.90) -> Data? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: NSNumber(value: quality)])
    }

    // MARK: - Framing & Priority Helpers

    nonisolated private static func priorityTier(for species: WildlifeSpecies) -> Int {
        switch species {
        case .bear, .brachiosaurus, .stag, .triceratops:
            return 0
        case .ibex, .eagle, .pterodactyl:
            return 1
        case .crow, .jay, .vulture, .roostedBird:
            return 2
        case .bluebird, .wren, .walkingBird:
            return 3
        }
    }

    nonisolated private static func framingParams(for species: WildlifeSpecies, scale: Float) -> (backOffset: Double, targetY: Float, eyeY: Float, fov: Float) {
        let s = max(0.6, min(2.0, scale))
        switch species {
        case .brachiosaurus:
            return (30.0 * Double(s), 4.6 * s, 2.5, 56.0)
        case .triceratops:
            return (19.0 * Double(s), 1.55 * s, 2.15, 52.0)
        case .bear:
            return (15.5 * Double(s), 1.15 * s, 2.05, 50.0)
        case .stag:
            return (16.0 * Double(s), 1.35 * s, 2.05, 50.0)
        case .ibex:
            return (15.0 * Double(s), 1.05 * s, 2.05, 50.0)
        case .eagle, .pterodactyl, .vulture:
            return (26.0, 0.0, 2.25, 54.0)
        case .crow, .jay, .bluebird, .wren, .roostedBird, .walkingBird:
            return (13.0, 0.55, 1.95, 52.0)
        }
    }

    nonisolated private static func buildWildlifeShot(
        id: Int,
        species: WildlifeSpecies,
        animalPos: SIMD3<Float>,
        scale: Float,
        courseDistance: Double,
        course: Course,
        visualTime: Double
    ) -> WildlifePostcardShot? {
        let params = framingParams(for: species, scale: scale)
        var approachDist = max(5.0, courseDistance - params.backOffset)
        var roadSample = course.sample(atDistance: approachDist)
        var eye = roadSample.position + SIMD3<Float>(0, params.eyeY, 0)
        let target = animalPos + SIMD3<Float>(0, params.targetY, 0)

        let distToAnimal = simd_length(target - eye)
        if distToAnimal < 8.0 {
            approachDist = max(5.0, approachDist - 10.0)
            roadSample = course.sample(atDistance: approachDist)
            eye = roadSample.position + SIMD3<Float>(0, params.eyeY, 0)
        }
        guard simd_length(target - eye) >= 4.0 else { return nil }

        return WildlifePostcardShot(
            id: id,
            species: species,
            title: species.displayName,
            courseDistanceMeters: courseDistance,
            approachDistanceMeters: approachDist,
            approachTime: roadSample.time,
            visualTime: visualTime,
            subjectWorldPosition: target,
            camera: PostcardCameraOverride(eye: eye, target: target, fovDegrees: params.fov)
        )
    }
}
