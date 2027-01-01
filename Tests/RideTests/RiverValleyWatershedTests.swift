import AppKit
import XCTest
import simd
@testable import Ride
@testable import RideWorld

final class RiverValleyWatershedTests: XCTestCase {
    private func course(duration: Double = 600, power: Double = 0.65, step: Double = 0.5) -> Course {
        CourseGenerator.generate(from: Workout(name: "Watershed probe", intervals: [
            WorkoutInterval(name: "Ride", duration: duration, startPowerFraction: power)
        ]), sampleStep: step)
    }

    func testFixedCatchmentScaleAndConservationOnShortAndLongWorkouts() throws {
        let short = RiverValleyTerrain.generate(for: course())
        let long = RiverValleyTerrain.generate(for: course(duration: 21_600, step: 2))
        XCTAssertEqual(RiverValleyWatershed.rangeDistance, 30 * 1609.344, accuracy: 0.1)
        XCTAssertEqual(short.branches.count, 11)
        XCTAssertEqual(short.confluences.map(\.u), long.confluences.map(\.u))
        XCTAssertEqual(short.confluences.first?.u, 420)
        let children = Set(short.confluences.flatMap { [$0.upstreamBranchIDs.0, $0.upstreamBranchIDs.1] })
        XCTAssertEqual(children.count, short.branches.count - 1, "Every branch except the outlet joins exactly one parent")
        let byID = Dictionary(uniqueKeysWithValues: short.branches.map { ($0.id, $0) })
        for junction in short.confluences {
            let parent = try XCTUnwrap(byID[junction.downstreamBranchID])
            let a = try XCTUnwrap(byID[junction.upstreamBranchIDs.0])
            let b = try XCTUnwrap(byID[junction.upstreamBranchIDs.1])
            XCTAssertEqual(parent.discharge, a.discharge + b.discharge, accuracy: 0.000001)
            let head = try XCTUnwrap(parent.nodes.first)
            for child in [a, b] {
                let mouth = try XCTUnwrap(child.nodes.last)
                XCTAssertEqual(simd_length(head.pos - mouth.pos), 0, accuracy: 0.0001)
                XCTAssertEqual(head.waterY, mouth.waterY, accuracy: 0.0001)
            }
        }
        let parents = Set(short.confluences.map(\.downstreamBranchID))
        let sources = short.branches.filter { !parents.contains($0.id) }.compactMap { $0.nodes.first }
        XCTAssertEqual(sources.count, 6)
        let sourceXs = sources.map { $0.pos.x }
        XCTAssertEqual(try XCTUnwrap(sourceXs.max()) - XCTUnwrap(sourceXs.min()), RiverValleyWatershed.rangeWidth, accuracy: 0.1)
        for node in sources { XCTAssertEqual(node.u, RiverValleyWatershed.rangeDistance, accuracy: 0.1) }
        for branch in short.branches {
            for pair in zip(branch.nodes, branch.nodes.dropFirst()) {
                XCTAssertGreaterThan(pair.0.waterY, pair.1.waterY)
                XCTAssertGreaterThan(pair.0.u, pair.1.u)
            }
        }
        let outlet = try XCTUnwrap(byID[0]?.nodes.last)
        XCTAssertGreaterThan(outlet.halfW * 2, 30)
        XCTAssertLessThan(RiverValleyWatershed.velocity(of: outlet), 1)
        for branch in short.branches {
            for node in branch.nodes {
                let area = RiverValleyWatershed.flowArea(halfWidth: node.halfW, depth: node.waterY - node.bedY)
                XCTAssertEqual(area * RiverValleyWatershed.velocity(of: node), node.discharge * RiverValleyWatershed.outletDischarge, accuracy: 0.001)
            }
        }
        XCTAssertGreaterThan(-long.adaptedCourse.samples.last!.position.z, RiverValleyWatershed.rangeDistance + 10_000)
        XCTAssertGreaterThan(long.branches.first { $0.id == 7 }!.nodes.first!.u, RiverValleyWatershed.rangeDistance + 10_000)
    }

