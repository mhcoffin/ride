import Foundation
import Metal
import simd
import RideWorld
import RideKelpWorld

/// GPU uniform struct for Kelp World volumetric underwater god-ray passes (matches `KelpEffects.metal` byte-for-byte!).
struct KelpGodRayParams {
    var invViewProjection: simd_float4x4
    var cameraPosAndTime: SIMD4<Float>
    var sunDirAndSteps: SIMD4<Float>
    var resDims: SIMD4<Float>
    var taaAndOptics: SIMD4<Float>
}

/// Manages Kelp World Pass A (half-res volumetric god-rays + MSAA-aware bilateral composite + Quiet zero-raymarch path)
/// and camera-local drifting marine snow generation, keeping `KelpWorldRenderer.swift` focused and under 1,000 lines.
@MainActor
final class KelpWorldPostEffects {
    private let halfGodRayPipeline: MTLRenderPipelineState
    private let compositeGodRayPipeline: MTLRenderPipelineState
    private let quietGodRayPipeline: MTLRenderPipelineState

    init?(device: MTLDevice, library: MTLLibrary) {
        guard let postVert = library.makeFunction(name: "postProcessVertex"),
              let halfFrag = library.makeFunction(name: "kelpGodRayHalfFragment"),
              let compFrag = library.makeFunction(name: "kelpGodRayCompositeFragment"),
              let quietFrag = library.makeFunction(name: "kelpGodRayQuietFragment") else {
            return nil
        }

        let halfDesc = MTLRenderPipelineDescriptor()
        halfDesc.vertexFunction = postVert
        halfDesc.fragmentFunction = halfFrag
        halfDesc.colorAttachments[0].pixelFormat = .rgba16Float
        halfDesc.colorAttachments[1].pixelFormat = .r32Float

        let compDesc = MTLRenderPipelineDescriptor()
        compDesc.vertexFunction = postVert
        compDesc.fragmentFunction = compFrag
        compDesc.colorAttachments[0].pixelFormat = .rgba16Float

        let quietDesc = MTLRenderPipelineDescriptor()
        quietDesc.vertexFunction = postVert
        quietDesc.fragmentFunction = quietFrag
        quietDesc.colorAttachments[0].pixelFormat = .rgba16Float

        do {
            self.halfGodRayPipeline = try device.makeRenderPipelineState(descriptor: halfDesc)
            self.compositeGodRayPipeline = try device.makeRenderPipelineState(descriptor: compDesc)
            self.quietGodRayPipeline = try device.makeRenderPipelineState(descriptor: quietDesc)
        } catch {
            return nil
        }
    }

