import Foundation
import simd
import RideWorld

/// Instanced underwater flora archetypes rendered in Kelp World (culled strictly `< 250 m` before Near->Far LOD switch).
package enum KelpFloraArchetype: Int, CaseIterable, Sendable {
    case giantKelpTall = 0
    case giantKelpMedium = 1
    case bullKelp = 2
    case tableCoral = 3
    case staghornCoral = 4
    case brainCoralAndSponge = 5
    case seaFan = 6
    case tubeWorms = 7

    /// True for tall kelp / flexible fronds that cast shadows in Cascades 0–1 (excluded from Cascade 2).
    package var castsKelpShadow: Bool {
        switch self {
        case .giantKelpTall, .giantKelpMedium, .bullKelp, .tableCoral, .staghornCoral, .brainCoralAndSponge:
            return true
        case .seaFan, .tubeWorms:
            return false
        }
    }

    /// Base footprint radius in local mesh units for slope-aware perimeter grounding.
    package var baseFootprintRadius: Float {
        switch self {
        case .giantKelpTall, .giantKelpMedium: return 0.45
        case .bullKelp: return 0.35
        case .tableCoral: return 0.50
        case .staghornCoral: return 0.55
        case .brainCoralAndSponge: return 1.55
        case .seaFan: return 0.40
        case .tubeWorms: return 0.85
        }
    }
}

/// GPU-ready 32-byte instanced flora transform matching Metal `NatureInstance` (`vBuf(2)`).
package struct KelpFloraInstance: Sendable, Equatable {
    /// `xyz` = canonical seabed-grounded world position in `[-1600, +1600)`, `w` = uniform scale (for coral) or radial scale (for kelp).
    package var positionAndScale: SIMD4<Float>
    /// `x` = yaw (rad), `y` = hueShift (`-1...1`), `z` = swayPhase (`0...2π`), `w` = verticalHeightScale (for kelp) or `0`.
    package var params: SIMD4<Float>

    package init(positionAndScale: SIMD4<Float>, params: SIMD4<Float>) {
        self.positionAndScale = positionAndScale
        self.params = params
    }
}

/// Range of contiguous `KelpFloraInstance` entries for one `(chunk, archetype)` pair.
package struct KelpChunkFloraSlice: Sendable, Equatable {
    package let archetype: KelpFloraArchetype
    package let instanceStart: Int
    package let instanceCount: Int
}

/// Complete procedural underwater flora geometry + per-chunk toroidal instance slices.
/// (Omit `: Sendable` because `RideVertex` in `RideWorld` is non-Sendable.)
package struct KelpFloraBuild {
    package let vertices: [RideVertex]
    package let archetypeRanges: [KelpFloraArchetype: (vertexStart: Int, vertexCount: Int)]
    package let instances: [KelpFloraInstance]
    /// 256 entries matching the 16×16 `KelpTerrainMeshBuilder` chunk grid (`iz * 16 + ix`).
    package let chunkSlices: [[KelpChunkFloraSlice]]
}

