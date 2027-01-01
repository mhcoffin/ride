import Metal
import XCTest
import simd
@testable import Ride
@testable import RideWorld

final class RiverValleyShaderTests: XCTestCase {
    private func probe(_ source: String, count: Int, profile: RiverValleyFloorProfile, input: [SIMD4<Float>] = []) throws -> [SIMD4<Float>] {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let library = try device.makeLibrary(source: RideShaders.source + "\n" + source, options: nil)
        let function = try XCTUnwrap(library.makeFunction(name: "riverValleyProbe"))
        let pipeline = try device.makeComputePipelineState(function: function)
        let output = try XCTUnwrap(device.makeBuffer(length: count * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared))
        let command = try XCTUnwrap(device.makeCommandQueue()?.makeCommandBuffer())
        let encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(output, offset: 0, index: 0)
        var profileCopy = profile
        encoder.setBytes(&profileCopy, length: MemoryLayout<RiverValleyFloorProfile>.stride, index: 1)
        if !input.isEmpty {
            input.withUnsafeBytes { bytes in encoder.setBytes(bytes.baseAddress!, length: bytes.count, index: 2) }
        }
        encoder.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: min(32, count), height: 1, depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertNil(command.error)
        let pointer = output.contents().bindMemory(to: SIMD4<Float>.self, capacity: count)
        return Array(UnsafeBufferPointer(start: pointer, count: count))
    }

    func testRangeHasAlpineFlanksAndMatchesTheCloudySkyAtTheDissolveEdge() throws {
        let code = """
        kernel void riverValleyProbe(device float4* output [[buffer(0)]], constant RiverValleyFloorProfile& profile [[buffer(1)]], uint id [[thread_position_in_grid]]) {
            float offsets[5] = {-3500.0, -2500.0, 0.0, 2500.0, 3500.0};
            float u = 48280.32;
            float2 p = float2(riverValleyAxis(u) + offsets[id], -u);
            float full = riverValleyRangeHeight(p, 5000.0, profile);
            float2 nearP = float2(riverValleyAxis(u) + offsets[id] * 0.3, -u);
            float nearHeight = riverValleyRangeHeight(nearP, 1050.0, profile);
            float3 camera = float3(riverValleyAxis(47000.0), 60.0, -47000.0);
            float3 ray = normalize(float3(-0.5 + float(id) * 0.25, 0.35, -0.8));
            float3 sun = normalize(float3(0.62, 0.58, -0.52));
            float2 pixel = float2(100.0 + float(id), 200.0);
            float ign = fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715))));
            float3 sky = evalRiverValleySkyBackdrop(ray, camera, sun, 12.4, ign, profile);
            float3 dissolved = naturalAtmosphericFog(float3(0.3), 1120.0, camera + ray * 1120.0, camera, sun, true, profile, 12.4, pixel);
            output[id] = float4(full, nearHeight, length(sky - dissolved), 0.0);
        }
        """
        let heights = try probe(code, count: 5, profile: RiverValleyFloorProfile())
        XCTAssertLessThan(heights[2].x, 300)
        XCTAssertGreaterThan(max(heights[0].x, heights[1].x), 800)
        XCTAssertGreaterThan(max(heights[3].x, heights[4].x), 800)
        for value in heights {
            XCTAssertLessThan(value.y, 150, "Alpine relief must not start as a slab at the near plane")
            XCTAssertLessThan(value.z, 0.001, "Dissolved terrain and cloudy sky must agree")
        }
    }

    @MainActor
    func testMountainSilhouetteFindsTheSameRidgesAsDenseSampling() throws {
        try checkSilhouettes(duration: 14_400, power: 0.65, positions: [47_000], yaws: [0])
    }

    @MainActor
    func testApproachSilhouetteResolvesThinRidgeTops() throws {
        try checkSilhouettes(duration: 14_400, power: 0.65,
            positions: [36_000, 40_000], yaws: [-0.92, 0], referenceStep: 12.5)
    }

    @MainActor
    func testApproachSilhouettesDuringThresholdClimbs() throws {
        try checkSilhouettes(duration: 14_400, power: 1.05,
            positions: [32_000, 34_000, 36_000, 38_000, 40_000], yaws: [-0.5, 0, 0.5])
    }

