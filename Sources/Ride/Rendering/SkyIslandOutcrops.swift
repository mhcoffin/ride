import Metal
import simd

/// Only build detail inside a small moving sphere. A patch stays valid for 10 m
/// of travel beyond its center because the vertex and shadow passes shrink every
/// cluster to its root by 38 m. No streaming state or mesh copies per island.
struct SkyIslandOutcrops {
    /// Windblown spray near each spillway. Interpolate the falloff on the skirt,
    /// leaving the cliff UVs and the top surface's own moisture channel intact.
    struct Spray {
        private let lips: [(position: SIMD2<Float>, height: Float, drop: Float, width: Float)]
        private let spread: Float

        init(_ island: SkyIsland) {
            var sources = island.secondaryWaterfalls.map { ($0.lipXZ, $0.lipLocalY, $0.drop, $0.width) }
            if island.hasWaterfall {
                let brook = island.brookSample(atU: 1)
                sources.append((brook.centerXZ, brook.waterY, island.waterfallDrop, island.waterfallWidth))
            }
            lips = sources
            spread = min(island.topRadius * 0.28, max(10, island.topRadius * 0.085))
        }

        func wetness(at local: SIMD3<Float>) -> Float {
            var wet: Float = 0
            let p = SIMD2(local.x, local.z)
            for lip in lips where local.y > lip.height - lip.drop - 6 && local.y < lip.height + 12 {
                let distance = simd_distance(p, lip.position)
                let fade = simd_smoothstep(0, spread, spread + lip.width * 0.55 - distance)
                wet = max(wet, fade)
            }
            return wet
        }
    }

    private var center: SIMD3<Float>?
    private var batches: [(origin: SIMD3<Float>, buffer: MTLBuffer)] = []

    mutating func prepare(
        camera: SIMD3<Float>, field: SkyIslandsField, terrain: MTLBuffer, islands: [SkyMeshChunk],
        effects: MTLBuffer, water: [SkyMeshChunk], falls: [SkyMeshChunk]
    ) {
        if let center, simd_length_squared(SkyIslandsField.wrapDelta3D(from: center, to: camera)) < 100 { return }
        center = camera
        batches.removeAll(keepingCapacity: true)
        let vertices = terrain.contents().bindMemory(to: RideVertex.self, capacity: terrain.length / MemoryLayout<RideVertex>.stride)
        let waterVertices = effects.contents().bindMemory(to: RideVertex.self, capacity: effects.length / MemoryLayout<RideVertex>.stride)
        for (island, chunk) in zip(field.islands, islands) {
            let eye = camera - Self.shift(origin: island.worldPosition, camera: camera)
            guard simd_distance(eye, chunk.center) < chunk.boundingRadius + 50 else { continue }
            // Use the emitted water, including secondary falls pushed outward
            // past the analytical lip and the meanders of the stream.
            var exclusion: [TriangleBounds] = []
            for group in [water, falls] {
                for slice in group where simd_distance(slice.center, eye) < slice.boundingRadius + 54 {
                    let start = slice.vertexStart
                    let kind = waterVertices[start].extra.x
                    guard kind == 0 || kind == 6 else { continue }
                    for i in stride(from: start, to: start + slice.vertexCount, by: 3) {
                        let box = TriangleBounds(waterVertices[i].position, waterVertices[i + 1].position, waterVertices[i + 2].position)
                        if box.intersects(eye, radius: 54) { exclusion.append(box) }
                    }
                }
            }
            let source = UnsafeBufferPointer(start: vertices + chunk.vertexStart, count: chunk.vertexCount)
            let mesh = Self.build(island: island, source: source, eye: eye, water: exclusion)
            guard !mesh.isEmpty, let buffer = terrain.device.makeBuffer(
                bytes: mesh, length: mesh.count * MemoryLayout<RideVertex>.stride, options: .storageModeShared
            ) else { continue }
            batches.append((island.worldPosition, buffer))
        }
    }

