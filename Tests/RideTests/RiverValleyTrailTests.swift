import AppKit
import XCTest
import simd
@testable import Ride
@testable import RideWorld

final class RiverValleyTrailTests: XCTestCase {
    private func course() -> Course {
        CourseGenerator.generate(from: Workout(name: "Curving path", intervals: [
            WorkoutInterval(name: "Endurance", duration: 1800, startPowerFraction: 0.65)
        ]), sampleStep: 0.25)
    }

    func testHairpinsKeepContinuousHeadingDryBanksAndMetrics() throws {
        let base = course()
        let terrain = RiverValleyTerrain.generate(for: base)
        let route = terrain.adaptedCourse
        var headings: [Float] = []
        var maximumCurvature: Float = 0
        for i in 1..<route.samples.count {
            let a = route.samples[i - 1], b = route.samples[i]
            XCTAssertLessThan(b.position.z, a.position.z, "Unique upstream stations prevent centerline crossings")
            let heading = atan2(b.tangent.x, -b.tangent.z)
            let previous = atan2(a.tangent.x, -a.tangent.z)
            let ds = Float(b.distance - a.distance)
            maximumCurvature = max(maximumCurvature, abs(heading - previous) / ds)
            if b.distance > 1000 && b.distance < 1800 { headings.append(heading) }
            XCTAssertEqual(b.distance, base.samples[i].distance)
            XCTAssertEqual(b.physicalElevation, base.samples[i].physicalElevation)
            XCTAssertEqual(b.grade, base.samples[i].grade)
            XCTAssertEqual(b.time, base.samples[i].time)
            let u = -b.position.z
            XCTAssertGreaterThan(b.position.x - RiverValleyTerrain.valleyCenterX(at: u), 65)
            for side: Float in [-1, 1] {
                let edge = terrain.evaluate(sample: b, side: side, lateralDist: 2.25, lateralDir: b.right)
                XCTAssertFalse(edge.isUnderwater)
                XCTAssertEqual(edge.position.y, b.position.y - 0.34, accuracy: 0.005)
            }
        }
        XCTAssertGreaterThan(headings.max()! - headings.min()!, 2.5, "Opposing traverses need genuine >143 degree hairpin turns")
        XCTAssertLessThan(maximumCurvature, 0.04, "Keep turn radii above 25 m and rider heading smooth")
    }

    func testNarrowSurfaceShouldersAndMeadowHydrology() throws {
        let terrain = RiverValleyTerrain.generate(for: course())
        let route = terrain.adaptedCourse
        var road: [RideVertex] = []
        NatureMeshBuilder.buildNaturalRoad(samples: route.samples, into: &road)
        RiverValleyTrailPlan.narrowGeometry(&road, course: route)
        for vertex in road {
            let sample = route.sample(atDistance: Double(vertex.uv.y))
            let lateral = abs(simd_dot(vertex.position - sample.position, sample.right))
            let side: Float = vertex.uv.x < 0 ? -1 : 1
            let expected: Float = abs(vertex.uv.x) > 1.1 ? 2.25 : RiverValleyTrailPlan.edgeHalfWidth(distance: vertex.uv.y, side: side)
            XCTAssertEqual(lateral, expected, accuracy: 0.015)
        }
        var narrowest: Float = 10
        var widest: Float = 0
        for d in stride(from: Float(0), through: 500, by: 1) {
            for side: Float in [-1, 1] {
                let width = RiverValleyTrailPlan.edgeHalfWidth(distance: d, side: side)
                narrowest = min(narrowest, width)
                widest = max(widest, width)
            }
        }
        XCTAssertGreaterThan(widest - narrowest, 0.15)
        XCTAssertGreaterThanOrEqual(narrowest, 1.4)
        XCTAssertLessThanOrEqual(widest, 1.6)
        var amplitude: Float = 0
        for u in stride(from: Float(200), through: 2000, by: 5) {
            amplitude = max(amplitude, -RiverValleyTrailPlan.streamMeander(u: u, start: 0, end: 2500, slope: 0.001))
            XCTAssertEqual(RiverValleyTrailPlan.streamMeander(u: u, start: 0, end: 2500, slope: 0.06), 0)
        }
        XCTAssertGreaterThan(amplitude, 75)
        XCTAssertEqual(RiverValleyTrailPlan.streamMeander(u: 0, start: 0, end: 2500, slope: 0.001), 0)
        XCTAssertEqual(RiverValleyTrailPlan.streamMeander(u: 2500, start: 0, end: 2500, slope: 0.001), 0)
        for join in terrain.confluences {
            let parent = terrain.branches.first { $0.id == join.downstreamBranchID }!
            let a = terrain.branches.first { $0.id == join.upstreamBranchIDs.0 }!
            let b = terrain.branches.first { $0.id == join.upstreamBranchIDs.1 }!
            XCTAssertEqual(parent.discharge, a.discharge + b.discharge, accuracy: 0.00001)
            for child in [a, b] {
                XCTAssertEqual(child.nodes.last!.pos, parent.nodes.first!.pos)
                XCTAssertEqual(child.nodes.last!.waterY, parent.nodes.first!.waterY)
            }
        }
        for branch in terrain.branches {
            for (a, b) in zip(branch.nodes, branch.nodes.dropFirst()) { XCTAssertGreaterThan(a.waterY, b.waterY) }
        }
    }