    /// Runs Pass A volumetric underwater god-rays:
    /// - `High` (16 steps) / `Balanced` (10 steps): Half-res checkerboard min/max depth raymarch into reused
    ///   `halfColorTex`/`halfDepthTex`, followed by full-res MSAA-aware bilateral composite into `pingPongTargetTex`.
    /// - `Quiet`: Dedicated analytic zero-raymarch pipeline that NEVER reads `halfColorTex`/`halfDepthTex`
    ///   (preventing stale-texture artifacts from Sky Islands or a previous quality setting!).
    func encodeGodRayPass(
        commandBuffer: MTLCommandBuffer,
        sceneHDRTex: MTLTexture,
        pingPongTargetTex: MTLTexture,
        depthResolveTex: MTLTexture,
        waterMaskResolveTex: MTLTexture,
        halfColorTex: MTLTexture,
        halfDepthTex: MTLTexture,
        ssInvVPRel: simd_float4x4,
        camPos: SIMD3<Float>,
        sunDir: SIMD3<Float>,
        visualTime: Float,
        effort: Float,
        quality: GraphicsQualityPreset,
        enableTAA: Bool,
        taaFrameIndex: Int
    ) -> MTLTexture {
        let steps: Float
        switch quality {
        case .high: steps = 16.0
        case .balanced: steps = 10.0
        case .quiet: steps = 0.0
        }

        var params = KelpGodRayParams(
            invViewProjection: ssInvVPRel,
            cameraPosAndTime: SIMD4<Float>(camPos, visualTime),
            sunDirAndSteps: SIMD4<Float>(sunDir, steps),
            resDims: SIMD4<Float>(
                Float(sceneHDRTex.width),
                Float(sceneHDRTex.height),
                Float(halfColorTex.width),
                Float(halfColorTex.height)
            ),
            taaAndOptics: SIMD4<Float>(
                Float(enableTAA ? (taaFrameIndex % 64) : 0),
                enableTAA ? 1.0 : 0.0,
                effort,
                1.0
            )
        )

        if quality == .quiet {
            let quietPass = MTLRenderPassDescriptor()
            quietPass.colorAttachments[0].texture = pingPongTargetTex
            quietPass.colorAttachments[0].loadAction = .dontCare
            quietPass.colorAttachments[0].storeAction = .store
            guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: quietPass) else {
                return sceneHDRTex
            }
            enc.setRenderPipelineState(quietGodRayPipeline)
            enc.setFragmentTexture(sceneHDRTex, index: 0)
            enc.setFragmentTexture(depthResolveTex, index: 1)
            enc.setFragmentBytes(&params, length: MemoryLayout<KelpGodRayParams>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            return pingPongTargetTex
        }

        // Pass A1: Half-res checkerboard min/max depth periodic-wave volumetric god-rays
        let halfPass = MTLRenderPassDescriptor()
        halfPass.colorAttachments[0].texture = halfColorTex
        halfPass.colorAttachments[0].loadAction = .dontCare
        halfPass.colorAttachments[0].storeAction = .store
        halfPass.colorAttachments[1].texture = halfDepthTex
        halfPass.colorAttachments[1].loadAction = .dontCare
        halfPass.colorAttachments[1].storeAction = .store
        guard let halfEnc = commandBuffer.makeRenderCommandEncoder(descriptor: halfPass) else {
            return sceneHDRTex
        }
        halfEnc.setRenderPipelineState(halfGodRayPipeline)
        halfEnc.setFragmentTexture(depthResolveTex, index: 0)
        halfEnc.setFragmentBytes(&params, length: MemoryLayout<KelpGodRayParams>.stride, index: 0)
        halfEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        halfEnc.endEncoding()

        // Pass A2: Full-res MSAA-aware bilateral composite (preserves scene.a coverage mask verbatim!)
        let compPass = MTLRenderPassDescriptor()
        compPass.colorAttachments[0].texture = pingPongTargetTex
        compPass.colorAttachments[0].loadAction = .dontCare
        compPass.colorAttachments[0].storeAction = .store
        guard let compEnc = commandBuffer.makeRenderCommandEncoder(descriptor: compPass) else {
            return sceneHDRTex
        }
        compEnc.setRenderPipelineState(compositeGodRayPipeline)
        compEnc.setFragmentTexture(sceneHDRTex, index: 0)
        compEnc.setFragmentTexture(depthResolveTex, index: 1)
        compEnc.setFragmentTexture(halfColorTex, index: 2)
        compEnc.setFragmentTexture(halfDepthTex, index: 3)
        compEnc.setFragmentTexture(waterMaskResolveTex, index: 4)
        compEnc.setFragmentBytes(&params, length: MemoryLayout<KelpGodRayParams>.stride, index: 0)
        compEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        compEnc.endEncoding()

        return pingPongTargetTex
    }