    private static func shift(origin: SIMD3<Float>, camera: SIMD3<Float>) -> SIMD3<Float> {
        let offset = SkyIslandsField.toroidalShiftXZ(for: origin, near: camera)
        return SIMD3(offset.x, 0, offset.y)
    }

    func draw(_ encoder: MTLRenderCommandEncoder, uniforms: RideUniforms, camera: SIMD3<Float>) {
        guard !batches.isEmpty else { return }
        var u = uniforms
        for (origin, buffer) in batches {
            u.modelMatrix.columns.3 = SIMD4(Self.shift(origin: origin, camera: camera), 1)
            encoder.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: buffer.length / MemoryLayout<RideVertex>.stride)
        }
        u = uniforms
        encoder.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
    }

    /// Broad phase for terrain and conservative exclusion around emitted water triangles.
    struct TriangleBounds {
        let low: SIMD3<Float>
        let high: SIMD3<Float>

        init(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
            low = simd_min(a, simd_min(b, c))
            high = simd_max(a, simd_max(b, c))
        }

        func intersects(_ p: SIMD3<Float>, radius: Float) -> Bool {
            simd_distance_squared(p, simd_clamp(p, low, high)) <= radius * radius
        }
    }

    static func build(
        island: SkyIsland, source: UnsafeBufferPointer<RideVertex>, eye: SIMD3<Float>, water: [TriangleBounds]
    ) -> [RideVertex] {
        var mesh: [RideVertex] = []
        for i in stride(from: 0, to: source.count, by: 3) {
            let a = source[i]
            guard a.extra.x == RideMaterialID.bridge.rawValue else { continue }
            let b = source[i + 1], c = source[i + 2]
            let box = TriangleBounds(a.position, b.position, c.position)
            guard box.intersects(eye, radius: 50) else { continue }
            let ab = b.position - a.position, ac = c.position - a.position
            let cross = simd_cross(ab, ac)
            let twiceArea = simd_length(cross)
            guard twiceArea > 0.1 else { continue }
            let outward = a.normal + b.normal + c.normal
            let normal = simd_dot(cross, outward) < 0 ? -cross / twiceArea : cross / twiceArea
            let cliff = a.extra.w >= 0.5
            guard normal.y > -0.78 else { continue }
            // Each triangle has its own stream. Rejecting a wet or hidden point
            // never changes another cluster when the camera patch is rebuilt.
            var rng = SkyMeshRNG(seed: island.seed &+ UInt64(i) &* 0xd6e8feb86659fd93)
            let density: Float = cliff || normal.y < 0.84 ? 0.056 : 0.014
            let count = min(96, Int(twiceArea * 0.5 * density + rng.nextUnit()))
            for _ in 0..<count {
                let u = sqrt(rng.nextUnit()), v = rng.nextUnit()
                let root = a.position + ab * (u * (1 - v)) + ac * (u * v)
                var rock = SkyMeshRNG(seed: rng.next())
                guard simd_distance_squared(root, eye) < 2500 else { continue }
                let local = root - island.worldPosition
                let size: Float = 0.28 + pow(rock.nextUnit(), 1.65) * (cliff ? 1.65 : 1.28)
                let radius: Float = size * 1.45
                if !cliff {
                    let biome = a.color * (1 - u) + (b.color * (1 - v) + c.color * v) * u
                    if biome.x > 0.5 { continue }
                    // Snow collects below the nominal snowline in sheltered gullies.
                    if island.archetype.hasAlpineSnow && normal.y > 0.55 && local.y + biome.y * 24 > island.snowlineLocalY - 4 { continue }
                    if island.structureCeilingLocalY(localX: local.x, localZ: local.z, padRadius: radius) != nil { continue }
                }
                guard !water.contains(where: { $0.intersects(root, radius: radius + 0.6) }),
                      fits(island, local: local, radius: radius) else { continue }
                let green = normal.y > 0.56 && local.y < island.snowlineLocalY - 12 && rock.nextUnit() < 0.43
                let depth: Float = cliff ? min(1, max(0, -local.y / island.depth)) : 0
                appendCluster(root: root, normal: normal, size: size, green: green, palette: island.palette, depth: depth,
                              rng: &rock, into: &mesh)
            }
        }
        return mesh
    }

    private static func fits(_ island: SkyIsland, local: SIMD3<Float>, radius: Float) -> Bool {
        let p = SIMD2<Float>(local.x, local.z)
        if island.sizeTier == .small {
            let r = simd_length(p) + radius
            for h in [local.y - radius, local.y, local.y + radius] {
                if r > island.hullRadius(atLocalY: h) - 0.2 { return false }
            }
            return true
        }
        // Match the flora clearance probes. The radius includes the longest
        // shelf and leaf tips. Test the center before crossing the footprint.
        let x = SIMD2<Float>(radius, 0), z = SIMD2<Float>(0, radius)
        for q in [p, p + x, p - x, p + z, p - z] {
            if simd_length(q) > island.rimEnvelopeRadius(atAngle: atan2(q.y, q.x)) - 0.35 { return false }
            if local.y + radius > island.localSolidTopY(localX: q.x, localZ: q.y) - 0.3 { return false }
            if local.y - radius < island.localUndersideFloorY(localX: q.x, localZ: q.y) + 0.3 { return false }
        }
        return true
    }

    private static func appendCluster(
        root: SIMD3<Float>, normal n: SIMD3<Float>, size: Float, green: Bool, palette: SkyIslandPalette, depth: Float,
        rng: inout SkyMeshRNG, into mesh: inout [RideVertex]
    ) {
        let axis: SIMD3<Float> = n.y > 0.96 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
        let strike = simd_normalize(simd_cross(axis, n))
        let angle = (rng.nextUnit() - 0.5) * (n.y > 0.85 ? 5 : 0.65)
        let x = strike * cos(angle) + simd_cross(n, strike) * sin(angle)
        let y = simd_cross(n, x)
        let shelf = rng.nextUnit() < 0.47
        let width: Float = shelf ? 0.35 : 0.82
        let rise: Float = shelf ? 0.39 : 0.68
        let height = size * rise * (0.62 + 0.38 * rng.nextUnit())
        let crown = root + n * height + x * (size * (rng.nextUnit() - 0.5) * 0.3)
        let toe = root - n * (size * 0.48)
        let moss: Float = green ? 0.47 : 0.08
        func face(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, plant: Bool = false) {
            let faceN = simd_normalize(simd_cross(b - a, c - a))
            let color = SIMD4<Float>(root, plant ? -2 : -1)
            let extra = SIMD4<Float>(RideMaterialID.bridge.rawValue, plant ? 1 : moss, depth, palette.cliffExtraW)
            for p in [a, b, c] {
                mesh.append(RideVertex(position: p, normal: faceN, color: color, uv: .zero, extra: extra))
            }
        }
        // A skewed, broken prism crosses the source face at its center. Closing
        // the underside also covers projections over the edge of a triangle.
        var base: [SIMD3<Float>] = [], cap: [SIMD3<Float>] = []
        for i in 0..<5 {
            let a = (Float(i) + rng.nextUnit() * 0.36) * (2 * Float.pi / 5)
            let offset = (x * cos(a) + y * (width * sin(a))) * size * (0.76 + rng.nextUnit() * 0.24)
            base.append(root + offset - n * (height * 0.16))
            cap.append(crown + offset * (0.44 + 0.42 * rng.nextUnit()) - n * (height * 0.36 * rng.nextUnit()))
        }
        for i in 0..<5 {
            let j = (i + 1) % 5
            face(base[i], base[j], cap[i])
            face(cap[i], base[j], cap[j])
            face(cap[i], cap[j], crown)
            face(base[j], base[i], toe)
        }
        if green {
            for i in 0..<8 {
                let a = Float(i) * 2.4
                let leaf = x * cos(a) + y * sin(a)
                let w = simd_cross(n, leaf) * (size * 0.049)
                let tip = crown + (n * (0.10 + 0.24 * rng.nextUnit()) + leaf * rng.nextUnit() * 0.28) * size
                let foot = crown - n * (size * 0.06)
                face(foot - w, foot + w, tip, plant: true)
            }
        }
    }
}
