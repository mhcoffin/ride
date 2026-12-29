import XCTest
import simd
@testable import Ride
@testable import RideWorld
@testable import RideKelpWorld

final class KelpSwimPhysicsTests: XCTestCase {
    func testMantaRaySubHarmonicStrokeBoundsAndOfflineDeterminism() {
        // Stroke rate must remain majestic (0.22..0.70 Hz) across 0..140 RPM — never 90 RPM flapping!
        for rpm in stride(from: 0.0, through: 140.0, by: 10.0) {
            let hz = MantaRayAnimator.strokeFrequencyHz(cadenceRPM: rpm, isPaused: false)
            XCTAssertGreaterThanOrEqual(hz, MantaRayAnimator.glideUndulationHz - 1e-4)
            XCTAssertLessThanOrEqual(hz, MantaRayAnimator.maxActiveStrokeHz + 1e-4, "Stroke Hz at \(rpm) RPM must stay majestic")
        }
        XCTAssertEqual(MantaRayAnimator.strokeFrequencyHz(cadenceRPM: 0.0, isPaused: false), MantaRayAnimator.glideUndulationHz, accuracy: 1e-5)
        XCTAssertEqual(MantaRayAnimator.strokeFrequencyHz(cadenceRPM: 95.0, isPaused: true), MantaRayAnimator.glideUndulationHz, accuracy: 1e-5)

        // Deterministic offline snapPose matches identically on repeated evaluations
        let pA = MantaRayAnimator.snapPose(visualTime: 14.25, cadenceRPM: 88, powerWatts: 240, ftpWatts: 260, bankAngle: 0.25, pitchAngle: 0.12, workoutEffort: 0.72)
        let pB = MantaRayAnimator.snapPose(visualTime: 14.25, cadenceRPM: 88, powerWatts: 240, ftpWatts: 260, bankAngle: 0.25, pitchAngle: 0.12, workoutEffort: 0.72)
        XCTAssertEqual(pA, pB)
        XCTAssertLessThanOrEqual(pA.strokeAmplitude, MantaRayAnimator.maxWingtipExcursionMeters + 1e-5)

        // Standing climb boost increases stroke amplitude while staying strictly within collision envelope
        let seated = MantaRayAnimator.snapPose(visualTime: 3.0, cadenceRPM: 88, powerWatts: 220, ftpWatts: 260, standingThresholdRPM: 60)
        let standing = MantaRayAnimator.snapPose(visualTime: 3.0, cadenceRPM: 52, powerWatts: 220, ftpWatts: 260, standingThresholdRPM: 60)
        XCTAssertGreaterThan(standing.strokeAmplitude, seated.strokeAmplitude + 0.05)
        XCTAssertLessThanOrEqual(standing.strokeAmplitude, KelpSwimController.mantaMaxWingbeatTipAmp)
    }