/// Builds sculpted giant kelp (*Macrocystis*), bull kelp (*Nereocystis*), terraced table/staghorn/brain corals,
/// gorgonian sea fans, and hydrothermal vent tube worms grounded strictly to Near-LOD seabed triangles.
package enum KelpFloraMeshBuilder {
    /// Maximum distance from camera at which flora chunks are drawn (strictly `< 260 m` Near-LOD enter threshold!).
    package static let maxFloraRenderDistance: Float = 248.0

    private struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func nextUnit() -> Float {
            Float(next() >> 40) / Float(1 << 24)
        }
        mutating func nextRange(_ lo: Float, _ hi: Float) -> Float {
            lo + (hi - lo) * nextUnit()
        }
    }

    package static func build(for field: KelpOceanField) -> KelpFloraBuild {
        // 1. Build shared canonical archetype meshes (8 types, total ~8,500 vertices)
        var verts: [RideVertex] = []
        verts.reserveCapacity(10_000)
        var ranges: [KelpFloraArchetype: (vertexStart: Int, vertexCount: Int)] = [:]

        for arch in KelpFloraArchetype.allCases {
            let vStart = verts.count
            switch arch {
            case .giantKelpTall:
                appendGiantKelpMesh(baseHeight: 20.0, frondCount: 14, frondSpan: 2.35, into: &verts)
            case .giantKelpMedium:
                appendGiantKelpMesh(baseHeight: 14.0, frondCount: 11, frondSpan: 2.05, into: &verts)
            case .bullKelp:
                appendBullKelpMesh(baseHeight: 11.5, into: &verts)
            case .tableCoral:
                appendTableCoralMesh(into: &verts)
            case .staghornCoral:
                appendStaghornCoralMesh(into: &verts)
            case .brainCoralAndSponge:
                appendBrainCoralAndSpongeMesh(into: &verts)
            case .seaFan:
                appendSeaFanMesh(into: &verts)
            case .tubeWorms:
                appendTubeWormsMesh(into: &verts)
            }
            ranges[arch] = (vStart, verts.count - vStart)
        }

        // 2. Deterministically scatter instances across the 16×16 chunk grid, strictly grounded to Near-LOD triangles
        //    and kept clear of arch tunnel openings, solid pillars, and chimney shafts!
        let chunksPerSide = KelpOceanField.chunkGridCount
        let chunkCount = chunksPerSide * chunksPerSide
        var perChunkBuckets: [[[KelpFloraInstance]]] = Array(
            repeating: Array(repeating: [], count: KelpFloraArchetype.allCases.count),
            count: chunkCount
        )

        var rng = SplitMix64(state: field.seed ^ 0xF10A_4E19_3003)

        func chunkIndex(forWrappedXZ xz: SIMD2<Float>) -> Int {
            let half = KelpOceanField.halfWorldExtent
            let cs = KelpOceanField.chunkSize
            let ix = max(0, min(chunksPerSide - 1, Int(floor((xz.x + half) / cs))))
            let iz = max(0, min(chunksPerSide - 1, Int(floor((xz.y + half) / cs))))
            return iz * chunksPerSide + ix
        }

        func isClearOfArchesAndChimneys(xz: SIMD2<Float>, y: Float, radius: Float, allowNearChimney: Bool) -> Bool {
            let pos = SIMD3<Float>(xz.x, y + 1.0, xz.y)
            for arch in field.arches {
                let rel = KelpOceanField.wrapDeltaXZ(from: arch.centerXZ, to: xz)
                let broad = arch.footprintRadius + radius + 8.0
                if simd_length_squared(rel) > broad * broad { continue }
                // Keep tunnel swim lane completely open!
                let along = abs(simd_dot(rel, arch.forwardXZ))
                let across = abs(simd_dot(rel, arch.spanRightXZ))
                if along <= arch.lintelRadius + 9.0 && across <= arch.clearSpanWidth * 0.5 + 3.5 {
                    return false
                }
                let clr = arch.signedClearanceAndNormal(at: pos)
                if clr.signedDist < radius + 1.6 { return false }
            }
            for ch in field.chimneys {
                let rel = KelpOceanField.wrapDeltaXZ(from: ch.baseXZ, to: xz)
                let d = simd_length(rel)
                let minR = allowNearChimney ? (ch.baseRadius + 0.85) : (ch.baseRadius + radius + 2.2)
                if d < minR { return false }
            }
            return true
        }

        func addInstance(_ arch: KelpFloraArchetype, xz: SIMD2<Float>, scale: Float, yScale: Float, yaw: Float, hue: Float, phase: Float) {
            let wrapped = KelpOceanField.wrapXZ(xz)
            // Ground strictly to the rendered Near-LOD triangle surface across the entire base footprint
            // so wide colonies (tube worms, brain coral + sponge, holdfasts) never float on sloped seabed!
            let centerNearY = field.renderedNearSeabedHeight(atWorldXZ: wrapped)
            var minNearY = centerNearY
            var maxNearY = centerNearY
            let footR = arch.baseFootprintRadius * scale
            for s in 0..<8 {
                let ang = Float(s) / 8.0 * (.pi * 2.0)
                let rim = KelpOceanField.wrapXZ(wrapped + SIMD2<Float>(cos(ang) * footR, sin(ang) * footR))
                let ry = field.renderedNearSeabedHeight(atWorldXZ: rim)
                minNearY = min(minNearY, ry)
                maxNearY = max(maxNearY, ry)
            }
            // Reject wide benthic colonies on overly steep local drops where burying downhill would submerge uphill
            if (maxNearY - minNearY) > 0.65 && (arch == .tubeWorms || arch == .brainCoralAndSponge) {
                return
            }
            let groundedY = minNearY - 0.18
            let inst = KelpFloraInstance(
                positionAndScale: SIMD4<Float>(wrapped.x, groundedY, wrapped.y, scale),
                params: SIMD4<Float>(yaw, hue, phase, yScale)
            )
            let cIdx = chunkIndex(forWrappedXZ: wrapped)
            perChunkBuckets[cIdx][arch.rawValue].append(inst)
        }

        // 2a. Authored hero kelp forest cathedral framing the opening sightline `(0, 0) -> (0, -172)`!
        //     Towering giant kelp walls flank both sides (`|x| in 16..48 m`) while the central `±13 m` lane stays open.
        for side: Float in [-1.0, 1.0] {
            for k in 0..<26 {
                let z = -12.0 - Float(k) * 5.6 + rng.nextRange(-2.0, 2.0)
                let x = side * rng.nextRange(16.5, 46.0)
                let pt = SIMD2<Float>(x, z)
                let floorY = field.renderedNearSeabedHeight(atWorldXZ: pt)
                guard floorY < -16.0 else { continue }
                guard isClearOfArchesAndChimneys(xz: pt, y: floorY, radius: 1.8, allowNearChimney: false) else { continue }
                let maxSafeH = max(6.0, (-floorY) - 2.6)
                let pickTall = rng.nextUnit() < 0.62
                let arch: KelpFloraArchetype = pickTall ? .giantKelpTall : .giantKelpMedium
                let baseH: Float = pickTall ? 20.0 : 14.0
                let desiredH = min(maxSafeH, baseH * rng.nextRange(0.78, 1.24))
                let yScale = desiredH / baseH
                addInstance(
                    arch,
                    xz: pt,
                    scale: rng.nextRange(0.85, 1.25),
                    yScale: yScale,
                    yaw: rng.nextRange(0, .pi * 2.0),
                    hue: rng.nextRange(-0.85, 0.85),
                    phase: rng.nextRange(0, .pi * 2.0)
                )
            }
            // Flanking coral reef gardens & sea fans along the opening corridor floor
            for k in 0..<14 {
                let z = -22.0 - Float(k) * 9.5 + rng.nextRange(-3.0, 3.0)
                let x = side * rng.nextRange(12.0, 38.0)
                let pt = SIMD2<Float>(x, z)
                guard field.seabedSample(atWorldXZ: pt).normalY > 0.78 else { continue }
                let floorY = field.renderedNearSeabedHeight(atWorldXZ: pt)
                guard isClearOfArchesAndChimneys(xz: pt, y: floorY, radius: 1.5, allowNearChimney: false) else { continue }
                let roll = rng.nextUnit()
                let arch: KelpFloraArchetype = roll < 0.32 ? .tableCoral : (roll < 0.62 ? .staghornCoral : (roll < 0.84 ? .brainCoralAndSponge : .seaFan))
                addInstance(
                    arch,
                    xz: pt,
                    scale: rng.nextRange(0.85, 1.45),
                    yScale: 0.0,
                    yaw: rng.nextRange(0, .pi * 2.0),
                    hue: rng.nextRange(-1.0, 1.0),
                    phase: rng.nextRange(0, .pi * 2.0)
                )
            }
        }

        // 2b. Hydrothermal tube worm clusters around active volcanic chimneys (filtered to low-slope ledges)!
        for ch in field.chimneys {
            let targetCount = ch.hasActiveVent ? 5 : 2
            var placed = 0
            var tries = 0
            while placed < targetCount && tries < targetCount * 6 {
                tries += 1
                let ang = rng.nextRange(0, .pi * 2.0)
                let dist = ch.baseRadius + rng.nextRange(1.4, 5.8)
                let pt = KelpOceanField.wrapXZ(ch.baseXZ + SIMD2<Float>(cos(ang) * dist, sin(ang) * dist))
                guard field.seabedSample(atWorldXZ: pt).normalY > 0.78 else { continue }
                let floorY = field.renderedNearSeabedHeight(atWorldXZ: pt)
                guard isClearOfArchesAndChimneys(xz: pt, y: floorY, radius: 0.9, allowNearChimney: true) else { continue }
                addInstance(
                    .tubeWorms,
                    xz: pt,
                    scale: rng.nextRange(0.85, 1.35),
                    yScale: 0.0,
                    yaw: rng.nextRange(0, .pi * 2.0),
                    hue: rng.nextRange(-0.5, 0.5),
                    phase: rng.nextRange(0, .pi * 2.0)
                )
                placed += 1
            }
        }

        // 2c. Biome-driven toroidal scatter across all 256 chunks (`16×16`)
        let half = KelpOceanField.halfWorldExtent
        let chunkSize = KelpOceanField.chunkSize
        for cz in 0..<chunksPerSide {
            for cx in 0..<chunksPerSide {
                let x0 = -half + Float(cx) * chunkSize
                let z0 = -half + Float(cz) * chunkSize
                let center = SIMD2<Float>(x0 + chunkSize * 0.5, z0 + chunkSize * 0.5)
                let wCenter = field.biomeWeights(atWorldXZ: center)

                // Target flora density per 200×200 m chunk scaled by biome richness
                let kelpDensity: Float = wCenter.kelp * 11.0 + wCenter.coral * 3.0 + wCenter.pelagic * 1.5
                let coralDensity: Float = wCenter.coral * 10.0 + wCenter.kelp * 3.5 + wCenter.pelagic * 1.0
                let ventDensity: Float = wCenter.vent * 5.0
                let kelpSlots = Int(kelpDensity.rounded())
                let coralSlots = Int(coralDensity.rounded())
                let ventSlots = Int(ventDensity.rounded())

                for _ in 0..<kelpSlots {
                    let pt = SIMD2<Float>(x0 + rng.nextRange(4.0, chunkSize - 4.0), z0 + rng.nextRange(4.0, chunkSize - 4.0))
                    // Keep central spawn tunnel `(0, 0) -> (0, -172)` clear of blocking kelp
                    if abs(pt.x) < 14.0 && pt.y <= 14.0 && pt.y >= -184.0 { continue }
                    let samp = field.seabedSample(atWorldXZ: pt)
                    guard samp.normalY > 0.72 else { continue }
                    let floorY = field.renderedNearSeabedHeight(atWorldXZ: pt)
                    guard floorY <= -15.0 && floorY >= -76.0 else { continue }
                    guard isClearOfArchesAndChimneys(xz: pt, y: floorY, radius: 1.6, allowNearChimney: false) else { continue }

                    let maxSafeH = max(5.5, (-floorY) - 2.6)
                    let roll = rng.nextUnit()
                    let arch: KelpFloraArchetype
                    let baseH: Float
                    if roll < 0.44 && maxSafeH >= 15.0 {
                        arch = .giantKelpTall
                        baseH = 20.0
                    } else if roll < 0.78 {
                        arch = .giantKelpMedium
                        baseH = 14.0
                    } else {
                        arch = .bullKelp
                        baseH = 11.5
                    }
                    let desiredH = min(maxSafeH, baseH * rng.nextRange(0.72, 1.25))
                    let yScale = desiredH / baseH
                    addInstance(
                        arch,
                        xz: pt,
                        scale: rng.nextRange(0.82, 1.24),
                        yScale: yScale,
                        yaw: rng.nextRange(0, .pi * 2.0),
                        hue: rng.nextRange(-0.9, 0.9),
                        phase: rng.nextRange(0, .pi * 2.0)
                    )
                }

                for _ in 0..<coralSlots {
                    let pt = SIMD2<Float>(x0 + rng.nextRange(4.0, chunkSize - 4.0), z0 + rng.nextRange(4.0, chunkSize - 4.0))
                    let samp = field.seabedSample(atWorldXZ: pt)
                    guard samp.normalY > 0.78 else { continue }
                    let floorY = field.renderedNearSeabedHeight(atWorldXZ: pt)
                    guard floorY >= -66.0 else { continue }
                    guard isClearOfArchesAndChimneys(xz: pt, y: floorY, radius: 1.5, allowNearChimney: false) else { continue }

                    let roll = rng.nextUnit()
                    let arch: KelpFloraArchetype = roll < 0.30 ? .tableCoral
                        : (roll < 0.58 ? .staghornCoral : (roll < 0.82 ? .brainCoralAndSponge : .seaFan))
                    addInstance(
                        arch,
                        xz: pt,
                        scale: rng.nextRange(0.80, 1.55),
                        yScale: 0.0,
                        yaw: rng.nextRange(0, .pi * 2.0),
                        hue: rng.nextRange(-1.0, 1.0),
                        phase: rng.nextRange(0, .pi * 2.0)
                    )
                }

                for _ in 0..<ventSlots {
                    let pt = SIMD2<Float>(x0 + rng.nextRange(6.0, chunkSize - 6.0), z0 + rng.nextRange(6.0, chunkSize - 6.0))
                    guard field.seabedSample(atWorldXZ: pt).normalY > 0.78 else { continue }
                    let floorY = field.renderedNearSeabedHeight(atWorldXZ: pt)
                    guard floorY <= -68.0 else { continue }
                    guard isClearOfArchesAndChimneys(xz: pt, y: floorY, radius: 1.0, allowNearChimney: true) else { continue }
                    addInstance(
                        .tubeWorms,
                        xz: pt,
                        scale: rng.nextRange(0.85, 1.35),
                        yScale: 0.0,
                        yaw: rng.nextRange(0, .pi * 2.0),
                        hue: rng.nextRange(-0.4, 0.4),
                        phase: rng.nextRange(0, .pi * 2.0)
                    )
                }
            }
        }

        // 3. Flatten per-chunk buckets into contiguous instance buffer + per-chunk slices
        var allInstances: [KelpFloraInstance] = []
        allInstances.reserveCapacity(3600)
        var chunkSlices: [[KelpChunkFloraSlice]] = []
        chunkSlices.reserveCapacity(chunkCount)

        for cIdx in 0..<chunkCount {
            var slices: [KelpChunkFloraSlice] = []
            for arch in KelpFloraArchetype.allCases {
                let bucket = perChunkBuckets[cIdx][arch.rawValue]
                if bucket.isEmpty { continue }
                let start = allInstances.count
                allInstances.append(contentsOf: bucket)
                slices.append(KelpChunkFloraSlice(archetype: arch, instanceStart: start, instanceCount: bucket.count))
            }
            chunkSlices.append(slices)
        }

        return KelpFloraBuild(
            vertices: verts,
            archetypeRanges: ranges,
            instances: allInstances,
            chunkSlices: chunkSlices
        )
    }

    // MARK: - Procedural Flora Meshes (extra.x = kind: 1=kelp, 2=coral, 3=seaFan, 4=tubeWorm)

    private static func appendGiantKelpMesh(baseHeight: Float, frondCount: Int, frondSpan: Float, into out: inout [RideVertex]) {
        // 1. Conical holdfast + twisting flexible central stipe (`sides = 5`, `rings = 10`)
        let stipeSides = 5
        let stipeRings = 10
        let stipeCol = SIMD4<Float>(0.24, 0.34, 0.10, 1.0)
        var prevRing: [RideVertex] = []

        for ir in 0...stipeRings {
            let f = Float(ir) / Float(stipeRings)
            let y = f * baseHeight
            let r: Float = ir == 0 ? 0.42 : (0.16 * (1.0 - f * 0.55) + 0.04)
            let twistX = sin(f * .pi * 2.5) * 0.28 * f
            let twistZ = cos(f * .pi * 2.0) * 0.24 * f
            var ring: [RideVertex] = []
            for s in 0...stipeSides {
                let ang = Float(s % stipeSides) / Float(stipeSides) * (.pi * 2.0)
                let nx = cos(ang), nz = sin(ang)
                let p = SIMD3<Float>(twistX + nx * r, y, twistZ + nz * r)
                ring.append(RideVertex(
                    position: p,
                    normal: SIMD3<Float>(nx, 0.1, nz),
                    color: stipeCol,
                    uv: SIMD2<Float>(Float(s) / Float(stipeSides), f),
                    extra: SIMD4<Float>(1.0, 0.15, 0.0, 0.0)
                ))
            }
            if ir > 0 {
                for s in 0..<stipeSides {
                    out.append(contentsOf: [prevRing[s], prevRing[s + 1], ring[s + 1], prevRing[s], ring[s + 1], ring[s]])
                }
            }
            prevRing = ring
        }

        // 2. Spiraling corrugated golden-amber leaf blades + sunlit pneumatocyst bladders!
        let leafSegs = 4
        for idx in 0..<frondCount {
            let hFrac = 0.16 + 0.82 * (Float(idx) / Float(max(1, frondCount - 1)))
            let yRoot = hFrac * baseHeight
            let twistX = sin(hFrac * .pi * 2.5) * 0.28 * hFrac
            let twistZ = cos(hFrac * .pi * 2.0) * 0.24 * hFrac
            let az = Float(idx) * 2.3999632 // golden angle spiral!
            let dirX = cos(az), dirZ = sin(az)
            let sideX = -dirZ, sideZ = dirX
            let len = frondSpan * (0.72 + 0.42 * sin(hFrac * .pi))
            let maxW = 0.34 + 0.18 * sin(hFrac * .pi)

            let leafBaseCol = SIMD4<Float>(0.34, 0.46, 0.12, 1.0)
            let leafTipCol = SIMD4<Float>(0.68, 0.56, 0.14, 1.0)

            var prevL = RideVertex(position: .zero, normal: SIMD3<Float>(0, 1, 0), color: leafBaseCol, uv: .zero, extra: .zero)
            var prevR = prevL
            for seg in 0...leafSegs {
                let u = Float(seg) / Float(leafSegs)
                let dist = 0.12 + u * len
                // Graceful upward buoyant arch near top canopy, slight droop lower down
                let archY = sin(u * .pi * 0.85) * (0.35 + hFrac * 0.45) - u * u * (0.45 - hFrac * 0.35)
                let ripple = sin(u * .pi * 3.0) * 0.08
                let w = maxW * sin(max(0.05, u * .pi * 0.95))
                let cx = twistX + dirX * dist
                let cz = twistZ + dirZ * dist
                let cy = yRoot + archY
                let col = leafBaseCol + (leafTipCol - leafBaseCol) * u
                let n = simd_normalize(SIMD3<Float>(dirX * 0.25, 0.92, dirZ * 0.25))
                let pL = SIMD3<Float>(cx - sideX * w, cy + ripple, cz - sideZ * w)
                let pR = SIMD3<Float>(cx + sideX * w, cy - ripple, cz + sideZ * w)
                // extra.x = 1 (kelp), extra.y = blade flex, extra.z = 1 near pneumatocyst bulb
                let ex = SIMD4<Float>(1.0, 0.35 + u * 0.65, u < 0.22 ? 1.0 : 0.0, 0.0)
                let vL = RideVertex(position: pL, normal: n, color: col, uv: SIMD2<Float>(0.0, hFrac), extra: ex)
                let vR = RideVertex(position: pR, normal: n, color: col, uv: SIMD2<Float>(1.0, hFrac), extra: ex)
                if seg > 0 {
                    out.append(contentsOf: [prevL, prevR, vR, prevL, vR, vL])
                }
                prevL = vL
                prevR = vR
            }
        }
    }

    private static func appendBullKelpMesh(baseHeight: Float, into out: inout [RideVertex]) {
        // Slender tapering whip stipe rising to a prominent golden-amber gas bulb + 5 streaming ribbon blades
        let sides = 5
        let rings = 8
        let stipeCol = SIMD4<Float>(0.36, 0.34, 0.12, 1.0)
        var prevRing: [RideVertex] = []
        for ir in 0...rings {
            let f = Float(ir) / Float(rings)
            let y = f * baseHeight
            let r: Float = ir == 0 ? 0.32 : (ir == rings ? 0.42 : (0.09 + 0.12 * f * f))
            var ring: [RideVertex] = []
            for s in 0...sides {
                let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
                let nx = cos(ang), nz = sin(ang)
                ring.append(RideVertex(
                    position: SIMD3<Float>(nx * r, y, nz * r),
                    normal: SIMD3<Float>(nx, 0.15, nz),
                    color: ir >= rings - 1 ? SIMD4<Float>(0.74, 0.56, 0.14, 1.0) : stipeCol,
                    uv: SIMD2<Float>(Float(s) / Float(sides), f),
                    extra: SIMD4<Float>(1.0, 0.20, ir >= rings - 1 ? 1.0 : 0.0, 0.0)
                ))
            }
            if ir > 0 {
                for s in 0..<sides {
                    out.append(contentsOf: [prevRing[s], prevRing[s + 1], ring[s + 1], prevRing[s], ring[s + 1], ring[s]])
                }
            }
            prevRing = ring
        }
        // 5 long streaming crown ribbons trailing from the pneumatocyst bulb
        let ribbonCol = SIMD4<Float>(0.58, 0.48, 0.12, 1.0)
        for b in 0..<5 {
            let az = Float(b) / 5.0 * (.pi * 2.0) + 0.3
            let dirX = cos(az), dirZ = sin(az)
            let sideX = -dirZ, sideZ = dirX
            var prevL = RideVertex(position: .zero, normal: SIMD3<Float>(0, 1, 0), color: ribbonCol, uv: .zero, extra: .zero)
            var prevR = prevL
            for seg in 0...4 {
                let u = Float(seg) / 4.0
                let dist = 0.25 + u * 3.2
                let y = baseHeight + sin(u * .pi * 0.7) * 0.55 - u * 0.45
                let w = 0.28 * sin(max(0.08, u * .pi * 0.92))
                let ex = SIMD4<Float>(1.0, 0.4 + u * 0.6, 0.0, 0.0)
                let vL = RideVertex(position: SIMD3<Float>(dirX * dist - sideX * w, y, dirZ * dist - sideZ * w), normal: SIMD3<Float>(0, 1, 0), color: ribbonCol, uv: SIMD2<Float>(0, 1.0), extra: ex)
                let vR = RideVertex(position: SIMD3<Float>(dirX * dist + sideX * w, y, dirZ * dist + sideZ * w), normal: SIMD3<Float>(0, 1, 0), color: ribbonCol, uv: SIMD2<Float>(1, 1.0), extra: ex)
                if seg > 0 { out.append(contentsOf: [prevL, prevR, vR, prevL, vR, vL]) }
                prevL = vL
                prevR = vR
            }
        }
    }

    private static func appendTableCoralMesh(into out: inout [RideVertex]) {
        // Sculpted pedestal stem + 3 overlapping terraced coral plates (`extra.x = 2.0` rigid coral)
        let plates: [(y: Float, rad: Float, ox: Float, oz: Float, col: SIMD4<Float>)] = [
            (0.65, 1.25, -0.35, 0.20, SIMD4<Float>(0.82, 0.36, 0.26, 1.0)),
            (1.15, 1.65, 0.15, -0.10, SIMD4<Float>(0.90, 0.48, 0.30, 1.0)),
            (1.62, 1.10, 0.45, 0.28, SIMD4<Float>(0.94, 0.62, 0.34, 1.0))
        ]
        appendCylinder(base: SIMD3<Float>(0, -0.1, 0), top: SIMD3<Float>(0.1, 1.45, 0.05), rBase: 0.42, rTop: 0.24, sides: 7, color: SIMD4<Float>(0.58, 0.34, 0.26, 1.0), kind: 2.0, into: &out)

        let sides = 12
        for pl in plates {
            let centerTop = SIMD3<Float>(pl.ox, pl.y + 0.14, pl.oz)
            let centerBot = SIMD3<Float>(pl.ox, pl.y - 0.12, pl.oz)
            let rimCol = SIMD4<Float>(min(1.0, pl.col.x + 0.12), min(1.0, pl.col.y + 0.16), min(1.0, pl.col.z + 0.12), 1.0)
            let topC = RideVertex(position: centerTop, normal: SIMD3<Float>(0, 1, 0), color: pl.col, uv: SIMD2<Float>(0.5, 0.5), extra: SIMD4<Float>(2.0, 0.0, 0.0, 0.0))
            let botC = RideVertex(position: centerBot, normal: SIMD3<Float>(0, -1, 0), color: pl.col * 0.65, uv: SIMD2<Float>(0.5, 0.5), extra: SIMD4<Float>(2.0, 0.0, 0.0, 0.0))
            for s in 0..<sides {
                let a0 = Float(s) / Float(sides) * (.pi * 2.0)
                let a1 = Float(s + 1) / Float(sides) * (.pi * 2.0)
                let r0 = pl.rad * (0.86 + 0.14 * sin(a0 * 5.0 + pl.y * 4.0))
                let r1 = pl.rad * (0.86 + 0.14 * sin(a1 * 5.0 + pl.y * 4.0))
                let p0 = SIMD3<Float>(pl.ox + cos(a0) * r0, pl.y + 0.04 * sin(a0 * 3.0), pl.oz + sin(a0) * r0)
                let p1 = SIMD3<Float>(pl.ox + cos(a1) * r1, pl.y + 0.04 * sin(a1 * 3.0), pl.oz + sin(a1) * r1)
                let n0 = simd_normalize(SIMD3<Float>(cos(a0) * 0.45, 0.88, sin(a0) * 0.45))
                let n1 = simd_normalize(SIMD3<Float>(cos(a1) * 0.45, 0.88, sin(a1) * 0.45))
                let v0 = RideVertex(position: p0, normal: n0, color: rimCol, uv: SIMD2<Float>(0.5 + 0.5 * cos(a0), 0.5 + 0.5 * sin(a0)), extra: SIMD4<Float>(2.0, 0.0, 0.0, 0.0))
                let v1 = RideVertex(position: p1, normal: n1, color: rimCol, uv: SIMD2<Float>(0.5 + 0.5 * cos(a1), 0.5 + 0.5 * sin(a1)), extra: SIMD4<Float>(2.0, 0.0, 0.0, 0.0))
                out.append(contentsOf: [topC, v0, v1, botC, v1, v0])
            }
        }
    }

    private static func appendStaghornCoralMesh(into out: inout [RideVertex]) {
        // Branching reef antlers with bright luminous pale-gold/turquoise growing tips
        let baseCol = SIMD4<Float>(0.76, 0.34, 0.44, 1.0)
        let tipCol = SIMD4<Float>(0.96, 0.74, 0.62, 1.0)
        let branches: [(dir: SIMD3<Float>, len: Float, rad: Float)] = [
            (SIMD3<Float>(0.42, 0.88, 0.20), 2.1, 0.22),
            (SIMD3<Float>(-0.48, 0.82, 0.32), 1.9, 0.20),
            (SIMD3<Float>(0.18, 0.85, -0.50), 2.2, 0.21),
            (SIMD3<Float>(-0.28, 0.90, -0.34), 1.75, 0.18),
            (SIMD3<Float>(0.62, 0.68, -0.38), 1.65, 0.17),
            (SIMD3<Float>(-0.65, 0.65, -0.18), 1.55, 0.16)
        ]
        for (i, br) in branches.enumerated() {
            let d = simd_normalize(br.dir)
            let mid = d * (br.len * 0.55)
            let tip = d * br.len
            appendCylinder(base: SIMD3<Float>(0, -0.1, 0), top: mid, rBase: br.rad, rTop: br.rad * 0.72, sides: 6, color: baseCol, kind: 2.0, into: &out)
            appendCylinder(base: mid, top: tip, rBase: br.rad * 0.72, rTop: br.rad * 0.32, sides: 6, color: tipCol, kind: 2.0, into: &out)
            // Secondary fork tine
            let forkDir = simd_normalize(d + SIMD3<Float>(i % 2 == 0 ? 0.55 : -0.55, 0.25, i % 3 == 0 ? 0.4 : -0.4))
            let forkTip = mid + forkDir * (br.len * 0.48)
            appendCylinder(base: mid, top: forkTip, rBase: br.rad * 0.58, rTop: br.rad * 0.24, sides: 5, color: tipCol, kind: 2.0, into: &out)
        }
    }

    private static func appendBrainCoralAndSpongeMesh(into out: inout [RideVertex]) {
        // Grooved brain coral dome + companion fluted barrel sponge
        let latSteps = 6
        let lonSteps = 12
        let domeR: Float = 1.15
        let domeCol = SIMD4<Float>(0.76, 0.66, 0.28, 1.0)
        for la in 0..<latSteps {
            let th0 = Float(la) / Float(latSteps) * (.pi * 0.52)
            let th1 = Float(la + 1) / Float(latSteps) * (.pi * 0.52)
            for lo in 0..<lonSteps {
                let ph0 = Float(lo) / Float(lonSteps) * (.pi * 2.0)
                let ph1 = Float(lo + 1) / Float(lonSteps) * (.pi * 2.0)
                func domePt(_ th: Float, _ ph: Float) -> RideVertex {
                    let groove = 0.92 + 0.08 * sin(ph * 7.0 + sin(th * 9.0) * 1.5)
                    let r = domeR * groove
                    let n = SIMD3<Float>(sin(th) * cos(ph), cos(th), sin(th) * sin(ph))
                    let p = SIMD3<Float>(n.x * r - 0.35, max(-0.1, n.y * r * 0.85), n.z * r)
                    return RideVertex(position: p, normal: n, color: domeCol, uv: SIMD2<Float>(ph / 6.283, th / 1.57), extra: SIMD4<Float>(2.0, 0.0, 0.0, 0.0))
                }
                let v00 = domePt(th0, ph0), v10 = domePt(th0, ph1), v01 = domePt(th1, ph0), v11 = domePt(th1, ph1)
                out.append(contentsOf: [v00, v10, v11, v00, v11, v01])
            }
        }
        // Fluted golden-violet barrel sponge beside the dome
        appendCylinder(base: SIMD3<Float>(1.05, -0.1, 0.35), top: SIMD3<Float>(1.12, 1.55, 0.42), rBase: 0.44, rTop: 0.56, sides: 9, color: SIMD4<Float>(0.72, 0.28, 0.54, 1.0), kind: 2.0, into: &out)
    }

    private static func appendSeaFanMesh(into out: inout [RideVertex]) {
        // Delicate branching gorgonian sea fan (`extra.x = 3.0` gentle current flutter)
        let fanCol = SIMD4<Float>(0.86, 0.20, 0.48, 1.0)
        let fronds = 7
        for i in 0..<fronds {
            let f = Float(i) / Float(fronds - 1) - 0.5
            let angle = f * 1.35
            let len: Float = 2.1 * (1.0 - abs(f) * 0.45)
            let dirX = sin(angle)
            let dirY = cos(angle)
            let sideX = dirY, sideY = -dirX
            var prevL = RideVertex(position: .zero, normal: SIMD3<Float>(0, 0, 1), color: fanCol, uv: .zero, extra: .zero)
            var prevR = prevL
            for seg in 0...4 {
                let u = Float(seg) / 4.0
                let dist = 0.1 + u * len
                let w = 0.16 + 0.14 * sin(u * .pi)
                let zWave = sin(u * .pi * 2.0 + Float(i)) * 0.10
                let pL = SIMD3<Float>(dirX * dist - sideX * w, max(0.0, dirY * dist - sideY * w), zWave)
                let pR = SIMD3<Float>(dirX * dist + sideX * w, max(0.0, dirY * dist + sideY * w), zWave)
                let ex = SIMD4<Float>(3.0, u, 0.0, 0.0)
                let vL = RideVertex(position: pL, normal: SIMD3<Float>(0, 0, 1), color: fanCol, uv: SIMD2<Float>(0, u), extra: ex)
                let vR = RideVertex(position: pR, normal: SIMD3<Float>(0, 0, 1), color: fanCol, uv: SIMD2<Float>(1, u), extra: ex)
                if seg > 0 { out.append(contentsOf: [prevL, prevR, vR, prevL, vR, vL]) }
                prevL = vL
                prevR = vR
            }
        }
    }

    private static func appendTubeWormsMesh(into out: inout [RideVertex]) {
        // Hydrothermal vent Riftia tube worm cluster: ivory stalks + vibrant scarlet plumes (`extra.x = 4.0`)
        let stalkCol = SIMD4<Float>(0.84, 0.82, 0.74, 1.0)
        let plumeCol = SIMD4<Float>(0.96, 0.16, 0.14, 1.0)
        let count = 9
        for i in 0..<count {
            let ang = Float(i) / Float(count) * (.pi * 2.0) + 0.2
            let rad: Float = i == 0 ? 0.0 : (0.32 + Float(i % 3) * 0.18)
            let h: Float = 1.15 + Float((i * 5) % 4) * 0.28
            let bx = cos(ang) * rad
            let bz = sin(ang) * rad
            let tx = bx * 1.45
            let tz = bz * 1.45
            let stalkTop = SIMD3<Float>(tx, h * 0.76, tz)
            let plumeTop = SIMD3<Float>(tx * 1.08, h, tz * 1.08)
            appendCylinder(base: SIMD3<Float>(bx, -0.18, bz), top: stalkTop, rBase: 0.075, rTop: 0.065, sides: 5, color: stalkCol, kind: 4.0, into: &out, uvYBase: 0.0, uvYTop: 0.76)
            appendCylinder(base: stalkTop, top: plumeTop, rBase: 0.085, rTop: 0.025, sides: 5, color: plumeCol, kind: 4.0, into: &out, plumeTag: 1.0, uvYBase: 0.76, uvYTop: 1.0)
        }
    }

    private static func appendCylinder(
        base: SIMD3<Float>,
        top: SIMD3<Float>,
        rBase: Float,
        rTop: Float,
        sides: Int,
        color: SIMD4<Float>,
        kind: Float,
        into out: inout [RideVertex],
        plumeTag: Float = 0.0,
        uvYBase: Float = 0.0,
        uvYTop: Float = 1.0
    ) {
        let axis = top - base
        let len = max(0.05, simd_length(axis))
        let tang = axis / len
        let refUp = abs(tang.y) < 0.92 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let uAxis = simd_normalize(simd_cross(refUp, tang))
        let vAxis = simd_cross(tang, uAxis)
        var bRing: [RideVertex] = []
        var tRing: [RideVertex] = []
        for s in 0...sides {
            let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
            let dir = uAxis * cos(ang) + vAxis * sin(ang)
            bRing.append(RideVertex(position: base + dir * rBase, normal: dir, color: color, uv: SIMD2<Float>(Float(s) / Float(sides), uvYBase), extra: SIMD4<Float>(kind, uvYBase, plumeTag, 0.0)))
            tRing.append(RideVertex(position: top + dir * rTop, normal: dir, color: color, uv: SIMD2<Float>(Float(s) / Float(sides), uvYTop), extra: SIMD4<Float>(kind, uvYTop, plumeTag, 0.0)))
        }
        for s in 0..<sides {
            out.append(contentsOf: [bRing[s], bRing[s + 1], tRing[s + 1], bRing[s], tRing[s + 1], tRing[s]])
        }
    }
}