    /// Appends gentle camera-local drifting marine snow / suspended sunlit plankton motes (`kind == 8` in `KelpEffects.metal`).
    /// Uses deterministic wrapped 3D grid cells centered around `camPos` so motes drift organically with zero pop-in!
    static func appendMarineSnow(
        camPos: SIMD3<Float>,
        camForward: SIMD3<Float>,
        visualTime: Float,
        quality: GraphicsQualityPreset,
        into out: inout [RideVertex]
    ) {
        let count: Int
        switch quality {
        case .high: count = 180
        case .balanced: count = 120
        case .quiet: count = 64
        }

        let worldUp = SIMD3<Float>(0, 1, 0)
        let fwd = simd_length_squared(camForward) > 1e-6 ? simd_normalize(camForward) : SIMD3<Float>(0, 0, -1)
        let right = simd_length_squared(simd_cross(fwd, worldUp)) > 1e-5
            ? simd_normalize(simd_cross(fwd, worldUp))
            : SIMD3<Float>(1, 0, 0)
        let up = simd_cross(right, fwd)

        let boxX: Float = 32.0
        let boxY: Float = 20.0
        let boxZ: Float = 32.0
        let center = camPos + fwd * 10.0

        func hash01(_ idx: Int, _ salt: UInt32) -> Float {
            var h = UInt32(truncatingIfNeeded: idx) &* 0x9E37_79B1 &+ salt &* 0x85EB_CA6B
            h ^= h >> 16
            h &*= 0x7FEB_352D
            h ^= h >> 15
            return Float(h & 0x00FF_FFFF) / Float(0x0100_0000)
        }

        func wrapBox(_ v: Float, period: Float) -> Float {
            var r = v.truncatingRemainder(dividingBy: period)
            if r > period * 0.5 { r -= period }
            if r < -period * 0.5 { r += period }
            return r
        }

        let col = SIMD4<Float>(0.76, 0.94, 0.96, 1.0)
        let n = -fwd

        for i in 0..<count {
            let rx = (hash01(i, 1) - 0.5) * boxX
            let ry = (hash01(i, 2) - 0.5) * boxY
            let rz = (hash01(i, 3) - 0.5) * boxZ
            let phase = hash01(i, 4) * (.pi * 2.0)
            let sinkRate = 0.14 + hash01(i, 5) * 0.22
            let driftX = sin(visualTime * 0.45 + phase) * 0.55
            let driftZ = cos(visualTime * 0.38 + phase * 1.3) * 0.55

            let dx = wrapBox(rx + driftX - center.x, period: boxX)
            let dy = wrapBox(ry - visualTime * sinkRate - center.y, period: boxY)
            let dz = wrapBox(rz + driftZ - center.z, period: boxZ)
            let pos = SIMD3<Float>(center.x + dx, center.y + dy, center.z + dz)

            // Keep motes strictly underwater
            if pos.y > -0.9 { continue }

            // Smooth edge fade inside the camera-local volume so motes never pop at box walls
            let fx = 1.0 - max(0.0, min(1.0, (abs(dx) / (boxX * 0.5) - 0.65) / 0.35))
            let fy = 1.0 - max(0.0, min(1.0, (abs(dy) / (boxY * 0.5) - 0.65) / 0.35))
            let fz = 1.0 - max(0.0, min(1.0, (abs(dz) / (boxZ * 0.5) - 0.65) / 0.35))
            let edgeAlpha = fx * fy * fz
            if edgeAlpha < 0.02 { continue }

            let halfSize: Float = 0.028 + hash01(i, 6) * 0.036
            let rOff = right * halfSize
            let uOff = up * halfSize
            let ex = SIMD4<Float>(8.0, edgeAlpha, phase, 0.0)

            let a = RideVertex(position: pos - rOff - uOff, normal: n, color: col, uv: SIMD2<Float>(0, 0), extra: ex)
            let b = RideVertex(position: pos + rOff - uOff, normal: n, color: col, uv: SIMD2<Float>(1, 0), extra: ex)
            let c = RideVertex(position: pos - rOff + uOff, normal: n, color: col, uv: SIMD2<Float>(0, 1), extra: ex)
            let d = RideVertex(position: pos + rOff + uOff, normal: n, color: col, uv: SIMD2<Float>(1, 1), extra: ex)
            out.append(contentsOf: [a, b, d, a, d, c])
        }
    }

    // MARK: - Reversed-Z Frustum Culling Helpers

    static func extractFrustumPlanes(viewProjection m: simd_float4x4) -> [SIMD4<Float>] {
        let r0 = SIMD4<Float>(m.columns.0.x, m.columns.1.x, m.columns.2.x, m.columns.3.x)
        let r1 = SIMD4<Float>(m.columns.0.y, m.columns.1.y, m.columns.2.y, m.columns.3.y)
        let r2 = SIMD4<Float>(m.columns.0.z, m.columns.1.z, m.columns.2.z, m.columns.3.z)
        let r3 = SIMD4<Float>(m.columns.0.w, m.columns.1.w, m.columns.2.w, m.columns.3.w)
        let raw: [SIMD4<Float>] = [
            r3 + r0, // Left
            r3 - r0, // Right
            r3 + r1, // Bottom
            r3 - r1, // Top
            r3 - r2, // Near (z <= w in Reversed-Z)
            r2       // Far  (z >= 0 in Reversed-Z)
        ]
        return raw.map { p in
            let len = simd_length(SIMD3<Float>(p.x, p.y, p.z))
            return len > 1e-6 ? (p / len) : p
        }
    }

