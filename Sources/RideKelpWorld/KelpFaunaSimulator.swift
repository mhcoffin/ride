import Foundation
import simd
import RideWorld

/// GPU-ready 64-byte instanced marine fauna transform (matches Metal `KelpFaunaInstance` at `vBuf(2)` byte-for-byte!).
package struct KelpFaunaInstance: Sendable, Equatable {
    /// `xyz` = camera-shifted world position (`canonPos + toroidalShiftXZ(canonPos, near: camPos)`), `w` = uniform scale.
    package var posAndScale: SIMD4<Float>
    /// `x` = yaw (rad, 0 = `-Z`), `y` = pitch (rad), `z` = roll (rad), `w` = periodic animation phase `[0...2π)`.
    package var orientAndPhase: SIMD4<Float>
    /// `x` = species rawValue (`0...4`), `y` = hueShift (`-1...1`), `z` = animEffort/rate, `w` = distFadeAlpha (`0...1`).
    package var speciesAndParams: SIMD4<Float>
    /// `x` = perchedBlend (`0` swimming .. `1` perched) or squid jet surge, `y` = biolum/chromatophore intensity, `zw` = canonical XZ.
    package var extraAndCanonXZ: SIMD4<Float>

    package init(
        posAndScale: SIMD4<Float>,
        orientAndPhase: SIMD4<Float>,
        speciesAndParams: SIMD4<Float>,
        extraAndCanonXZ: SIMD4<Float>
    ) {
        self.posAndScale = posAndScale
        self.orientAndPhase = orientAndPhase
        self.speciesAndParams = speciesAndParams
        self.extraAndCanonXZ = extraAndCanonXZ
    }
}

/// Static canonical mesh ranges for all 5 marine fauna species.
package struct KelpFaunaMeshLibrary {
    package let vertices: [RideVertex]
    package let speciesRanges: [KelpFaunaSpecies: (vertexStart: Int, vertexCount: Int)]

    package static func build() -> KelpFaunaMeshLibrary {
        var verts: [RideVertex] = []
        verts.reserveCapacity(14_000)
        var ranges: [KelpFaunaSpecies: (vertexStart: Int, vertexCount: Int)] = [:]
        for sp in KelpFaunaSpecies.allCases {
            let start = verts.count
            switch sp {
            case .whale: KelpPelagicFaunaMeshes.appendWhale(into: &verts)
            case .shark: KelpPelagicFaunaMeshes.appendShark(into: &verts)
            case .fishSchool: KelpPelagicFaunaMeshes.appendSchoolingFish(into: &verts)
            case .octopus: KelpCephalopodMeshes.appendOctopus(into: &verts)
            case .squid: KelpCephalopodMeshes.appendSquid(into: &verts)
            }
            ranges[sp] = (start, verts.count - start)
        }
        return KelpFaunaMeshLibrary(vertices: verts, speciesRanges: ranges)
    }
}

/// Deterministic toroidal closed-loop orbit for a pelagic swimmer (whale, shark, fish school anchor, or squid shoal).
package struct KelpFaunaLoopPath: Sendable, Equatable {
    package let id: Int
    package let centerXZ: SIMD2<Float>
    package let radiusX: Float
    package let radiusZ: Float
    package let yawTilt: Float
    package let baseY: Float
    package let verticalAmp: Float
    package let angularSpeed: Float // rad/s (+CCW or -CW)
    package let phaseOffset: Float
    package let scale: Float
    package let hueShift: Float
    /// Non-zero for squid shoals: analytic integrated jet-propulsion surge (`s(t) = w*t + surgeAmp * sin(surgeFreq*t)`).
    package let surgeAmp: Float
    package let surgeFreq: Float
    package let memberCount: Int
    package let memberSeed: UInt32
}

/// Deterministic perched-and-hopping reef/trench octopus site strictly grounded to Near-LOD seabed.
package struct KelpOctopusSite: Sendable, Equatable {
    package let id: Int
    package let position: SIMD3<Float>
    package let yaw: Float
    package let scale: Float
    package let hueShift: Float
    package let phaseOffset: Float
    package let maxHopHeight: Float
    package let hopDirXZ: SIMD2<Float>
    package let hopRadius: Float
}

/// Complete deterministic marine fauna population generated once per `KelpOceanField` (cached by `course.workout.id`).
package struct KelpFaunaPopulation: Sendable, Equatable {
    package let whales: [KelpFaunaLoopPath]
    package let sharks: [KelpFaunaLoopPath]
    package let fishSchools: [KelpFaunaLoopPath]
    package let octopuses: [KelpOctopusSite]
    package let squidShoals: [KelpFaunaLoopPath]
}

/// Contiguous range inside the per-frame dynamic `KelpFaunaInstance` buffer for one species.
package struct KelpFaunaDrawSlice: Sendable, Equatable {
    package let species: KelpFaunaSpecies
    package let instanceStart: Int
    package let instanceCount: Int
}