    func testTransformedMantaVerticesStayInsidePhysicsEnvelopeIncludingWhipTail() {
        var verts: [RideVertex] = []
        let banks: [Float] = [-0.5236, -0.25, 0.0, 0.25, 0.5236] // ±30°
        let pitches: [Float] = [-0.34, 0.0, 0.36]
        let phases: [Float] = [0.0, 0.9, 1.8, 2.7, 3.6, 4.5, 5.4]

        for bank in banks {
            for pitch in pitches {
                let vHalf = KelpSwimController.verticalHalfExtent(bankAngle: bank, pitchAngle: pitch)
                // Build exact rotation matrix matching `KelpWorldRenderer.prepareFrame` (heading = 0 -> fwd = (0,0,-1))
                let worldUp = SIMD3<Float>(0, 1, 0)
                let fwd3 = simd_normalize(SIMD3<Float>(0, sin(pitch), -cos(pitch)))
                let baseRight = simd_normalize(simd_cross(fwd3, worldUp))
                let baseUp = simd_cross(baseRight, fwd3)
                let cB = cos(bank), sB = sin(bank)
                let rAxis = baseRight * cB - baseUp * sB
                let uAxis = baseRight * sB + baseUp * cB
                let rot = simd_float4x4(columns: (
                    SIMD4<Float>(rAxis, 0),
                    SIMD4<Float>(uAxis, 0),
                    SIMD4<Float>(-fwd3, 0),
                    SIMD4<Float>(0, 0, 0, 1)
                ))

                for phase in phases {
                    let pose = MantaRayPoseState(
                        strokePhase: phase,
                        strokeAmplitude: MantaRayAnimator.maxWingtipExcursionMeters,
                        glideBlend: 0.0,
                        bankAngle: bank,
                        pitchAngle: pitch,
                        workoutEffort: 1.0,
                        tailYawLag: -bank * 0.36,
                        tailPitchLag: -pitch * 0.32,
                        cephalicFlare: 0.4
                    )
                    MantaRayMeshBuilder.build(pose: pose, into: &verts)
                    XCTAssertGreaterThan(verts.count, 1000)

                    for v in verts {
                        let w4 = rot * SIMD4<Float>(v.position, 1.0)
                        let wp = SIMD3<Float>(w4.x, w4.y, w4.z)
                        // Torso, wings, cephalic fins & dorsal fin (`local.z <= 1.85`) must stay inside main body/wing envelope!
                        if v.position.z <= 1.85 {
                            XCTAssertLessThanOrEqual(
                                abs(wp.y),
                                vHalf + 0.02,
                                "Transformed body/wing vertex y=\(wp.y) exceeded verticalHalfExtent=\(vHalf) at bank=\(bank), pitch=\(pitch), phase=\(phase)"
                            )
                            XCTAssertLessThanOrEqual(
                                hypot(wp.x, wp.z),
                                KelpSwimController.mantaClearanceWingRadius + 0.02,
                                "Transformed body/wing vertex horizontal radius exceeded mantaClearanceWingRadius"
                            )
                        } else {
                            // Whip tail (`local.z in (1.85..4.25]`) must stay strictly inside rear swept tail corridor (`<= 4.4 m` aft, radius `0.65 m`)
                            XCTAssertLessThanOrEqual(wp.z, 4.35, "Whip tail must not extend past the 4.4 m rear clearance probe")
                            XCTAssertLessThanOrEqual(abs(wp.x), 0.65, "Whip tail lateral sway must stay inside 0.65 m tail probe radius")
                            XCTAssertLessThanOrEqual(abs(wp.y), vHalf + 0.02, "Whip tail vertical excursion must stay within verticalHalfExtent")
                        }
                    }
                }
            }
        }
    }

