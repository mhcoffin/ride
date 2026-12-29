import Foundation
import simd
import RideWorld

/// Normalized weights of the four interlocking underwater biomes at a seabed point (`sum == 1`).
package struct KelpBiomeWeights: Sendable, Equatable {
    package let kelp: Float
    package let coral: Float
    package let vent: Float
    package let pelagic: Float

    package init(kelp: Float, coral: Float, vent: Float, pelagic: Float) {
        self.kelp = kelp
        self.coral = coral
        self.vent = vent
        self.pelagic = pelagic
    }
}

/// Complete deterministic geomorphology sample of the Kelp World seabed at `(worldX, worldZ)`.
package struct KelpSeabedSample: Sendable, Equatable {
    /// Seabed elevation in meters (`<= -10.0`, where `seaSurfaceY == 0.0`).
    package let y: Float
    /// Smoothly blended biome weights (`kelp + coral + vent + pelagic == 1`).
    package let weights: KelpBiomeWeights
    /// Sandy channel / ripple coverage mask `[0...1]`.
    package let sandMask: Float
    /// Exposed reef limestone / volcanic basalt rock mask `[0...1]`.
    package let rockMask: Float
    /// Subtle glowing magma fissure mask `[0...1]` inside deep volcanic vent trenches.
    package let fissureGlow: Float
    /// Upward surface normal Y component `[0.2...1.0]`.
    package let normalY: Float

    package init(
        y: Float,
        weights: KelpBiomeWeights,
        sandMask: Float,
        rockMask: Float,
        fissureGlow: Float,
        normalY: Float
    ) {
        self.y = y
        self.weights = weights
        self.sandMask = sandMask
        self.rockMask = rockMask
        self.fissureGlow = fissureGlow
        self.normalY = normalY
    }
}

