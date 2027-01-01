import XCTest
import simd
@testable import Ride
@testable import RideWorld

final class RiverValleyTrailContinuityTests: XCTestCase {
    func testSixHourRecoveryShouldersAtDefaultSpacing() throws {
        try checkLongRecovery(step: 1, power: 0.48)
    }

    func testSixHourRecoveryShouldersAtFineSpacing() throws {
        try checkLongRecovery(step: 0.25, power: 0.45)
    }

    func testSixHourAlternatingDeckStaysClearAtRingBudget() throws {
        var intervals: [WorkoutInterval] = []
        for index in 0..<36 {
            intervals.append(WorkoutInterval(name: "Hard \(index)", duration: 300, startPowerFraction: 1.15))
            intervals.append(WorkoutInterval(name: "Easy \(index)", duration: 300, startPowerFraction: 0.45))
        }
        let base = CourseGenerator.generate(from: Workout(name: "Six-hour alternating", intervals: intervals))
        try checkLongCourse(base)
    }

    func testFiveHourTenSecondIntervalsKeepDeckClear() throws {
        try checkRapidCourse(pairs: 900, seconds: 10)
    }

    func testSixHourFifteenSecondIntervalsKeepDeckClear() throws {
        try checkRapidCourse(pairs: 720, seconds: 15)
    }

    private func checkRapidCourse(pairs: Int, seconds: Double) throws {
        var intervals: [WorkoutInterval] = []
        for index in 0..<pairs {
            intervals.append(WorkoutInterval(name: "Hard \(index)", duration: seconds, startPowerFraction: 1.18))
            intervals.append(WorkoutInterval(name: "Easy \(index)", duration: seconds, startPowerFraction: 0.42))
        }
        let base = CourseGenerator.generate(from: Workout(name: "Rapid saturated bench", intervals: intervals), sampleStep: 1)
        try checkLongCourse(base)
    }

    private func checkLongRecovery(step: Double, power: Double) throws {
        let base = CourseGenerator.generate(from: Workout(name: "Six-hour recovery", intervals: [
            WorkoutInterval(name: "Recovery", duration: 21_600, startPowerFraction: power)
        ]), sampleStep: step)
        try checkLongCourse(base)
    }

    private func checkLongCourse(_ base: Course) throws {
        let terrain = RiverValleyTerrain.generate(for: base)
        let route = terrain.adaptedCourse
        let mesh = RiverValleyMeshBuilder.buildSmoothTerrain(course: route, terrain: terrain)
        XCTAssertLessThanOrEqual(mesh.ringCount, 6400)
        var misses = 0
        var maximumError: Float = 0
        var maximumProtrusion: Float = -.greatestFiniteMagnitude
        var worst = ""
        for distance in stride(from: 10.0, through: route.workoutEndDistance, by: 12) {
            let sample = route.sample(atDistance: distance)
            for lateral: Float in [-2.25, -1.49, -1.35, 0, 1.35, 1.49, 2.25] {
                let point = sample.position + sample.right * lateral
                if let hit = mesh.sampleSurface(at: SIMD2<Float>(point.x, point.z), nearCourseDist: Float(distance), searchMargin: 80) {
                    let error = abs(hit.y - (sample.position.y - RiverValleyTrailPlan.groundClearance))
                    if error > maximumError {
                        maximumError = error
                        worst = "d=\(distance), lateral=\(lateral), terrain=\(hit.y), road=\(sample.position.y)"
                    }
                    maximumProtrusion = max(maximumProtrusion, hit.y - sample.position.y)
                } else { misses += 1 }
            }
        }
        XCTAssertEqual(misses, 0, "Budget saturation must leave continuous terrain beneath both shoulders and deck")
        XCTAssertLessThan(maximumError, 0.22, worst)
        XCTAssertLessThan(maximumProtrusion, 0.18, "Bound wheel contact error on saturated terrain; dirt and meadow share this surface")
    }

    @MainActor
    func testTraverseDrawCoverageSortedFlowersAndGentleBench() throws {
        let base = CourseGenerator.generate(from: Workout(name: "Traverse coverage", intervals: [
            WorkoutInterval(name: "Endurance", duration: 10_800, startPowerFraction: 0.65)
        ]))
        let build = RiverValleyMeshBuilder.build(for: base)
        let course = build.adaptedCourse
        for instances in [build.data.wildflowerInstances, build.data.lupineInstances] {
            XCTAssertGreaterThan(instances.count, 100)
            for (a, b) in zip(instances, instances.dropFirst()) { XCTAssertLessThanOrEqual(a.params.w, b.params.w) }
        }
        var maximumRimRise: Float = 0
        for distance in stride(from: 900.0, through: course.totalDistance - 1500, by: 20) {
            let s = course.sample(atDistance: distance)
            let u = -s.position.z
            let draw = RiverValleyDrawWindows.range(course: course, u: u, radius: 1256)
            let first = course.sample(atDistance: Double(draw.lowerBound))
            let last = course.sample(atDistance: Double(draw.upperBound))
            if draw.lowerBound > 0 { XCTAssertGreaterThan(first.position.z - s.position.z, 1200) }
            if Double(draw.upperBound) < course.totalDistance { XCTAssertGreaterThan(s.position.z - last.position.z, 1200) }
            for yaw: Float in [-0.7, 0, 0.7] {
                let camera = MetalRideRenderer.computeChaseCamera(riderPosition: s.position, riderTangent: s.tangent,
                    lookPosition: course.sample(atDistance: distance + 34).position, lookYaw: yaw)
                let visible = RiverValleyDrawWindows.visibleRange(course: course, u: u, radius: 1256,
                    minimumBehind: 110, forward: camera.forward, coneHalfAngle: 1.1)
                let low = course.sample(atDistance: Double(visible.lowerBound))
                let high = course.sample(atDistance: Double(visible.upperBound))
                let heading = atan2(camera.forward.x, -camera.forward.z)
                for angle in stride(from: Float(-1), through: 1, by: 0.1) {
                    let rayU = -camera.camPos.z + cos(heading + angle) * 1110
                    if rayU >= 0 && rayU <= -course.samples.last!.position.z {
                        XCTAssertGreaterThanOrEqual(rayU, -low.position.z - 0.1)
                        XCTAssertLessThanOrEqual(rayU, -high.position.z + 0.1)
                    }
                }
            }
            if distance.truncatingRemainder(dividingBy: 8000) < 900 || distance.truncatingRemainder(dividingBy: 8000) > 1850 { continue }
            let near = build.terrain.evaluate(sample: s, side: -1, lateralDist: 38, lateralDir: SIMD3<Float>(1, 0, 0))
            let far = build.terrain.evaluate(sample: s, side: -1, lateralDist: 68, lateralDir: SIMD3<Float>(1, 0, 0))
            maximumRimRise = max(maximumRimRise, far.position.y - near.position.y)
        }
        XCTAssertLessThan(maximumRimRise, 30, "Valley-side bench must not release into a sheer artificial rim wall")
    }