    func testArchMeshVsSDFTunnelParityAndObstacleSeparationAcrossSeeds() {
        let testSeeds: [UInt64] = [
            0xCAFE_BABE,
            0x1111_2222,
            0x9876_5432,
            7928666243946408734,
            16658162010021190514,
            0xDEADBEEF_0001,
            0xDEADBEEF_0002,
            0xDEADBEEF_0003,
            0xDEADBEEF_0004,
            0xDEADBEEF_0005,
            0x4242_1337,
            0x7777_8888
        ]
        for seed in testSeeds {
            let field = KelpOceanField(seed: seed)
            let built = KelpStructuresMeshBuilder.build(for: field)

            XCTAssertGreaterThanOrEqual(field.arches.count, 8, "Each seed must generate multiple freestanding coral arches")
            XCTAssertEqual(field.arches.first?.id, 0, "Authored opening-vista heroArch (id == 0) must survive on seed \(seed)")
            XCTAssertGreaterThanOrEqual(field.chimneys.count, 10, "Each seed must generate multiple volcanic chimneys")
            XCTAssertGreaterThanOrEqual(field.verticalCurrents.count, 10)
            XCTAssertGreaterThanOrEqual(field.jetCurrents.count, 6)

            // 1. Arch clear height >= 18.0 m above max seabed across tunnel footprint, exact apex parity & crown underwater
            for arch in field.arches {
                XCTAssertGreaterThanOrEqual(arch.clearSpanWidth, 24.0)
                XCTAssertGreaterThanOrEqual(arch.clearHeight, 18.0)
                let maxCrownY = arch.crownUndersideY + arch.lintelRadius * 2.0
                XCTAssertLessThanOrEqual(maxCrownY, -5.0, "Arch crown must remain safely submerged")

                // Exact apex parity (even 6-segment lintel places apex underside >= crownUndersideY within 8 cm)
                let apexProbe = SIMD3<Float>(arch.centerXZ.x, arch.crownUndersideY, arch.centerXZ.y)
                let apexClr = arch.signedClearanceAndNormal(at: apexProbe)
                XCTAssertGreaterThanOrEqual(apexClr.signedDist, 0.0, "Arch apex capsule underside must never dip below crownUndersideY")
                XCTAssertLessThanOrEqual(apexClr.signedDist, 0.08, "Arch apex capsule underside must closely match crownUndersideY")

                // Tunnel center at mid-opening must be strictly clear of solid arch capsules & seabed!
                let midTunnelPos = SIMD3<Float>(arch.centerXZ.x, arch.channelFloorY + arch.clearHeight * 0.5, arch.centerXZ.y)
                let clr = arch.signedClearanceAndNormal(at: midTunnelPos)
                XCTAssertGreaterThan(clr.signedDist, 8.0, "Arch tunnel midpoint must have generous clearance (>= 8 m)")

                // Both pillar bases must be rooted strictly below the local seabed around their full perimeters!
                let leftBaseXZ = SIMD2<Float>(arch.capsules[0].a.x, arch.capsules[0].a.z)
                let rightBaseXZ = SIMD2<Float>(arch.capsules[1].a.x, arch.capsules[1].a.z)
                for (pillarXZ, footY) in [(leftBaseXZ, arch.capsules[0].a.y), (rightBaseXZ, arch.capsules[1].a.y)] {
                    for s in 0..<8 {
                        let ang = Float(s) / 8.0 * (.pi * 2.0)
                        let rimXZ = KelpOceanField.wrapXZ(pillarXZ + SIMD2<Float>(cos(ang) * arch.pillarRadius, sin(ang) * arch.pillarRadius))
                        let localFloor = min(field.seabedHeight(atWorldXZ: rimXZ), field.renderedNearSeabedHeight(atWorldXZ: rimXZ))
                        XCTAssertLessThanOrEqual(
                            footY,
                            localFloor - 0.5,
                            "Arch \(arch.id) pillar foot (\(footY)) floated above local seabed (\(localFloor)) on seed \(seed)"
                        )
                    }
                }
            }

            // 1b. Every chimney's rooted skirt must sit strictly below the local seabed around its full downhill rim!
            for ch in field.chimneys {
                for s in 0..<8 {
                    let ang = Float(s) / 8.0 * (.pi * 2.0)
                    let rimXZ = KelpOceanField.wrapXZ(ch.baseXZ + SIMD2<Float>(cos(ang) * ch.baseRadius, sin(ang) * ch.baseRadius))
                    let localFloor = min(field.seabedHeight(atWorldXZ: rimXZ), field.renderedNearSeabedHeight(atWorldXZ: rimXZ))
                    XCTAssertLessThanOrEqual(
                        ch.embedBaseY,
                        localFloor - 0.5,
                        "Chimney \(ch.id) embedBaseY (\(ch.embedBaseY)) floated above local seabed (\(localFloor)) on seed \(seed)"
                    )
                }
            }

            // 2. Minimum >= 18 m navigable surface-to-surface gap between every pair of solid obstacles
            for i in 0..<field.arches.count {
                for j in (i + 1)..<field.arches.count {
                    let a = field.arches[i], b = field.arches[j]
                    let d = simd_length(KelpOceanField.wrapDeltaXZ(from: a.centerXZ, to: b.centerXZ))
                    XCTAssertGreaterThanOrEqual(d - a.footprintRadius - b.footprintRadius, 18.0)
                }
            }
            for ch in field.chimneys {
                for arch in field.arches {
                    let d = simd_length(KelpOceanField.wrapDeltaXZ(from: ch.baseXZ, to: arch.centerXZ))
                    XCTAssertGreaterThanOrEqual(d - ch.baseRadius - arch.footprintRadius, 18.0)
                }
            }

            // 3. Rendered arch & chimney mesh vertices MUST stay strictly inside their analytical collision hulls,
            //    and every arch mesh must be one continuous watertight lofted tube (only the 2 buried pillar base rings open = 28 edges)!
            var archChunkIdx = 0
            for arch in field.arches {
                let chunk = built.structureChunks[archChunkIdx]
                archChunkIdx += 1
                var edgeCounts: [SIMD2<Int>: Int] = [:]
                var posToID: [SIMD3<Int>: Int] = [:]
                var nextID = 0
                func quantizedID(_ p: SIMD3<Float>) -> Int {
                    let key = SIMD3<Int>(Int((p.x * 1000.0).rounded()), Int((p.y * 1000.0).rounded()), Int((p.z * 1000.0).rounded()))
                    if let id = posToID[key] { return id }
                    let id = nextID
                    nextID += 1
                    posToID[key] = id
                    return id
                }
                for vi in stride(from: chunk.vertexStart, to: chunk.vertexStart + chunk.vertexCount, by: 3) {
                    let p0 = built.structureVertices[vi].position
                    let p1 = built.structureVertices[vi + 1].position
                    let p2 = built.structureVertices[vi + 2].position
                    for vPos in [p0, p1, p2] {
                        let clr = arch.signedClearanceAndNormal(at: vPos)
                        XCTAssertLessThanOrEqual(
                            clr.signedDist,
                            -0.20,
                            "Rendered arch vertex at \(vPos) protruded outside analytical collision hull (signedDist=\(clr.signedDist))"
                        )
                    }
                    let ids = [quantizedID(p0), quantizedID(p1), quantizedID(p2)]
                    for (a, b) in [(ids[0], ids[1]), (ids[1], ids[2]), (ids[2], ids[0])] {
                        let e = a < b ? SIMD2<Int>(a, b) : SIMD2<Int>(b, a)
                        edgeCounts[e, default: 0] += 1
                    }
                }
                if seed == 0xCAFE_BABE {
                    let openEdges = edgeCounts.values.filter { $0 == 1 }.count
                    XCTAssertEqual(openEdges, 28, "Continuous lofted arch \(arch.id) must have only 28 buried-foot boundary edges (got \(openEdges))")
                }
            }
            for chimney in field.chimneys {
                let chunk = built.structureChunks[archChunkIdx]
                archChunkIdx += 1
                for vi in chunk.vertexStart..<(chunk.vertexStart + chunk.vertexCount) {
                    let vPos = built.structureVertices[vi].position
                    let clr = chimney.signedClearanceAndNormal(at: vPos)
                    XCTAssertLessThanOrEqual(
                        clr.signedDist,
                        -0.15,
                        "Rendered chimney vertex at \(vPos) protruded outside analytical collision hull (signedDist=\(clr.signedDist))"
                    )
                }
            }
        }
    }

