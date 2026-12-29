import Foundation
import Metal
import simd
import RideWorld
import RideKelpWorld

/// GPU uniform block bound at vertex `buffer(3)` and fragment `buffer(1)` across Kelp World shaders
/// (keeps `RideUniforms` at `vBuf(1)`/`fBuf(0)` and instanced arrays at `vBuf(2)` completely collision-free).
struct KelpUniforms {
    var mantaPosAndSpan: SIMD4<Float>
    var mantaVelAndEffort: SIMD4<Float>
    var waterOptics: SIMD4<Float>
    var deepTintAndGlow: SIMD4<Float>
}

/// Per-frame prepared Kelp World camera, model transform, shadows, and uniform state passed between
/// `KelpWorldRenderer` and `MetalRideRenderer`.
struct KelpFrameContext {
    let camPos: SIMD3<Float>
    let lookTarget: SIMD3<Float>
    let forward: SIMD3<Float>
    let gazeHorizFwd: SIMD3<Float>
    let fovDeg: Float
    let mantaModelMatrix: simd_float4x4
    let kelpUniforms: KelpUniforms
    let sunDir: SIMD3<Float>
    let riderPosition: SIMD3<Float>
}

/// Dedicated Metal renderer subsystem for Kelp World (owns Kelp pipelines, workout-ID-cached seabed
/// chunk buffers, LOD hysteresis, underwater shadow specs, and obstacle-safe chase camera).
@MainActor
final class KelpWorldRenderer {
    /// Tilted ~28° off zenith: stays inside Snell's 48.6° critical cone while avoiding `up = (0,1,0)` shadow degeneracy.
    static let sunDirection: SIMD3<Float> = simd_normalize(SIMD3<Float>(0.32, 0.88, -0.35))
    /// Underwater camera far plane (opaque geometry extinguishes cleanly via Beer-Lambert before ~560 m).
    static let farZ: Float = 650.0

    /// Underwater 3-cascade directional shadow specs with explicit `forwardOffset`, `nearZ = 10 m`, and
    /// Cascade 0 `farZ = 340 m` (ensuring >= 150 m vertical down-sun reach from `-4 m` surface to `-132 m` trench floor).
    static let shadowCascadeSpecs: [ShadowCascadeSpec] = [
        ShadowCascadeSpec(
            forwardOffset: 14.0, halfExtent: 28.0,
            lightBackDist: 160.0, nearZ: 10.0, farZ: 340.0,
            splitDist: 36.0,
            depthBias: 0.55, slopeScale: 1.35, biasClamp: 0.006,
            terrainBehind: 120.0, terrainAhead: 140.0,
            treeBehind: 45.0, treeAhead: 65.0,
            includeFineCasters: true, includeMediumCasters: true, useAlphaCutoutTrees: false
        ),
        ShadowCascadeSpec(
            forwardOffset: 55.0, halfExtent: 85.0,
            lightBackDist: 180.0, nearZ: 10.0, farZ: 380.0,
            splitDist: 120.0,
            depthBias: 0.75, slopeScale: 1.60, biasClamp: 0.008,
            terrainBehind: 150.0, terrainAhead: 210.0,
            treeBehind: 60.0, treeAhead: 140.0,
            includeFineCasters: false, includeMediumCasters: true, useAlphaCutoutTrees: false
        ),
        ShadowCascadeSpec(
            forwardOffset: 150.0, halfExtent: 210.0,
            lightBackDist: 200.0, nearZ: 10.0, farZ: 460.0,
            splitDist: 300.0,
            depthBias: 1.15, slopeScale: 2.15, biasClamp: 0.012,
            terrainBehind: 180.0, terrainAhead: 360.0,
            treeBehind: 0.0, treeAhead: 0.0,
            includeFineCasters: false, includeMediumCasters: false, useAlphaCutoutTrees: false
        )
    ]

    private struct ScenePipelineSet {
        let sampleCount: Int
        let sky: MTLRenderPipelineState
        let terrain: MTLRenderPipelineState
    }