    func testPostPerchesFollowNarrowPostsWithoutChangingWildlifeBehavior() throws {
        let route = RiverValleyTerrain.generate(for: course()).adaptedCourse
        let sample = route.samples[200]
        var buckets: [WildlifeSpecies: [WildlifeInstance]] = [:]
        for species: WildlifeSpecies in [.roostedBird, .bluebird] {
            for lateral: Float in [-5.18, 5.18, 20] {
                buckets[species, default: []].append(WildlifeInstance(
                    position: sample.position + sample.right * lateral + SIMD3<Float>(0, 0.62, 0),
                    scale: 1, yaw: 0.4, orbitOrWalk: 3, phase: 2, courseDistance: Float(sample.distance),
                    densityThreshold: 0.3, hueShift: 0.1, animSpeed: 0.8, isPrehistoric: false))
            }
        }
        let original = WildlifeCourseData(instances: buckets)
        let moved = RiverValleyTrailPlan.narrowPostPerches(original, course: route)
        XCTAssertEqual(moved.totalCount, original.totalCount)
        for species: WildlifeSpecies in [.roostedBird, .bluebird] {
            for (index, bird) in moved.instances[species]!.enumerated() {
                let point = SIMD3<Float>(bird.positionAndScale.x, bird.positionAndScale.y, bird.positionAndScale.z)
                let lateral = simd_dot(point - sample.position, sample.right)
                let expected: Float = index == 0 ? -2.05 : (index == 1 ? 2.05 : 20)
                XCTAssertEqual(lateral, expected, accuracy: 0.01)
                XCTAssertEqual(bird.positionAndScale.w, buckets[species]![index].positionAndScale.w)
                XCTAssertEqual(bird.motionParams, buckets[species]![index].motionParams)
                XCTAssertEqual(bird.behaviorParams, buckets[species]![index].behaviorParams)
                XCTAssertEqual(bird.poseParams, buckets[species]![index].poseParams)
            }
        }
    }

    @MainActor
    func testHairpinCameraClearanceAndSnapshots() throws {
        let base = course()
        let terrain = RiverValleyTerrain.generate(for: base)
        let route = terrain.adaptedCourse
        let mesh = RiverValleyMeshBuilder.buildSmoothTerrain(course: route, terrain: terrain)
        var folded = 0
        for i in stride(from: 0, to: mesh.indices.count, by: 3) {
            let a = mesh.vertices[Int(mesh.indices[i])].position
            let b = mesh.vertices[Int(mesh.indices[i + 1])].position
            let c = mesh.vertices[Int(mesh.indices[i + 2])].position
            if simd_cross(b - a, c - a).y < -0.0001 { folded += 1 }
        }
        XCTAssertEqual(folded, 0, "Terrain strips must stay unfolded around tight traverses")
        for distance in stride(from: 900.0, through: 1950, by: 10) {
            let rider = route.sample(atDistance: distance)
            let camera = MetalRideRenderer.computeChaseCamera(riderPosition: rider.position, riderTangent: rider.tangent,
                lookPosition: route.sample(atDistance: distance + 34).position, lookYaw: 0)
            let point = SIMD2<Float>(camera.camPos.x, camera.camPos.z)
            let ground = mesh.sampleSurface(at: point, nearCourseDist: Float(distance), searchMargin: 50)
            let nearest = route.samples.min { simd_distance_squared(SIMD2<Float>($0.position.x, $0.position.z), point) < simd_distance_squared(SIMD2<Float>($1.position.x, $1.position.z), point) }!
            if ground == nil { XCTAssertLessThan(simd_distance(point, SIMD2<Float>(nearest.position.x, nearest.position.z)), 2.25, "Only the road deck may cover the central terrain opening") }
            XCTAssertGreaterThan(camera.camPos.y - (ground?.y ?? nearest.position.y), 0.6, "Camera must clear cut slopes and the inside of every bend")
        }
        let renderer = try XCTUnwrap(MetalRideRenderer(engine: nil))
        let directory = ProcessInfo.processInfo.environment["RIDE_TRAIL_SNAPSHOTS"]
        for distance in [30.0, 500, 1050, 1250, 1500, 1750, 3000, 4500] {
            let s = base.sample(atDistance: distance)
            let snapshot = RideRenderSnapshot(elapsed: s.time, distance: s.distance, physicalElevation: s.physicalElevation,
                grade: s.grade, speedMS: s.speed, targetWatts: 180, actualWatts: 180, ftp: 260, cadenceRPM: 88,
                zone: s.zone, style: .riverValley, isPaused: false, visualTime: 12.4, lookYaw: distance >= 3000 ? -0.7 : 0)
            let image = try XCTUnwrap(renderer.renderSnapshot(course: base, snapshot: snapshot, width: 1200, height: 760))
            if let directory {
                let root = URL(fileURLWithPath: directory)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                let rep = try XCTUnwrap(NSBitmapImageRep(data: image.tiffRepresentation!))
                try rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent("trail-\(Int(distance)).png"))
            }
        }
    }
}
