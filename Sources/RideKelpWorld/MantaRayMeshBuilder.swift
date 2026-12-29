import Foundation
import simd
import RideWorld

/// Articulated swimming pose for Kelp World's 6.0 m giant oceanic manta ray (*Mobula birostris*).
package struct MantaRayPoseState: Sendable, Equatable {
    /// Continuous pectoral wingbeat phase (radians, unwrapped or wrapped mod 2π).
    package var strokePhase: Float
    /// Peak vertical tip excursion amplitude (meters, strictly bounded `<= 0.80 m < mantaMaxWingbeatTipAmp`).
    package var strokeAmplitude: Float
    /// `0` = active power swimming, `1` = serene gliding undulation when coasting/paused.
    package var glideBlend: Float
    /// Live roll bank angle (radians) mirrored for subtle dihedral & cephalic curl.
    package var bankAngle: Float
    /// Live swim pitch angle (radians).
    package var pitchAngle: Float
    /// Normalized effort `[0...1]` driving subtle trailing-edge bioluminescent pulse & cephalic tuck.
    package var workoutEffort: Float
    /// Damped lateral whip-tail sway angle (radians) lagging behind turns.
    package var tailYawLag: Float
    /// Damped vertical whip-tail pitch lag (radians).
    package var tailPitchLag: Float
    /// Cephalic lobe flare `[0...1]` (tucks sleekly in fast surges/currents, opens gently in calm glides).
    package var cephalicFlare: Float

    package init(
        strokePhase: Float,
        strokeAmplitude: Float,
        glideBlend: Float,
        bankAngle: Float,
        pitchAngle: Float,
        workoutEffort: Float,
        tailYawLag: Float,
        tailPitchLag: Float,
        cephalicFlare: Float
    ) {
        self.strokePhase = strokePhase
        self.strokeAmplitude = strokeAmplitude
        self.glideBlend = glideBlend
        self.bankAngle = bankAngle
        self.pitchAngle = pitchAngle
        self.workoutEffort = workoutEffort
        self.tailYawLag = tailYawLag
        self.tailPitchLag = tailPitchLag
        self.cephalicFlare = cephalicFlare
    }
}