    private let device: MTLDevice
    private let pipelines4x: ScenePipelineSet
    private let pipelines2x: ScenePipelineSet
    private let shadowPipeline: MTLRenderPipelineState

    // Cached by `course.workout.id` (never rebuilt on FTP/weight edits)
    private var uploadedWorkoutID: UUID?
    private(set) var terrainUploadCount: Int = 0
    private(set) var field: KelpOceanField?
    private var nearVertexBuffer: MTLBuffer?
    private var nearIndexBuffer: MTLBuffer?
    private var nearChunks: [KelpMeshChunk] = []
    private var farVertexBuffer: MTLBuffer?
    private var farIndexBuffer: MTLBuffer?
    private var farChunks: [KelpMeshChunk] = []
    private var farLODActiveIndices: Set<Int> = []

    // Smoothed camera clearance offset (snapped deterministically on `frameDelta == nil` or world entry)
    private var smoothedCamPullIn: Float = 0.0
    private var smoothedCamLift: Float = 0.0
    private var cameraSmoothingInitialized: Bool = false

    init?(
        device: MTLDevice,
        library: MTLLibrary,
        vertexDescriptor: MTLVertexDescriptor,
        hdrPixelFormat: MTLPixelFormat,
        waterMaskFormat: MTLPixelFormat,
        depthFormat: MTLPixelFormat,
        sampleCount4x: Int
    ) {
        self.device = device
        guard let skyVert = library.makeFunction(name: "kelpSkyVertex"),
              let skyFrag = library.makeFunction(name: "kelpSkyFragment"),
              let terrainVert = library.makeFunction(name: "kelpTerrainVertex"),
              let terrainFrag = library.makeFunction(name: "kelpTerrainFragment"),
              let shadowVert = library.makeFunction(name: "kelpShadowVertex") else {
            return nil
        }

        func makeSceneSet(samples: Int) throws -> ScenePipelineSet {
            let skyDesc = MTLRenderPipelineDescriptor()
            skyDesc.vertexFunction = skyVert
            skyDesc.fragmentFunction = skyFrag
            skyDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            skyDesc.colorAttachments[1].pixelFormat = waterMaskFormat
            skyDesc.depthAttachmentPixelFormat = depthFormat
            skyDesc.rasterSampleCount = samples
            let sky = try device.makeRenderPipelineState(descriptor: skyDesc)

            let terrainDesc = MTLRenderPipelineDescriptor()
            terrainDesc.vertexFunction = terrainVert
            terrainDesc.fragmentFunction = terrainFrag
            terrainDesc.vertexDescriptor = vertexDescriptor
            terrainDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            terrainDesc.colorAttachments[1].pixelFormat = waterMaskFormat
            terrainDesc.depthAttachmentPixelFormat = depthFormat
            terrainDesc.rasterSampleCount = samples
            let terrain = try device.makeRenderPipelineState(descriptor: terrainDesc)

            return ScenePipelineSet(sampleCount: samples, sky: sky, terrain: terrain)
        }

        do {
            let p4 = try makeSceneSet(samples: sampleCount4x)
            self.pipelines4x = p4
            self.pipelines2x = device.supportsTextureSampleCount(2)
                ? try makeSceneSet(samples: 2)
                : p4

            let shDesc = MTLRenderPipelineDescriptor()
            shDesc.vertexFunction = shadowVert
            shDesc.fragmentFunction = nil
            shDesc.vertexDescriptor = vertexDescriptor
            shDesc.depthAttachmentPixelFormat = depthFormat
            shDesc.rasterSampleCount = 1
            self.shadowPipeline = try device.makeRenderPipelineState(descriptor: shDesc)
        } catch {
            return nil
        }
    }

    private func activePipelines(for sampleCount: Int) -> ScenePipelineSet {
        sampleCount == pipelines2x.sampleCount ? pipelines2x : pipelines4x
    }

