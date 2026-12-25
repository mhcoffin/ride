import Metal
import XCTest
import simd
@testable import Ride
@testable import RideWorld

final class SkyIslandOutcropTests: XCTestCase {
    func testRockValueIsContinuousAcrossTetrahedronDiagonal() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let probe = """
        kernel void sampleRockDiagonal(device float *out [[buffer(0)]], uint i [[thread_position_in_grid]]) {
            float3 p = float3(1.5, 2.5, 3.5);
            p.x += (float(i) - 1.0) * 0.0001;
            out[i] = islandFacet(p).w;
        }
        """
        let lib = try device.makeLibrary(source: "\(RideShaders.source)\n\(probe)", options: nil)
        let fn = try XCTUnwrap(lib.makeFunction(name: "sampleRockDiagonal"))
        let pipeline = try device.makeComputePipelineState(function: fn)
        let output = try XCTUnwrap(device.makeBuffer(length: 3 * MemoryLayout<Float>.stride, options: .storageModeShared))
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let command = try XCTUnwrap(queue.makeCommandBuffer())
        let encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(output, offset: 0, index: 0)
        encoder.dispatchThreads(MTLSize(width: 3, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 3, height: 1, depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        let values = output.contents().bindMemory(to: Float.self, capacity: 3)
        XCTAssertEqual(values[0], values[1], accuracy: 0.0002)
        XCTAssertEqual(values[2], values[1], accuracy: 0.0002)
    }

    func testSprayStaysNearWaterfallsAndOutcropsClearStructuresAndSmallHulls() throws {
        let built = SkyIslandsMeshBuilder.build(for: CourseGenerator.generate(from: .arcadeShowcase))
        let wet = try XCTUnwrap(built.field.islands.first { $0.hasWaterfall && $0.sizeTier == .mega })
        let lip = wet.brookSample(atU: 1).centerXZ
        let spray = SkyIslandOutcrops.Spray(wet)
        XCTAssertGreaterThan(spray.wetness(at: SIMD3(lip.x, -4, lip.y)), 0.9)
        XCTAssertEqual(spray.wetness(at: SIMD3(lip.x * 0.3, -10, lip.y * 0.3)), 0)

        var dryVertices = 0, smallVertices = 0, nearStructures = 0
        for (island, chunk) in zip(built.field.islands, built.islandChunks) {
            let range = chunk.vertexStart..<(chunk.vertexStart + chunk.vertexCount)
            let source = built.islandVertices[range]
            if !island.hasWaterfall && island.secondaryWaterfalls.isEmpty {
                for v in source where v.extra.x == 7 && v.extra.w >= 0.5 {
                    dryVertices += 1
                    XCTAssertEqual(v.color.w, 1)
                }
            }
            if smallVertices == 0 && island.sizeTier == .small {
                let mesh = source.withUnsafeBufferPointer {
                    SkyIslandOutcrops.build(island: island, source: $0, eye: island.worldPosition, water: [])
                }
                for v in mesh {
                    let q = v.position - island.worldPosition
                    XCTAssertLessThan(hypot(q.x, q.z), island.hullRadius(atLocalY: q.y))
                }
                smallVertices += mesh.count
            }
            if nearStructures == 0, let structure = island.structures.first(where: { $0.kind.isMasonry }) {
                let center = structure.centerXZ
                let eye = island.worldPosition + SIMD3(center.x + structure.radius, structure.baseLocalY, center.y)
                let top = source.filter { $0.extra.x == 7 && $0.extra.w < 0.5 }
                let mesh = top.withUnsafeBufferPointer {
                    SkyIslandOutcrops.build(island: island, source: $0, eye: eye, water: [])
                }
                for v in mesh {
                    let q = v.position - island.worldPosition
                    XCTAssertNil(island.structureCeilingLocalY(localX: q.x, localZ: q.z))
                    if simd_distance(SIMD2(q.x, q.z), center) < structure.radius + 12 { nearStructures += 1 }
                }
            }
        }
        XCTAssertGreaterThan(dryVertices, 0)
        XCTAssertGreaterThan(smallVertices, 0)
        XCTAssertGreaterThan(nearStructures, 0)
    }

    func testClustersUseEmittedFacesAndStayStableAcrossPatchChanges() throws {
        let built = SkyIslandsMeshBuilder.build(for: CourseGenerator.generate(from: .arcadeShowcase))
        let island = try XCTUnwrap(built.field.islands.first { $0.archetype == .terracedCascades })
        let index = try XCTUnwrap(built.field.islands.firstIndex { $0.id == island.id })
        let chunk = built.islandChunks[index]
        let end = chunk.vertexStart + chunk.vertexCount
        let source = Array(built.islandVertices[chunk.vertexStart..<end])
        let angle: Float = -0.6
        let radius = island.rimEnvelopeRadius(atAngle: angle)
        let eye = island.worldPosition + SIMD3<Float>(cos(angle) * radius, 0, sin(angle) * radius)
        func patch(_ center: SIMD3<Float>, avoiding water: [SkyIslandOutcrops.TriangleBounds] = []) -> [RideVertex] {
            source.withUnsafeBufferPointer {
                SkyIslandOutcrops.build(island: island, source: $0, eye: center, water: water)
            }
        }
        let mesh = patch(eye)
        XCTAssertFalse(mesh.isEmpty)
        XCTAssertTrue(mesh.contains { $0.color.w == -2 }, "Expect vegetation on dry ledges")
        XCTAssertTrue(patch(eye + SIMD3(0, 800, 0)).isEmpty)
        func anchor(_ v: RideVertex) -> SIMD3<Float> { SIMD3(v.color.x, v.color.y, v.color.z) }
        func visible(_ v: RideVertex) -> Bool { simd_distance(eye, anchor(v)) < 38 }
        let nearby = mesh.filter(visible)
        XCTAssertFalse(nearby.isEmpty)
        let shifted = patch(eye + SIMD3(10, 0, 0)).filter(visible)
        XCTAssertEqual(nearby.map(\.position), shifted.map(\.position))
        XCTAssertEqual(nearby.map(\.normal), shifted.map(\.normal))

        var upper = false, skirt = false
        for root in Set(nearby.map(anchor)) {
            var attached = false
            for i in stride(from: 0, to: source.count, by: 3) where source[i].extra.x == 7 {
                let a = source[i].position
                let u = source[i + 1].position - a, v = source[i + 2].position - a
                let cross = simd_cross(u, v)
                let area = simd_length(cross)
                guard area > 0.01 else { continue }
                let n = cross / area
                let p = root - a
                guard abs(simd_dot(p, n)) < 0.002 else { continue }
                let s = simd_dot(simd_cross(p, v), n) / area
                let t = simd_dot(simd_cross(u, p), n) / area
                guard min(s, t, 1 - s - t) > -0.001 else { continue }
                attached = true
                if source[i].extra.w < 0.5 { upper = true } else { skirt = true }
                break
            }
            XCTAssertTrue(attached)
        }
        XCTAssertTrue(upper && skirt)
        for vertex in nearby {
            let q = vertex.position - island.worldPosition
            XCTAssertLessThan(hypot(q.x, q.z), island.rimEnvelopeRadius(atAngle: atan2(q.z, q.x)))
            XCTAssertLessThan(q.y, island.localSolidTopY(localX: q.x, localZ: q.z))
            XCTAssertGreaterThan(q.y, island.localUndersideFloorY(localX: q.x, localZ: q.z))
            XCTAssertEqual(simd_length(vertex.normal), 1, accuracy: 0.001)
            XCTAssertEqual(vertex.extra.w, island.palette.cliffExtraW)
        }
        let p = anchor(try XCTUnwrap(nearby.first))
        let water = SkyIslandOutcrops.TriangleBounds(p - SIMD3(1, 0, 1), p + SIMD3(1, 0, 1), p + SIMD3(1, 0, -1))
        let dry = patch(eye, avoiding: [water])
        XCTAssertLessThan(dry.count, mesh.count)
        XCTAssertFalse(dry.contains { water.intersects($0.position, radius: 0.5) })
        let survivors = Set(dry.map(anchor))
        XCTAssertEqual(dry.map(\.position), mesh.filter { survivors.contains(anchor($0)) }.map(\.position))
    }
}