    static func sphereInsideFrustum(center: SIMD3<Float>, radius: Float, planes: [SIMD4<Float>]) -> Bool {
        for p in planes {
            let d = p.x * center.x + p.y * center.y + p.z * center.z + p.w
            if d < -radius { return false }
        }
        return true
    }
}

/// Stateful obstacle-swept underwater chase camera & dynamic FOV helper for Kelp World.
struct KelpChaseCameraState {
    private var smoothedCamPullIn: Float = 0.0
    private var smoothedCamLift: Float = 0.0
    private var cameraSmoothingInitialized: Bool = false

    mutating func reset() {
        smoothedCamPullIn = 0.0
        smoothedCamLift = 0.0
        cameraSmoothingInitialized = false
    }

    static func fovDegrees(
        speedMS: Double,
        currentMultiplier: Float,
        cue: SkyWorkoutCueState
    ) -> Float {
        let safeSpeed = speedMS.isFinite ? speedMS : 0.0
        let speedBoost = Float(max(0.0, min(1.0, (safeSpeed - 6.0) / 10.0)))
        let safeCurr = currentMultiplier.isFinite ? max(1.0, currentMultiplier) : 1.0
        let currFOV = max(0.0, min(8.0, (safeCurr - 1.0) * 9.5))
        if !cue.isInitialized {
            return max(60.0, min(78.0, 63.0 + speedBoost * 6.5 + currFOV))
        }
        let effort = max(0.0, min(1.0, cue.workoutEffort.isFinite ? cue.workoutEffort : 0.0))
        let swell = max(0.0, min(1.0, cue.transitionSwell.isFinite ? cue.transitionSwell : 0.0))
        let calm = max(0.0, min(1.0, cue.recoveryCalm.isFinite ? cue.recoveryCalm : 0.0))
        let fov = 62.5 + effort * 7.5 + swell * 1.2 - calm * 0.6 + speedBoost * 2.0 + currFOV
        return max(60.0, min(78.0, fov))
    }