    func resetTransientState() {
        farLODActiveIndices.removeAll(keepingCapacity: true)
        smoothedCamPullIn = 0.0
        smoothedCamLift = 0.0
        cameraSmoothingInitialized = false
    }

    // MARK: - 1. Lazy Workout-ID-Keyed Upload

    func ensureUploaded(course: Course) {
        let key = course.workout.id
        if uploadedWorkoutID == key, field != nil {
            return
        }
        let built = KelpTerrainMeshBuilder.build(for: course)
        field = built.field
        nearChunks = built.nearChunks
        farChunks = built.farChunks
        farLODActiveIndices.removeAll(keepingCapacity: true)

        nearVertexBuffer = built.nearVertices.isEmpty ? nil : device.makeBuffer(
            bytes: built.nearVertices,
            length: built.nearVertices.count * MemoryLayout<RideVertex>.stride,
            options: .storageModeShared
        )
        nearIndexBuffer = built.nearIndices.isEmpty ? nil : device.makeBuffer(
            bytes: built.nearIndices,
            length: built.nearIndices.count * MemoryLayout<UInt32>.stride,
            options: .storageModeShared
        )
        farVertexBuffer = built.farVertices.isEmpty ? nil : device.makeBuffer(
            bytes: built.farVertices,
            length: built.farVertices.count * MemoryLayout<RideVertex>.stride,
            options: .storageModeShared
        )
        farIndexBuffer = built.farIndices.isEmpty ? nil : device.makeBuffer(
            bytes: built.farIndices,
            length: built.farIndices.count * MemoryLayout<UInt32>.stride,
            options: .storageModeShared
        )
        uploadedWorkoutID = key
        terrainUploadCount += 1
    }

    // MARK: - 2. Frame Preparation, Obstacle-Safe Chase Camera & Dynamic FOV

