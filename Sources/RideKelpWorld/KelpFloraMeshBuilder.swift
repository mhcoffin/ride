import Foundation
import simd
import RideWorld

/// Instanced underwater flora & benthic reef archetypes rendered in Kelp World
/// (culled strictly `< 250 m` before Near->Far LOD switch).
package enum KelpFloraArchetype: Int, CaseIterable, Sendable {
    case giantKelpTall = 0
    case giantKelpMedium = 1
    case bullKelp = 2
    case tableCoral = 3
    case staghornCoral = 4
    case brainCoralAndSponge = 5
    case seaFan = 6
    case tubeWorms = 7
    case reefBommie = 8
    case seagrassMeadow = 9
    case anemoneCluster = 10

    /// True for tall kelp / major reef structures that cast shadows in Cascades 0–1 (excluded from Cascade 2).
    package var castsKelpShadow: Bool {
        switch self {
        case .giantKelpTall, .giantKelpMedium, .bullKelp, .tableCoral, .staghornCoral, .brainCoralAndSponge, .reefBommie:
            return true
        case .seaFan, .tubeWorms, .seagrassMeadow, .anemoneCluster:
            return false
        }
    }

    /// Base footprint radius in local mesh units for slope-aware perimeter grounding.
    package var baseFootprintRadius: Float {
        switch self {
        case .giantKelpTall, .giantKelpMedium: return 0.90
        case .bullKelp: return 0.55
        case .tableCoral: return 0.98
        case .staghornCoral: return 1.40
        case .brainCoralAndSponge: return 1.65
        case .seaFan: return 0.50
        case .tubeWorms: return 0.85
        case .reefBommie: return 2.30
        case .seagrassMeadow: return 1.48
        case .anemoneCluster: return 1.35
        }
    }

    /// Maximum horizontal canopy/crown radius in local mesh units (for full-height obstacle clearance!).
    package var maxEnvelopeRadius: Float {
        switch self {
        case .giantKelpTall: return 5.8
        case .giantKelpMedium: return 5.0
        case .bullKelp: return 5.0
        case .tableCoral: return 2.35
        case .staghornCoral: return 2.45
        case .brainCoralAndSponge: return 1.80
        case .seaFan: return 2.45
        case .tubeWorms: return 1.05
        case .reefBommie: return 2.30
        case .seagrassMeadow: return 1.75
        case .anemoneCluster: return 1.50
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

/// Builds lush multi-stipe giant kelp (*Macrocystis*), bull kelp (*Nereocystis*), terraced table/elkhorn corals,
/// staghorn thickets, brain coral + hollow organ-pipe tube sponge colonies, lacy gorgonian sea fans,
/// encrusted reef bommies, swaying seagrass/understory meadows, flowering sea anemone gardens, and
/// hydrothermal vent tube worms grounded strictly to Near-LOD seabed triangles.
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
        // 1. Build shared canonical archetype meshes (11 rich benthic & kelp archetypes)
        var verts: [RideVertex] = []
        verts.reserveCapacity(14_000)
        var ranges: [KelpFloraArchetype: (vertexStart: Int, vertexCount: Int)] = [:]

        for arch in KelpFloraArchetype.allCases {
            let vStart = verts.count
            switch arch {
            case .giantKelpTall:
                KelpCoralAndReefMeshes.appendGiantKelpMesh(baseHeight: 20.0, stipeCount: 3, frondCount: 32, frondSpan: 2.95, into: &verts)
            case .giantKelpMedium:
                KelpCoralAndReefMeshes.appendGiantKelpMesh(baseHeight: 14.0, stipeCount: 2, frondCount: 24, frondSpan: 2.55, into: &verts)
            case .bullKelp:
                KelpCoralAndReefMeshes.appendBullKelpMesh(baseHeight: 11.5, into: &verts)
            case .tableCoral:
                KelpCoralAndReefMeshes.appendTableCoralMesh(into: &verts)
            case .staghornCoral:
                KelpCoralAndReefMeshes.appendStaghornCoralMesh(into: &verts)
            case .brainCoralAndSponge:
                KelpCoralAndReefMeshes.appendBrainCoralAndSpongeMesh(into: &verts)
            case .seaFan:
                KelpCoralAndReefMeshes.appendSeaFanMesh(into: &verts)
            case .tubeWorms:
                KelpCoralAndReefMeshes.appendTubeWormsMesh(into: &verts)
            case .reefBommie:
                KelpCoralAndReefMeshes.appendReefBommieMesh(into: &verts)
            case .seagrassMeadow:
                KelpCoralAndReefMeshes.appendSeagrassMeadowMesh(into: &verts)
            case .anemoneCluster:
                KelpCoralAndReefMeshes.appendAnemoneClusterMesh(into: &verts)
            }
            ranges[arch] = (vStart, verts.count - vStart)
        }

        // 2. Deterministically scatter ecologically clustered kelp groves & coral reef bommie gardens across
        //    all 256 chunks (`16×16`), strictly grounded to Near-LOD triangles and clear of arches & chimneys!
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

        func isClearOfArchesAndChimneys(
            xz: SIMD2<Float>,
            y: Float,
            radius: Float,
            allowNearChimney: Bool,
            columnHeight: Float = 2.5,
            swayMargin: Float = 0.0
        ) -> Bool {
            let effRadius = radius + swayMargin
            let verticalSamples = columnHeight > 5.0 ? 6 : 2
            for arch in field.arches {
                let rel = KelpOceanField.wrapDeltaXZ(from: arch.centerXZ, to: xz)
                let broad = arch.footprintRadius + effRadius + 10.0
                if simd_length_squared(rel) > broad * broad { continue }
                let along = abs(simd_dot(rel, arch.forwardXZ))
                let across = abs(simd_dot(rel, arch.spanRightXZ))
                if along <= arch.lintelRadius + effRadius + 7.5 && across <= arch.clearSpanWidth * 0.5 + effRadius + 2.0 {
                    return false
                }
                for s in 0..<verticalSamples {
                    let f = Float(s) / Float(max(1, verticalSamples - 1))
                    let sampleY = y + 0.8 + f * max(1.0, columnHeight - 0.5)
                    let clr = arch.signedClearanceAndNormal(at: SIMD3<Float>(xz.x, sampleY, xz.y))
                    if clr.signedDist < effRadius + 0.6 { return false }
                }
            }
            for ch in field.chimneys {
                let rel = KelpOceanField.wrapDeltaXZ(from: ch.baseXZ, to: xz)
                let dSq = simd_length_squared(rel)
                let minR = allowNearChimney ? (ch.baseRadius + 0.85) : (ch.baseRadius + effRadius + 1.2)
                if dSq < minR * minR { return false }
            }
            return true
        }

        func addInstance(_ arch: KelpFloraArchetype, xz: SIMD2<Float>, scale: Float, yScale: Float, yaw: Float, hue: Float, phase: Float) {
            let wrapped = KelpOceanField.wrapXZ(xz)
            let centerNearY = field.renderedNearSeabedHeight(atWorldXZ: wrapped)
            var minNearY = centerNearY
            var maxNearY = centerNearY
            let footR = arch.baseFootprintRadius * scale
            let isKelp = (arch == .giantKelpTall || arch == .giantKelpMedium || arch == .bullKelp)
            let sampleSteps = isKelp ? 4 : 8
            for s in 0..<sampleSteps {
                let ang = Float(s) / Float(sampleSteps) * (.pi * 2.0)
                let rim = KelpOceanField.wrapXZ(wrapped + SIMD2<Float>(cos(ang) * footR, sin(ang) * footR))
                let ry = field.renderedNearSeabedHeight(atWorldXZ: rim)
                minNearY = min(minNearY, ry)
                maxNearY = max(maxNearY, ry)
            }
            let rejectSteepWide = (arch == .tubeWorms || arch == .brainCoralAndSponge || arch == .reefBommie)
            let maxSlopeDrop: Float = (arch == .reefBommie) ? 0.95 : 0.65
            if (maxNearY - minNearY) > maxSlopeDrop && rejectSteepWide {
                return
            }
            let groundedY = minNearY - 0.18
            // Final full-envelope obstacle check for tall kelp & large benthic props so transformed fronds/branches
            // (including peak GPU ocean swell!) NEVER intrude into any arch capsule or chimney shaft!
            let baseH: Float = arch == .giantKelpTall ? 20.0 : (arch == .giantKelpMedium ? 14.0 : (arch == .bullKelp ? 11.5 : 2.6))
            let effH: Float = isKelp ? (baseH * max(0.2, yScale)) : (baseH * scale)
            let envR: Float = arch.maxEnvelopeRadius * scale
            let swayMargin: Float = isKelp ? 2.4 : (arch == .seaFan ? 0.35 : 0.25)
            guard isClearOfArchesAndChimneys(
                xz: wrapped,
                y: groundedY,
                radius: envR,
                allowNearChimney: arch == .tubeWorms,
                columnHeight: effH,
                swayMargin: swayMargin
            ) else {
                return
            }
            let inst = KelpFloraInstance(
                positionAndScale: SIMD4<Float>(wrapped.x, groundedY, wrapped.y, scale),
                params: SIMD4<Float>(yaw, hue, phase, yScale)
            )
            let cIdx = chunkIndex(forWrappedXZ: wrapped)
            perChunkBuckets[cIdx][arch.rawValue].append(inst)
        }

        /// Helper: scatters a cohesive multi-species coral bommie garden around `hubXZ` (boulders + corals + fans + anemones).
        func scatterCoralGarden(around hubXZ: SIMD2<Float>, richness: Int, maxRadius: Float, allowKelpAccent: Bool) {
            let hubFloor = field.renderedNearSeabedHeight(atWorldXZ: hubXZ)
            guard hubFloor >= -66.0 && hubFloor <= -12.5 else { return }

            // Anchor 1–2 encrusted reef bommie rocks at the core of the garden
            let rockCount = richness >= 5 ? 2 : 1
            for r in 0..<rockCount {
                let ang = rng.nextRange(0, .pi * 2.0)
                let dist = r == 0 ? rng.nextRange(0.0, 2.5) : rng.nextRange(3.2, maxRadius * 0.58)
                let pt = KelpOceanField.wrapXZ(hubXZ + SIMD2<Float>(cos(ang) * dist, sin(ang) * dist))
                guard field.seabedSample(atWorldXZ: pt).normalY > 0.74 else { continue }
                let fy = field.renderedNearSeabedHeight(atWorldXZ: pt)
                guard fy >= -66.0 && isClearOfArchesAndChimneys(xz: pt, y: fy, radius: 1.8, allowNearChimney: false) else { continue }
                addInstance(
                    .reefBommie,
                    xz: pt,
                    scale: rng.nextRange(1.05, 1.85),
                    yScale: 0.0,
                    yaw: rng.nextRange(0, .pi * 2.0),
                    hue: rng.nextRange(-0.85, 0.85),
                    phase: rng.nextRange(0, .pi * 2.0)
                )
            }

            // Surround the bommie with varied corals, sea fans, anemones & understory seagrass
            for _ in 0..<richness {
                let ang = rng.nextRange(0, .pi * 2.0)
                let dist = sqrt(rng.nextUnit()) * maxRadius
                let pt = KelpOceanField.wrapXZ(hubXZ + SIMD2<Float>(cos(ang) * dist, sin(ang) * dist))
                let normalY = field.seabedSample(atWorldXZ: pt).normalY
                guard normalY > 0.76 else { continue }
                let fy = field.renderedNearSeabedHeight(atWorldXZ: pt)
                guard fy >= -66.0 && isClearOfArchesAndChimneys(xz: pt, y: fy, radius: 1.4, allowNearChimney: false) else { continue }

                let roll = rng.nextUnit()
                let arch: KelpFloraArchetype
                let sc: Float
                if roll < 0.25 {
                    arch = .tableCoral
                    sc = rng.nextRange(1.15, 2.05)
                } else if roll < 0.50 {
                    arch = .staghornCoral
                    sc = rng.nextRange(1.15, 1.95)
                } else if roll < 0.68 {
                    arch = .brainCoralAndSponge
                    sc = rng.nextRange(1.05, 1.72)
                } else if roll < 0.81 {
                    arch = .seaFan
                    sc = rng.nextRange(1.15, 1.95)
                } else if roll < 0.92 {
                    arch = .anemoneCluster
                    sc = rng.nextRange(1.05, 1.72)
                } else {
                    arch = .seagrassMeadow
                    sc = rng.nextRange(1.15, 1.90)
                }
                addInstance(
                    arch,
                    xz: pt,
                    scale: sc,
                    yScale: 0.0,
                    yaw: rng.nextRange(0, .pi * 2.0),
                    hue: rng.nextRange(-1.0, 1.0),
                    phase: rng.nextRange(0, .pi * 2.0)
                )
            }

            // Optional bull kelp or medium giant kelp spire rising behind a reef bommie
            if allowKelpAccent && hubFloor <= -18.0 && rng.nextUnit() < 0.45 {
                let ang = rng.nextRange(0, .pi * 2.0)
                let pt = KelpOceanField.wrapXZ(hubXZ + SIMD2<Float>(cos(ang) * (maxRadius * 0.7), sin(ang) * (maxRadius * 0.7)))
                let fy = field.renderedNearSeabedHeight(atWorldXZ: pt)
                if fy <= -16.0 && isClearOfArchesAndChimneys(xz: pt, y: fy, radius: 1.5, allowNearChimney: false) {
                    let maxSafeH = max(6.0, (-fy) - 2.6)
                    let desiredH = min(maxSafeH, 11.5 * rng.nextRange(0.85, 1.30))
                    addInstance(.bullKelp, xz: pt, scale: rng.nextRange(0.95, 1.30), yScale: desiredH / 11.5, yaw: rng.nextRange(0, .pi * 2.0), hue: rng.nextRange(-0.8, 0.8), phase: rng.nextRange(0, .pi * 2.0))
                }
            }
        }

        /// Helper: places a towering multi-column kelp cathedral grove with lush seagrass & boulder understory.
        func scatterKelpGrove(around hubXZ: SIMD2<Float>, stalkCount: Int, groveRadius: Float, avoidSpawnLane: Bool) {
            for k in 0..<stalkCount {
                let ang = Float(k) * 2.3999632 + rng.nextRange(-0.4, 0.4)
                let dist = sqrt(rng.nextUnit()) * groveRadius
                let pt = KelpOceanField.wrapXZ(hubXZ + SIMD2<Float>(cos(ang) * dist, sin(ang) * dist))
                if avoidSpawnLane && abs(pt.x) < 14.0 && pt.y <= 14.0 && pt.y >= -184.0 { continue }
                guard field.seabedSample(atWorldXZ: pt).normalY > 0.72 else { continue }
                let floorY = field.renderedNearSeabedHeight(atWorldXZ: pt)
                guard floorY <= -15.5 && floorY >= -76.0 else { continue }
                guard isClearOfArchesAndChimneys(xz: pt, y: floorY, radius: 1.6, allowNearChimney: false) else { continue }

                let maxSafeH = max(6.0, (-floorY) - 2.4)
                let roll = rng.nextUnit()
                let arch: KelpFloraArchetype
                let baseH: Float
                if roll < 0.52 && maxSafeH >= 15.0 {
                    arch = .giantKelpTall
                    baseH = 20.0
                } else if roll < 0.84 {
                    arch = .giantKelpMedium
                    baseH = 14.0
                } else {
                    arch = .bullKelp
                    baseH = 11.5
                }
                // Let towering kelp columns reach high toward the sunlit canopy!
                let desiredH = min(maxSafeH, max(baseH * rng.nextRange(0.86, 1.38), min(maxSafeH, (-floorY) * rng.nextRange(0.68, 0.90))))
                addInstance(
                    arch,
                    xz: pt,
                    scale: rng.nextRange(0.92, 1.38),
                    yScale: desiredH / baseH,
                    yaw: rng.nextRange(0, .pi * 2.0),
                    hue: rng.nextRange(-0.85, 0.85),
                    phase: rng.nextRange(0, .pi * 2.0)
                )
            }

            // Lush mossy boulders, seagrass understory & strawberry anemones nestled around the kelp holdfasts!
            let underCount = max(3, stalkCount / 2)
            for u in 0..<underCount {
                let ang = rng.nextRange(0, .pi * 2.0)
                let dist = sqrt(rng.nextUnit()) * (groveRadius + 3.0)
                let pt = KelpOceanField.wrapXZ(hubXZ + SIMD2<Float>(cos(ang) * dist, sin(ang) * dist))
                guard field.seabedSample(atWorldXZ: pt).normalY > 0.74 else { continue }
                let floorY = field.renderedNearSeabedHeight(atWorldXZ: pt)
                guard floorY >= -76.0 && isClearOfArchesAndChimneys(xz: pt, y: floorY, radius: 1.5, allowNearChimney: false) else { continue }
                let arch: KelpFloraArchetype = (u == 0) ? .reefBommie : (rng.nextUnit() < 0.65 ? .seagrassMeadow : .anemoneCluster)
                addInstance(
                    arch,
                    xz: pt,
                    scale: rng.nextRange(0.95, 1.55),
                    yScale: 0.0,
                    yaw: rng.nextRange(0, .pi * 2.0),
                    hue: rng.nextRange(-0.85, 0.85),
                    phase: rng.nextRange(0, .pi * 2.0)
                )
            }
        }

        // 2a. Authored hero kelp cathedral & vibrant reef floor framing the opening sightline `(0, 0) -> (0, -172)`!
        //     Towering multi-stipe kelp walls flank both sides (`|x| in 15..52 m`), while rich low reef bommies,
        //     corals, sea fans, anemones & swaying seagrass dress the corridor floor underneath the manta!
        for side: Float in [-1.0, 1.0] {
            for k in 0..<40 {
                let z = -8.0 - Float(k) * 4.1 + rng.nextRange(-1.8, 1.8)
                let x = side * rng.nextRange(15.5, 48.0)
                let pt = SIMD2<Float>(x, z)
                let floorY = field.renderedNearSeabedHeight(atWorldXZ: pt)
                guard floorY < -16.0 else { continue }
                guard isClearOfArchesAndChimneys(xz: pt, y: floorY, radius: 1.8, allowNearChimney: false) else { continue }
                let maxSafeH = max(6.5, (-floorY) - 2.4)
                let roll = rng.nextUnit()
                let arch: KelpFloraArchetype = roll < 0.58 ? .giantKelpTall : (roll < 0.88 ? .giantKelpMedium : .bullKelp)
                let baseH: Float = arch == .giantKelpTall ? 20.0 : (arch == .giantKelpMedium ? 14.0 : 11.5)
                let desiredH = min(maxSafeH, max(baseH * rng.nextRange(0.88, 1.38), (-floorY) * rng.nextRange(0.70, 0.90)))
                addInstance(
                    arch,
                    xz: pt,
                    scale: rng.nextRange(0.95, 1.38),
                    yScale: desiredH / baseH,
                    yaw: rng.nextRange(0, .pi * 2.0),
                    hue: rng.nextRange(-0.85, 0.85),
                    phase: rng.nextRange(0, .pi * 2.0)
                )
            }

            // Clustered coral reef gardens along both flanks of the opening corridor!
            for g in 0..<6 {
                let hubZ = -20.0 - Float(g) * 24.0 + rng.nextRange(-4.0, 4.0)
                let hubX = side * rng.nextRange(12.0, 34.0)
                scatterCoralGarden(around: SIMD2<Float>(hubX, hubZ), richness: 6, maxRadius: 10.5, allowKelpAccent: false)
            }
        }

        // Low benthic reef patches (corals, seagrass, anemones, bommies) right along the opening floor!
        for k in 0..<26 {
            let z = -12.0 - Float(k) * 5.6 + rng.nextRange(-2.5, 2.5)
            let x = rng.nextRange(-13.5, 13.5)
            let pt = SIMD2<Float>(x, z)
            guard field.seabedSample(atWorldXZ: pt).normalY > 0.78 else { continue }
            let fy = field.renderedNearSeabedHeight(atWorldXZ: pt)
            guard isClearOfArchesAndChimneys(xz: pt, y: fy, radius: 1.5, allowNearChimney: false) else { continue }
            let roll = rng.nextUnit()
            let arch: KelpFloraArchetype = roll < 0.34 ? .seagrassMeadow
                : (roll < 0.54 ? .tableCoral
                : (roll < 0.70 ? .staghornCoral
                : (roll < 0.82 ? .brainCoralAndSponge
                : (roll < 0.92 ? .anemoneCluster : .reefBommie))))
            addInstance(
                arch,
                xz: pt,
                scale: rng.nextRange(0.90, 1.48),
                yScale: 0.0,
                yaw: rng.nextRange(0, .pi * 2.0),
                hue: rng.nextRange(-1.0, 1.0),
                phase: rng.nextRange(0, .pi * 2.0)
            )
        }

        // 2b. Dress the outer pillars & flanks of EVERY coral arch with lush reef gardens & kelp spires!
        for arch in field.arches {
            for sideSign: Float in [-1.0, 1.0] {
                let pillarBase = arch.centerXZ + arch.spanRightXZ * (sideSign * (arch.pillarHalfSpan + arch.pillarRadius + 5.5))
                scatterCoralGarden(around: pillarBase, richness: 7, maxRadius: 11.0, allowKelpAccent: true)
                // Fore/aft flanking reef gardens framing the arch swim-through vista
                for foreSign: Float in [-1.0, 1.0] {
                    let flankPt = KelpOceanField.wrapXZ(
                        arch.centerXZ
                        + arch.spanRightXZ * (sideSign * (arch.clearSpanWidth * 0.5 + 8.5))
                        + arch.forwardXZ * (foreSign * (arch.lintelRadius + 15.0))
                    )
                    scatterCoralGarden(around: flankPt, richness: 5, maxRadius: 9.0, allowKelpAccent: true)
                }
            }
        }

        // 2c. Hydrothermal tube worm clusters around active volcanic chimneys (filtered to low-slope ledges)!
        for ch in field.chimneys {
            let targetCount = ch.hasActiveVent ? 6 : 3
            var placed = 0
            var tries = 0
            while placed < targetCount && tries < targetCount * 6 {
                tries += 1
                let ang = rng.nextRange(0, .pi * 2.0)
                let dist = ch.baseRadius + rng.nextRange(1.4, 6.2)
                let pt = KelpOceanField.wrapXZ(ch.baseXZ + SIMD2<Float>(cos(ang) * dist, sin(ang) * dist))
                guard field.seabedSample(atWorldXZ: pt).normalY > 0.78 else { continue }
                let floorY = field.renderedNearSeabedHeight(atWorldXZ: pt)
                guard isClearOfArchesAndChimneys(xz: pt, y: floorY, radius: 0.9, allowNearChimney: true) else { continue }
                addInstance(
                    .tubeWorms,
                    xz: pt,
                    scale: rng.nextRange(0.88, 1.42),
                    yScale: 0.0,
                    yaw: rng.nextRange(0, .pi * 2.0),
                    hue: rng.nextRange(-0.5, 0.5),
                    phase: rng.nextRange(0, .pi * 2.0)
                )
                placed += 1
            }
        }

        // 2d. Biome-driven clustered toroidal scatter across all 256 chunks (`16×16`)
        let half = KelpOceanField.halfWorldExtent
        let chunkSize = KelpOceanField.chunkSize
        for cz in 0..<chunksPerSide {
            for cx in 0..<chunksPerSide {
                let x0 = -half + Float(cx) * chunkSize
                let z0 = -half + Float(cz) * chunkSize
                let center = SIMD2<Float>(x0 + chunkSize * 0.5, z0 + chunkSize * 0.5)
                let wCenter = field.biomeWeights(atWorldXZ: center)

                // Kelp Cathedral Groves (rich clustered groves covering ALL kelp chunks so mid-basin kelp feels lush!)
                let kelpGroves = Int((wCenter.kelp * 7.8 + wCenter.coral * 1.8 + wCenter.pelagic * 1.0).rounded())
                for gIdx in 0..<kelpGroves {
                    // Stratified jitter across chunk sub-cells so kelp groves frame every sightline without vast bare voids!
                    let gx = Float(gIdx % 3) / 3.0 + rng.nextRange(0.05, 0.28)
                    let gz = Float((gIdx / 3) % 3) / 3.0 + rng.nextRange(0.05, 0.28)
                    let hub = SIMD2<Float>(x0 + min(chunkSize - 12.0, max(12.0, gx * chunkSize)), z0 + min(chunkSize - 12.0, max(12.0, gz * chunkSize)))
                    let stalks = wCenter.kelp > 0.35 ? Int(rng.nextRange(6.0, 10.5)) : Int(rng.nextRange(3.0, 6.0))
                    scatterKelpGrove(around: hub, stalkCount: stalks, groveRadius: rng.nextRange(13.0, 23.0), avoidSpawnLane: true)
                }

                // Cohesive Coral Reef Bommie Gardens (dense Great Barrier Reef style diving sites across ALL coral & kelp-reef chunks!)
                let coralGardens = Int((wCenter.coral * 10.5 + wCenter.kelp * 4.2 + wCenter.pelagic * 1.6).rounded())
                for gIdx in 0..<coralGardens {
                    let gx = Float(gIdx % 4) / 4.0 + rng.nextRange(0.04, 0.21)
                    let gz = Float((gIdx / 4) % 3) / 3.0 + rng.nextRange(0.05, 0.28)
                    let hub = SIMD2<Float>(x0 + min(chunkSize - 12.0, max(12.0, gx * chunkSize)), z0 + min(chunkSize - 12.0, max(12.0, gz * chunkSize)))
                    let richness = wCenter.coral > 0.35 ? Int(rng.nextRange(6.0, 9.5)) : Int(rng.nextRange(4.0, 6.5))
                    scatterCoralGarden(around: hub, richness: richness, maxRadius: rng.nextRange(11.0, 18.0), allowKelpAccent: wCenter.kelp > 0.22)
                }

                // Living Seabed Floor Dressing (seagrass meadows & encrusted reef rocks between groves/bommies!)
                let floorPatches = Int((wCenter.kelp * 18.0 + wCenter.coral * 18.0 + wCenter.pelagic * 8.0).rounded())
                for _ in 0..<floorPatches {
                    let pt = SIMD2<Float>(x0 + rng.nextRange(6.0, chunkSize - 6.0), z0 + rng.nextRange(6.0, chunkSize - 6.0))
                    guard field.seabedSample(atWorldXZ: pt).normalY > 0.74 else { continue }
                    let floorY = field.renderedNearSeabedHeight(atWorldXZ: pt)
                    guard floorY >= -72.0 else { continue }
                    guard isClearOfArchesAndChimneys(xz: pt, y: floorY, radius: 1.5, allowNearChimney: false) else { continue }
                    let roll = rng.nextUnit()
                    let arch: KelpFloraArchetype = roll < 0.56 ? .seagrassMeadow : (roll < 0.82 ? .reefBommie : .anemoneCluster)
                    addInstance(
                        arch,
                        xz: pt,
                        scale: rng.nextRange(1.05, 1.90),
                        yScale: 0.0,
                        yaw: rng.nextRange(0, .pi * 2.0),
                        hue: rng.nextRange(-0.9, 0.9),
                        phase: rng.nextRange(0, .pi * 2.0)
                    )
                }

                // Deep Volcanic Vent Tube Worms
                let ventSlots = Int((wCenter.vent * 5.5).rounded())
                for _ in 0..<ventSlots {
                    let pt = SIMD2<Float>(x0 + rng.nextRange(6.0, chunkSize - 6.0), z0 + rng.nextRange(6.0, chunkSize - 6.0))
                    guard field.seabedSample(atWorldXZ: pt).normalY > 0.78 else { continue }
                    let floorY = field.renderedNearSeabedHeight(atWorldXZ: pt)
                    guard floorY <= -68.0 else { continue }
                    guard isClearOfArchesAndChimneys(xz: pt, y: floorY, radius: 1.0, allowNearChimney: true) else { continue }
                    addInstance(
                        .tubeWorms,
                        xz: pt,
                        scale: rng.nextRange(0.88, 1.40),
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
        allInstances.reserveCapacity(18_000)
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
}