    @MainActor
    func testSilhouettesAcrossGlancesAndLongContinuation() throws {
        try checkSilhouettes(duration: 21_600, power: 0.65,
            positions: [0, 22_000, 28_000, 40_000, 47_000, 48_280, 55_000, 65_000, 85_000], yaws: [-0.92, 0, 0.92])
    }

    @MainActor
    private func checkSilhouettes(duration: Double, power: Double, positions: [Float], yaws: [Float], referenceStep: Float = 50) throws {
        let workout = Workout(name: "Silhouette probe", intervals: [WorkoutInterval(name: "Ride", duration: duration, startPowerFraction: power)])
        let course = CourseGenerator.generate(from: workout, sampleStep: 2)
        let terrain = RiverValleyTerrain.generate(for: course)
        let route = terrain.adaptedCourse
        var input: [SIMD4<Float>] = []
        var labels: [String] = []
        for u in positions {
            let rider = try XCTUnwrap(route.samples.min { abs(-$0.position.z - u) < abs(-$1.position.z - u) })
            for yaw in yaws {
                let camera = MetalRideRenderer.computeChaseCamera(riderPosition: rider.position, riderTangent: rider.tangent, lookPosition: route.sample(atDistance: rider.distance + 34).position, lookYaw: yaw)
                let right = simd_normalize(simd_cross(camera.forward, SIMD3<Float>(0, 1, 0)))
                let up = simd_normalize(simd_cross(right, camera.forward))
                let fov: Float = 62 + Float(max(0, min(1, (rider.speed - 7.5) / 10))) * 9
                input.append(contentsOf: [SIMD4<Float>(camera.camPos, 0), SIMD4<Float>(camera.forward, 0), SIMD4<Float>(right, 0), SIMD4<Float>(up, 0), SIMD4<Float>(tan(fov * .pi / 360), 1200.0 / 760.0, 0, 0)])
                labels.append("u=\(u), yaw=\(yaw), power=\(power)")
            }
        }
        let referenceCount = Int(70_800 / referenceStep) + 1
        let code = """
        kernel void riverValleyProbe(device float4* output [[buffer(0)]], constant RiverValleyFloorProfile& profile [[buffer(1)]], constant float4* input [[buffer(2)]], uint id [[thread_position_in_grid]]) {
            uint cameraID = id / 7200;
            uint local = id % 7200;
            float2 pixel = float2(float(local % 120) * 10.0 + 5.0, float(local / 120) * 10.0 + 5.0);
            float2 ndc = float2(pixel.x / 1200.0 * 2.0 - 1.0, 1.0 - pixel.y / 760.0 * 2.0);
            float3 camera = input[cameraID * 5].xyz;
            float3 ray = normalize(input[cameraID * 5 + 1].xyz + input[cameraID * 5 + 2].xyz * ndc.x * input[cameraID * 5 + 4].x * input[cameraID * 5 + 4].y + input[cameraID * 5 + 3].xyz * ndc.y * input[cameraID * 5 + 4].x);
            float actual = riverValleyRangeIntersection(ray, camera, profile);
            float dense = 0.0;
            // Compare inside the production marcher's roughly 71.87 km horizon.
            for (int sample = 0; sample < \(referenceCount); ++sample) {
                float distance = 1050.0 + \(referenceStep) * float(sample);
                if (riverValleyRayGap(ray, camera, distance, profile) < 0.0) { dense = distance; break; }
            }
            output[id] = float4(actual, dense, ray.y, 0.0);
        }
        """
        let values = try probe(code, count: 7200 * labels.count, profile: RiverValleyBackdrop(terrain: terrain).profile, input: input)
        for cameraID in labels.indices {
            var denseHits = 0
            var misses = 0
            var late = 0
            for value in values[(cameraID * 7200)..<((cameraID + 1) * 7200)] where value.y > 0 && value.z >= -0.28 {
                denseHits += 1
                if value.x <= 0 { misses += 1 }
                if value.x > value.y + 100 { late += 1 }
            }
            XCTAssertGreaterThan(denseHits, 100, labels[cameraID])
            XCTAssertEqual(misses, 0, "A coarse step or sky cutoff must not skip a visible ridge: \(labels[cameraID])")
            XCTAssertEqual(late, 0, "Refinement must find the first ridge: \(labels[cameraID])")
        }
    }