/// Complete deterministic open-3D toroidal Kelp World ocean basin (`3200 × 3200 m`).
/// Every spatial frequency is an exact integer multiple of `2π / worldExtent`, guaranteeing
/// C-infinity periodicity across `±1600 m` in both X and Z with zero edges or seams.
package struct KelpOceanField: Sendable {
    /// Total periodic world extent along X and Z (meters).
    package static let worldExtent: Float = 3200.0
    /// Half world extent (`±1600.0 m`).
    package static let halfWorldExtent: Float = 1600.0
    /// Water surface elevation (world Y meters; all underwater coordinates have `Y <= 0`).
    package static let seaSurfaceY: Float = 0.0
    /// Lowest wave trough below `seaSurfaceY` so the manta's dorsal wingtip stays submerged.
    package static let surfaceWaveMinY: Float = -0.5
    /// Deepest allowed abyssal swim floor (world Y meters).
    package static let abyssFloorY: Float = -132.0
    /// Default spawn altitude in the authored sunlit opening vista (24 m below surface).
    package static let defaultSpawnY: Float = -24.0
    /// Chunk grid count per axis (`16 × 16 = 256` chunks covering `3200 × 3200 m`).
    package static let chunkGridCount: Int = 16
    /// Width/depth of each seabed chunk (meters).
    package static let chunkSize: Float = 200.0
    /// Near-LOD subdivisions per chunk edge (`6.25 m` vertex spacing).
    package static let nearLODSubdivisions: Int = 32
    /// Far-LOD subdivisions per chunk edge (`25.0 m` vertex spacing).
    package static let farLODSubdivisions: Int = 8
    /// Distance hysteresis thresholds for Near <-> Far seabed LOD switching (meters).
    package static let nearLODEnterDist: Float = 260.0
    package static let nearLODExitDist: Float = 285.0
    /// Conservative chord margin added to analytic/rendered seabed checks to bound sub-cell relief.
    package static let seabedChordMargin: Float = 0.75

    package let seed: UInt64
    package let arches: [KelpReefArch]
    package let chimneys: [KelpVolcanicChimney]
    package let verticalCurrents: [KelpVerticalCurrent]
    package let jetCurrents: [KelpJetCurrent]
    private let archDepressions: [KelpArchChannelDepression]
    private let p1: Float
    private let p2: Float
    private let p3: Float
    private let p4: Float

    package init(seed: UInt64) {
        self.seed = seed
        let twoPi: Float = .pi * 2.0
        let p1 = Float(seed & 0xFFFF) / 65535.0 * twoPi
        let p2 = Float((seed >> 16) & 0xFFFF) / 65535.0 * twoPi
        let p3 = Float((seed >> 32) & 0xFFFF) / 65535.0 * twoPi
        let p4 = Float((seed >> 48) & 0xFFFF) / 65535.0 * twoPi
        self.p1 = p1
        self.p2 = p2
        self.p3 = p3
        self.p4 = p4

        // Pass 1: plan freestanding reef arch channel depressions against the base periodic seabed
        let archSpecs = KelpFeaturesPlanner.planChannelDepressions(
            seed: seed,
            baseSeabed: { xz in
                Self.rawSeabedHeightAndMasks(atWorldXZ: xz, p1: p1, p2: p2, p3: p3, p4: p4, depressions: []).y
            },
            biomeWeights: { xz in
                Self.computeBiomeWeights(atWorldXZ: xz, p1: p1, p2: p2, p3: p3, p4: p4)
            }
        )
        let deps = archSpecs.map(\.depression)
        self.archDepressions = deps

        // Pass 2: finalize arches, chimneys, hydrothermal updrafts, downwellings, and ocean jet currents
        let built = KelpFeaturesPlanner.buildFeatures(
            seed: seed,
            archSpecs: archSpecs,
            finalSeabed: { xz in
                Self.rawSeabedHeightAndMasks(atWorldXZ: xz, p1: p1, p2: p2, p3: p3, p4: p4, depressions: deps).y
            },
            biomeWeights: { xz in
                Self.computeBiomeWeights(atWorldXZ: xz, p1: p1, p2: p2, p3: p3, p4: p4)
            }
        )
        self.arches = built.arches
        self.chimneys = built.chimneys
        self.verticalCurrents = built.verticalCurrents
        self.jetCurrents = built.jetCurrents
    }

    /// Deterministic FNV-1a seed derived solely from `course.workout.id` (invariant to FTP/weight edits).
    package static func seed(for course: Course) -> UInt64 {
        seed(forWorkoutID: course.workout.id)
    }

    package static func seed(forWorkoutID workoutID: UUID) -> UInt64 {
        var h: UInt64 = 14_695_981_039_346_656_037
        let u = workoutID.uuid
        let bytes: [UInt8] = [
            u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7,
            u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15
        ]
        for b in bytes {
            h ^= UInt64(b)
            h &*= 1_099_511_628_211
        }
        return h ^ 0x4B45_4C50_574F_524C // "KELPWORL"
    }

    package static func generate(for course: Course) -> KelpOceanField {
        KelpOceanField(seed: seed(for: course))
    }

    // MARK: - Toroidal Wrapping Helpers

    /// Wraps a 1D world coordinate into `[-halfWorldExtent, +halfWorldExtent)`.
    @inline(__always)
    package static func wrapCoord(_ v: Float) -> Float {
        guard v.isFinite else { return 0.0 }
        let e = worldExtent
        let half = halfWorldExtent
        var r = (v + half).truncatingRemainder(dividingBy: e)
        if r < 0.0 { r += e }
        if r >= e { r -= e }
        return r - half
    }

    /// Wraps a 2D XZ coordinate into `[-halfWorldExtent, +halfWorldExtent)^2`.
    @inline(__always)
    package static func wrapXZ(_ xz: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2<Float>(wrapCoord(xz.x), wrapCoord(xz.y))
    }

    /// Wraps X and Z of a 3D world position into `[-halfWorldExtent, +halfWorldExtent)` while keeping Y untouched.
    @inline(__always)
    package static func wrapPosition(_ p: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(wrapCoord(p.x), p.y, wrapCoord(p.z))
    }

    /// Shortest signed 1D toroidal delta in `[-halfWorldExtent, +halfWorldExtent)`.
    @inline(__always)
    package static func wrapDelta(_ delta: Float) -> Float {
        wrapCoord(delta)
    }

    /// Shortest signed 2D XZ vector from `origin` to `target` across the `±1600 m` toroidal seam.
    @inline(__always)
    package static func wrapDeltaXZ(from origin: SIMD2<Float>, to target: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2<Float>(wrapDelta(target.x - origin.x), wrapDelta(target.y - origin.y))
    }

    /// Shortest signed 3D vector from `origin` to `target` (toroidal XZ, linear Y).
    @inline(__always)
    package static func wrapDelta3D(from origin: SIMD3<Float>, to target: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(wrapDelta(target.x - origin.x), target.y - origin.y, wrapDelta(target.z - origin.z))
    }

    /// Exact integer-multiple-of-`worldExtent` XZ translation moving `worldPoint` nearest to `reference`.
    @inline(__always)
    package static func toroidalShiftXZ(for worldPoint: SIMD3<Float>, near reference: SIMD3<Float>) -> SIMD2<Float> {
        guard worldPoint.x.isFinite, worldPoint.z.isFinite, reference.x.isFinite, reference.z.isFinite else {
            return .zero
        }
        let sx = ((reference.x - worldPoint.x) / worldExtent).rounded() * worldExtent
        let sz = ((reference.z - worldPoint.z) / worldExtent).rounded() * worldExtent
        return SIMD2<Float>(sx, sz)
    }

    // MARK: - Periodic Biome & Seabed Evaluation

    @inline(__always)
    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - edge0) / max(1e-6, edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    /// Smooth C-infinity periodic distance from a canonical anchor `(anchorX, anchorZ)` in meters.
    @inline(__always)
    private static func periodicDistance(x: Float, z: Float, anchorX: Float, anchorZ: Float) -> Float {
        let halfK: Float = .pi / worldExtent
        let sx = sin((x - anchorX) * halfK)
        let sz = sin((z - anchorZ) * halfK)
        return sqrt(sx * sx + sz * sz) * (worldExtent / .pi)
    }

    /// Evaluates smoothly normalized 4-biome weights at `(worldX, worldZ)` (100% `3200 m` periodic).
    package func biomeWeights(atWorldXZ xz: SIMD2<Float>) -> KelpBiomeWeights {
        Self.computeBiomeWeights(atWorldXZ: xz, p1: p1, p2: p2, p3: p3, p4: p4)
    }

    private static func computeBiomeWeights(
        atWorldXZ xz: SIMD2<Float>,
        p1: Float,
        p2: Float,
        p3: Float,
        p4: Float
    ) -> KelpBiomeWeights {
        let wx = Self.wrapCoord(xz.x)
        let wz = Self.wrapCoord(xz.y)
        let k0: Float = (.pi * 2.0) / Self.worldExtent
        let ax = wx * k0
        let az = wz * k0

        // Domain-warped periodic harmonic fields (wavelengths ~1066m, ~640m, ~400m)
        let warpX = 0.24 * sin(ax * 2.0 - az * 3.0 + p1) + 0.12 * cos(ax * 4.0 + az * 2.0 - p2)
        let warpZ = 0.24 * cos(ax * 3.0 + az * 2.0 - p3) + 0.12 * sin(ax * 2.0 - az * 4.0 + p4)
        let qx = ax + warpX
        let qz = az + warpZ

        let fKelp = 0.50 + 0.34 * sin(qx * 3.0 + qz * 2.0 + p1) + 0.16 * cos(qx * 5.0 - qz * 3.0 + p2)
        let fCoral = 0.50 + 0.34 * cos(qx * 2.0 - qz * 3.0 + p2) + 0.16 * sin(qx * 4.0 + qz * 5.0 - p3)
        let fVent = 0.44 + 0.36 * sin(qx * 3.0 - qz * 4.0 + p3) + 0.20 * cos(qx * 2.0 + qz * 5.0 + p4)
        let fPelagic = 0.46 + 0.34 * cos(qx * 4.0 + qz * 2.0 + p4) + 0.18 * sin(qx * 3.0 - qz * 2.0 - p1)

        // Sharp yet C1-smooth softmax-like weighting so each biome forms broad recognizable regions
        var wK = pow(max(0.02, fKelp), 2.4)
        var wC = pow(max(0.02, fCoral), 2.4)
        var wV = pow(max(0.02, fVent), 2.8)
        var wP = pow(max(0.02, fPelagic), 2.5)

        // Authored periodic opening vista around (0, 0) looking -Z:
        // - Kelp cathedral alley directly ahead (0, -75)
        // - Sunlit coral reef shelf ahead beyond alley (0, -185)
        // - Volcanic vent trench drop-off to the right-forward (+165, -170)
        // - Pelagic blue corridor to the left-forward (-165, -150)
        let dKelpVista = Self.periodicDistance(x: wx, z: wz, anchorX: 0.0, anchorZ: -70.0)
        let mKelpVista = 1.0 - Self.smoothstep(60.0, 145.0, dKelpVista)
        let dCoralVista = Self.periodicDistance(x: wx, z: wz, anchorX: 0.0, anchorZ: -190.0)
        let mCoralVista = 1.0 - Self.smoothstep(55.0, 130.0, dCoralVista)
        let dVentVista = Self.periodicDistance(x: wx, z: wz, anchorX: 170.0, anchorZ: -175.0)
        let mVentVista = 1.0 - Self.smoothstep(55.0, 135.0, dVentVista)
        let dPelagicVista = Self.periodicDistance(x: wx, z: wz, anchorX: -170.0, anchorZ: -150.0)
        let mPelagicVista = 1.0 - Self.smoothstep(55.0, 135.0, dPelagicVista)

        wK += mKelpVista * 1.45
        wC += mCoralVista * 1.55
        wV += mVentVista * 1.85
        wP += mPelagicVista * 1.50

        let invSum = 1.0 / max(1e-5, wK + wC + wV + wP)
        return KelpBiomeWeights(
            kelp: wK * invSum,
            coral: wC * invSum,
            vent: wV * invSum,
            pelagic: wP * invSum
        )
    }

    /// Fast periodic scalar elevation query (meters, `<= -10.0`) at `(worldX, worldZ)`.
    package func seabedHeight(atWorldXZ xz: SIMD2<Float>) -> Float {
        seabedHeightAndMasks(atWorldXZ: xz).y
    }

    /// Fast seabed point evaluation (height, biome weights, sand/rock/fissure masks) without central-difference normal overhead.
    func seabedPoint(atWorldXZ xz: SIMD2<Float>) -> (
        y: Float,
        weights: KelpBiomeWeights,
        sandMask: Float,
        rockMask: Float,
        fissureGlow: Float
    ) {
        seabedHeightAndMasks(atWorldXZ: xz)
    }

    /// Evaluates full seabed geomorphology including central-difference normal Y.
    package func seabedSample(atWorldXZ xz: SIMD2<Float>) -> KelpSeabedSample {
        let base = seabedHeightAndMasks(atWorldXZ: xz)
        let eps: Float = 2.0
        let hx0 = seabedHeightAndMasks(atWorldXZ: SIMD2<Float>(xz.x - eps, xz.y)).y
        let hx1 = seabedHeightAndMasks(atWorldXZ: SIMD2<Float>(xz.x + eps, xz.y)).y
        let hz0 = seabedHeightAndMasks(atWorldXZ: SIMD2<Float>(xz.x, xz.y - eps)).y
        let hz1 = seabedHeightAndMasks(atWorldXZ: SIMD2<Float>(xz.x, xz.y + eps)).y
        let dX = (hx1 - hx0) / (2.0 * eps)
        let dZ = (hz1 - hz0) / (2.0 * eps)
        let nY = 1.0 / sqrt(1.0 + dX * dX + dZ * dZ)
        return KelpSeabedSample(
            y: base.y,
            weights: base.weights,
            sandMask: base.sandMask,
            rockMask: base.rockMask,
            fissureGlow: base.fissureGlow,
            normalY: nY
        )
    }

    /// Exact barycentric elevation on the rendered `6.25 m` Near-LOD seabed triangle mesh (1:1 parity with `KelpTerrainMeshBuilder`).
    package func renderedNearSeabedHeight(atWorldXZ xz: SIMD2<Float>) -> Float {
        let step = Self.chunkSize / Float(Self.nearLODSubdivisions) // 6.25 m
        let gridTotal = Self.chunkGridCount * Self.nearLODSubdivisions // 512 cells across 3200 m
        let wx = Self.wrapCoord(xz.x) + Self.halfWorldExtent // [0, 3200)
        let wz = Self.wrapCoord(xz.y) + Self.halfWorldExtent // [0, 3200)
        let gx = wx / step
        let gz = wz / step
        let ix0 = Int(floor(gx)) % gridTotal
        let iz0 = Int(floor(gz)) % gridTotal
        let ix1 = (ix0 + 1) % gridTotal
        let iz1 = (iz0 + 1) % gridTotal
        let fx = gx - floor(gx)
        let fz = gz - floor(gz)

        let x0 = Float(ix0) * step - Self.halfWorldExtent
        let x1 = Float(ix1) * step - Self.halfWorldExtent
        let z0 = Float(iz0) * step - Self.halfWorldExtent
        let z1 = Float(iz1) * step - Self.halfWorldExtent

        let h00 = seabedHeight(atWorldXZ: SIMD2<Float>(x0, z0))
        let h10 = seabedHeight(atWorldXZ: SIMD2<Float>(x1, z0))
        let h01 = seabedHeight(atWorldXZ: SIMD2<Float>(x0, z1))
        let h11 = seabedHeight(atWorldXZ: SIMD2<Float>(x1, z1))

        // Matches `KelpTerrainMeshBuilder` diagonal split (00 -> 11)
        if fx >= fz {
            return h00 + fx * (h10 - h00) + fz * (h11 - h10)
        } else {
            return h00 + fx * (h11 - h01) + fz * (h01 - h00)
        }
    }

    /// Conservative seabed surface ceiling across a horizontal wingspan probe (rendered Near-LOD height + chord margin).
    package func conservativeFloorY(
        atWorldXZ xz: SIMD2<Float>,
        wingRadius: Float,
        forwardXZ: SIMD2<Float>,
        rightXZ: SIMD2<Float>
    ) -> Float {
        var maxY = renderedNearSeabedHeight(atWorldXZ: xz)
        let offsets: [SIMD2<Float>] = [
            rightXZ * wingRadius,
            -rightXZ * wingRadius,
            forwardXZ * 2.2,
            -forwardXZ * 4.4 // includes flexible whip-tail reach
        ]
        for off in offsets {
            let p = Self.wrapXZ(xz + off)
            maxY = max(maxY, renderedNearSeabedHeight(atWorldXZ: p))
            maxY = max(maxY, seabedHeight(atWorldXZ: p))
        }
        return maxY + Self.seabedChordMargin
    }

    /// Evaluates total vertical water current velocity (m/s) and dominant vertical current sign (`+1` vent, `-1` downwelling, `0` none).
    package func evaluateVerticalCurrent(at worldPos: SIMD3<Float>) -> (verticalSpeedMS: Float, activeKind: Int) {
        var total: Float = 0.0
        var strongestMag: Float = 0.0
        var dominantKind = 0
        for vc in verticalCurrents {
            let v = vc.verticalVelocity(at: worldPos)
            if abs(v) > 1e-4 {
                total += v
                if abs(v) > strongestMag {
                    strongestMag = abs(v)
                    dominantKind = vc.kind
                }
            }
        }
        return (total, strongestMag > 0.25 ? dominantKind : 0)
    }

    /// Evaluates ocean jet current boost multiplier (`1.0` nominal, up to `~1.75`) and normalized intensity `[0...1]`.
    package func evaluateJetCurrent(at worldPos: SIMD3<Float>) -> (speedMultiplier: Float, intensity: Float) {
        var bestIntensity: Float = 0.0
        var bestBoost: Float = 0.0
        for jet in jetCurrents {
            let eval = jet.evaluateBoost(in: self, at: worldPos)
            if eval.boost > bestBoost {
                bestBoost = eval.boost
            }
            if eval.intensity > bestIntensity {
                bestIntensity = eval.intensity
            }
        }
        return (1.0 + bestBoost, bestIntensity)
    }

    /// Evaluates signed clearance to all non-seabed solid obstacles (freestanding reef arches + volcanic chimneys)
    /// for a sphere of `queryRadius` centered at `worldPos`.
    package func evaluateSolidObstacleClearance(at worldPos: SIMD3<Float>, queryRadius: Float) -> KelpObstacleClearance {
        var bestSigned: Float = 1e6
        var bestNormal = SIMD3<Float>(0, 1, 0)
        var bestIsLintel = false
        var insideTunnel = false
        var archCeilingY: Float? = nil

        let posXZ = SIMD2<Float>(worldPos.x, worldPos.z)

        for arch in arches {
            let relXZ = Self.wrapDeltaXZ(from: arch.centerXZ, to: posXZ)
            let broadR = arch.boundingRadius + queryRadius + 24.0
            if simd_length_squared(relXZ) > broadR * broadR { continue }

            if arch.isInsideTunnelFootprint(atWorldXZ: posXZ) && worldPos.y < arch.crownUndersideY {
                insideTunnel = true
                let ceilY = arch.crownUndersideY
                archCeilingY = archCeilingY.map { min($0, ceilY) } ?? ceilY
            }

            let res = arch.signedClearanceAndNormal(at: worldPos)
            let signed = res.signedDist - queryRadius
            if signed < bestSigned {
                bestSigned = signed
                bestNormal = res.normal
                bestIsLintel = res.isLintel
            }
        }

        for chimney in chimneys {
            let relXZ = Self.wrapDeltaXZ(from: chimney.baseXZ, to: posXZ)
            let broadR = chimney.baseRadius + queryRadius + 24.0
            if simd_length_squared(relXZ) > broadR * broadR { continue }
            if worldPos.y > chimney.topY + queryRadius + 16.0 { continue }

            let res = chimney.signedClearanceAndNormal(at: worldPos)
            let signed = res.signedDist - queryRadius
            if signed < bestSigned {
                bestSigned = signed
                bestNormal = res.normal
                bestIsLintel = false
            }
        }

        return KelpObstacleClearance(
            signedClearance: bestSigned,
            outwardNormal: bestNormal,
            isOverheadLintel: bestIsLintel,
            insideArchTunnel: insideTunnel,
            archCeilingY: archCeilingY
        )
    }

    /// Toroidal sphere sweep from `start` to `end` against ALL solid ocean geometry (rendered seabed + chord margin,
    /// arch pillars/lintels, volcanic chimneys, and wave-crest ceiling `surfaceLimitY`).
    /// Returns the farthest unobstructed fraction `t in [0...1]` along `start -> end` plus any blocking normal.
    package func sphereSweepObstacles(
        from start: SIMD3<Float>,
        to end: SIMD3<Float>,
        sphereRadius: Float,
        surfaceLimitY: Float = -0.85,
        steps: Int = 10
    ) -> (clearFraction: Float, hitNormal: SIMD3<Float>?, minFloorY: Float) {
        let delta = Self.wrapDelta3D(from: start, to: end)
        let nSteps = max(2, steps)
        var maxFloorSeen: Float = -1e6
        var lastClearT: Float = 0.0
        for i in 1...nSteps {
            let t = Float(i) / Float(nSteps)
            let p = Self.wrapPosition(start + delta * t)
            let pXZ = SIMD2<Float>(p.x, p.z)
            let floorY = max(renderedNearSeabedHeight(atWorldXZ: pXZ), seabedHeight(atWorldXZ: pXZ)) + Self.seabedChordMargin
            maxFloorSeen = max(maxFloorSeen, floorY)

            if p.y < floorY + sphereRadius {
                return (lastClearT, SIMD3<Float>(0, 1, 0), maxFloorSeen)
            }
            if p.y > surfaceLimitY {
                return (lastClearT, SIMD3<Float>(0, -1, 0), maxFloorSeen)
            }
            let obs = evaluateSolidObstacleClearance(at: p, queryRadius: sphereRadius)
            if obs.signedClearance < 0.0 {
                return (lastClearT, obs.outwardNormal, maxFloorSeen)
            }
            lastClearT = t
        }
        return (1.0, nil, maxFloorSeen)
    }

    private func seabedHeightAndMasks(atWorldXZ xz: SIMD2<Float>) -> (
        y: Float,
        weights: KelpBiomeWeights,
        sandMask: Float,
        rockMask: Float,
        fissureGlow: Float
    ) {
        Self.rawSeabedHeightAndMasks(atWorldXZ: xz, p1: p1, p2: p2, p3: p3, p4: p4, depressions: archDepressions)
    }

    private static func rawSeabedHeightAndMasks(
        atWorldXZ xz: SIMD2<Float>,
        p1: Float,
        p2: Float,
        p3: Float,
        p4: Float,
        depressions: [KelpArchChannelDepression]
    ) -> (
        y: Float,
        weights: KelpBiomeWeights,
        sandMask: Float,
        rockMask: Float,
        fissureGlow: Float
    ) {
        let wx = Self.wrapCoord(xz.x)
        let wz = Self.wrapCoord(xz.y)
        let k0: Float = (.pi * 2.0) / Self.worldExtent
        let ax = wx * k0
        let az = wz * k0

        let w = computeBiomeWeights(atWorldXZ: SIMD2<Float>(wx, wz), p1: p1, p2: p2, p3: p3, p4: p4)

        // Multi-scale strictly periodic seabed undulations (integer harmonics of 2π / 3200 m)
        let macroA = sin(ax * 5.0 + az * 4.0 + p1) * cos(ax * 4.0 - az * 6.0 + p2)
        let macroB = sin(ax * 9.0 - az * 7.0 - p3) * 0.60 + cos(ax * 11.0 + az * 10.0 + p4) * 0.40
        let medWave = sin(ax * 19.0 + az * 17.0 + p2) * cos(ax * 15.0 - az * 21.0 + p1)
        let fineRipple = sin(ax * 41.0 - az * 37.0 + p4) * 0.55 + cos(ax * 53.0 + az * 47.0 - p3) * 0.45

        // Ridged basalt rift lines for deep volcanic trenches
        let riftLineA = abs(sin(ax * 6.0 + az * 5.0 + 0.65 * sin(ax * 2.0 - az * 3.0 + p3) + p1))
        let riftLineB = abs(sin(ax * 4.0 - az * 7.0 + 0.55 * cos(ax * 3.0 + az * 2.0 - p4) + p2))
        let riftMin = min(riftLineA, riftLineB)
        let riftCanyon = 1.0 - Self.smoothstep(0.06, 0.34, riftMin)
        let magmaCrack = (1.0 - Self.smoothstep(0.008, 0.045, riftMin)) * Self.smoothstep(0.32, 0.68, w.vent)

        // Biome target seabed elevations (all strictly below -11 m so shallow reefs stay navigable)
        let kelpY: Float = -44.0 + macroA * 8.5 + macroB * 5.0 + medWave * 2.4 + fineRipple * 0.7
        // Terraced carbonate reef shelves
        let coralRaw: Float = -27.5 + macroA * 7.5 + macroB * 4.2 + medWave * 2.0
        let terracePhase = (coralRaw + 40.0) / 4.5
        let terraceFrac = terracePhase - floor(terracePhase)
        let terraceSmooth = terraceFrac * terraceFrac * (3.0 - 2.0 * terraceFrac)
        let coralY: Float = coralRaw + ((floor(terracePhase) + terraceSmooth) * 4.5 - 40.0 - coralRaw) * 0.42 + fineRipple * 0.45

        let ventY: Float = -86.0 + macroA * 9.0 + macroB * 6.5 - riftCanyon * 28.0 + medWave * 3.2
        // Pelagic drop-offs with occasional smooth seamount rises
        let seamountRaw = max(0.0, sin(ax * 8.0 - az * 9.0 + p4) * cos(ax * 7.0 + az * 6.0 - p1))
        let seamountLift = pow(seamountRaw, 3.0) * 44.0
        let pelagicY: Float = -88.0 + macroA * 10.0 + macroB * 6.0 + seamountLift + medWave * 2.5

        var y = w.kelp * kelpY + w.coral * coralY + w.vent * ventY + w.pelagic * pelagicY

        // Keep authored spawn corridor around (0, 0) -> (0, -90) comfortably open (~-42 m seabed under -24 m spawn)
        let dSpawn = Self.periodicDistance(x: wx, z: wz, anchorX: 0.0, anchorZ: -20.0)
        let mSpawn = 1.0 - Self.smoothstep(28.0, 72.0, dSpawn)
        y = y * (1.0 - mSpawn * 0.65) + min(y, -40.0) * (mSpawn * 0.65)

        // Smooth periodic authored channel depressions beneath freestanding coral/limestone reef arches
        var archSandBoost: Float = 0.0
        for dep in depressions {
            let rel = Self.wrapDeltaXZ(from: dep.centerXZ, to: SIMD2<Float>(wx, wz))
            let maxCheck = max(dep.halfLength, dep.halfWidth) + 26.0
            if simd_length_squared(rel) > maxCheck * maxCheck { continue }
            let along = abs(simd_dot(rel, dep.forwardXZ))
            let across = abs(simd_dot(rel, dep.spanRightXZ))
            let envL = 1.0 - Self.smoothstep(dep.halfLength * 0.78, dep.halfLength + 18.0, along)
            let envW = 1.0 - Self.smoothstep(dep.halfWidth * 0.92, dep.halfWidth + 16.0, across)
            let mask = envL * envW
            if mask > 0.001 {
                let targetY = min(y, dep.targetFloorY)
                y = y * (1.0 - mask) + targetY * mask
                archSandBoost = max(archSandBoost, mask * 0.65)
            }
        }

        // Clamp strictly within safe underwater range
        y = max(Self.abyssFloorY + 4.0, min(-12.0, y))

        let sandBase = w.kelp * (0.48 + 0.30 * (0.5 + 0.5 * medWave))
            + w.coral * (0.58 + 0.28 * (0.5 - 0.5 * macroA))
            + w.pelagic * 0.32
            + archSandBoost
        let sandMask = max(0.0, min(1.0, sandBase * (1.0 - riftCanyon * 0.85)))
        let rockMask = max(0.0, min(1.0, (1.0 - sandMask * 0.80) * (0.45 + 0.55 * w.vent + 0.25 * w.coral)))
        // Smoothly ramp volcanic magma fissure glow deeper than -76 m (full strength below -98 m)
        let fissureGlow = max(0.0, min(1.0, magmaCrack * (1.0 - Self.smoothstep(-98.0, -76.0, y))))

        return (y, w, sandMask, rockMask, fissureGlow)
    }
}