    func testHydrothermalUpdraftsDownwellingsAndOceanJetCurrents() {
        let field = KelpOceanField(seed: 0xABCD_1234)

        // 1. Active hydrothermal updraft lifts smoothly
        if let updraft = field.verticalCurrents.first(where: { $0.kind > 0 }) {
            var ctrl = KelpSwimController()
            let midY = 0.5 * (updraft.baseY + updraft.topY)
            ctrl.reset(field: field, startXZ: SIMD2<Float>(updraft.basePosition.x, updraft.basePosition.z), initialY: midY)
            let startY = ctrl.worldPosition.y
            for _ in 0..<25 {
                ctrl.step(dt: 0.05, baseForwardSpeedMS: 0.0, isPaused: false, field: field, cadenceRPM: 85.0, preferredCadenceRPM: 85.0)
            }
            XCTAssertGreaterThan(ctrl.worldPosition.y, startY + 1.5, "Hydrothermal updraft must lift neutrally buoyant manta")
            XCTAssertEqual(ctrl.activeVerticalCurrent, 1)
        } else {
            XCTFail("Expected at least one hydrothermal updraft")
        }

        // 2. Cold downwelling sinks smoothly
        if let downwelling = field.verticalCurrents.first(where: { $0.kind < 0 }) {
            var ctrl = KelpSwimController()
            let midY = 0.5 * (downwelling.baseY + downwelling.topY)
            ctrl.reset(field: field, startXZ: SIMD2<Float>(downwelling.basePosition.x, downwelling.basePosition.z), initialY: midY)
            let startY = ctrl.worldPosition.y
            for _ in 0..<25 {
                ctrl.step(dt: 0.05, baseForwardSpeedMS: 0.0, isPaused: false, field: field, cadenceRPM: 85.0, preferredCadenceRPM: 85.0)
            }
            XCTAssertLessThan(ctrl.worldPosition.y, startY - 1.2, "Cold downwelling must gently sink neutrally buoyant manta")
            XCTAssertEqual(ctrl.activeVerticalCurrent, -1)
        } else {
            XCTFail("Expected at least one cold downwelling")
        }

        // 3. Ocean jet current accelerates visual speed multiplier without changing base speed input
        let jet = field.jetCurrents[0]
        let jetMid = jet.continuousMidpoint(in: field)
        let eval = field.evaluateJetCurrent(at: KelpOceanField.wrapPosition(jetMid))
        XCTAssertGreaterThan(eval.speedMultiplier, 1.45)
        XCTAssertGreaterThan(eval.intensity, 0.70)
    }

