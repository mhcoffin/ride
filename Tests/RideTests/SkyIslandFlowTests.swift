import Metal
import XCTest
import simd
@testable import Ride
@testable import RideWorld

final class SkyIslandFlowTests: XCTestCase {
    func testFlowCoordinatesFromPondThroughWaterfall() throws {
        let build = SkyIslandsMeshBuilder.build(for: CourseGenerator.generate(from: .arcadeShowcase))
        func vertices(_ chunk: SkyMeshChunk) -> ArraySlice<RideVertex> {
            build.effectsVertices[chunk.vertexStart..<(chunk.vertexStart + chunk.vertexCount)]
        }
        let falls = build.effectsChunks.filter { build.effectsVertices[$0.vertexStart].extra.x == 0 }
        var primary = 0
        for chunk in build.islandWaterChunks {
            let water = vertices(chunk)
            let stream = water.filter { $0.extra.y == 1 }
            guard !stream.isEmpty else { continue }
            let pond = water.filter { $0.extra.y == 0 }
            let start = stream.filter { $0.uv.y == 0 }
            XCTAssertEqual(Set(start.map(\.uv.x)), [0, 0.5, 1])
            for v in start {
                let mate = try XCTUnwrap(pond.first { $0.position == v.position })
                XCTAssertEqual(mate.extra.z, v.extra.z)
                XCTAssertEqual(mate.uv.x, v.uv.x == 0.5 ? 0.45 : 1)
                XCTAssertEqual(v.color.x, -v.extra.w)
            }
            let fall = try XCTUnwrap(falls.dropFirst(primary).first)
            primary += 1
            let lip = stream.filter { $0.uv.y == 1 }
            let top = vertices(fall).filter { $0.uv.y == 0 }
            XCTAssertEqual(Set(lip.map(\.uv.x)), [0, 0.5, 1])
            for v in lip {
                let mate = try XCTUnwrap(top.first { $0.position == v.position })
                XCTAssertEqual(mate.extra.z, v.extra.z)
                XCTAssertEqual(v.color.w, 0)
                XCTAssertEqual(v.color.x, 0)
                XCTAssertEqual(mate.color, v.color)
            }

            // Texture travel still follows the individual bank, so the foam
            // does not stretch when a ledge pushes one side of a row outward.
            for x: Float in [0, 0.5, 1] {
                var previous = try XCTUnwrap(top.first { $0.uv.x == x })
                for v in vertices(fall) where v.uv.x == x && v.uv.y > previous.uv.y {
                    let step = simd_distance(previous.position, v.position)
                    XCTAssertEqual(previous.color.w - v.color.w, step, accuracy: 0.001)
                    previous = v
                }
            }

            // A bank pushed out past a ledge must not advance into the mist
            // while the center is still flowing over the crest.
            for strip in [stream, Array(vertices(fall))] {
                var previous = try XCTUnwrap(strip.first { $0.uv.x == 0.5 })
                var metersByRow: [Float: Float] = [:]
                for v in strip {
                    if let meters = metersByRow[v.uv.y] {
                        XCTAssertEqual(v.color.x, meters)
                    }
                    metersByRow[v.uv.y] = v.color.x
                    if v.uv.x == 0.5 && v.uv.y > previous.uv.y {
                        let step = simd_distance(previous.position, v.position)
                        XCTAssertEqual(v.color.x - previous.color.x, step, accuracy: 0.001)
                        previous = v
                    }
                }
                XCTAssertEqual(previous.uv.y, 1)
            }
        }
        XCTAssertGreaterThan(primary, 0)
        XCTAssertEqual(primary, build.field.islands.filter(\.hasWaterfall).count)
        XCTAssertGreaterThan(falls.count, primary)
        for secondary in falls.dropFirst(primary) {
            XCTAssertTrue(vertices(secondary).allSatisfy { $0.color.w == 1 })
        }
    }

    func testWaterShadingAtBothJoinsAndClockWrap() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let probe = """
        kernel void sampleCrest(device float4 *out [[buffer(0)]], uint i [[thread_position_in_grid]]) {
            float u = (float(i) + 0.5) / 32.0;
            for (int j = 0; j < 8; ++j) {
                bool fall = j == 1 || j == 7;
                bool pond = j == 4;
                WorldOut v = {};
                v.viewDist = j == 6 ? 2150.0 : 27.0;
                v.localPos = float3(u * 18.0, 0, 12);
                v.color = float4(j == 5 ? -245.0 : 0.0, (u - 0.5) * 18.0, 18, j == 7 ? 1.0 : 0.0);
                v.extra = float4(fall ? 0 : 6, fall || pond ? 0 : 1, 1.21, fall ? 95.0 : 245.0);
                v.uv = float2(pond ? 0.45 + abs(u - 0.5) * 1.1 : u, fall || j == 5 ? 0 : 1);
                float t = j == 2 ? 127.99999 : (j == 3 ? 128.0 : 3.25);
                out[8*i+j] = skyIslandWater(v, fall ? 0 : 6, t,
                    normalize(float3(0.3, 0.5, 1)), normalize(float3(1, 1, -1)), 0.8, 0.2, 0.9, float3(1));
            }
        }
        """
        let library = try device.makeLibrary(source: "\(RideShaders.source)\n\(probe)", options: nil)
        let fn = try XCTUnwrap(library.makeFunction(name: "sampleCrest"))
        let pipeline = try device.makeComputePipelineState(function: fn)
        let output = try XCTUnwrap(device.makeBuffer(length: 256 * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared))
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let command = try XCTUnwrap(queue.makeCommandBuffer())
        let encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(output, offset: 0, index: 0)
        let grid = MTLSize(width: 32, height: 1, depth: 1)
        encoder.dispatchThreads(grid, threadsPerThreadgroup: grid)
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        let values = output.contents().bindMemory(to: SIMD4<Float>.self, capacity: 256)
        var motion: Float = 0
        for i in stride(from: 0, to: 256, by: 8) {
            XCTAssertLessThan(simd_distance(values[i], values[i + 1]), 0.0001)
            XCTAssertLessThan(simd_distance(values[i + 2], values[i + 3]), 0.015)
            XCTAssertLessThan(simd_distance(values[i + 4], values[i + 5]), 0.0001)
            XCTAssertEqual(values[i + 6].w, 0)
            XCTAssertGreaterThan(values[i + 7].w, 0)
            motion += simd_distance(values[i], values[i + 3])
        }
        XCTAssertGreaterThan(values[128].w, 0.9)
        XCTAssertGreaterThan(motion / 32, 0.08)
    }
}
