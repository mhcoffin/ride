import Foundation
import simd
import RideWorld

/// Non-indexed 3D bounding-sphere vertex slice for Kelp World structures (arches, chimneys) and translucent currents.
package struct KelpFeatureChunk: Sendable {
    package let center: SIMD3<Float>
    package let boundingRadius: Float
    package let vertexStart: Int
    package let vertexCount: Int

    package init(center: SIMD3<Float>, boundingRadius: Float, vertexStart: Int, vertexCount: Int) {
        self.center = center
        self.boundingRadius = boundingRadius
        self.vertexStart = vertexStart
        self.vertexCount = vertexCount
    }
}

/// Complete built structure & static underwater effect geometry for a `KelpOceanField`.
package struct KelpStructuresBuild {
    package let structureVertices: [RideVertex]
    package let structureChunks: [KelpFeatureChunk]
    package let effectVertices: [RideVertex]
    package let effectChunks: [KelpFeatureChunk]

    package init(
        structureVertices: [RideVertex],
        structureChunks: [KelpFeatureChunk],
        effectVertices: [RideVertex],
        effectChunks: [KelpFeatureChunk]
    ) {
        self.structureVertices = structureVertices
        self.structureChunks = structureChunks
        self.effectVertices = effectVertices
        self.effectChunks = effectChunks
    }
}

/// Decoupled workout forecast sample passed from `Ride` into `RideKelpWorld` to build the
/// 0–25 s ahead-of-nose bioluminescent/current workout forecast ribbons without importing `SkyWorkoutCueState`.
package struct KelpForecastRibbonSample: Sendable {
    package let colorSRGB: SIMD3<Float>
    package let effort: Float
    package let wavefrontSigned: Float

    package init(colorSRGB: SIMD3<Float>, effort: Float, wavefrontSigned: Float) {
        self.colorSRGB = colorSRGB
        self.effort = effort
        self.wavefrontSigned = wavefrontSigned
    }
}