    static func kelpFOVDegrees(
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

    /// Obstacle-safe underwater chase camera: enforces toroidal seabed clearance, wave-crest ceiling (`<= -0.85 m`),
    /// minimum whip-tail standoff (`>= 5.2 m`), and deterministic offline snap when `frameDelta == nil`.
    func computeKelpChaseCamera(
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
        var targetLift: Float = 0.0
        var targetPullIn: Float = 0.0

        // Toroidal segment sweep from manta to desired camera checking seabed clearance (sphere radius 0.85 m)
        if let field {
            let sweepSteps = 6
            for i in 1...sweepSteps {
                let frac = Float(i) / Float(sweepSteps)
                let probe = mantaPosition + (desiredCamPos - mantaPosition) * frac
                let wrappedXZ = KelpOceanField.wrapXZ(SIMD2<Float>(probe.x, probe.z))
                let floorY = max(
                    field.renderedNearSeabedHeight(atWorldXZ: wrappedXZ),
                    field.seabedHeight(atWorldXZ: wrappedXZ)
                ) + KelpOceanField.seabedChordMargin + 1.05
                if probe.y < floorY {
                    targetLift = max(targetLift, floorY - probe.y)
                }
            }
        }
        // Ensure lifting out of seabed never breaches the wave-crest surface ceiling; pull in (down to 5.2 m standoff) if squeezed
        let maxAllowableLift = max(0.0, surfaceCeilingY - desiredCamPos.y)
        if targetLift > maxAllowableLift {
            targetLift = maxAllowableLift
            targetPullIn = min(baseBack - 5.2, 2.2)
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

        // Strict final post-smoothing safety projection so camera never penetrates seabed or breaches surface during convergence
        let appliedPull = max(smoothedCamPullIn, targetPullIn)
        let appliedLift = max(smoothedCamLift, targetLift)
        let effectiveBack = max(5.2, baseBack - appliedPull)
        var camPos = mantaPosition
            - horizFwd * effectiveBack
            + mantaRight * (-bankAngle * 2.1)
            + SIMD3<Float>(0, baseHeight + appliedLift, 0)

        if let field {
            let camWrappedXZ = KelpOceanField.wrapXZ(SIMD2<Float>(camPos.x, camPos.z))
            let minCamY = max(
                field.renderedNearSeabedHeight(atWorldXZ: camWrappedXZ),
                field.seabedHeight(atWorldXZ: camWrappedXZ)
            ) + KelpOceanField.seabedChordMargin + 1.05
            camPos.y = max(camPos.y, minCamY)
        }
        camPos.y = min(camPos.y, surfaceCeilingY)

        let leadLat = bankAngle * 4.4
        let pitchLookY = sin(pitchAngle) * 18.0
        let lookTarget = mantaPosition + horizFwd * 42.0 + mantaRight * leadLat + SIMD3<Float>(0, 0.4 + pitchLookY, 0)
        let forward = simd_normalize(lookTarget - camPos)
        return (camPos, lookTarget, forward, horizFwd)
    }

    func prepareFrame(
        course: Course,
        snapshot: RideRenderSnapshot,
        frameDelta: Float?
    ) -> KelpFrameContext {
        ensureUploaded(course: course)
        let swim = snapshot.kelpSwim
        let mantaPos: SIMD3<Float> = swim.isInitialized
            ? swim.worldPosition
            : SIMD3<Float>(0, KelpOceanField.defaultSpawnY, 0)
        let heading: Float = swim.isInitialized ? swim.headingRadians : 0.0
        let bank: Float = swim.isInitialized ? swim.bankAngle : 0.0
        let pitch: Float = swim.isInitialized ? swim.pitchAngle : 0.0
        let currMult: Float = swim.isInitialized ? swim.currentSpeedMultiplier : 1.0

        let horizFwd = KelpSwimController.forwardVector(forHeading: heading)
        let horizRight = KelpSwimController.rightVector(forHeading: heading)
        let cam = computeKelpChaseCamera(
            mantaPosition: mantaPos,
            mantaForward: horizFwd,
            mantaRight: horizRight,
            bankAngle: bank,
            pitchAngle: pitch,
            field: field,
            frameDelta: frameDelta
        )

        let cue = snapshot.kelpWorkoutCue
        let fovDeg = Self.kelpFOVDegrees(speedMS: snapshot.speedMS, currentMultiplier: currMult, cue: cue)

        // Build manta rigid world transform (local -Z = forward, +X = right, +Y = up) for TAA reprojection & Phase 2 avatar
        let worldUp = SIMD3<Float>(0, 1, 0)
        let fwd3 = simd_normalize(horizFwd * cos(pitch) + worldUp * sin(pitch))
        let baseRight = simd_normalize(simd_cross(fwd3, worldUp))
        let baseUp = simd_cross(baseRight, fwd3)
        let cB = cos(bank), sB = sin(bank)
        let rAxis = baseRight * cB - baseUp * sB
        let uAxis = baseRight * sB + baseUp * cB
        let mantaModelMatrix = simd_float4x4(columns: (
            SIMD4<Float>(rAxis, 0),
            SIMD4<Float>(uAxis, 0),
            SIMD4<Float>(-fwd3, 0),
            SIMD4<Float>(mantaPos, 1)
        ))

        let effort: Float = cue.isInitialized ? max(0.0, min(1.0, cue.workoutEffort)) : 0.0
        let swell: Float = cue.isInitialized ? max(0.0, min(1.0, cue.transitionSwell)) : 0.0
        let prominence: Float = snapshot.skyCurrentsProminence.isFinite
            ? Float(max(0.5, min(2.5, snapshot.skyCurrentsProminence)))
            : 1.0
        let vel3 = fwd3 * Float(max(0.0, snapshot.speedMS))
        let kelpUniforms = KelpUniforms(
            mantaPosAndSpan: SIMD4<Float>(mantaPos, KelpSwimController.mantaHalfWingspanMeters * 2.0),
            mantaVelAndEffort: SIMD4<Float>(vel3, effort),
            waterOptics: SIMD4<Float>(KelpOceanField.seaSurfaceY, 1.0, 1.0, prominence),
            deepTintAndGlow: SIMD4<Float>(0.004, 0.024, 0.068, swell)
        )

        return KelpFrameContext(
            camPos: cam.camPos,
            lookTarget: cam.lookTarget,
            forward: cam.forward,
            gazeHorizFwd: cam.gazeHorizFwd,
            fovDeg: fovDeg,
            mantaModelMatrix: mantaModelMatrix,
            kelpUniforms: kelpUniforms,
            sunDir: Self.sunDirection,
            riderPosition: mantaPos
        )
    }

    // MARK: - 3. Shadow Cascade Encoding (Standard-Z, Depth-Only)

    func encodeShadowCascade(
        encoder: MTLRenderCommandEncoder,
        cascadeIndex: Int,
        spec: ShadowCascadeSpec,
        cascadeUniforms: RideUniforms,
        frame: KelpFrameContext
    ) {
        // Use Near-LOD seabed casters across all 3 cascades (Cascade 2 covers 120..300 m where Near-LOD receivers extend to 285 m!)
        guard let vBuf = nearVertexBuffer,
              let iBuf = nearIndexBuffer else { return }
        let chunks = nearChunks
        let focus = frame.riderPosition + frame.gazeHorizFwd * spec.forwardOffset
        let maxDist = spec.halfExtent + 160.0

        encoder.setRenderPipelineState(shadowPipeline)
        encoder.setVertexBuffer(vBuf, offset: 0, index: 0)
        var ku = frame.kelpUniforms
        encoder.setVertexBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 3)

        var u = cascadeUniforms
        for chunk in chunks {
            let shift = KelpOceanField.toroidalShiftXZ(for: chunk.center, near: focus)
            let shiftedCenter = SIMD3<Float>(chunk.center.x + shift.x, chunk.center.y, chunk.center.z + shift.y)
            let dx = shiftedCenter.x - focus.x
            let dz = shiftedCenter.z - focus.z
            let maxR = maxDist + chunk.boundingRadius
            if dx * dx + dz * dz > maxR * maxR { continue }

            u.modelMatrix = matrix_identity_float4x4
            u.modelMatrix.columns.3 = SIMD4<Float>(shift.x, 0.0, shift.y, 1.0)
            encoder.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: chunk.indexCount,
                indexType: .uint32,
                indexBuffer: iBuf,
                indexBufferOffset: chunk.indexStart * MemoryLayout<UInt32>.stride
            )
        }
    }