/// Stateful sub-harmonic pectoral wingbeat & tail-lag animator for the giant manta ray.
/// Guarantees majestic oceanic stroke rates (`0.34...0.70 Hz`) regardless of high cycling cadence (85–120+ RPM),
/// plus a 100% deterministic offline `snapPose` path for headless snapshots and unit tests.
package final class MantaRayAnimator {
    package static let minActiveStrokeHz: Float = 0.34
    package static let maxActiveStrokeHz: Float = 0.70
    package static let glideUndulationHz: Float = 0.22
    /// Hard cap on vertical wingtip excursion (strictly inside `KelpSwimController.mantaMaxWingbeatTipAmp = 0.85 m`).
    package static let maxWingtipExcursionMeters: Float = 0.78

    private var strokePhase: Float = 0.0
    private var smoothedAmplitude: Float = 0.42
    private var smoothedGlideBlend: Float = 0.0
    private var smoothedTailYaw: Float = 0.0
    private var smoothedTailPitch: Float = 0.0
    private var smoothedCephalic: Float = 0.45

    package init() {}

    @inline(__always)
    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - edge0) / max(1e-6, edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    /// Maps cycling cadence (RPM) to majestic sub-harmonic manta wingbeat frequency (Hz).
    /// Returns `0.22 Hz` serene glide sway when coasting (`< 12 RPM`), smoothly rising across `0.34...0.70 Hz` when pedaling.
    package static func strokeFrequencyHz(cadenceRPM: Double, isPaused: Bool) -> Float {
        guard !isPaused, cadenceRPM.isFinite, cadenceRPM > 1.0 else { return glideUndulationHz }
        let cad = Float(max(0.0, min(160.0, cadenceRPM)))
        let activeBlend = smoothstep(10.0, 26.0, cad)
        let activeHz = minActiveStrokeHz + (maxActiveStrokeHz - minActiveStrokeHz) * smoothstep(25.0, 115.0, cad)
        return glideUndulationHz + (activeHz - glideUndulationHz) * activeBlend
    }

    package func reset() {
        strokePhase = 0.0
        smoothedAmplitude = 0.42
        smoothedGlideBlend = 0.0
        smoothedTailYaw = 0.0
        smoothedTailPitch = 0.0
        smoothedCephalic = 0.45
    }

    package func step(
        dt rawDt: Float,
        cadenceRPM: Double,
        powerWatts: Double,
        ftpWatts: Double,
        standingThresholdRPM: Double,
        bankAngle: Float,
        pitchAngle: Float,
        workoutEffort: Float,
        currentIntensity: Float,
        isPaused: Bool
    ) -> MantaRayPoseState {
        let dt = max(0.0, min(0.1, rawDt.isFinite ? rawDt : 0.0))
        let safeCad = (cadenceRPM.isFinite && !isPaused) ? Float(max(0.0, min(160.0, cadenceRPM))) : 0.0
        let activePedal = Self.smoothstep(10.0, 26.0, safeCad)
        let targetGlide: Float = isPaused ? 1.0 : (1.0 - activePedal)
        let hz = Self.strokeFrequencyHz(cadenceRPM: cadenceRPM, isPaused: isPaused)
        if !isPaused {
            let twoPi: Float = .pi * 2.0
            strokePhase = (strokePhase + dt * hz * twoPi).truncatingRemainder(dividingBy: twoPi)
        }

        let safeEffort = max(0.0, min(1.0, workoutEffort.isFinite ? workoutEffort : 0.0))
        let safeCurr = max(0.0, min(1.0, currentIntensity.isFinite ? currentIntensity : 0.0))
        let standBoost: Float = {
            guard !isPaused, safeCad >= 18.0, Float(standingThresholdRPM) > 10.0 else { return 0.0 }
            let belowStand = 1.0 - Self.smoothstep(Float(standingThresholdRPM) - 2.0, Float(standingThresholdRPM) + 6.0, safeCad)
            let pGate = Self.smoothstep(Float(max(25.0, ftpWatts * 0.15)), Float(max(45.0, ftpWatts * 0.25)), Float(max(0.0, powerWatts)))
            return belowStand * pGate
        }()

        // Base active stroke ~0.50 m, rising smoothly to 0.78 m max under standing/high-effort climbs; glides gently at ~0.12 m
        let activeAmp = min(Self.maxWingtipExcursionMeters, 0.48 + safeEffort * 0.16 + standBoost * 0.14)
        let targetAmp = activeAmp * (1.0 - targetGlide) + 0.12 * targetGlide
        let targetTailYaw = max(-0.22, min(0.22, -bankAngle * 0.36))
        let targetTailPitch = max(-0.14, min(0.14, -pitchAngle * 0.32))
        let targetCephalic = max(0.10, min(0.95, 0.72 - safeEffort * 0.35 - safeCurr * 0.30))

        let alpha = 1.0 - exp(-dt * 4.5)
        smoothedAmplitude += (targetAmp - smoothedAmplitude) * alpha
        smoothedGlideBlend += (targetGlide - smoothedGlideBlend) * alpha
        smoothedTailYaw += (targetTailYaw - smoothedTailYaw) * (1.0 - exp(-dt * 3.8))
        smoothedTailPitch += (targetTailPitch - smoothedTailPitch) * (1.0 - exp(-dt * 3.8))
        smoothedCephalic += (targetCephalic - smoothedCephalic) * alpha

        return MantaRayPoseState(
            strokePhase: strokePhase,
            strokeAmplitude: min(Self.maxWingtipExcursionMeters, smoothedAmplitude),
            glideBlend: smoothedGlideBlend,
            bankAngle: bankAngle,
            pitchAngle: pitchAngle,
            workoutEffort: safeEffort,
            tailYawLag: smoothedTailYaw,
            tailPitchLag: smoothedTailPitch,
            cephalicFlare: smoothedCephalic
        )
    }

    /// 100% deterministic offline pose evaluator for headless snapshots & unit tests (zero history dependence).
    package static func snapPose(
        visualTime: Float,
        cadenceRPM: Double,
        powerWatts: Double = 200.0,
        ftpWatts: Double = 260.0,
        standingThresholdRPM: Double = 60.0,
        bankAngle: Float = 0.0,
        pitchAngle: Float = 0.0,
        workoutEffort: Float = 0.0,
        currentIntensity: Float = 0.0,
        isPaused: Bool = false
    ) -> MantaRayPoseState {
        let safeT = visualTime.isFinite ? visualTime : 0.0
        let safeCad = (cadenceRPM.isFinite && !isPaused) ? Float(max(0.0, min(160.0, cadenceRPM))) : 0.0
        let activePedal = smoothstep(10.0, 26.0, safeCad)
        let glideBlend: Float = isPaused ? 1.0 : (1.0 - activePedal)
        let hz = strokeFrequencyHz(cadenceRPM: cadenceRPM, isPaused: isPaused)
        let twoPi: Float = .pi * 2.0
        let phase = isPaused
            ? 0.45 // graceful arched mid-glide pose when paused
            : (safeT * hz * twoPi).truncatingRemainder(dividingBy: twoPi)

        let safeEffort = max(0.0, min(1.0, workoutEffort.isFinite ? workoutEffort : 0.0))
        let safeCurr = max(0.0, min(1.0, currentIntensity.isFinite ? currentIntensity : 0.0))
        let standBoost: Float = {
            guard !isPaused, safeCad >= 18.0, Float(standingThresholdRPM) > 10.0 else { return 0.0 }
            let belowStand = 1.0 - smoothstep(Float(standingThresholdRPM) - 2.0, Float(standingThresholdRPM) + 6.0, safeCad)
            let pGate = smoothstep(Float(max(25.0, ftpWatts * 0.15)), Float(max(45.0, ftpWatts * 0.25)), Float(max(0.0, powerWatts)))
            return belowStand * pGate
        }()
        let activeAmp = min(maxWingtipExcursionMeters, 0.48 + safeEffort * 0.16 + standBoost * 0.14)
        let amp = activeAmp * (1.0 - glideBlend) + 0.12 * glideBlend

        return MantaRayPoseState(
            strokePhase: phase,
            strokeAmplitude: min(maxWingtipExcursionMeters, amp),
            glideBlend: glideBlend,
            bankAngle: bankAngle,
            pitchAngle: pitchAngle,
            workoutEffort: safeEffort,
            tailYawLag: max(-0.22, min(0.22, -bankAngle * 0.36)),
            tailPitchLag: max(-0.14, min(0.14, -pitchAngle * 0.32)),
            cephalicFlare: max(0.10, min(0.95, 0.72 - safeEffort * 0.35 - safeCurr * 0.30))
        )
    }
}