/// Procedural builder for Kelp World's freestanding coral/limestone swim-through arches, dark-basalt
/// volcanic black-smoker chimneys, hydrothermal plumes, cold downwellings, ocean jet currents,
/// and ahead-of-nose workout forecast ribbons.
package enum KelpStructuresMeshBuilder {
    private static func hashFloat(_ seed: UInt32, _ salt: UInt32) -> Float {
        var x = seed &+ salt &* 0x9E37_79B9
        x ^= x >> 16
        x &*= 0x85EB_CA6B
        x ^= x >> 13
        x &*= 0xC2B2_AE35
        x ^= x >> 16
        return Float(x & 0xFFFF) / 65535.0
    }

    package static func build(for field: KelpOceanField) -> KelpStructuresBuild {
        var structVerts: [RideVertex] = []
        var structChunks: [KelpFeatureChunk] = []
        var fxVerts: [RideVertex] = []
        var fxChunks: [KelpFeatureChunk] = []

        // 1. Sculpted Freestanding Coral/Limestone Swim-Through Arches (matID == 7)
        //    Every emitted vertex stays strictly inside `capsule.radius - KelpReefArch.visualSafetyMargin`
        //    so zero rendered triangles can ever intrude inside the analytical clear tunnel!
        for arch in field.arches {
            let start = structVerts.count
            appendArchMesh(arch, into: &structVerts)
            let count = structVerts.count - start
            if count > 0 {
                structChunks.append(KelpFeatureChunk(
                    center: arch.boundingCenter,
                    boundingRadius: arch.boundingRadius,
                    vertexStart: start,
                    vertexCount: count
                ))
            }
        }

        // 2. Sculpted Volcanic Black-Smoker Chimneys (matID == 2)
        //    Every emitted vertex stays strictly inside `chimney.radius - KelpVolcanicChimney.visualSafetyMargin`.
        for chimney in field.chimneys {
            let start = structVerts.count
            appendChimneyMesh(chimney, into: &structVerts)
            let count = structVerts.count - start
            if count > 0 {
                structChunks.append(KelpFeatureChunk(
                    center: chimney.boundingCenter,
                    boundingRadius: chimney.boundingRadius,
                    vertexStart: start,
                    vertexCount: count
                ))
            }
        }

        // 3. Hydrothermal Updraft Plumes (`kind == 1`) & Cold Downwelling Curtains (`kind == 2`)
        for vc in field.verticalCurrents {
            let start = fxVerts.count
            appendVerticalCurrentMesh(vc, into: &fxVerts)
            let count = fxVerts.count - start
            if count > 0 {
                let midY = 0.5 * (vc.baseY + vc.topY)
                let halfH = 0.5 * (vc.topY - vc.baseY) + 2.0
                fxChunks.append(KelpFeatureChunk(
                    center: SIMD3<Float>(vc.basePosition.x, midY, vc.basePosition.z),
                    boundingRadius: hypot(vc.radius + 2.0, halfH),
                    vertexStart: start,
                    vertexCount: count
                ))
            }
        }

        // 4. Sweeping Ocean Jet Current Streamlines (`kind == 3`)
        for jet in field.jetCurrents {
            let start = fxVerts.count
            appendJetCurrentMesh(jet, in: field, into: &fxVerts)
            let count = fxVerts.count - start
            if count > 0 {
                let mid = jet.continuousMidpoint(in: field)
                let boundR = hypot(jet.length * 0.5 + jet.lateralSwayAmp + jet.tubeRadius, 36.0)
                fxChunks.append(KelpFeatureChunk(
                    center: mid,
                    boundingRadius: boundR,
                    vertexStart: start,
                    vertexCount: count
                ))
            }
        }

        return KelpStructuresBuild(
            structureVertices: structVerts,
            structureChunks: structChunks,
            effectVertices: fxVerts,
            effectChunks: fxChunks
        )
    }

    // MARK: - Freestanding Coral / Limestone Arch Geometry

    private static func appendArchMesh(_ arch: KelpReefArch, into out: inout [RideVertex]) {
        guard arch.capsules.count >= 3 else { return }
        let matArch = RideMaterialID.bridge.rawValue // matID == 7 -> carbonate reef limestone arch in KelpWorld.metal
        let sides = 14
        let margin = KelpReefArch.visualSafetyMargin

        let safePillarR = max(0.35, arch.pillarRadius - margin)
        let safeLintelR = max(0.35, arch.lintelRadius - margin)
        let safeJointR = min(safePillarR, safeLintelR)

        // Build one continuous lofted spine: leftBase -> leftTop -> lintel arc vertices -> rightTop -> rightBase.
        // Every station radius is strictly <= min(enclosing capsule radii) - margin, guaranteeing 100% containment
        // inside `arch.capsules` with zero interior open boundary edges!
        var stations: [(center: SIMD3<Float>, safeR: Float)] = []
        stations.reserveCapacity(44)

        let leftPillar = arch.capsules[0]
        let rightPillar = arch.capsules[1]
        let pillarSteps = 8
        for i in 0..<pillarSteps {
            let f = Float(i) / Float(pillarSteps)
            let p = leftPillar.a + (leftPillar.b - leftPillar.a) * f
            let r = safePillarR + (safeJointR - safePillarR) * (f * f)
            stations.append((p, r))
        }
        // Shared left shoulder station (at leftPillar.b == capsules[2].a)
        stations.append((leftPillar.b, safeJointR))

        let lintelSteps = 4
        let lintelCount = arch.capsules.count - 2
        for segIdx in 0..<lintelCount {
            let cap = arch.capsules[2 + segIdx]
            for i in 1...lintelSteps {
                let f = Float(i) / Float(lintelSteps)
                let p = cap.a + (cap.b - cap.a) * f
                let isRightShoulder = (segIdx == lintelCount - 1 && i == lintelSteps)
                let r = isRightShoulder ? safeJointR : safeLintelR
                stations.append((p, r))
            }
        }

        for i in 1...pillarSteps {
            let f = Float(i) / Float(pillarSteps)
            let p = rightPillar.b + (rightPillar.a - rightPillar.b) * f
            let tFromBase = 1.0 - f
            let r = safePillarR + (safeJointR - safePillarR) * (tFromBase * tFromBase)
            stations.append((p, r))
        }

        // Compute normalized arc-length parameter along the continuous spine
        var arcU: [Float] = Array(repeating: 0.0, count: stations.count)
        var totalLen: Float = 0.0
        for i in 1..<stations.count {
            totalLen += simd_length(stations[i].center - stations[i - 1].center)
            arcU[i] = totalLen
        }
        let invTotalLen: Float = totalLen > 1e-4 ? (1.0 / totalLen) : 1.0
        for i in 0..<arcU.count { arcU[i] *= invTotalLen }

        // Twist-free arch-plane basis: `basisU` is the constant arch plane normal (`forwardXZ`),
        // strictly perpendicular to every spine tangent along the arch!
        let basisU = simd_normalize(SIMD3<Float>(arch.forwardXZ.x, 0.0, arch.forwardXZ.y))
        let ph1 = hashFloat(arch.seed, 19) * 6.2831853
        let ph2 = hashFloat(arch.seed, 53) * 6.2831853

        var ringPos: [[SIMD3<Float>]] = []
        ringPos.reserveCapacity(stations.count)

        for i in 0..<stations.count {
            let tang: SIMD3<Float>
            if i == 0 {
                tang = simd_normalize(stations[1].center - stations[0].center)
            } else if i == stations.count - 1 {
                tang = simd_normalize(stations[i].center - stations[i - 1].center)
            } else {
                let tPrev = simd_normalize(stations[i].center - stations[i - 1].center)
                let tNext = simd_normalize(stations[i + 1].center - stations[i].center)
                let bis = tPrev + tNext
                tang = simd_length_squared(bis) > 1e-6 ? simd_normalize(bis) : tNext
            }
            let basisV = simd_normalize(simd_cross(tang, basisU))
            let center = stations[i].center
            let maxR = stations[i].safeR
            let uLen = arcU[i]

            var ring: [SIMD3<Float>] = []
            ring.reserveCapacity(sides)
            for s in 0..<sides {
                let ang = Float(s) / Float(sides) * (.pi * 2.0)
                // Strictly inward-only eroded coral-limestone ledges, ledges & reef crags (`scale in [0.70, 0.99]`) -> strictly inside maxR!
                let strata = 0.5 + 0.5 * sin(uLen * .pi * 22.0 + ph1 + sin(ang * 2.0) * 0.8)
                let flute = 0.5 + 0.5 * cos(ang * 5.0 - ph2 + uLen * 13.0)
                let crag = 0.5 + 0.5 * sin(ang * 7.0 + uLen * 31.0 + ph1 * 1.7)
                let r = maxR * (0.71 + 0.13 * strata + 0.09 * flute + 0.06 * crag)
                let dir = basisU * cos(ang) + basisV * sin(ang)
                ring.append(center + dir * r)
            }
            ringPos.append(ring)
        }

        // Compute smooth outward normals from actual lofted ring neighbors
        var ringNorm: [[SIMD3<Float>]] = []
        ringNorm.reserveCapacity(stations.count)
        for i in 0..<stations.count {
            let iPrev = max(0, i - 1)
            let iNext = min(stations.count - 1, i + 1)
            let center = stations[i].center
            var nRing: [SIMD3<Float>] = []
            nRing.reserveCapacity(sides)
            for s in 0..<sides {
                let sPrev = (s + sides - 1) % sides
                let sNext = (s + 1) % sides
                let dSpine = ringPos[iNext][s] - ringPos[iPrev][s]
                let dAng = ringPos[i][sNext] - ringPos[i][sPrev]
                var n = simd_cross(dAng, dSpine)
                let rad = ringPos[i][s] - center
                if simd_dot(n, rad) < 0.0 { n = -n }
                let nLen = simd_length(n)
                nRing.append(nLen > 1e-5 ? (n / nLen) : simd_normalize(rad))
            }
            ringNorm.append(nRing)
        }

        let coralWeights = SIMD4<Float>(0.20, 0.72, 0.04, 0.04) // coral limestone bias
        for i in 0..<(stations.count - 1) {
            let v0 = arcU[i]
            let v1 = arcU[i + 1]
            for s in 0..<sides {
                let sNext = (s + 1) % sides
                let u0 = Float(s) / Float(sides)
                let u1 = Float(s + 1) / Float(sides)
                let p00 = ringPos[i][s]
                let p10 = ringPos[i][sNext]
                let p01 = ringPos[i + 1][s]
                let p11 = ringPos[i + 1][sNext]
                let vtx00 = RideVertex(position: p00, normal: ringNorm[i][s], color: coralWeights, uv: SIMD2<Float>(u0, v0), extra: SIMD4<Float>(matArch, max(0, -p00.y), 0.0, 0.0))
                let vtx10 = RideVertex(position: p10, normal: ringNorm[i][sNext], color: coralWeights, uv: SIMD2<Float>(u1, v0), extra: SIMD4<Float>(matArch, max(0, -p10.y), 0.0, 0.0))
                let vtx01 = RideVertex(position: p01, normal: ringNorm[i + 1][s], color: coralWeights, uv: SIMD2<Float>(u0, v1), extra: SIMD4<Float>(matArch, max(0, -p01.y), 0.0, 0.0))
                let vtx11 = RideVertex(position: p11, normal: ringNorm[i + 1][sNext], color: coralWeights, uv: SIMD2<Float>(u1, v1), extra: SIMD4<Float>(matArch, max(0, -p11.y), 0.0, 0.0))
                out.append(contentsOf: [vtx00, vtx10, vtx11, vtx00, vtx11, vtx01])
            }
        }
    }

    // MARK: - Volcanic Black-Smoker Chimney Geometry

    private static func appendChimneyMesh(_ chimney: KelpVolcanicChimney, into out: inout [RideVertex]) {
        let matChimney = RideMaterialID.gate.rawValue // matID == 2 -> fractured volcanic basalt chimney in KelpWorld.metal
        let sides = 14
        let rings = 8
        let margin = KelpVolcanicChimney.visualSafetyMargin
        let embedBaseY = chimney.embedBaseY
        let totalH = chimney.topY - embedBaseY
        let ph = hashFloat(chimney.seed, 11) * 6.28

        var grid: [[RideVertex]] = []
        grid.reserveCapacity(rings + 1)
        let basaltCol = SIMD4<Float>(0.04, 0.04, 0.88, 0.04)

        for ir in 0...rings {
            let f = Float(ir) / Float(rings)
            let y = embedBaseY + f * totalH
            let hFrac = max(0.0, min(1.0, (y - chimney.baseY) / max(1.0, chimney.height)))
            let colR = chimney.baseRadius + (chimney.topRadius - chimney.baseRadius) * hFrac
            let safeR = max(0.35, colR - margin)
            // Tiered mineral flange shelves along the smoker shaft (strictly inward-only <= safeR!)
            let tierShelf = 0.84 + 0.14 * (0.5 + 0.5 * sin(f * .pi * 7.0 + ph))
            let rimEmber: Float = (chimney.hasActiveVent && f > 0.82) ? ((f - 0.82) / 0.18) : 0.0

            var ring: [RideVertex] = []
            ring.reserveCapacity(sides + 1)
            for s in 0...sides {
                let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
                let ridge = 0.90 + 0.09 * (0.5 + 0.5 * cos(ang * 5.0 + ph - f * 2.5))
                let r = safeR * tierShelf * ridge
                let px = chimney.baseXZ.x + cos(ang) * r
                let pz = chimney.baseXZ.y + sin(ang) * r
                let slopeY = (chimney.baseRadius - chimney.topRadius) / max(1.0, chimney.height)
                let n = simd_normalize(SIMD3<Float>(cos(ang), slopeY, sin(ang)))
                ring.append(RideVertex(
                    position: SIMD3<Float>(px, y, pz),
                    normal: n,
                    color: basaltCol,
                    uv: SIMD2<Float>(Float(s) / Float(sides), f),
                    extra: SIMD4<Float>(matChimney, max(0, -y), rimEmber, 0.0)
                ))
            }
            grid.append(ring)
        }

        for ir in 0..<rings {
            for s in 0..<sides {
                let v00 = grid[ir][s]
                let v10 = grid[ir][s + 1]
                let v01 = grid[ir + 1][s]
                let v11 = grid[ir + 1][s + 1]
                out.append(contentsOf: [v00, v10, v11, v00, v11, v01])
            }
        }

        // Top crater rim cap (warm glowing magma throat inside active smokers!)
        let craterCenterY = chimney.topY - 0.6
        let centerEmber: Float = chimney.hasActiveVent ? 1.0 : 0.0
        let topCenter = RideVertex(
            position: SIMD3<Float>(chimney.baseXZ.x, craterCenterY, chimney.baseXZ.y),
            normal: SIMD3<Float>(0, 1, 0),
            color: basaltCol,
            uv: SIMD2<Float>(0.5, 1.0),
            extra: SIMD4<Float>(matChimney, max(0, -craterCenterY), centerEmber, 0.0)
        )
        let topRing = grid[rings]
        for s in 0..<sides {
            out.append(contentsOf: [topCenter, topRing[s], topRing[s + 1]])
        }
    }

    // MARK: - Translucent Underwater Currents & Forecast Ribbons

    private static func appendVerticalCurrentMesh(_ vc: KelpVerticalCurrent, into out: inout [RideVertex]) {
        let kind: Float = vc.kind > 0 ? 1.0 : 2.0
        let height = max(4.0, vc.topY - vc.baseY)
        let ribbons = 3
        let segs = 14
        let phaseBase = Float(vc.id % 17) * 0.71
        let col = vc.kind > 0
            ? SIMD4<Float>(1.0, 0.66, 0.24, 1.0)
            : SIMD4<Float>(0.24, 0.56, 1.0, 1.0)

        for rIdx in 0..<ribbons {
            let baseAng = Float(rIdx) / Float(ribbons) * (.pi * 2.0) + phaseBase
            let ribbonHalfW = vc.radius * 0.34
            var prevL = SIMD3<Float>.zero
            var prevR = SIMD3<Float>.zero
            for i in 0...segs {
                let v = Float(i) / Float(segs)
                let y = vc.baseY + v * height
                let spiralAng = baseAng + v * .pi * 2.4 * (vc.kind > 0 ? 1.0 : -1.0)
                let rad = vc.radius * (0.28 + 0.34 * sin(v * .pi))
                let cx = vc.basePosition.x + cos(spiralAng) * rad
                let cz = vc.basePosition.z + sin(spiralAng) * rad
                let tangX = -sin(spiralAng)
                let tangZ = cos(spiralAng)
                let pL = SIMD3<Float>(cx - tangX * ribbonHalfW, y, cz - tangZ * ribbonHalfW)
                let pR = SIMD3<Float>(cx + tangX * ribbonHalfW, y, cz + tangZ * ribbonHalfW)
                if i > 0 {
                    let vPrev = Float(i - 1) / Float(segs)
                    let n = SIMD3<Float>(cos(spiralAng), 0.1, sin(spiralAng))
                    let ex0 = SIMD4<Float>(kind, vPrev, phaseBase + Float(rIdx) * 1.3, height)
                    let ex1 = SIMD4<Float>(kind, v, phaseBase + Float(rIdx) * 1.3, height)
                    let a = RideVertex(position: prevL, normal: n, color: col, uv: SIMD2<Float>(0, vPrev), extra: ex0)
                    let b = RideVertex(position: prevR, normal: n, color: col, uv: SIMD2<Float>(1, vPrev), extra: ex0)
                    let c = RideVertex(position: pL, normal: n, color: col, uv: SIMD2<Float>(0, v), extra: ex1)
                    let d = RideVertex(position: pR, normal: n, color: col, uv: SIMD2<Float>(1, v), extra: ex1)
                    out.append(contentsOf: [a, b, d, a, d, c])
                }
                prevL = pL
                prevR = pR
            }
        }
    }

    private static func appendJetCurrentMesh(_ jet: KelpJetCurrent, in field: KelpOceanField, into out: inout [RideVertex]) {
        let segs = 28
        let ribbons = 3
        let col = SIMD4<Float>(0.24, 0.90, 0.86, 1.0)

        for rIdx in 0..<ribbons {
            let ang = Float(rIdx) / Float(ribbons) * (.pi * 2.0)
            let latOff = cos(ang) * jet.tubeRadius * 0.42
            let vertOff = sin(ang) * jet.tubeRadius * 0.30
            let halfW = jet.tubeRadius * 0.28
            let phase = Float(jet.id) * 0.93 + Float(rIdx) * 2.1

            var prevL = SIMD3<Float>.zero
            var prevR = SIMD3<Float>.zero
            for i in 0...segs {
                let u = Float(i) / Float(segs)
                let center = jet.continuousCenterPosition(in: field, atU: u)
                let perp3 = SIMD3<Float>(jet.perpXZ.x, 0, jet.perpXZ.y)
                let p = center + perp3 * latOff + SIMD3<Float>(0, vertOff, 0)
                let pL = p - perp3 * halfW
                let pR = p + perp3 * halfW
                if i > 0 {
                    let uPrev = Float(i - 1) / Float(segs)
                    let upN = SIMD3<Float>(0, 1, 0)
                    let ex0 = SIMD4<Float>(3.0, uPrev, phase, jet.length)
                    let ex1 = SIMD4<Float>(3.0, u, phase, jet.length)
                    let a = RideVertex(position: prevL, normal: upN, color: col, uv: SIMD2<Float>(0, uPrev), extra: ex0)
                    let b = RideVertex(position: prevR, normal: upN, color: col, uv: SIMD2<Float>(1, uPrev), extra: ex0)
                    let c = RideVertex(position: pL, normal: upN, color: col, uv: SIMD2<Float>(0, u), extra: ex1)
                    let d = RideVertex(position: pR, normal: upN, color: col, uv: SIMD2<Float>(1, u), extra: ex1)
                    out.append(contentsOf: [a, b, d, a, d, c])
                }
                prevL = pL
                prevR = pR
            }
        }
    }

    /// Appends dual flanking organic ahead-of-nose 0–25 s workout forecast current ribbons (`kind == 7`)
    /// curving along the manta's live banked swim arc!
    package static func appendWorkoutForecastCurrent(
        swim: KelpSwimRenderState,
        field: KelpOceanField?,
        baseSpeedMS: Float,
        prominence: Float,
        samples: [KelpForecastRibbonSample],
        into out: inout [RideVertex]
    ) {
        guard samples.count >= 2, prominence > 0.02 else { return }
        let segs = samples.count - 1
        let horizonMeters: Float = max(48.0, min(145.0, max(6.0, baseSpeedMS) * 11.0))
        let stepDist = horizonMeters / Float(segs)

        let effectiveSpeed = max(2.5, baseSpeedMS * swim.currentSpeedMultiplier)
        let yawRate = KelpSwimController.turnRateScale * tan(swim.bankAngle) * min(1.0, effectiveSpeed / 2.2)
        let dtStep = stepDist / effectiveSpeed

        for side: Float in [-1.0, 1.0] {
            var pos = swim.worldPosition
            var heading = swim.headingRadians
            var prevL = SIMD3<Float>.zero
            var prevR = SIMD3<Float>.zero
            var prevSamp = samples[0]

            for i in 0...segs {
                let uArc = Float(i) / Float(segs)
                let fwd = KelpSwimController.forwardVector(forHeading: heading)
                let right = KelpSwimController.rightVector(forHeading: heading)
                let samp = samples[i]

                let latDist: Float = side * (3.6 + uArc * 2.4)
                let vertOff: Float = 0.25 + sin(uArc * .pi) * 0.55
                var ribbonCenter = pos + fwd * (4.0) + right * latDist + SIMD3<Float>(0, vertOff, 0)
                if let field {
                    let wrapped = KelpOceanField.wrapXZ(SIMD2<Float>(ribbonCenter.x, ribbonCenter.z))
                    let floorY = field.seabedHeight(atWorldXZ: wrapped) + 2.2
                    ribbonCenter.y = max(floorY, min(-2.0, ribbonCenter.y))
                } else {
                    ribbonCenter.y = min(-2.0, ribbonCenter.y)
                }

                let halfW: Float = 0.42 + uArc * 0.72
                let pL = ribbonCenter - right * halfW
                let pR = ribbonCenter + right * halfW

                if i > 0 {
                    let uPrev = Float(i - 1) / Float(segs)
                    let upN = SIMD3<Float>(0, 1, 0)
                    let c0 = SIMD4<Float>(prevSamp.colorSRGB, prevSamp.effort)
                    let c1 = SIMD4<Float>(samp.colorSRGB, samp.effort)
                    let ex0 = SIMD4<Float>(7.0, prominence, side > 0 ? 0.0 : 2.1, prevSamp.wavefrontSigned)
                    let ex1 = SIMD4<Float>(7.0, prominence, side > 0 ? 0.0 : 2.1, samp.wavefrontSigned)
                    let a = RideVertex(position: prevL, normal: upN, color: c0, uv: SIMD2<Float>(0, uPrev), extra: ex0)
                    let b = RideVertex(position: prevR, normal: upN, color: c0, uv: SIMD2<Float>(1, uPrev), extra: ex0)
                    let c = RideVertex(position: pL, normal: upN, color: c1, uv: SIMD2<Float>(0, uArc), extra: ex1)
                    let d = RideVertex(position: pR, normal: upN, color: c1, uv: SIMD2<Float>(1, uArc), extra: ex1)
                    out.append(contentsOf: [a, b, d, a, d, c])
                }

                prevL = pL
                prevR = pR
                prevSamp = samp

                let midH = heading + 0.5 * yawRate * dtStep
                let stepFwd = KelpSwimController.forwardVector(forHeading: midH)
                pos += stepFwd * stepDist + SIMD3<Float>(0, sin(swim.pitchAngle) * stepDist * 0.35, 0)
                heading += yawRate * dtStep
            }
        }
    }
}