    // MARK: - 4. Main HDR Scene Pass Encoding (Reversed-Z, 4×/2× MSAA Dual-Target)

    func encodeMainScenePass(
        encoder: MTLRenderCommandEncoder,
        sampleCount: Int,
        worldDepthState: MTLDepthStencilState,
        skyDepthState: MTLDepthStencilState,
        uniforms: RideUniforms,
        frame: KelpFrameContext,
        shadowTex: MTLTexture
    ) {
        let pipes = activePipelines(for: sampleCount)
        var ku = frame.kelpUniforms

        // 4a. Seabed Terrain Chunks with Near/Far LOD Hysteresis (260 m enter / 285 m exit)
        encoder.setRenderPipelineState(pipes.terrain)
        encoder.setDepthStencilState(worldDepthState)
        encoder.setCullMode(.none)
        encoder.setFragmentTexture(shadowTex, index: 0)
        var fragU = uniforms
        encoder.setFragmentBytes(&fragU, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 1)
        encoder.setVertexBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 3)

        let frustumPlanes = Self.extractFrustumPlanes(viewProjection: uniforms.viewProjection)
        let maxVisDist: Float = 590.0

        // Bind Near and Far chunk passes separately to minimize vertex/index buffer rebinds
        var nearToDraw: [(chunk: KelpMeshChunk, shift: SIMD2<Float>)] = []
        var farToDraw: [(chunk: KelpMeshChunk, shift: SIMD2<Float>)] = []
        nearToDraw.reserveCapacity(24)
        farToDraw.reserveCapacity(32)