/// Procedural mesh builder for Kelp World's 6.0 m giant oceanic manta ray (`RideVertex` triangles in local space:
/// `+X` right, `+Y` up, `-Z` forward, `+Z` rear) and hydrodynamic wingtip bubble ribbons.
package enum MantaRayMeshBuilder {
    /// Local half-wingspan (3.0 m -> 6.0 m full wingspan).
    package static let halfWingspan: Float = KelpSwimController.mantaHalfWingspanMeters

    /// Evaluates the deformed 3D centerline point `(x, y, z)` on the manta's wing/disc sheet for
    /// normalized span `u in [0...1]` (`0` = spine, `1` = wingtip), chord `v in [0...1]` (`0` = leading edge, `1` = trailing edge),
    /// and side (`+1` right, `-1` left).
    package static func evaluateWingSurfacePoint(
        side: Float,
        u uRaw: Float,
        v vRaw: Float,
        pose: MantaRayPoseState
    ) -> (pos: SIMD3<Float>, halfThick: Float) {
        let u = max(0.0, min(1.0, uRaw))
        let v = max(0.0, min(1.0, vRaw))

        // Iconic mobulid diamond-swept planform:
        // Leading edge sweeps gracefully back from snout/shoulder to a pointed, slightly hooked wingtip;
        // Trailing edge scallops gently inward from pelvic base to the slender wingtip.
        let x = side * u * halfWingspan
        let zLead: Float = -1.35 + pow(u, 1.32) * 1.48 - sin(u * .pi) * 0.18
        let zTrail: Float = 1.65 - pow(u, 0.88) * 1.34 - sin(u * .pi) * 0.24
        let z = zLead + (zTrail - zLead) * v

        // Airfoil vertical thickness: thick muscular body core tapering smoothly to sleek flexible wingtips
        let chordProfile = sin(pow(v, 0.72) * .pi) // thickest near 32% chord like a hydrofoil
        let spanProfile = pow(max(0.0, 1.0 - u), 1.35) * 0.26 + (1.0 - u) * 0.055 + 0.014
        let centralTorsoBoost: Float = exp(-u * u * 18.0) * 0.10 * sin(v * .pi)
        let halfThick = (spanProfile * chordProfile + centralTorsoBoost) * (1.0 - smoothstepF(0.95, 1.0, u) * 0.65)

        // Traveling-wave pectoral oscillation:
        // Leading edge leads trailing edge (`-v * 0.72`), wing root leads wingtip (`-u * 1.15`).
        // Asymmetric power downstroke feels liquid and propulsive while staying strictly bounded <= maxWingtipExcursionMeters!
        let localPhase = pose.strokePhase - u * 1.15 - v * 0.72
        let waveRaw = sin(localPhase) + 0.14 * sin(localPhase * 2.0 - 0.35)
        let waveNorm = max(-1.0, min(1.0, waveRaw / 1.14))
        let spanFlex = pow(u, 1.55)
        let strokeY = waveNorm * pose.strokeAmplitude * spanFlex

        // Subtle upward arch/camber along spine and gentle bank-coupled dihedral
        let bodyCamber = sin(v * .pi) * 0.06 * exp(-u * u * 10.0)
        let y = strokeY + bodyCamber

        return (SIMD3<Float>(x, y, z), halfThick)
    }

    @inline(__always)
    private static func smoothstepF(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - e0) / max(1e-6, e1 - e0)))
        return t * t * (3.0 - 2.0 * t)
    }

    /// Evaluates dorsal vs ventral countershaded sRGB coloration + natural oceanic manta shoulder chevrons & spots.
    private static func mantaColor(u: Float, v: Float, isDorsal: Bool, pose: MantaRayPoseState) -> (col: SIMD4<Float>, biolumMask: Float) {
        if isDorsal {
            // Deep oceanic midnight-slate dorsal with iconic pale pearlescent shoulder chevron markings!
            let deepSlate = SIMD3<Float>(0.055, 0.085, 0.135)
            let midIndigo = SIMD3<Float>(0.105, 0.165, 0.245)
            let paleChevron = SIMD3<Float>(0.62, 0.72, 0.78)

            // Shoulder chevron patch positioned realistically on forward inner pectoral disc
            let du = (u - 0.26) / 0.19
            let dv = (v - (0.24 + u * 0.35)) / 0.16
            let chev = exp(-(du * du * 1.3 + dv * dv * 1.8)) * smoothstepF(0.04, 0.14, u) * (1.0 - smoothstepF(0.42, 0.56, u))

            // Subtle trailing-wing paler rim & bioluminescent edge accent driven by workout effort
            let edgeRim = smoothstepF(0.68, 0.98, v) * smoothstepF(0.18, 0.85, u)
            let tipMask = smoothstepF(0.65, 1.0, u)
            let base = deepSlate + (midIndigo - deepSlate) * (0.35 + 0.65 * smoothstepF(0.20, 0.90, u))
            let mixed = base + (paleChevron - base) * min(0.85, chev * 0.82 + edgeRim * 0.22)
            let biolum = clampF((edgeRim * 0.75 + tipMask * 0.55) * (0.28 + 0.72 * pose.workoutEffort), 0.0, 1.0)
            return (SIMD4<Float>(mixed, 1.0), biolum)
        } else {
            // Warm pearlescent ivory ventral belly with dark charcoal wingtip margins & subtle gill slit bands
            let creamBelly = SIMD3<Float>(0.84, 0.88, 0.90)
            let edgeDark = SIMD3<Float>(0.16, 0.21, 0.27)
            let marginMask = smoothstepF(0.62, 0.95, u) + smoothstepF(0.80, 0.98, v) * 0.65
            var col = creamBelly + (edgeDark - creamBelly) * min(0.88, marginMask)

            // 5 paired subtle ventral gill slit shadow stripes flanking the central disc
            if u > 0.08 && u < 0.27 && v > 0.20 && v < 0.52 {
                let gillWave = pow(max(0.0, sin((v - 0.20) / 0.32 * .pi * 5.0)), 8.0)
                let gillEnv = smoothstepF(0.08, 0.13, u) * (1.0 - smoothstepF(0.22, 0.27, u))
                col *= (1.0 - gillWave * gillEnv * 0.42)
            }
            let biolum = smoothstepF(0.76, 0.98, u) * 0.25 * pose.workoutEffort
            return (SIMD4<Float>(col, 1.0), biolum)
        }
    }

    @inline(__always)
    private static func clampF(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
        max(lo, min(hi, x))
    }

    /// Builds the complete articulated 6.0 m giant manta ray into `out` (`RideMaterialID.rider == 5`).
    package static func build(pose: MantaRayPoseState, into out: inout [RideVertex]) {
        out.removeAll(keepingCapacity: true)

        let spanSteps = 16
        let chordSteps = 9
        let matRider = RideMaterialID.rider.rawValue

        func emitTri(_ a: RideVertex, _ b: RideVertex, _ c: RideVertex) {
            out.append(a)
            out.append(b)
            out.append(c)
        }

        func emitQuad(_ v00: RideVertex, _ v10: RideVertex, _ v11: RideVertex, _ v01: RideVertex) {
            emitTri(v00, v10, v11)
            emitTri(v00, v11, v01)
        }

        // 1. Both Swept Pectoral Wings + Central Disc (Dorsal + Ventral surfaces with exact analytical deformed normals)
        for side: Float in [-1.0, 1.0] {
            var dorsalGrid = [[RideVertex]](repeating: [], count: spanSteps + 1)
            var ventralGrid = [[RideVertex]](repeating: [], count: spanSteps + 1)
            let duEps: Float = 0.015
            let dvEps: Float = 0.02

            for iu in 0...spanSteps {
                let u = Float(iu) / Float(spanSteps)
                dorsalGrid[iu].reserveCapacity(chordSteps + 1)
                ventralGrid[iu].reserveCapacity(chordSteps + 1)

                for iv in 0...chordSteps {
                    let v = Float(iv) / Float(chordSteps)
                    let center = evaluateWingSurfacePoint(side: side, u: u, v: v, pose: pose)
                    let uA = max(0.0, u - duEps), uB = min(1.0, u + duEps)
                    let vA = max(0.0, v - dvEps), vB = min(1.0, v + dvEps)
                    let sUA = evaluateWingSurfacePoint(side: side, u: uA, v: v, pose: pose)
                    let sUB = evaluateWingSurfacePoint(side: side, u: uB, v: v, pose: pose)
                    let sVA = evaluateWingSurfacePoint(side: side, u: u, v: vA, pose: pose)
                    let sVB = evaluateWingSurfacePoint(side: side, u: u, v: vB, pose: pose)

                    let pDor = center.pos + SIMD3<Float>(0, center.halfThick, 0)
                    let pVen = center.pos - SIMD3<Float>(0, center.halfThick, 0)

                    let dU_Dor = (sUB.pos + SIMD3<Float>(0, sUB.halfThick, 0)) - (sUA.pos + SIMD3<Float>(0, sUA.halfThick, 0))
                    let dV_Dor = (sVB.pos + SIMD3<Float>(0, sVB.halfThick, 0)) - (sVA.pos + SIMD3<Float>(0, sVA.halfThick, 0))
                    var nDor = simd_cross(dV_Dor, dU_Dor) * side
                    nDor = simd_length_squared(nDor) > 1e-8 ? simd_normalize(nDor) : SIMD3<Float>(0, 1, 0)
                    if nDor.y < 0 { nDor = -nDor }

                    let dU_Ven = (sUB.pos - SIMD3<Float>(0, sUB.halfThick, 0)) - (sUA.pos - SIMD3<Float>(0, sUA.halfThick, 0))
                    let dV_Ven = (sVB.pos - SIMD3<Float>(0, sVB.halfThick, 0)) - (sVA.pos - SIMD3<Float>(0, sVA.halfThick, 0))
                    var nVen = simd_cross(dU_Ven, dV_Ven) * side
                    nVen = simd_length_squared(nVen) > 1e-8 ? simd_normalize(nVen) : SIMD3<Float>(0, -1, 0)
                    if nVen.y > 0 { nVen = -nVen }

                    let dorCol = mantaColor(u: u, v: v, isDorsal: true, pose: pose)
                    let venCol = mantaColor(u: u, v: v, isDorsal: false, pose: pose)

                    dorsalGrid[iu].append(RideVertex(
                        position: pDor,
                        normal: nDor,
                        color: dorCol.col,
                        uv: SIMD2<Float>(u, v),
                        extra: SIMD4<Float>(matRider, dorCol.biolumMask, 1.0, 0.0)
                    ))
                    ventralGrid[iu].append(RideVertex(
                        position: pVen,
                        normal: nVen,
                        color: venCol.col,
                        uv: SIMD2<Float>(u, v),
                        extra: SIMD4<Float>(matRider, venCol.biolumMask, 0.0, 0.0)
                    ))
                }
            }

            for iu in 0..<spanSteps {
                for iv in 0..<chordSteps {
                    if side > 0 {
                        emitQuad(dorsalGrid[iu][iv], dorsalGrid[iu][iv + 1], dorsalGrid[iu + 1][iv + 1], dorsalGrid[iu + 1][iv])
                        emitQuad(ventralGrid[iu][iv], ventralGrid[iu + 1][iv], ventralGrid[iu + 1][iv + 1], ventralGrid[iu][iv + 1])
                    } else {
                        emitQuad(dorsalGrid[iu][iv], dorsalGrid[iu + 1][iv], dorsalGrid[iu + 1][iv + 1], dorsalGrid[iu][iv + 1])
                        emitQuad(ventralGrid[iu][iv], ventralGrid[iu][iv + 1], ventralGrid[iu + 1][iv + 1], ventralGrid[iu + 1][iv])
                    }
                }
            }
        }

        // Helper to emit a smooth lofted tapered tube along a 3D spine
        func appendTube(
            points: [SIMD3<Float>],
            radiiX: [Float],
            radiiY: [Float],
            sides: Int,
            color: SIMD4<Float>,
            biolum: Float,
            dorsalFlag: Float
        ) {
            guard points.count >= 2 else { return }
            var rings: [[RideVertex]] = []
            rings.reserveCapacity(points.count)
            for i in 0..<points.count {
                let p = points[i]
                let prev = points[max(0, i - 1)]
                let next = points[min(points.count - 1, i + 1)]
                let tang = simd_length_squared(next - prev) > 1e-8 ? simd_normalize(next - prev) : SIMD3<Float>(0, 0, 1)
                let upRef = abs(tang.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
                let rightA = simd_normalize(simd_cross(upRef, tang))
                let upA = simd_cross(tang, rightA)
                let rx = radiiX[i]
                let ry = radiiY[i]
                let tFrac = Float(i) / Float(max(1, points.count - 1))
                var ring: [RideVertex] = []
                ring.reserveCapacity(sides + 1)
                for s in 0...sides {
                    let ang = Float(s) / Float(sides) * (.pi * 2.0)
                    let ca = cos(ang), sa = sin(ang)
                    let pos = p + rightA * (ca * rx) + upA * (sa * ry)
                    let n = simd_normalize(rightA * (ca / max(0.01, rx)) + upA * (sa / max(0.01, ry)))
                    ring.append(RideVertex(
                        position: pos,
                        normal: n,
                        color: color,
                        uv: SIMD2<Float>(tFrac, Float(s) / Float(sides)),
                        extra: SIMD4<Float>(matRider, biolum * tFrac, dorsalFlag, 0.0)
                    ))
                }
                rings.append(ring)
            }
            for i in 0..<(rings.count - 1) {
                for s in 0..<sides {
                    emitQuad(rings[i][s], rings[i + 1][s], rings[i + 1][s + 1], rings[i][s + 1])
                }
            }
        }

        // 2. Iconic Twin Forward-Curving Cephalic Fins flanking the wide terminal mouth (reaches z ≈ -1.84 m)
        let cephCol = SIMD4<Float>(0.08, 0.12, 0.18, 1.0)
        for side: Float in [-1.0, 1.0] {
            let flare = pose.cephalicFlare
            let pts: [SIMD3<Float>] = [
                SIMD3<Float>(side * 0.42, 0.02, -1.16),
                SIMD3<Float>(side * (0.45 + 0.04 * flare), 0.00, -1.42),
                SIMD3<Float>(side * (0.40 + 0.06 * flare), -0.04, -1.66),
                SIMD3<Float>(side * (0.31 + 0.05 * flare), -0.07, -1.84)
            ]
            appendTube(
                points: pts,
                radiiX: [0.095, 0.082, 0.062, 0.022],
                radiiY: [0.115, 0.105, 0.080, 0.028],
                sides: 7,
                color: cephCol,
                biolum: 0.45 * pose.workoutEffort,
                dorsalFlag: 1.0
            )
        }

        // 3. Small Sculpted Triangular Dorsal Fin at tail base (`z ∈ [1.18, 1.62]`)
        let dorsalBaseFront = SIMD3<Float>(0, 0.14, 1.18)
        let dorsalBaseBack  = SIMD3<Float>(0, 0.08, 1.62)
        let dorsalPeak      = SIMD3<Float>(0, 0.34, 1.54)
        let finCol = SIMD4<Float>(0.06, 0.095, 0.15, 1.0)
        for side: Float in [-1.0, 1.0] {
            let off = SIMD3<Float>(side * 0.028, 0, 0)
            let n = SIMD3<Float>(side, 0.15, 0)
            let va = RideVertex(position: dorsalBaseFront + off, normal: simd_normalize(n), color: finCol, uv: SIMD2<Float>(0, 0), extra: SIMD4<Float>(matRider, 0, 1, 0))
            let vb = RideVertex(position: dorsalBaseBack + off, normal: simd_normalize(n), color: finCol, uv: SIMD2<Float>(1, 0), extra: SIMD4<Float>(matRider, 0, 1, 0))
            let vc = RideVertex(position: dorsalPeak, normal: SIMD3<Float>(0, 1, 0), color: finCol, uv: SIMD2<Float>(0.8, 1), extra: SIMD4<Float>(matRider, 0.25 * pose.workoutEffort, 1, 0))
            if side > 0 { emitTri(va, vb, vc) } else { emitTri(va, vc, vb) }
        }

        // 4. Tapered Flexible Whip Tail (`z ∈ [1.55, 4.22]`, strictly bounded within `-4.4 m` rear clearance probe!)
        let tailSegs = 12
        var tailPts: [SIMD3<Float>] = []
        var tailRX: [Float] = []
        var tailRY: [Float] = []
        tailPts.reserveCapacity(tailSegs + 1)
        tailRX.reserveCapacity(tailSegs + 1)
        tailRY.reserveCapacity(tailSegs + 1)
        for i in 0...tailSegs {
            let t = Float(i) / Float(tailSegs)
            let z = 1.55 + t * 2.65 // ends at +4.20 m (< 4.4 m probe!)
            let swayX = sin(pose.strokePhase - 2.2 - t * 2.6) * 0.07 * t * t + pose.tailYawLag * t * t * 1.4
            let swayY = clampF(
                sin(pose.strokePhase - 1.8 - t * 2.2) * 0.08 * t + pose.tailPitchLag * t * t * 1.1,
                -0.32, 0.32
            )
            tailPts.append(SIMD3<Float>(swayX, 0.02 + swayY, z))
            let r = max(0.012, 0.085 * pow(1.0 - t, 1.45))
            tailRX.append(r)
            tailRY.append(r * 1.05)
        }
        appendTube(
            points: tailPts,
            radiiX: tailRX,
            radiiY: tailRY,
            sides: 6,
            color: SIMD4<Float>(0.055, 0.085, 0.13, 1.0),
            biolum: 0.20 * pose.workoutEffort,
            dorsalFlag: 1.0
        )
    }

    /// Appends dual silky translucent hydrodynamic wingtip bubble/vortex ribbons trailing behind both manta wingtips
    /// in world space (`kind == 4` in `KelpEffects.metal`).
    package static func appendWingtipBubbleTrails(
        pose: MantaRayPoseState,
        mantaModelMatrix: simd_float4x4,
        speedMS: Float,
        currentIntensity: Float,
        visualTime: Float,
        into out: inout [RideVertex]
    ) {
        let effort = pose.workoutEffort
        let strength = clampF(effort * 0.85 + currentIntensity * 0.90 + smoothstepF(5.5, 11.5, speedMS) * 0.35, 0.0, 1.0)
        guard strength > 0.08 else { return }

        let trailLen: Float = 5.5 + strength * 6.5
        let segs = 12
        let halfW: Float = 0.10 + strength * 0.12

        for side: Float in [-1.0, 1.0] {
            let tipLocal = evaluateWingSurfacePoint(side: side, u: 0.99, v: 0.82, pose: pose).pos
            var prevL = SIMD3<Float>.zero
            var prevR = SIMD3<Float>.zero
            for i in 0...segs {
                let u = Float(i) / Float(segs)
                let swirl = sin(visualTime * 4.2 - u * 7.5 + side * 1.4) * 0.12 * u
                let rise = u * u * 0.35 // tiny microbubbles gently rise behind wingtips
                let localP = SIMD3<Float>(
                    tipLocal.x + swirl,
                    tipLocal.y + rise + sin(pose.strokePhase - 1.8 - u * 2.4) * pose.strokeAmplitude * 0.25 * u,
                    tipLocal.z + u * trailLen
                )
                let w = halfW * (0.45 + 0.85 * u)
                let pL4 = mantaModelMatrix * SIMD4<Float>(localP.x - w, localP.y, localP.z, 1.0)
                let pR4 = mantaModelMatrix * SIMD4<Float>(localP.x + w, localP.y, localP.z, 1.0)
                let pL = SIMD3<Float>(pL4.x, pL4.y, pL4.z)
                let pR = SIMD3<Float>(pR4.x, pR4.y, pR4.z)
                if i > 0 {
                    let uPrev = Float(i - 1) / Float(segs)
                    let col = SIMD4<Float>(0.55, 0.92, 0.98, strength)
                    let ex0 = SIMD4<Float>(4.0, uPrev, side > 0 ? 0.0 : 3.14, trailLen)
                    let ex1 = SIMD4<Float>(4.0, u, side > 0 ? 0.0 : 3.14, trailLen)
                    let upN = SIMD3<Float>(0, 1, 0)
                    let v00 = RideVertex(position: prevL, normal: upN, color: col, uv: SIMD2<Float>(0, uPrev), extra: ex0)
                    let v10 = RideVertex(position: prevR, normal: upN, color: col, uv: SIMD2<Float>(1, uPrev), extra: ex0)
                    let v01 = RideVertex(position: pL, normal: upN, color: col, uv: SIMD2<Float>(0, u), extra: ex1)
                    let v11 = RideVertex(position: pR, normal: upN, color: col, uv: SIMD2<Float>(1, u), extra: ex1)
                    out.append(contentsOf: [v00, v10, v11, v00, v11, v01])
                }
                prevL = pL
                prevR = pR
            }
        }
    }
}