    func testRenderedJunctionPoolsAndHeadwatersHaveContinuousExposedWater() throws {
        let terrain = RiverValleyTerrain.generate(for: course(duration: 14_400, step: 1))
        let route = terrain.adaptedCourse
        let ground = RiverValleyMeshBuilder.buildSmoothTerrain(course: route, terrain: terrain)
        let water = terrain.buildIndexedWaterMesh(includeRemoteChannels: true)
        var checked = 0
        for junction in terrain.confluences {
            let sample = route.sample(atDistance: Double(junction.courseDistance))
            for dx: Float in [-12, -8, -4, 0, 4, 8, 12] {
                for dz: Float in [-12, -8, -4, 0, 4, 8, 12] {
                    let point = junction.position + SIMD2<Float>(dx, dz)
                    let evaluation = terrain.evaluateWorldPoint(sample: sample, worldXZ: point)
                    guard evaluation.waterDepth > 0.15 else { continue }
                    let bed = try XCTUnwrap(ground.sampleSurface(at: point, nearCourseDist: junction.courseDistance, searchMargin: 40))
                    // Interpolated dry bank triangles may cover the analytic
                    // shoreline. Require water wherever the rendered bed is open.
                    if bed.y >= evaluation.position.y + evaluation.waterDepth - 0.12 { continue }
                    let surface = try XCTUnwrap(waterHeight(at: point, distance: junction.courseDistance, mesh: water))
                    XCTAssertGreaterThan(surface, bed.y - 0.02)
                    XCTAssertEqual(surface, evaluation.position.y + evaluation.waterDepth, accuracy: 0.06)
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 40)
        let parents = Set(terrain.confluences.map(\.downstreamBranchID))
        for branch in terrain.branches where !parents.contains(branch.id) {
            let head = try XCTUnwrap(branch.nodes.first)
            guard head.u <= RiverValleyWatershed.rangeDistance + 1 else { continue }
            let bed = try XCTUnwrap(ground.sampleSurface(at: head.pos, nearCourseDist: head.courseD, searchMargin: 40))
            let surface = try XCTUnwrap(waterHeight(at: head.pos, distance: head.courseD, mesh: water))
            XCTAssertLessThan(bed.y, surface - 0.25, "A source must remain open, including between terrain rings")
        }
        let outlet = try XCTUnwrap(terrain.branches.first { $0.id == 0 }?.nodes.min { abs($0.u - 100) < abs($1.u - 100) })
        let sample = route.sample(atDistance: Double(outlet.courseD))
        let outletBranch = terrain.branches.first { $0.id == 0 }!
        let index = outletBranch.nodes.firstIndex { $0.u == outlet.u }!
        let tangent = simd_normalize(outletBranch.nodes[min(index + 1, outletBranch.nodes.count - 1)].pos - outletBranch.nodes[max(0, index - 1)].pos)
        let across = SIMD2<Float>(-tangent.y, tangent.x)
        var area: Float = 0
        let step = outlet.halfW / 100
        for i in -100..<100 {
            let offset = (Float(i) + 0.5) * step
            let p = outlet.pos + across * offset
            let bed = terrain.evaluateWorldPoint(sample: sample, worldXZ: p).position.y
            area += max(0, outlet.waterY - bed) * step
        }
        XCTAssertEqual(area * RiverValleyWatershed.velocity(of: outlet), RiverValleyWatershed.outletDischarge, accuracy: 0.8)
    }

    private func waterHeight(at p: SIMD2<Float>, distance: Float, mesh: IndexedWaterMesh) -> Float? {
        var result: Float?
        for chunk in mesh.chunks where chunk.minDist <= distance + 40 && chunk.maxDist >= distance - 40 {
            for index in stride(from: chunk.indexStart, to: chunk.indexStart + chunk.indexCount, by: 3) {
                let a = mesh.vertices[Int(mesh.indices[index])].position
                let b = mesh.vertices[Int(mesh.indices[index + 1])].position
                let c = mesh.vertices[Int(mesh.indices[index + 2])].position
                let ab = SIMD2<Float>(b.x - a.x, b.z - a.z)
                let ac = SIMD2<Float>(c.x - a.x, c.z - a.z)
                let delta = p - SIMD2<Float>(a.x, a.z)
                let det = ab.x * ac.y - ab.y * ac.x
                if abs(det) < 0.00001 { continue }
                let v = (delta.x * ac.y - delta.y * ac.x) / det
                let w = (ab.x * delta.y - ab.y * delta.x) / det
                if v < -0.001 || w < -0.001 || v + w > 1.001 { continue }
                let height = a.y + v * (b.y - a.y) + w * (c.y - a.y)
                result = max(result ?? height, height)
            }
        }
        return result
    }

    func testSteepRunningChannelsAreShallowerAndFasterThanTheOutlet() {
        let outlet = RiverValleyWatershed.hydraulicGeometry(discharge: 1, slope: 0.005, maxHalfW: 19)
        let outletSpeed = 38 / RiverValleyWatershed.flowArea(halfWidth: outlet.halfWidth, depth: outlet.depth)
        XCTAssertLessThan(outletSpeed, 0.7)
        for discharge: Float in [0.11, 0.19, 0.33] {
            let gentle = RiverValleyWatershed.hydraulicGeometry(discharge: discharge, slope: 0.005, maxHalfW: 7)
            let steep = RiverValleyWatershed.hydraulicGeometry(discharge: discharge, slope: 0.075, maxHalfW: 7)
            let gentleSpeed = discharge * 38 / RiverValleyWatershed.flowArea(halfWidth: gentle.halfWidth, depth: gentle.depth)
            let steepSpeed = discharge * 38 / RiverValleyWatershed.flowArea(halfWidth: steep.halfWidth, depth: steep.depth)
            XCTAssertLessThan(steep.depth, 0.9)
            XCTAssertLessThan(steep.depth, gentle.depth)
            XCTAssertLessThan(steep.halfWidth, gentle.halfWidth)
            XCTAssertGreaterThan(steepSpeed, gentleSpeed * 2)
            XCTAssertGreaterThan(steepSpeed, outletSpeed * 1.8)
            XCTAssertGreaterThan(steepSpeed, 0.8)
        }
    }

    func testConfluenceOverlapUsesCombinedDownstreamFlow() throws {
        let terrain = RiverValleyTerrain.generate(for: course())
        let junction = try XCTUnwrap(terrain.confluences.first)
        let parent = try XCTUnwrap(terrain.branches.first { $0.id == junction.downstreamBranchID })
        let a = parent.nodes[0], b = parent.nodes[1]
        let target = a.pos + simd_normalize(b.pos - a.pos) * 3.5
        let expected = RiverValleyWatershed.velocity(of: a)
        let water = terrain.buildIndexedWaterMesh()
        let overlapVertices = water.vertices.filter {
            let point = SIMD2<Float>($0.position.x, $0.position.z)
            return simd_distance(point, target) < 0.05
        }
        XCTAssertGreaterThanOrEqual(overlapVertices.count, 2)
        for vertex in overlapVertices {
            XCTAssertGreaterThan(vertex.color.z, expected * 0.85, "Shared-mouth overlaps carry the parent discharge")
        }
    }

    func testDetailedReachCullsRemoteEntitiesAndBankColumnsStayUnique() throws {
        let terrain = RiverValleyTerrain.generate(for: course(duration: 14_400, step: 2))
        var boulders: [NatureInstance] = []
        terrain.populateRiverBoulders(into: &boulders)
        XCTAssertFalse(boulders.isEmpty)
        for boulder in boulders {
            let p = boulder.positionAndScale
            XCTAssertLessThan(abs(p.x - RiverValleyTerrain.valleyCenterX(at: -p.z)), 1_450)
        }
        let channels = terrain.extractWildlifeWaterChannels()
        XCTAssertFalse(channels.isEmpty)
        for channel in channels {
            XCTAssertTrue(channel.nodes.allSatisfy { RiverValleyWatershed.isWithinDetailedReach($0.position) })
        }
        let water = terrain.buildIndexedWaterMesh()
        XCTAssertTrue(water.vertices.allSatisfy {
            let p = $0.position
            return abs(p.x - RiverValleyTerrain.valleyCenterX(at: -p.z)) < 1_450
        })
        let samples = [terrain.adaptedCourse.sample(atDistance: 50), terrain.adaptedCourse.sample(atDistance: 200)]
        let rows = RiverValleyTerrainLayout.leftRows(samples: samples, terrain: terrain)
        for sample in samples {
            let row = try XCTUnwrap(rows[sample.distance])
            XCTAssertEqual(row.count, 99)
            for index in 9..<row.count { XCTAssertGreaterThan(row[index - 1].x - row[index].x, 0.009) }
        }
        let camera = terrain.adaptedCourse.sample(atDistance: 300).position
        let backdrop = RiverValleyBackdrop(terrain: terrain)
        XCTAssertEqual(MemoryLayout<RiverValleyFloorProfile>.stride, 272)
        XCTAssertEqual(MemoryLayout<RideUniforms>.offset(of: \.riverFloorProfile), 640)
        XCTAssertEqual(backdrop.profile.height(at: -camera.z), terrain.valleyFloorY(at: -camera.z), accuracy: 40)
    }

    func testRouteFollowsConnectedUpstreamBanksAndKeepsWorkoutMetrics() throws {
        let base = course(duration: 14_400, step: 1)
        let terrain = RiverValleyTerrain.generate(for: base)
        let route = terrain.adaptedCourse
        XCTAssertEqual(route.totalDistance, base.totalDistance)
        XCTAssertEqual(route.totalElevationGain, base.totalElevationGain)
        XCTAssertEqual(route.minElevation, base.minElevation)
        XCTAssertEqual(route.maxElevation, base.maxElevation)
        XCTAssertEqual(route.workoutEndDistance, base.workoutEndDistance)
        let selected: Set<Int> = [0, 1, 3, 7]
        var followed: Set<Int> = []
        for i in stride(from: 0, to: route.samples.count, by: 7) {
            let sample = route.samples[i], original = base.samples[i]
            XCTAssertEqual(sample.time, original.time)
            XCTAssertEqual(sample.distance, original.distance)
            XCTAssertEqual(sample.physicalElevation, original.physicalElevation)
            XCTAssertEqual(sample.grade, original.grade)
            XCTAssertEqual(sample.speed, original.speed)
            XCTAssertEqual(sample.powerFraction, original.powerFraction)
            let u = -sample.position.z
            let branch = try XCTUnwrap(terrain.branches.first { selected.contains($0.id) && $0.nodes.last!.u <= u && $0.nodes.first!.u >= u })
            followed.insert(branch.id)
            let node = try XCTUnwrap(branch.nodes.min { abs($0.u - u) < abs($1.u - u) })
            let horizontalGap = sample.position.x - node.pos.x - node.halfW - node.bankTuck
            XCTAssertGreaterThan(horizontalGap, 10, "The generated route stays on the same connected bank; no bridge is required")
            XCTAssertLessThan(horizontalGap, 520, "Trail must follow a river valley rather than leave the watershed")
            for side: Float in [-1, 1] {
                let verge = terrain.evaluate(sample: sample, side: side, lateralDist: 2.25, lateralDir: sample.right)
                XCTAssertFalse(verge.isUnderwater)
                XCTAssertEqual(verge.position.y, sample.position.y - RiverValleyTrailPlan.groundClearance, accuracy: 0.01)
            }
        }
        XCTAssertEqual(followed, selected)
        for gate in route.gates {
            XCTAssertEqual(gate.position, route.sample(atDistance: gate.distance).position)
        }
    }

    func testReliefIncreasesWithoutAddingGeographicGradeToEffort() throws {
        let easy = RiverValleyTerrain.generate(for: course(power: 0.65))
        let hard = RiverValleyTerrain.generate(for: course(power: 1))
        let easyGrade = easy.adaptedCourse.sample(atTime: 30).tangent.y
        let hardGrade = hard.adaptedCourse.sample(atTime: 30).tangent.y
        XCTAssertGreaterThan(hardGrade, easyGrade + 0.02)
        let recovery = RiverValleyTerrain.generate(for: course(duration: 7_200, power: 0.45, step: 1))
        let settled = recovery.adaptedCourse.samples.filter { $0.time > 1800 && $0.time < 6000 }
        XCTAssertLessThan(settled.map { $0.tangent.y }.max()!, 0.005, "Geological sills cannot impose a steep climb on a recovery workout")
        let terrain = RiverValleyTerrain.generate(for: course(duration: 14_400, step: 2))
        var previous: Float = 0
        for u: Float in [0, 24_000, 48_000] {
            let sample = try XCTUnwrap(terrain.adaptedCourse.samples.min { abs(-$0.position.z - u) < abs(-$1.position.z - u) })
            let p = SIMD2<Float>(RiverValleyTerrain.valleyCenterX(at: u) + 2_000, -u)
            let relief = terrain.evaluateWorldPoint(sample: sample, worldXZ: p).position.y - terrain.valleyFloorY(at: u)
            XCTAssertGreaterThan(relief, previous + 50)
            previous = relief
        }
        XCTAssertGreaterThan(previous, 600)
        let upper = try XCTUnwrap(terrain.adaptedCourse.samples.min { abs(-$0.position.z - 47_000) < abs(-$1.position.z - 47_000) })
        func rightHeight(_ lateral: Float) -> Float {
            let point = SIMD2<Float>(upper.position.x + lateral, upper.position.z)
            return terrain.evaluateWorldPoint(sample: upper, worldXZ: point).position.y
        }
        XCTAssertLessThan((rightHeight(260) - rightHeight(150)) / 110, 0.8, "No amplified near-trail wall")
        XCTAssertLessThan((rightHeight(3_500) - rightHeight(400)) / 3_100, 0.65, "The outer flank must roll off")
        XCTAssertLessThan(rightHeight(3_500) - terrain.valleyFloorY(at: -upper.position.z), 1_800)
        let mesh = RiverValleyMeshBuilder.buildSmoothTerrain(course: terrain.adaptedCourse, terrain: terrain)
        XCTAssertLessThanOrEqual(mesh.ringCount, 6400)
        XCTAssertEqual(mesh.bandCount, 99)
        XCTAssertLessThan(mesh.vertices.count, 1_270_000)
        XCTAssertTrue(mesh.vertices.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite && $0.position.z.isFinite })
    }

    @MainActor
    func testWatershedSnapshotsAcrossStartFoothillsAndRange() throws {
        let directory = ProcessInfo.processInfo.environment["RIDE_WATERSHED_SNAPSHOTS"]
        let base = course(duration: 14_400, step: 1)
        let terrain = RiverValleyTerrain.generate(for: base)
        let renderer = try XCTUnwrap(MetalRideRenderer(engine: nil))
        let root = directory.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let root { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
        for (name, u, yaw): (String, Float, Float) in [("start", 30, 0), ("outlet-junction", 400, 0), ("foothills", 22_000, 0), ("upper-junction", 28_000, 0), ("approach", 36_000, 0), ("approach-glance", 40_000, -0.92), ("mountains", 47_000, 0)] {
            let adapted = try XCTUnwrap(terrain.adaptedCourse.samples.min { abs(-$0.position.z - u) < abs(-$1.position.z - u) })
            let sample = base.sample(atTime: adapted.time)
            let snapshot = RideRenderSnapshot(
                elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
                grade: sample.grade, speedMS: sample.speed, targetWatts: 180, actualWatts: 180,
                ftp: 260, cadenceRPM: 88, zone: sample.zone, style: .riverValley,
                isPaused: false, visualTime: 12.4, wildlifeDensities: .uniform(0.85),
                sectionMarkerStyle: .roadSign, ergControlMode: .strictERG, intensityBias: 1, lookYaw: yaw
            )
            let image = try XCTUnwrap(renderer.renderSnapshot(course: base, snapshot: snapshot, width: 1200, height: 760))
            let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
            XCTAssertEqual(rep.pixelsWide, 1200)
            XCTAssertEqual(rep.pixelsHigh, 760)
            if let root {
                let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                try png.write(to: root.appendingPathComponent("\(name).png"))
            }
        }
    }
}