/// Deterministic O(N) toroidal marine fauna generator & per-frame evaluator (zero O(N²) loops, zero per-frame heap allocations!).
package enum KelpFaunaSimulator {
    /// Streaming activation/cull radii (meters). Large swimmers fade `340..420 m`; small schooling fish fade
    /// `165..215 m` (where 0.56 m fish dissolve into Beer-Lambert haze); perched octopuses fade `208..246 m` (< Near-LOD!).
    package static let swimmerFadeStart: Float = 340.0
    package static let swimmerCullDist: Float = 420.0
    package static let fishSchoolFadeStart: Float = 165.0
    package static let fishSchoolCullDist: Float = 215.0
    package static let octopusFadeStart: Float = 208.0
    package static let octopusCullDist: Float = 246.0

    /// Full-body clearance envelopes (meters) validated along entire trajectories including animated fluke/tail/flipper extent!
    package static let whaleBodyRadius: Float = 10.5
    package static let sharkBodyRadius: Float = 4.2
    package static let fishSchoolClearRadius: Float = 5.2
    package static let squidShoalClearRadius: Float = 6.8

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

    // MARK: - 1. Spawn Validation & Deterministic Population Planning

    /// Checks whether a candidate 3D closed loop keeps full `bodyRadius` clearance above rendered/analytic seabed,
    /// below `maxSurfaceY`, and clear of ALL freestanding coral arches (pillars + lintels) and volcanic chimneys!
    package static func isLoopClear(
        _ path: KelpFaunaLoopPath,
        in field: KelpOceanField,
        bodyRadius: Float,
        maxSurfaceY: Float,
        samples: Int = 36
    ) -> Bool {
        if path.baseY + path.verticalAmp > maxSurfaceY { return false }
        let approxPerimeter = Float.pi * (path.radiusX + path.radiusZ)
        let denseCount = Int(ceil(approxPerimeter / max(4.0, bodyRadius * 0.55)))
        let n = max(max(12, samples), denseCount)

        // Pre-filter arches & chimneys against the loop's horizontal bounding disk ONCE (skips obstacle work for ~95% of ocean!)
        let loopOuterR = max(path.radiusX, path.radiusZ) + bodyRadius
        var nearArches: [KelpReefArch] = []
        for arch in field.arches {
            let rel = KelpOceanField.wrapDeltaXZ(from: arch.centerXZ, to: path.centerXZ)
            let broad = arch.boundingRadius + loopOuterR + 4.0
            if simd_length_squared(rel) <= broad * broad {
                nearArches.append(arch)
            }
        }
        var nearChimneys: [KelpVolcanicChimney] = []
        for ch in field.chimneys {
            let rel = KelpOceanField.wrapDeltaXZ(from: ch.baseXZ, to: path.centerXZ)
            let broad = ch.baseRadius + loopOuterR + 4.0
            if simd_length_squared(rel) <= broad * broad {
                nearChimneys.append(ch)
            }
        }

        let chordM = KelpOceanField.seabedChordMargin
        @inline(__always)
        func pointClear(_ p: SIMD3<Float>) -> Bool {
            if p.y > maxSurfaceY { return false }
            let xz = SIMD2<Float>(p.x, p.z)
            let rawH = field.seabedHeight(atWorldXZ: xz)
            if p.y < rawH + chordM + bodyRadius { return false }
            // Only evaluate 4-corner barycentric Near-LOD height when within 6 m of the seabed (max observed near-raw delta ~3.15 m)!
            if p.y < rawH + chordM + bodyRadius + 6.0 {
                let nearH = field.renderedNearSeabedHeight(atWorldXZ: xz)
                if p.y < nearH + chordM + bodyRadius { return false }
            }
            for arch in nearArches {
                if arch.signedClearanceAndNormal(at: p).signedDist - bodyRadius < 0.5 { return false }
            }
            for ch in nearChimneys {
                if p.y <= ch.topY + bodyRadius + 2.0 {
                    if ch.signedClearanceAndNormal(at: p).signedDist - bodyRadius < 0.5 { return false }
                }
            }
            return true
        }

        // Fast coarse early-out before full dense perimeter sweep
        let coarseStride = max(1, n / 16)
        if coarseStride > 1 {
            var i = 0
            while i < n {
                let theta = Float(i) / Float(n) * (.pi * 2.0)
                if !pointClear(evaluateLoopRawPosition(path, theta: theta)) { return false }
                i += coarseStride
            }
        }
        for i in 0..<n {
            if coarseStride > 1 && (i % coarseStride == 0) { continue }
            let theta = Float(i) / Float(n) * (.pi * 2.0)
            if !pointClear(evaluateLoopRawPosition(path, theta: theta)) { return false }
        }
        return true
    }

    package static func generatePopulation(for field: KelpOceanField) -> KelpFaunaPopulation {
        var rng = SplitMix64(state: field.seed ^ 0xFA0A_5EA0_4004)

        // 1. Whales (32 majestic Humpbacks patrolling pelagic drop-offs & kelp edges, including 1 authored hero vista whale!)
        var whales: [KelpFaunaLoopPath] = []
        let heroWhaleCenter = SIMD2<Float>(-145.0, -165.0)
        for tryDepth: Float in [-26.0, -34.0, -44.0, -22.0] {
            let candidate = KelpFaunaLoopPath(
                id: 0,
                centerXZ: heroWhaleCenter,
                radiusX: 110.0,
                radiusZ: 92.0,
                yawTilt: 0.35,
                baseY: tryDepth,
                verticalAmp: 3.5,
                angularSpeed: 2.2 / 100.0,
                phaseOffset: 0.6,
                scale: 1.08,
                hueShift: -0.1,
                surgeAmp: 0.0,
                surgeFreq: 0.0,
                memberCount: 1,
                memberSeed: 0x101
            )
            if isLoopClear(candidate, in: field, bodyRadius: whaleBodyRadius, maxSurfaceY: -12.0, samples: 360) {
                whales.append(candidate)
                break
            }
        }
        var attempts = 0
        while whales.count < 32 && attempts < 560 {
            attempts += 1
            let cx = rng.nextRange(-1500.0, 1500.0)
            let cz = rng.nextRange(-1500.0, 1500.0)
            let center = SIMD2<Float>(cx, cz)
            let w = field.biomeWeights(atWorldXZ: center)
            guard (w.pelagic + w.kelp * 0.65 + w.vent * 0.45) > 0.32 else { continue }
            let rX = rng.nextRange(105.0, 185.0)
            let rZ = rng.nextRange(95.0, 170.0)
            let baseY = rng.nextRange(-56.0, -20.0)
            let speed = rng.nextRange(1.9, 2.6)
            let sign: Float = rng.nextUnit() < 0.5 ? 1.0 : -1.0
            let candidate = KelpFaunaLoopPath(
                id: whales.count,
                centerXZ: center,
                radiusX: rX,
                radiusZ: rZ,
                yawTilt: rng.nextRange(0, .pi),
                baseY: baseY,
                verticalAmp: rng.nextRange(2.0, 4.8),
                angularSpeed: sign * speed / max(60.0, 0.5 * (rX + rZ)),
                phaseOffset: rng.nextRange(0, .pi * 2.0),
                scale: rng.nextRange(0.88, 1.16),
                hueShift: rng.nextRange(-0.35, 0.35),
                surgeAmp: 0.0,
                surgeFreq: 0.0,
                memberCount: 1,
                memberSeed: UInt32(truncatingIfNeeded: rng.next())
            )
            if isLoopClear(candidate, in: field, bodyRadius: whaleBodyRadius, maxSurfaceY: -12.0, samples: 360) {
                whales.append(candidate)
            }
        }

        // 2. Sharks (140 patrolling reef, kelp & pelagic sharks, stratified across 10×10 interleaved cells + 4 authored hero sharks!)
        var sharks: [KelpFaunaLoopPath] = []
        let heroSharkCenters: [(center: SIMD2<Float>, baseY: Float, phase: Float)] = [
            (SIMD2<Float>(48.0, -115.0), -18.0, 1.2),
            (SIMD2<Float>(-52.0, -155.0), -20.0, 3.8),
            (SIMD2<Float>(36.0, -68.0), -16.5, 2.5),
            (SIMD2<Float>(-44.0, -240.0), -19.0, 5.1)
        ]
        for hs in heroSharkCenters {
            for tryCenter in [hs.center, hs.center + SIMD2<Float>(18.0, -30.0)] {
                let candidate = KelpFaunaLoopPath(
                    id: sharks.count,
                    centerXZ: tryCenter,
                    radiusX: 46.0,
                    radiusZ: 40.0,
                    yawTilt: -0.4 + Float(sharks.count) * 0.7,
                    baseY: hs.baseY,
                    verticalAmp: 2.0,
                    angularSpeed: (sharks.count % 2 == 0 ? 1.0 : -1.0) * (3.4 / 44.0),
                    phaseOffset: hs.phase,
                    scale: 1.08,
                    hueShift: Float(sharks.count) * 0.25 - 0.1,
                    surgeAmp: 0.0,
                    surgeFreq: 0.0,
                    memberCount: 1,
                    memberSeed: UInt32(0x202 + sharks.count)
                )
                if isLoopClear(candidate, in: field, bodyRadius: sharkBodyRadius, maxSurfaceY: -6.5, samples: 360) {
                    sharks.append(candidate)
                    break
                }
            }
        }
        let sharkGrid = 10
        let sharkTotalCells = sharkGrid * sharkGrid
        let sharkCellStep = KelpOceanField.worldExtent / Float(sharkGrid)
        for kCell in 0..<sharkTotalCells {
            if sharks.count >= 140 { break }
            let perm = (kCell * 37 + 13) % sharkTotalCells
            let cx = perm % sharkGrid
            let cz = perm / sharkGrid
            let x0 = -KelpOceanField.halfWorldExtent + Float(cx) * sharkCellStep
            let z0 = -KelpOceanField.halfWorldExtent + Float(cz) * sharkCellStep
            for _ in 0..<6 {
                let center = SIMD2<Float>(x0 + rng.nextRange(25.0, sharkCellStep - 25.0), z0 + rng.nextRange(25.0, sharkCellStep - 25.0))
                let floorY = field.seabedHeight(atWorldXZ: center)
                let lowY = max(-56.0, floorY + 8.5)
                let highY = min(-11.0, max(lowY + 4.0, floorY + 28.0))
                guard lowY <= -11.0 else { continue }
                let rX = rng.nextRange(42.0, 94.0)
                let rZ = rng.nextRange(36.0, 86.0)
                let baseY = rng.nextRange(lowY, highY)
                let speed = rng.nextRange(3.0, 4.1)
                let sign: Float = rng.nextUnit() < 0.5 ? 1.0 : -1.0
                let candidate = KelpFaunaLoopPath(
                    id: sharks.count,
                    centerXZ: center,
                    radiusX: rX,
                    radiusZ: rZ,
                    yawTilt: rng.nextRange(0, .pi),
                    baseY: baseY,
                    verticalAmp: rng.nextRange(1.5, 3.6),
                    angularSpeed: sign * speed / max(30.0, 0.5 * (rX + rZ)),
                    phaseOffset: rng.nextRange(0, .pi * 2.0),
                    scale: rng.nextRange(0.86, 1.25),
                    hueShift: rng.nextRange(-0.45, 0.45),
                    surgeAmp: 0.0,
                    surgeFreq: 0.0,
                    memberCount: 1,
                    memberSeed: UInt32(truncatingIfNeeded: rng.next())
                )
                if isLoopClear(candidate, in: field, bodyRadius: sharkBodyRadius, maxSurfaceY: -6.5, samples: 360) {
                    sharks.append(candidate)
                    break
                }
            }
        }
        attempts = 0
        while sharks.count < 140 && attempts < 450 {
            attempts += 1
            let center = SIMD2<Float>(rng.nextRange(-1500.0, 1500.0), rng.nextRange(-1500.0, 1500.0))
            let rX = rng.nextRange(44.0, 98.0)
            let rZ = rng.nextRange(38.0, 90.0)
            let baseY = rng.nextRange(-56.0, -11.5)
            let speed = rng.nextRange(3.0, 4.1)
            let sign: Float = rng.nextUnit() < 0.5 ? 1.0 : -1.0
            let candidate = KelpFaunaLoopPath(
                id: sharks.count,
                centerXZ: center,
                radiusX: rX,
                radiusZ: rZ,
                yawTilt: rng.nextRange(0, .pi),
                baseY: baseY,
                verticalAmp: rng.nextRange(1.5, 3.6),
                angularSpeed: sign * speed / max(30.0, 0.5 * (rX + rZ)),
                phaseOffset: rng.nextRange(0, .pi * 2.0),
                scale: rng.nextRange(0.84, 1.25),
                hueShift: rng.nextRange(-0.45, 0.45),
                surgeAmp: 0.0,
                surgeFreq: 0.0,
                memberCount: 1,
                memberSeed: UInt32(truncatingIfNeeded: rng.next())
            )
            if isLoopClear(candidate, in: field, bodyRadius: sharkBodyRadius, maxSurfaceY: -6.5, samples: 360) {
                sharks.append(candidate)
            }
        }

        // 3. Abundant Schools of Reef & Kelp Fish (~1,850 schools of 52–78 vivid Garibaldi, Chromis, Butterflyfish, Anthias & Jacks!
        //    ~12x denser ocean-wide so every dive vista has multiple lively colorful schools swimming right in front of you!)
        var fishSchools: [KelpFaunaLoopPath] = []
        fishSchools.reserveCapacity(1900)
        // 3a. Authored hero schools framing the opening kelp cathedral & coral arch vista!
        let heroSchoolSpecs: [(center: SIMD2<Float>, rX: Float, rZ: Float, baseY: Float, hue: Float, phase: Float)] = [
            (SIMD2<Float>(-14.0, -56.0), 14.0, 18.0, -21.0,  0.88, 0.4),  // Vivid Garibaldi orange!
            (SIMD2<Float>( 16.0, -82.0), 15.0, 19.0, -22.5, -0.82, 2.0),  // Electric reef blue Chromis!
            (SIMD2<Float>(-20.0, -118.0), 16.0, 20.0, -20.5,  0.38, 3.7), // Sunlit golden Butterflyfish!
            (SIMD2<Float>( 18.0, -142.0), 15.0, 18.0, -19.5, -0.32, 1.1), // Coral-pink Anthias!
            (SIMD2<Float>( -8.0, -205.0), 18.0, 22.0, -18.5,  0.86, 4.9), // Arch-exit Garibaldi!
            (SIMD2<Float>( 28.0, -42.0), 14.0, 16.0, -23.0,  0.00, 2.8),  // Shimmering silver-teal Jacks!
            (SIMD2<Float>( -4.0, -34.0), 12.0, 15.0, -19.0,  0.42, 1.6),  // Close opening Golden Tangs!
            (SIMD2<Float>(-32.0, -90.0), 16.0, 18.0, -17.5, -0.38, 5.2),  // Left kelp wall Anthias!
            (SIMD2<Float>( 32.0, -108.0), 16.0, 18.0, -18.5,  0.82, 0.9), // Right kelp wall Garibaldi!
            (SIMD2<Float>(  6.0, -178.0), 14.0, 16.0, -16.5, -0.78, 3.1)  // Arch crown Chromis!
        ]
        for (idx, hs) in heroSchoolSpecs.enumerated() {
            let candidate = KelpFaunaLoopPath(
                id: fishSchools.count,
                centerXZ: hs.center,
                radiusX: hs.rX,
                radiusZ: hs.rZ,
                yawTilt: 0.25 * Float(idx),
                baseY: hs.baseY,
                verticalAmp: 1.6,
                angularSpeed: (idx % 2 == 0 ? 1.0 : -1.0) * (2.6 / max(14.0, hs.rX)),
                phaseOffset: hs.phase,
                scale: 1.12,
                hueShift: hs.hue,
                surgeAmp: 0.0,
                surgeFreq: 0.0,
                memberCount: 64,
                memberSeed: UInt32(0x300 + idx)
            )
            if isLoopClear(candidate, in: field, bodyRadius: fishSchoolClearRadius, maxSurfaceY: -6.0, samples: 240) {
                fishSchools.append(candidate)
            }
        }
        // 3b. Reef-hugging schools orbiting near EVERY coral arch (both sides!)
        for arch in field.arches {
            for sideSign: Float in [-1.0, 1.0] {
                let offset = arch.forwardXZ * (sideSign * (arch.lintelRadius + 24.0))
                    + arch.spanRightXZ * (sideSign * 10.0)
                let center = KelpOceanField.wrapXZ(arch.centerXZ + offset)
                let localFloor = field.seabedHeight(atWorldXZ: center)
                let baseY = min(-9.5, max(localFloor + 10.8, arch.channelFloorY + 9.5))
                let candidate = KelpFaunaLoopPath(
                    id: fishSchools.count,
                    centerXZ: center,
                    radiusX: 15.0,
                    radiusZ: 17.0,
                    yawTilt: arch.yaw + 0.3,
                    baseY: baseY,
                    verticalAmp: 1.5,
                    angularSpeed: sideSign * (2.7 / 16.0),
                    phaseOffset: rng.nextRange(0, .pi * 2.0),
                    scale: rng.nextRange(0.98, 1.32),
                    hueShift: rng.nextRange(-1.0, 1.0),
                    surgeAmp: 0.0,
                    surgeFreq: 0.0,
                    memberCount: 54,
                    memberSeed: UInt32(truncatingIfNeeded: rng.next())
                )
                if isLoopClear(candidate, in: field, bodyRadius: fishSchoolClearRadius, maxSurfaceY: -6.0, samples: 240) {
                    fishSchools.append(candidate)
                }
            }
        }
        // 3c. Dense basin-wide reef & kelp schools stratified across a 40×40 macro-grid (1,600 cells, 80 m spacing!)
        //     visited in coprime-interleaved order (`467 mod 1600`) so ANY density prefix (including 60% Balanced!)
        //     keeps every diving area teeming with colorful reef & kelp fish!
        let cellCount = 40
        let totalCells = cellCount * cellCount
        let cellStep = KelpOceanField.worldExtent / Float(cellCount)
        for kCell in 0..<totalCells {
            let perm = (kCell * 467 + 29) % totalCells
            let cx = perm % cellCount
            let cz = perm / cellCount
            let x0 = -KelpOceanField.halfWorldExtent + Float(cx) * cellStep
            let z0 = -KelpOceanField.halfWorldExtent + Float(cz) * cellStep
            for _ in 0..<3 {
                let center = SIMD2<Float>(x0 + rng.nextRange(8.0, cellStep - 8.0), z0 + rng.nextRange(8.0, cellStep - 8.0))
                let floorY = field.seabedHeight(atWorldXZ: center)
                // Hug lively scuba reef & kelp-canopy depths right above shallow coral heads and kelp fronds!
                let lowY = max(-58.0, floorY + 6.4)
                let highY = min(-7.8, max(lowY + 1.8, floorY + 18.0))
                guard lowY <= -7.8 else { continue }
                let rX = rng.nextRange(12.0, 28.0)
                let rZ = rng.nextRange(12.0, 26.0)
                let baseY = rng.nextRange(lowY, highY)
                let vAmp = min(rng.nextRange(0.8, 1.9), max(0.3, (-6.2) - baseY))
                let speed = rng.nextRange(2.4, 3.6)
                let sign: Float = rng.nextUnit() < 0.5 ? 1.0 : -1.0
                let memberCount = 52 + Int(rng.next() % 27)
                let candidate = KelpFaunaLoopPath(
                    id: fishSchools.count,
                    centerXZ: center,
                    radiusX: rX,
                    radiusZ: rZ,
                    yawTilt: rng.nextRange(0, .pi),
                    baseY: baseY,
                    verticalAmp: vAmp,
                    angularSpeed: sign * speed / max(12.0, 0.5 * (rX + rZ)),
                    phaseOffset: rng.nextRange(0, .pi * 2.0),
                    scale: rng.nextRange(0.95, 1.38),
                    hueShift: rng.nextRange(-1.0, 1.0),
                    surgeAmp: 0.0,
                    surgeFreq: 0.0,
                    memberCount: memberCount,
                    memberSeed: UInt32(truncatingIfNeeded: rng.next())
                )
                if isLoopClear(candidate, in: field, bodyRadius: fishSchoolClearRadius, maxSurfaceY: -6.0, samples: 240) {
                    fishSchools.append(candidate)
                    break
                }
            }
        }
        // Extra dense shallow-reef & kelp-canopy bonus layer (~280 additional vibrant reef-hugging schools!)
        attempts = 0
        while fishSchools.count < 1850 && attempts < 600 {
            attempts += 1
            let center = SIMD2<Float>(rng.nextRange(-1520.0, 1520.0), rng.nextRange(-1520.0, 1520.0))
            let floorY = field.seabedHeight(atWorldXZ: center)
            let lowY = max(-48.0, floorY + 6.4)
            let highY = min(-7.8, max(lowY + 1.8, floorY + 16.0))
            guard lowY <= -7.8 else { continue }
            let rX = rng.nextRange(12.0, 30.0)
            let rZ = rng.nextRange(12.0, 28.0)
            let baseY = rng.nextRange(lowY, highY)
            let vAmp = min(rng.nextRange(0.8, 1.9), max(0.3, (-6.2) - baseY))
            let speed = rng.nextRange(2.4, 3.6)
            let sign: Float = rng.nextUnit() < 0.5 ? 1.0 : -1.0
            let memberCount = 52 + Int(rng.next() % 27)
            let candidate = KelpFaunaLoopPath(
                id: fishSchools.count,
                centerXZ: center,
                radiusX: rX,
                radiusZ: rZ,
                yawTilt: rng.nextRange(0, .pi),
                baseY: baseY,
                verticalAmp: vAmp,
                angularSpeed: sign * speed / max(12.0, 0.5 * (rX + rZ)),
                phaseOffset: rng.nextRange(0, .pi * 2.0),
                scale: rng.nextRange(0.95, 1.38),
                hueShift: rng.nextRange(-1.0, 1.0),
                surgeAmp: 0.0,
                surgeFreq: 0.0,
                memberCount: memberCount,
                memberSeed: UInt32(truncatingIfNeeded: rng.next())
            )
            if isLoopClear(candidate, in: field, bodyRadius: fishSchoolClearRadius, maxSurfaceY: -6.0, samples: 240) {
                fishSchools.append(candidate)
            }
        }

        // 4. Perched & Hopping Octopuses (up to 180 sites strictly grounded on verified low-slope Near-LOD reef & trench ledges!)
        var octopuses: [KelpOctopusSite] = []
        func tryPlaceOctopus(at xz: SIMD2<Float>, scale: Float, hue: Float, phase: Float) -> Bool {
            let wrapped = KelpOceanField.wrapXZ(xz)
            let samp = field.seabedSample(atWorldXZ: wrapped)
            guard samp.normalY > 0.86 else { return false }
            let centerNearY = field.renderedNearSeabedHeight(atWorldXZ: wrapped)
            guard centerNearY <= -14.0 && centerNearY >= -92.0 else { return false }
            let footR: Float = 1.15 * scale
            var minNearY = centerNearY
            var maxNearY = centerNearY
            for s in 0..<8 {
                let ang = Float(s) / 8.0 * (.pi * 2.0)
                let rim = KelpOceanField.wrapXZ(wrapped + SIMD2<Float>(cos(ang) * footR, sin(ang) * footR))
                let ry = field.renderedNearSeabedHeight(atWorldXZ: rim)
                minNearY = min(minNearY, ry)
                maxNearY = max(maxNearY, ry)
            }
            // Reject sloped ledges so all 8 animated arms rest gently on the seabed without burying or hovering!
            guard (maxNearY - minNearY) <= 0.16 else { return false }
            let basePos = SIMD3<Float>(wrapped.x, maxNearY + 0.01, wrapped.y)
            // Verify clear of arches, chimneys & surface across the entire perched + hopping volume!
            let hopHeight: Float = min(2.8, max(0.0, (-6.0) - basePos.y))
            for hCheck: Float in [0.6, hopHeight + 1.0] {
                let obs = field.evaluateSolidObstacleClearance(
                    at: SIMD3<Float>(basePos.x, basePos.y + hCheck, basePos.z),
                    queryRadius: 1.6 * scale
                )
                if obs.signedClearance < 0.8 { return false }
            }
            let hopAng = phase * 1.7
            octopuses.append(KelpOctopusSite(
                id: octopuses.count,
                position: basePos,
                yaw: phase,
                scale: scale,
                hueShift: hue,
                phaseOffset: phase,
                maxHopHeight: hopHeight,
                hopDirXZ: SIMD2<Float>(cos(hopAng), sin(hopAng)),
                hopRadius: 0.65
            ))
            return true
        }
        // Authored hero octopuses perched along the opening coral shelf & kelp alley!
        for (idx, candidateXZ) in [
            SIMD2<Float>(16.0, -56.0),
            SIMD2<Float>(-18.0, -82.0),
            SIMD2<Float>(22.0, -96.0),
            SIMD2<Float>(-14.0, -138.0),
            SIMD2<Float>(14.0, -152.0)
        ].enumerated() {
            _ = tryPlaceOctopus(at: candidateXZ, scale: 1.20, hue: Float(idx) * 0.25 - 0.3, phase: 0.8 + Float(idx) * 1.4)
            if octopuses.count >= 3 { break }
        }
        attempts = 0
        while octopuses.count < 180 && attempts < 2200 {
            attempts += 1
            let pt = SIMD2<Float>(rng.nextRange(-1520.0, 1520.0), rng.nextRange(-1520.0, 1520.0))
            let w = field.biomeWeights(atWorldXZ: pt)
            guard (w.coral + w.kelp * 0.75 + w.vent * 0.6) > 0.34 else { continue }
            _ = tryPlaceOctopus(
                at: pt,
                scale: rng.nextRange(0.92, 1.38),
                hue: rng.nextRange(-0.6, 0.6),
                phase: rng.nextRange(0, .pi * 2.0)
            )
        }

        // 5. Bioluminescent Squid Shoals (88 shoals of 12 squid cruising mid-water pelagic, kelp edges & deep trenches!)
        var squidShoals: [KelpFaunaLoopPath] = []
        attempts = 0
        while squidShoals.count < 88 && attempts < 960 {
            attempts += 1
            let center = SIMD2<Float>(rng.nextRange(-1500.0, 1500.0), rng.nextRange(-1500.0, 1500.0))
            let w = field.biomeWeights(atWorldXZ: center)
            guard (w.vent + w.pelagic * 0.85 + w.kelp * 0.45) > 0.32 else { continue }
            let rX = rng.nextRange(34.0, 82.0)
            let rZ = rng.nextRange(30.0, 76.0)
            let baseY = rng.nextRange(-82.0, -22.0)
            let speed = rng.nextRange(2.2, 3.2)
            let sign: Float = rng.nextUnit() < 0.5 ? 1.0 : -1.0
            let angSpeed = sign * speed / max(28.0, 0.5 * (rX + rZ))
            let surgeFreq = rng.nextRange(1.4, 2.0)
            // Guarantee strictly forward monotonic jet-propulsion velocity: `surgeAmp * surgeFreq = 0.55 * |angSpeed| < |angSpeed|`!
            let surgeAmp = (0.55 * abs(angSpeed)) / surgeFreq
            let candidate = KelpFaunaLoopPath(
                id: squidShoals.count,
                centerXZ: center,
                radiusX: rX,
                radiusZ: rZ,
                yawTilt: rng.nextRange(0, .pi),
                baseY: baseY,
                verticalAmp: rng.nextRange(2.0, 4.5),
                angularSpeed: angSpeed,
                phaseOffset: rng.nextRange(0, .pi * 2.0),
                scale: rng.nextRange(0.92, 1.32),
                hueShift: rng.nextRange(-0.5, 0.5),
                surgeAmp: surgeAmp,
                surgeFreq: surgeFreq,
                memberCount: 12,
                memberSeed: UInt32(truncatingIfNeeded: rng.next())
            )
            if isLoopClear(candidate, in: field, bodyRadius: squidShoalClearRadius, maxSurfaceY: -12.0, samples: 240) {
                squidShoals.append(candidate)
            }
        }

        return KelpFaunaPopulation(
            whales: whales,
            sharks: sharks,
            fishSchools: fishSchools,
            octopuses: octopuses,
            squidShoals: squidShoals
        )
    }

    // MARK: - 2. Pure O(N) Deterministic Toroidal Evaluation

    private static func evaluateLoopRawPosition(_ path: KelpFaunaLoopPath, theta: Float) -> SIMD3<Float> {
        let ct = cos(theta), st = sin(theta)
        let lx = path.radiusX * ct
        let lz = path.radiusZ * st
        let cy = cos(path.yawTilt), sy = sin(path.yawTilt)
        let wx = KelpOceanField.wrapCoord(path.centerXZ.x + lx * cy - lz * sy)
        let wz = KelpOceanField.wrapCoord(path.centerXZ.y + lx * sy + lz * cy)
        let wy = path.baseY + sin(theta * 2.0 + path.phaseOffset) * path.verticalAmp
        return SIMD3<Float>(wx, wy, wz)
    }

    private static func evaluateLoopPose(
        _ path: KelpFaunaLoopPath,
        visualTime: Float
    ) -> (pos: SIMD3<Float>, fwd: SIMD3<Float>, yaw: Float, pitch: Float, roll: Float, surgePulse: Float) {
        let twoPi: Float = .pi * 2.0
        var baseTheta = (path.phaseOffset + path.angularSpeed * visualTime).truncatingRemainder(dividingBy: twoPi)
        if baseTheta < 0 { baseTheta += twoPi }

        // Analytic integrated jet-propulsion surge for squid: smooth continuous theta(t) with rhythmic bursts!
        var surgePulse: Float = 0.0
        if path.surgeAmp > 1e-4 && path.surgeFreq > 1e-4 {
            let sPh = (visualTime * path.surgeFreq + path.phaseOffset).truncatingRemainder(dividingBy: twoPi)
            let dirSign: Float = path.angularSpeed >= 0 ? 1.0 : -1.0
            baseTheta += dirSign * path.surgeAmp * sin(sPh)
            surgePulse = 0.5 + 0.5 * cos(sPh)
        }

        let pos = evaluateLoopRawPosition(path, theta: baseTheta)
        let eps: Float = path.angularSpeed >= 0 ? 0.025 : -0.025
        let ahead = evaluateLoopRawPosition(path, theta: baseTheta + eps)
        let delta = KelpOceanField.wrapDelta3D(from: pos, to: ahead)
        let dLen = simd_length(delta)
        let fwd = dLen > 1e-5 ? (delta / dLen) : SIMD3<Float>(0, 0, -1)
        // Local forward is `-Z`, yaw = 0 faces `(0, 0, -1)`, yaw rotates clockwise toward `+X`
        let yaw = atan2(fwd.x, -fwd.z)
        let horizLen = max(1e-4, hypot(fwd.x, fwd.z))
        let pitch = atan2(fwd.y, horizLen)
        // Positive roll banks right in `KelpFloraAndFauna.metal`; positive `angularSpeed` increases yaw (turns right).
        let turnRoll: Float = (path.angularSpeed >= 0 ? 1.0 : -1.0) * 0.14
        return (pos, fwd, yaw, pitch, turnRoll, surgePulse)
    }

    private static func hashFloat(_ seed: UInt32, _ salt: UInt32) -> Float {
        var h = seed &* 0x9E37_79B1 &+ salt &* 0x85EB_CA6B
        h ^= h >> 16
        h &*= 0x7FEB_352D
        h ^= h >> 15
        return Float(h & 0x00FF_FFFF) / Float(0x0100_0000)
    }

    private static func activeCount(total: Int, density: Double) -> Int {
        guard total > 0, density > 0.005 else { return 0 }
        let clamped = max(0.0, min(1.0, density))
        return max(1, min(total, Int((Double(total) * clamped).rounded())))
    }

    private static func smoothFade(dist: Float, start: Float, end: Float) -> Float {
        if dist >= end { return 0.0 }
        if dist <= start { return 1.0 }
        let u = (dist - start) / max(1e-4, end - start)
        return 1.0 - (u * u * (3.0 - 2.0 * u))
    }

    /// Pure stateless O(N) fauna evaluation into caller's scratch array (zero per-frame heap allocations after warm-up!).
    /// Returns contiguous per-species `KelpFaunaDrawSlice` ranges ready for instanced Metal encoding.
    @discardableResult
    package static func evaluate(
        field: KelpOceanField,
        population: KelpFaunaPopulation,
        densities: KelpFaunaDensitySettings,
        visualTime: Float,
        camPos: SIMD3<Float>,
        mantaPos: SIMD3<Float>,
        into out: inout [KelpFaunaInstance]
    ) -> [KelpFaunaDrawSlice] {
        out.removeAll(keepingCapacity: true)
        var slices: [KelpFaunaDrawSlice] = []
        slices.reserveCapacity(5)
        let twoPi: Float = .pi * 2.0

        func wrapPhase(_ x: Float) -> Float {
            var r = x.truncatingRemainder(dividingBy: twoPi)
            if r < 0 { r += twoPi }
            return r
        }

        // 1. Whales (majestic slow fluke stroke + gentle radial avoidance nudge near manta)
        let whaleStart = out.count
        let whaleLimit = activeCount(total: population.whales.count, density: densities[.whale])
        for i in 0..<whaleLimit {
            let path = population.whales[i]
            let pose = evaluateLoopPose(path, visualTime: visualTime)
            var canon = pose.pos
            // Gentle clearance-clamped avoidance nudge if manta glides within 22 m (smooth C0, zero binary snap!)
            let fromManta = KelpOceanField.wrapDelta3D(from: mantaPos, to: canon)
            let md = simd_length(fromManta)
            if md < 22.0 && md > 1e-3 {
                let ramp = smoothstep01(0.0, 2.0, md) * (1.0 - smoothstep01(10.0, 22.0, md))
                let dir = fromManta / md
                let xz = SIMD2<Float>(canon.x, canon.z)
                let floorY = max(field.renderedNearSeabedHeight(atWorldXZ: xz), field.seabedHeight(atWorldXZ: xz))
                    + KelpOceanField.seabedChordMargin
                let floorMargin = (canon.y - floorY) - whaleBodyRadius
                let ceilMargin = (-12.0) - canon.y
                let obsMargin = field.evaluateSolidObstacleClearance(at: canon, queryRadius: whaleBodyRadius).signedClearance
                let avail = max(0.0, min(floorMargin, min(ceilMargin, obsMargin)))
                let nudgeAmt = min(ramp * 1.8, avail)
                if nudgeAmt > 1e-4 {
                    canon = KelpOceanField.wrapPosition(canon + dir * nudgeAmt)
                }
            }
            let camDelta = KelpOceanField.wrapDelta3D(from: camPos, to: canon)
            let camDist = simd_length(camDelta)
            let alpha = smoothFade(dist: camDist, start: swimmerFadeStart, end: swimmerCullDist)
            if alpha <= 0.005 { continue }

            let shift = KelpOceanField.toroidalShiftXZ(for: canon, near: camPos)
            let shiftedPos = SIMD3<Float>(canon.x + shift.x, canon.y, canon.z + shift.y)
            let phase = wrapPhase(visualTime * 1.15 + path.phaseOffset)
            out.append(KelpFaunaInstance(
                posAndScale: SIMD4<Float>(shiftedPos, path.scale),
                orientAndPhase: SIMD4<Float>(pose.yaw, pose.pitch, pose.roll, phase),
                speciesAndParams: SIMD4<Float>(0.0, path.hueShift, 1.0, alpha),
                extraAndCanonXZ: SIMD4<Float>(0.0, 0.0, canon.x, canon.z)
            ))
        }
        if out.count > whaleStart {
            slices.append(KelpFaunaDrawSlice(species: .whale, instanceStart: whaleStart, instanceCount: out.count - whaleStart))
        }

        // 2. Sharks (patrol circuits + smooth radial veer-off when manta approaches within 14 m!)
        let sharkStart = out.count
        let sharkLimit = activeCount(total: population.sharks.count, density: densities[.shark])
        for i in 0..<sharkLimit {
            let path = population.sharks[i]
            let pose = evaluateLoopPose(path, visualTime: visualTime)
            var canon = pose.pos
            var yaw = pose.yaw
            var roll = pose.roll
            let fromManta = KelpOceanField.wrapDelta3D(from: mantaPos, to: canon)
            let md = simd_length(fromManta)
            if md < 14.0 && md > 1e-3 {
                let ramp = smoothstep01(0.0, 1.2, md) * (1.0 - smoothstep01(5.0, 14.0, md))
                let dir = fromManta / md
                let xz = SIMD2<Float>(canon.x, canon.z)
                let floorY = max(field.renderedNearSeabedHeight(atWorldXZ: xz), field.seabedHeight(atWorldXZ: xz))
                    + KelpOceanField.seabedChordMargin
                let floorMargin = (canon.y - floorY) - sharkBodyRadius
                let ceilMargin = (-6.5) - canon.y
                let obsMargin = field.evaluateSolidObstacleClearance(at: canon, queryRadius: sharkBodyRadius).signedClearance
                let avail = max(0.0, min(floorMargin, min(ceilMargin, obsMargin)))
                let nudgeAmt = min(ramp * 1.8, avail)
                if nudgeAmt > 1e-4 {
                    let smoothWeight = nudgeAmt / 1.8
                    canon = KelpOceanField.wrapPosition(canon + dir * nudgeAmt)
                    let awayYaw = atan2(dir.x, -dir.z)
                    let dy = normalizeAngle(awayYaw - yaw)
                    let turnSin = sin(dy)
                    yaw += turnSin * smoothWeight * 0.55
                    roll += turnSin * smoothWeight * 0.35
                }
            }
            let camDist = simd_length(KelpOceanField.wrapDelta3D(from: camPos, to: canon))
            let alpha = smoothFade(dist: camDist, start: swimmerFadeStart, end: swimmerCullDist)
            if alpha <= 0.005 { continue }

            let shift = KelpOceanField.toroidalShiftXZ(for: canon, near: camPos)
            let shiftedPos = SIMD3<Float>(canon.x + shift.x, canon.y, canon.z + shift.y)
            let phase = wrapPhase(visualTime * 3.6 + path.phaseOffset)
            out.append(KelpFaunaInstance(
                posAndScale: SIMD4<Float>(shiftedPos, path.scale),
                orientAndPhase: SIMD4<Float>(yaw, pose.pitch, roll, phase),
                speciesAndParams: SIMD4<Float>(1.0, path.hueShift, 1.0, alpha),
                extraAndCanonXZ: SIMD4<Float>(0.0, 0.0, canon.x, canon.z)
            ))
        }
        if out.count > sharkStart {
            slices.append(KelpFaunaDrawSlice(species: .shark, instanceStart: sharkStart, instanceCount: out.count - sharkStart))
        }

        // 3. Schools of Fish (STRICT O(N) harmonic vortex + dynamic radial manta-parting across ±1600 m!)
        let fishStart = out.count
        let fishDensity = max(0.0, min(1.0, densities[.fishSchool]))
        let schoolLimit = activeCount(total: population.fishSchools.count, density: fishDensity)
        for sIdx in 0..<schoolLimit {
            let school = population.fishSchools[sIdx]
            let anchor = evaluateLoopPose(school, visualTime: visualTime)
            let anchorCamDist = simd_length(KelpOceanField.wrapDelta3D(from: camPos, to: anchor.pos))
            if anchorCamDist > fishSchoolCullDist + 14.0 { continue }

            let schoolFwd = anchor.fwd
            let worldUp = SIMD3<Float>(0, 1, 0)
            let schoolRight = simd_length_squared(simd_cross(schoolFwd, worldUp)) > 1e-5
                ? simd_normalize(simd_cross(schoolFwd, worldUp))
                : SIMD3<Float>(1, 0, 0)
            let schoolUp = simd_cross(schoolRight, schoolFwd)

            let perSchoolCount = max(24, Int((Float(school.memberCount) * Float(0.60 + 0.40 * fishDensity)).rounded()))
            let mantaToAnchorDist = simd_length(KelpOceanField.wrapDelta3D(from: mantaPos, to: anchor.pos))
            let checkMantaParting = (mantaToAnchorDist < 22.0)

            for fIdx in 0..<perSchoolCount {
                let s0 = school.memberSeed &+ UInt32(fIdx * 17)
                let rNorm = pow(hashFloat(s0, 1), 0.55)
                let az = hashFloat(s0, 2) * twoPi
                let el = (hashFloat(s0, 3) - 0.5) * 2.0
                let ph = hashFloat(s0, 4) * twoPi
                let fishScale = school.scale * (0.85 + hashFloat(s0, 5) * 0.42)

                // Deterministic swirling vortex offset in school-local frame (strictly inside `fishSchoolClearRadius = 5.2 m`!)
                let swirlAng = wrapPhase(az + visualTime * (0.55 + 0.35 * rNorm))
                let lat = cos(swirlAng) * rNorm * 3.8
                let lon = sin(swirlAng) * rNorm * 4.4 + sin(wrapPhase(visualTime * 1.4 + ph)) * 0.45
                let vert = el * (1.0 - rNorm * 0.35) * 1.9 + cos(wrapPhase(visualTime * 1.2 + ph)) * 0.25
                let localOff = schoolRight * lat + schoolFwd * lon + schoolUp * vert
                var canon = KelpOceanField.wrapPosition(anchor.pos + localOff)
                var yaw = anchor.yaw + sin(wrapPhase(visualTime * 2.1 + ph)) * 0.10
                var pitch = anchor.pitch
                var rateMul: Float = 1.0

                // Dynamic radial parting around the giant manta ray via toroidal `wrapDelta3D` (radius 9 m, smooth center!)
                if checkMantaParting {
                    let fromManta = KelpOceanField.wrapDelta3D(from: mantaPos, to: canon)
                    let md = simd_length(fromManta)
                    if md < 9.5 && md > 1e-4 {
                        let partW = smoothstep01(0.0, 0.55, md) * (1.0 - smoothstep01(2.2, 9.5, md))
                        let pushDir = fromManta / md
                        let pushed = KelpOceanField.wrapPosition(canon + pushDir * (partW * 4.6))
                        let floorY = field.seabedHeight(atWorldXZ: SIMD2<Float>(pushed.x, pushed.z)) + 0.65
                        let clampedY = max(floorY, min(-1.8, pushed.y))
                        let cand = SIMD3<Float>(pushed.x, clampedY, pushed.z)
                        if field.evaluateSolidObstacleClearance(at: cand, queryRadius: 0.45).signedClearance >= 0.0 {
                            canon = cand
                            let awayYaw = atan2(pushDir.x, -pushDir.z)
                            yaw += normalizeAngle(awayYaw - yaw) * partW * 0.72
                            pitch = max(-0.55, min(0.55, pitch + pushDir.y * partW * 0.45))
                            rateMul = 1.0 + partW * 1.45
                        }
                    }
                }

                let camDist = simd_length(KelpOceanField.wrapDelta3D(from: camPos, to: canon))
                let alpha = smoothFade(dist: camDist, start: fishSchoolFadeStart, end: fishSchoolCullDist)
                if alpha <= 0.005 { continue }

                let shift = KelpOceanField.toroidalShiftXZ(for: canon, near: camPos)
                let shiftedPos = SIMD3<Float>(canon.x + shift.x, canon.y, canon.z + shift.y)
                let fishPhase = wrapPhase(visualTime * 9.5 + ph)
                out.append(KelpFaunaInstance(
                    posAndScale: SIMD4<Float>(shiftedPos, fishScale),
                    orientAndPhase: SIMD4<Float>(yaw, pitch, 0.0, fishPhase),
                    speciesAndParams: SIMD4<Float>(2.0, school.hueShift, rateMul, alpha),
                    extraAndCanonXZ: SIMD4<Float>(0.0, 0.0, canon.x, canon.z)
                ))
            }
        }
        if out.count > fishStart {
            slices.append(KelpFaunaDrawSlice(species: .fishSchool, instanceStart: fishStart, instanceCount: out.count - fishStart))
        }

        // 4. Perched & Hopping Octopuses (culled strictly < 246 m inside Near-LOD!)
        let octoStart = out.count
        let octoLimit = activeCount(total: population.octopuses.count, density: densities[.octopus])
        for i in 0..<octoLimit {
            let site = population.octopuses[i]
            let camDist = simd_length(KelpOceanField.wrapDelta3D(from: camPos, to: site.position))
            let alpha = smoothFade(dist: camDist, start: octopusFadeStart, end: octopusCullDist)
            if alpha <= 0.005 { continue }

            // Deterministic 18 s cycle: ~68% perched on coral ledge waving arms, ~32% graceful pulsing mid-water hop!
            let cycleLen: Float = 18.0
            let cycT = ((visualTime + site.phaseOffset * 2.8).truncatingRemainder(dividingBy: cycleLen) + cycleLen).truncatingRemainder(dividingBy: cycleLen)
            let hopFrac: Float = cycT > 12.2 ? ((cycT - 12.2) / 5.8) : 0.0
            let hopEnv: Float = hopFrac > 0.0 ? sin(hopFrac * .pi) : 0.0
            let hopLift = pow(hopEnv, 1.35) * site.maxHopHeight
            let hopLat = sin(hopFrac * .pi * 2.0) * site.hopRadius * hopEnv
            let canon = KelpOceanField.wrapPosition(SIMD3<Float>(
                site.position.x + site.hopDirXZ.x * hopLat,
                site.position.y + hopLift,
                site.position.z + site.hopDirXZ.y * hopLat
            ))

            let shift = KelpOceanField.toroidalShiftXZ(for: canon, near: camPos)
            let shiftedPos = SIMD3<Float>(canon.x + shift.x, canon.y, canon.z + shift.y)
            let armPhase = wrapPhase(visualTime * 2.4 + site.phaseOffset)
            let chrom = 0.5 + 0.5 * sin(wrapPhase(visualTime * 0.75 + site.phaseOffset * 1.9))
            let perchedBlend = 1.0 - hopEnv
            out.append(KelpFaunaInstance(
                posAndScale: SIMD4<Float>(shiftedPos, site.scale),
                orientAndPhase: SIMD4<Float>(site.yaw + hopEnv * 0.4, hopEnv * 0.25, 0.0, armPhase),
                speciesAndParams: SIMD4<Float>(3.0, site.hueShift, 1.0, alpha),
                extraAndCanonXZ: SIMD4<Float>(perchedBlend, chrom, canon.x, canon.z)
            ))
        }
        if out.count > octoStart {
            slices.append(KelpFaunaDrawSlice(species: .octopus, instanceStart: octoStart, instanceCount: out.count - octoStart))
        }

        // 5. Bioluminescent Squid Shoals (deterministic jet-propulsion surge + deep-trench photophores!)
        let squidStart = out.count
        let squidLimit = activeCount(total: population.squidShoals.count, density: densities[.squid])
        for sIdx in 0..<squidLimit {
            let shoal = population.squidShoals[sIdx]
            let anchor = evaluateLoopPose(shoal, visualTime: visualTime)
            let anchorCamDist = simd_length(KelpOceanField.wrapDelta3D(from: camPos, to: anchor.pos))
            if anchorCamDist > swimmerCullDist + 12.0 { continue }

            let worldUp = SIMD3<Float>(0, 1, 0)
            let right = simd_length_squared(simd_cross(anchor.fwd, worldUp)) > 1e-5
                ? simd_normalize(simd_cross(anchor.fwd, worldUp))
                : SIMD3<Float>(1, 0, 0)
            let up = simd_cross(right, anchor.fwd)

            for mIdx in 0..<shoal.memberCount {
                let s0 = shoal.memberSeed &+ UInt32(mIdx * 29)
                let ox = (hashFloat(s0, 1) - 0.5) * 6.5
                let oy = (hashFloat(s0, 2) - 0.5) * 3.4
                let oz = (hashFloat(s0, 3) - 0.5) * 7.5
                let ph = hashFloat(s0, 4) * twoPi
                let canon = KelpOceanField.wrapPosition(anchor.pos + right * ox + up * oy + anchor.fwd * oz)

                let camDist = simd_length(KelpOceanField.wrapDelta3D(from: camPos, to: canon))
                let alpha = smoothFade(dist: camDist, start: swimmerFadeStart, end: swimmerCullDist)
                if alpha <= 0.005 { continue }

                let shift = KelpOceanField.toroidalShiftXZ(for: canon, near: camPos)
                let shiftedPos = SIMD3<Float>(canon.x + shift.x, canon.y, canon.z + shift.y)
                let tentPhase = wrapPhase(visualTime * 4.2 + ph)
                let biolum = 0.55 + 0.45 * sin(wrapPhase(visualTime * 1.8 + ph))
                out.append(KelpFaunaInstance(
                    posAndScale: SIMD4<Float>(shiftedPos, shoal.scale * (0.85 + hashFloat(s0, 5) * 0.30)),
                    orientAndPhase: SIMD4<Float>(anchor.yaw, anchor.pitch, anchor.roll, tentPhase),
                    speciesAndParams: SIMD4<Float>(4.0, shoal.hueShift, 1.0, alpha),
                    extraAndCanonXZ: SIMD4<Float>(anchor.surgePulse, biolum, canon.x, canon.z)
                ))
            }
        }
        if out.count > squidStart {
            slices.append(KelpFaunaDrawSlice(species: .squid, instanceStart: squidStart, instanceCount: out.count - squidStart))
        }

        return slices
    }

    private static func smoothstep01(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - edge0) / max(1e-5, edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    private static func normalizeAngle(_ a: Float) -> Float {
        var r = a.truncatingRemainder(dividingBy: .pi * 2.0)
        if r > .pi { r -= .pi * 2.0 }
        if r < -.pi { r += .pi * 2.0 }
        return r
    }
}