    /// Obstacle-safe underwater chase camera: runs a toroidal `0.85 m` sphere sweep against ALL solid ocean geometry
    /// (seabed + chord margin, freestanding arch pillars & lintels, volcanic chimneys, and wave-crest ceiling `<= -0.85 m`),
    /// preserves `>= 5.2 m` rear standoff to clear the whip tail, applies damped smoothing, and finishes with a strict
    /// post-smoothing safety projection (snapped deterministically when `frameDelta == nil`).
    mutating func compute(
        mantaPosition: SIMD3<Float>,
        mantaForward: SIMD3<Float>,
        mantaRight: SIMD3<Float>,
        bankAngle: Float,
        pitchAngle: Float,
        field: KelpOceanField?,
        frameDelta: Float?
    ) -> (camPos: SIMD3<Float>, lookTarget: SIMD3<Float>, forward: SIMD3<Float>, gazeHorizFwd: SIMD3<Float>) {
        let rawHoriz = SIMD3<Float>(mantaForward.x, 0, mantaForward.z)
        let horizFwd = simd_length_squared(rawHoriz) > 1e-6 ? simd_normalize(rawHoriz) : SIMD3<Float>(0, 0, -1)

        // Smoothly reduce vertical offset when approaching the wave surface so camera stays submerged
        let surfaceProx = max(0.0, min(1.0, (mantaPosition.y + 8.0) / 5.0))
        let baseBack: Float = 8.4
        let baseHeight: Float = 2.45 - surfaceProx * 1.15
        let desiredCamPos = mantaPosition
            - horizFwd * baseBack
            + mantaRight * (-bankAngle * 2.1)
            + SIMD3<Float>(0, baseHeight, 0)

        let surfaceCeilingY: Float = -0.85
        let camSphereRadius: Float = 0.85
        var targetLift: Float = 0.0
        var targetPullIn: Float = 0.0

        if let field {
            let sweep = field.sphereSweepObstacles(
                from: mantaPosition,
                to: desiredCamPos,
                sphereRadius: camSphereRadius,
                surfaceLimitY: surfaceCeilingY,
                steps: 10
            )
            if sweep.clearFraction < 0.999 {
                if let hitN = sweep.hitNormal, hitN.y > 0.55 {
                    let neededY = sweep.minFloorY + camSphereRadius + 0.25
                    targetLift = max(0.0, neededY - desiredCamPos.y)
                    let maxLift = max(0.0, surfaceCeilingY - desiredCamPos.y)
                    if targetLift > maxLift {
                        targetLift = maxLift
                        targetPullIn = min(baseBack - 5.2, 2.2)
                    }
                } else if let hitN = sweep.hitNormal, hitN.y < -0.35 {
                    let dropNeeded = min(2.2, max(0.4, baseHeight * (1.0 - sweep.clearFraction) + 0.8))
                    targetLift = -dropNeeded
                } else {
                    targetPullIn = min(baseBack - 5.2, baseBack * (1.0 - sweep.clearFraction) + 0.6)
                }
            }
        }

        if let dt = frameDelta, dt > 0, cameraSmoothingInitialized {
            let alpha = 1.0 - exp(-dt * 7.5)
            smoothedCamLift += (targetLift - smoothedCamLift) * alpha
            smoothedCamPullIn += (targetPullIn - smoothedCamPullIn) * alpha
        } else {
            smoothedCamLift = targetLift
            smoothedCamPullIn = targetPullIn
            cameraSmoothingInitialized = true
        }

        let appliedPull = max(smoothedCamPullIn, targetPullIn)
        let appliedLift: Float = targetLift < 0.0
            ? min(smoothedCamLift, targetLift)
            : (targetLift > 0.0 ? max(smoothedCamLift, targetLift) : smoothedCamLift)
        let effectiveBack = max(5.2, baseBack - appliedPull)
        var camPos = mantaPosition
            - horizFwd * effectiveBack
            + mantaRight * (-bankAngle * 2.1)
            + SIMD3<Float>(0, baseHeight + appliedLift, 0)

        if let field {
            let rearDist = simd_dot(mantaPosition - camPos, horizFwd)
            if rearDist < 5.2 {
                camPos -= horizFwd * (5.2 - rearDist)
            }
            let fallbackLateral = bankAngle >= 0.0 ? mantaRight : -mantaRight
            for _ in 0..<10 {
                let obs = field.evaluateSolidObstacleClearance(at: camPos, queryRadius: camSphereRadius)
                guard obs.signedClearance < 0.0 else { break }
                let pen = -obs.signedClearance
                var push = obs.outwardNormal * (pen + 0.14)
                let curRear = simd_dot(mantaPosition - (camPos + push), horizFwd)
                if curRear < 5.2 {
                    var tangential = obs.outwardNormal - horizFwd * simd_dot(obs.outwardNormal, horizFwd)
                    let tanMag = simd_length(tangential)
                    let stepLen = max(pen + 0.25, 0.85)
                    if tanMag > 0.18 {
                        tangential /= tanMag
                        push = tangential * stepLen
                    } else {
                        push = fallbackLateral * stepLen
                    }
                }
                camPos += push
            }
            let camWrappedXZ = KelpOceanField.wrapXZ(SIMD2<Float>(camPos.x, camPos.z))
            let minCamY = max(
                field.renderedNearSeabedHeight(atWorldXZ: camWrappedXZ),
                field.seabedHeight(atWorldXZ: camWrappedXZ)
            ) + KelpOceanField.seabedChordMargin + camSphereRadius + 0.20
            camPos.y = max(camPos.y, minCamY)
        }
        camPos.y = min(camPos.y, surfaceCeilingY)

        let leadLat = bankAngle * 4.4
        let pitchLookY = sin(pitchAngle) * 18.0
        let lookTarget = mantaPosition + horizFwd * 42.0 + mantaRight * leadLat + SIMD3<Float>(0, 0.4 + pitchLookY, 0)
        let forward = simd_normalize(lookTarget - camPos)
        return (camPos, lookTarget, forward, horizFwd)
    }
}