    func testAnalyticRangeNormalsMatchHeightfieldDifferences() throws {
        let code = """
        kernel void riverValleyProbe(device float4* output [[buffer(0)]], constant RiverValleyFloorProfile& profile [[buffer(1)]], uint id [[thread_position_in_grid]]) {
            float u = 18000.0 + float(id / 12) * 5000.0;
            float2 p = float2(riverValleyAxis(u) - 400.0 - float(id % 12) * 2800.0, -u);
            float eps = 0.5;
            float dx = riverValleyRangeHeight(p + float2(eps, 0), 3800.0, profile) - riverValleyRangeHeight(p - float2(eps, 0), 3800.0, profile);
            float dz = riverValleyRangeHeight(p + float2(0, eps), 3800.0, profile) - riverValleyRangeHeight(p - float2(0, eps), 3800.0, profile);
            float3 numeric = normalize(float3(-dx, 2.0 * eps, -dz));
            float3 analytic = riverValleyRangeNormal(p, 3800.0, profile);
            output[id] = float4(dot(numeric, analytic), length(analytic), riverValleyAxis(u), u);
        }
        """
        for value in try probe(code, count: 96, profile: RiverValleyFloorProfile()) {
            XCTAssertGreaterThan(value.x, 0.995, "Exact derivatives must preserve the heightfield's lighting")
            XCTAssertEqual(value.y, 1, accuracy: 0.0001)
            XCTAssertEqual(value.z, RiverValleyWatershed.routeAxisX(at: value.w), accuracy: 24.1, "The distant valley follows the broad course bend within its small channel meanders")
        }
    }

    @MainActor
    func testWorldFloorDoesNotMoveAtEffortTransitionsOrDropAfterTheRange() throws {
        let intervals: [WorkoutInterval] = (0..<40).flatMap { index in
            [WorkoutInterval(name: "Hard \(index)", duration: 120, startPowerFraction: 1.18), WorkoutInterval(name: "Easy \(index)", duration: 150, startPowerFraction: 0.42)]
        }
        let terrain = RiverValleyTerrain.generate(for: CourseGenerator.generate(from: Workout(name: "Anchoring probe", intervals: intervals), sampleStep: 1))
        let route = terrain.adaptedCourse
        let a = route.sample(atTime: 2427), b = route.sample(atTime: 2428)
        let p = a.position + simd_normalize(SIMD3<Float>(a.tangent.x, 0, a.tangent.z)) * 5_000
        let input: [SIMD4<Float>] = [SIMD4<Float>(a.position, 0), SIMD4<Float>(b.position, 0), SIMD4<Float>(p, 0)]
        let profile = RiverValleyBackdrop(terrain: terrain).profile
        let code = """
        kernel void riverValleyProbe(device float4* output [[buffer(0)]], constant RiverValleyFloorProfile& profile [[buffer(1)]], constant float4* input [[buffer(2)]], uint id [[thread_position_in_grid]]) {
            float3 p = input[2].xyz;
            float a = riverValleyRangeHeight(p.xz, distance(p, input[0].xyz), profile);
            float b = riverValleyRangeHeight(p.xz, distance(p, input[1].xyz), profile);
            output[0] = float4(a, b, riverValleyFloorHeight(65000.0, profile), riverValleyFloorHeight(60000.0, profile));
        }
        """
        let value = try XCTUnwrap(probe(code, count: 1, profile: profile, input: input).first)
        XCTAssertEqual(value.x, value.y, accuracy: 0.01, "The same world point cannot jump with local workout grade")
        XCTAssertEqual(value.z, profile.height(at: 65_000), accuracy: 0.01, "Swift and Metal profile packing must agree")
        XCTAssertGreaterThan(value.z, value.w, "Continuation uses its world elevation, not the earlier range floor")
        XCTAssertEqual(value.z, terrain.valleyFloorY(at: 65_000), accuracy: 150)
    }
}