        for idx in 0..<nearChunks.count {
            let chunk = nearChunks[idx]
            let farChunk = farChunks[idx]
            let shift = KelpOceanField.toroidalShiftXZ(for: chunk.center, near: frame.camPos)
            let shiftedCenter = SIMD3<Float>(chunk.center.x + shift.x, chunk.center.y, chunk.center.z + shift.y)
            let boundRadius = max(chunk.boundingRadius, farChunk.boundingRadius)
            let centerDist = simd_length(shiftedCenter - frame.camPos)
            let surfaceDist = max(0.0, centerDist - boundRadius)
            if surfaceDist > maxVisDist {
                farLODActiveIndices.insert(idx)
                continue
            }
            if !Self.sphereInsideFrustum(center: shiftedCenter, radius: boundRadius, planes: frustumPlanes) {
                continue
            }

            let wasFar = farLODActiveIndices.contains(idx)
            let useFar: Bool
            if wasFar {
                useFar = surfaceDist >= KelpOceanField.nearLODEnterDist
            } else {
                useFar = surfaceDist > KelpOceanField.nearLODExitDist
            }
            if useFar {
                farLODActiveIndices.insert(idx)
                farToDraw.append((farChunk, shift))
            } else {
                farLODActiveIndices.remove(idx)
                nearToDraw.append((chunk, shift))
            }
        }

        var drawUniforms = uniforms
        if !nearToDraw.isEmpty, let vBuf = nearVertexBuffer, let iBuf = nearIndexBuffer {
            encoder.setVertexBuffer(vBuf, offset: 0, index: 0)
            for item in nearToDraw {
                drawUniforms.modelMatrix = matrix_identity_float4x4
                drawUniforms.modelMatrix.columns.3 = SIMD4<Float>(item.shift.x, 0.0, item.shift.y, 1.0)
                encoder.setVertexBytes(&drawUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                encoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: item.chunk.indexCount,
                    indexType: .uint32,
                    indexBuffer: iBuf,
                    indexBufferOffset: item.chunk.indexStart * MemoryLayout<UInt32>.stride
                )
            }
        }
        if !farToDraw.isEmpty, let vBuf = farVertexBuffer, let iBuf = farIndexBuffer {
            encoder.setVertexBuffer(vBuf, offset: 0, index: 0)
            for item in farToDraw {
                drawUniforms.modelMatrix = matrix_identity_float4x4
                drawUniforms.modelMatrix.columns.3 = SIMD4<Float>(item.shift.x, 0.0, item.shift.y, 1.0)
                encoder.setVertexBytes(&drawUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                encoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: item.chunk.indexCount,
                    indexType: .uint32,
                    indexBuffer: iBuf,
                    indexBufferOffset: item.chunk.indexStart * MemoryLayout<UInt32>.stride
                )
            }
        }

        // 4b. Fullscreen Underwater Sky & Overhead Snell's Window (drawn LAST at z = 0.0 with .equal early-Z!)
        encoder.setRenderPipelineState(pipes.sky)
        encoder.setDepthStencilState(skyDepthState)
        encoder.setCullMode(.none)
        var skyU = uniforms
        encoder.setVertexBytes(&skyU, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&skyU, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    // MARK: - Frustum Helpers (Reversed-Z Metal Clip Space: z in [0, w])

    private static func extractFrustumPlanes(viewProjection m: simd_float4x4) -> [SIMD4<Float>] {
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

    private static func sphereInsideFrustum(center: SIMD3<Float>, radius: Float, planes: [SIMD4<Float>]) -> Bool {
        for p in planes {
            let d = p.x * center.x + p.y * center.y + p.z * center.z + p.w
            if d < -radius { return false }
        }
        return true
    }
}