    func testOpeningVistaArchSwimThroughAndMultiSeedObstacleSoak() {
        let field = KelpOceanField(seed: 0xCAFE_BABE)
        let heroArch = field.arches[0]
        XCTAssertEqual(heroArch.centerXZ.x, 0.0, accuracy: 0.1)
        XCTAssertEqual(heroArch.centerXZ.y, -172.0, accuracy: 0.1)

        // 1. Swim straight from spawn through the hero coral arch tunnel — must pass cleanly with zero shear!
        var ctrl = KelpSwimController()
        let midTunnelY = heroArch.channelFloorY + heroArch.clearHeight * 0.5
        ctrl.reset(field: field, startXZ: SIMD2<Float>(0, -120.0), headingRadians: 0.0, initialY: midTunnelY)
        for _ in 0..<180 {
            ctrl.step(dt: 0.05, baseForwardSpeedMS: 11.0, isPaused: false, field: field, cadenceRPM: 85.0, preferredCadenceRPM: 85.0)
        }
        XCTAssertLessThan(ctrl.worldPosition.z, -210.0, "Manta must glide straight through hero coral arch unobstructed")
        XCTAssertLessThan(abs(ctrl.worldPosition.x), 2.5, "Hero arch tunnel pass-through must not deflect laterally")

        // 2. Adversarial soak: charge directly at an arch pillar AND a volcanic chimney at 12x speed (dt = 0.6s)
        for targetPos in [
            SIMD3<Float>(heroArch.centerXZ.x + heroArch.pillarHalfSpan, heroArch.channelFloorY + 8.0, heroArch.centerXZ.y + 42.0),
            SIMD3<Float>(field.chimneys[0].baseXZ.x, field.chimneys[0].baseY + field.chimneys[0].height * 0.5, field.chimneys[0].baseXZ.y + 38.0)
        ] {
            var soak = KelpSwimController()
            soak.reset(field: field, startXZ: SIMD2<Float>(targetPos.x, targetPos.z), headingRadians: 0.0, initialY: targetPos.y)
            var prevPos = soak.worldPosition
            for _ in 0..<30 {
                soak.step(dt: 0.60, baseForwardSpeedMS: 12.0, isPaused: false, field: field, cadenceRPM: 85.0, preferredCadenceRPM: 85.0)
                let obs = field.evaluateSolidObstacleClearance(at: soak.worldPosition, queryRadius: KelpSwimController.mantaClearanceWingRadius)
                XCTAssertGreaterThanOrEqual(obs.signedClearance, -0.05, "Adversarial 12x soak must never penetrate solid arch/chimney")
                let stepDist = simd_length(KelpOceanField.wrapDelta3D(from: prevPos, to: soak.worldPosition))
                XCTAssertLessThan(stepDist, 18.0, "Displacement must remain continuous with zero teleports")
                prevPos = soak.worldPosition
            }
        }

        // 3. Above-arch overflight: swimming ABOVE the hero arch must NEVER apply the underside tunnel ceiling or teleport downward!
        var overCtrl = KelpSwimController()
        overCtrl.reset(field: field, startXZ: SIMD2<Float>(0.0, -162.0), headingRadians: 0.0, initialY: -3.5)
        var prevOverY = overCtrl.worldPosition.y
        for _ in 0..<80 {
            overCtrl.step(dt: 0.05, baseForwardSpeedMS: 10.0, isPaused: false, field: field, cadenceRPM: 85.0, preferredCadenceRPM: 85.0)
            let dy = abs(overCtrl.worldPosition.y - prevOverY)
            XCTAssertLessThan(dy, 0.65, "Swimming above hero arch must remain smooth with zero downward teleport (dy=\(dy))")
            XCTAssertGreaterThan(overCtrl.worldPosition.y, heroArch.crownUndersideY + heroArch.lintelRadius, "Overflight manta must stay above arch lintel")
            prevOverY = overCtrl.worldPosition.y
        }
        XCTAssertLessThan(overCtrl.worldPosition.z, -195.0, "Manta must glide cleanly across the top of the hero arch")

        // 4. 60 fps banked dive entering hero arch lintel zone: must never snap downward at isInsideTunnelFootprint boundary!
        var diveCtrl = KelpSwimController()
        diveCtrl.reset(field: field, startXZ: SIMD2<Float>(0.0, -157.0), headingRadians: 0.0, initialY: heroArch.crownUndersideY + 2.0)
        diveCtrl.setBankTrimNotch(3)
        var prevDiveY = diveCtrl.worldPosition.y
        for _ in 0..<180 {
            diveCtrl.step(dt: 1.0 / 60.0, baseForwardSpeedMS: 11.0, isPaused: false, field: field, cadenceRPM: 40.0, preferredCadenceRPM: 85.0)
            let dy = abs(diveCtrl.worldPosition.y - prevDiveY)
            XCTAssertLessThan(dy, 0.25, "60 fps banked arch entry must remain strictly continuous without downward snap (dy=\(dy))")
            let obs = field.evaluateSolidObstacleClearance(at: diveCtrl.worldPosition, queryRadius: KelpSwimController.mantaClearanceWingRadius)
            XCTAssertGreaterThanOrEqual(obs.signedClearance, -0.05, "60 fps banked arch entry must stay clear of solid arch lintel")
            prevDiveY = diveCtrl.worldPosition.y
        }
    }
}