    func testAlternatingRideContainsBankfullWaterAtRenderedBanks() throws {
        var intervals: [WorkoutInterval] = []
        for index in 0..<40 {
            intervals.append(WorkoutInterval(name: "Hard \(index)", duration: 120, startPowerFraction: 1.18))
            intervals.append(WorkoutInterval(name: "Easy \(index)", duration: 150, startPowerFraction: 0.42))
        }
        let base = CourseGenerator.generate(from: Workout(name: "Alternating bank probe", intervals: intervals))
        let build = RiverValleyMeshBuilder.build(for: base)
        let mesh = build.data.terrainMesh
        let water = build.terrain.buildIndexedWaterMesh(includeRemoteChannels: true, terrainMesh: mesh)
        var maximumUphillStep: Float = 0
        for i in stride(from: 0, to: water.vertices.count - 9, by: 5) {
            let a = water.vertices[i + 2].position
            let b = water.vertices[i + 7].position
            let horizontal = simd_distance(SIMD2<Float>(a.x, a.z), SIMD2<Float>(b.x, b.z))
            if horizontal < 25 && b.z > a.z + 0.02 {
                maximumUphillStep = max(maximumUphillStep, b.y - a.y)
            }
        }
        XCTAssertLessThanOrEqual(maximumUphillStep, 0.02, "Rendered channels must remain downhill through junction blends")
        var folded = 0
        for i in stride(from: 0, to: water.indices.count, by: 3) {
            let a = water.vertices[Int(water.indices[i])].position
            let b = water.vertices[Int(water.indices[i + 1])].position
            let c = water.vertices[Int(water.indices[i + 2])].position
            let centroid = SIMD2<Float>((a.x + b.x + c.x) / 3, (a.z + b.z + c.z) / 3)
            // Junction arms deliberately overlap under their rounded pool caps.
            let inPool = build.terrain.confluences.contains { simd_distance($0.position, centroid) < 100 }
            if !inPool && simd_cross(b - a, c - a).y < -0.0001 {
                folded += 1
                if folded <= 4 { print("FOLD indices=\(water.indices[i]),\(water.indices[i+1]),\(water.indices[i+2]) points=\(a),\(b),\(c)") }
            }
        }
        XCTAssertEqual(folded, 0, "Water ribbons outside overlapping junction pools must not fold at curved banks")
        var checked = 0
        var bad = 0
        var maximumDrop: Float = 0
        for i in stride(from: 0, to: water.vertices.count - 4, by: 5) {
            let center = water.vertices[i + 2]
            let u = -center.position.z
            if u < 200 || u > -build.adaptedCourse.samples.last!.position.z - 100 { continue }
            if build.terrain.confluences.contains(where: { simd_distance($0.position, SIMD2<Float>(center.position.x, center.position.z)) < 100 }) { continue }
            for side in [0, 4] {
                let outer = water.vertices[i + side]
                let bank = water.vertices[i + (side == 0 ? 1 : 3)]
                let point = SIMD2<Float>(outer.position.x, outer.position.z)
                let d = build.terrain.approximateCourseDistance(at: -point.y)
                guard let ground = mesh.sampleSurface(at: point, nearCourseDist: d, searchMargin: 80) else { continue }
                checked += 1
                let drop = bank.position.y - ground.y
                maximumDrop = max(maximumDrop, drop)
                if drop > 0.5 {
                    bad += 1
                    if bad <= 8 {
                        let analytic = build.terrain.evaluateWorldPoint(sample: build.adaptedCourse.sample(atDistance: Double(d)), worldXZ: point)
                        print("BANK u=\(u) outerU=\(-point.y) bankY=\(bank.position.y) ground=\(ground.y) analytic=\(analytic.position.y) width=\(bank.extra.z) outer=\(point)")
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 1000)
        XCTAssertEqual(bad, 0, "Bankfull edges must meet dry rendered banks; max drop \(maximumDrop)")
    }
}
