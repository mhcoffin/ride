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

/// Per-frame prepared Kelp World camera, manta model transform, shadow specs, and uniform state passed between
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
    let mantaVertexBuffer: MTLBuffer?
    let mantaVertexCount: Int
    let dynamicEffectsBuffer: MTLBuffer?
    let dynamicEffectsVertexCount: Int
    let faunaFrameData: KelpWorldFaunaPass.FrameData
}

/// Dedicated Metal renderer subsystem for Kelp World (owns Kelp pipelines, workout-ID-cached seabed/structure/effect
/// GPU buffers, LOD hysteresis, manta ray triple-buffered ring, underwater shadow specs, and obstacle-swept chase camera).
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
        let flora: MTLRenderPipelineState
        let manta: MTLRenderPipelineState
    }

    private let device: MTLDevice
    private let pipelines4x: ScenePipelineSet
    private let pipelines2x: ScenePipelineSet
    private let shadowPipeline: MTLRenderPipelineState
    private let floraShadowPipeline: MTLRenderPipelineState
    private let effectsPipeline: MTLRenderPipelineState
    private let postEffects: KelpWorldPostEffects
    private let faunaPass: KelpWorldFaunaPass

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
    private var structureVertexBuffer: MTLBuffer?
    private var structureChunks: [KelpFeatureChunk] = []
    private var staticEffectsVertexBuffer: MTLBuffer?
    private var staticEffectsChunks: [KelpFeatureChunk] = []
    private var floraVertexBuffer: MTLBuffer?
    private var floraInstanceBuffer: MTLBuffer?
    private var floraArchetypeRanges: [KelpFloraArchetype: (vertexStart: Int, vertexCount: Int)] = [:]
    private var floraChunkSlices: [[KelpChunkFloraSlice]] = []
    private var farLODActiveIndices: Set<Int> = []

    // Giant Manta Ray animator & triple-buffered per-frame vertex rings (zero per-frame heap allocations after warm-up)
    private let mantaAnimator = MantaRayAnimator()
    private var mantaScratchVerts: [RideVertex] = []
    private var mantaRingBuffers: [MTLBuffer] = []
    private var mantaRingCapacity: Int = 0
    private var mantaRingIndex: Int = 0

    private var dynamicFxScratchVerts: [RideVertex] = []
    private var dynamicFxRingBuffers: [MTLBuffer] = []
    private var dynamicFxRingCapacity: Int = 0
    private var dynamicFxRingIndex: Int = 0

    // Smoothed camera clearance offset (snapped deterministically on `frameDelta == nil` or world entry)
    private var chaseCamera = KelpChaseCameraState()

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
              let floraVert = library.makeFunction(name: "kelpFloraVertex"),
              let floraFrag = library.makeFunction(name: "kelpFloraFragment"),
              let floraShadowVert = library.makeFunction(name: "kelpFloraShadowVertex"),
              let mantaFrag = library.makeFunction(name: "kelpMantaFragment"),
              let shadowVert = library.makeFunction(name: "kelpShadowVertex"),
              let fxVert = library.makeFunction(name: "kelpEffectsVertex"),
              let fxFrag = library.makeFunction(name: "kelpEffectsFragment"),
              let postFx = KelpWorldPostEffects(device: device, library: library),
              let faunaP = KelpWorldFaunaPass(
                  device: device,
                  library: library,
                  vertexDescriptor: vertexDescriptor,
                  hdrPixelFormat: hdrPixelFormat,
                  waterMaskFormat: waterMaskFormat,
                  depthFormat: depthFormat,
                  sampleCount4x: sampleCount4x
              ) else {
            return nil
        }
        self.postEffects = postFx
        self.faunaPass = faunaP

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

            let floraDesc = MTLRenderPipelineDescriptor()
            floraDesc.vertexFunction = floraVert
            floraDesc.fragmentFunction = floraFrag
            floraDesc.vertexDescriptor = vertexDescriptor
            floraDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            floraDesc.colorAttachments[1].pixelFormat = waterMaskFormat
            floraDesc.depthAttachmentPixelFormat = depthFormat
            floraDesc.rasterSampleCount = samples
            let flora = try device.makeRenderPipelineState(descriptor: floraDesc)

            let mantaDesc = MTLRenderPipelineDescriptor()
            mantaDesc.vertexFunction = terrainVert
            mantaDesc.fragmentFunction = mantaFrag
            mantaDesc.vertexDescriptor = vertexDescriptor
            mantaDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            mantaDesc.colorAttachments[1].pixelFormat = waterMaskFormat
            mantaDesc.depthAttachmentPixelFormat = depthFormat
            mantaDesc.rasterSampleCount = samples
            let manta = try device.makeRenderPipelineState(descriptor: mantaDesc)

            return ScenePipelineSet(sampleCount: samples, sky: sky, terrain: terrain, flora: flora, manta: manta)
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

            let floraShDesc = MTLRenderPipelineDescriptor()
            floraShDesc.vertexFunction = floraShadowVert
            floraShDesc.fragmentFunction = nil
            floraShDesc.vertexDescriptor = vertexDescriptor
            floraShDesc.depthAttachmentPixelFormat = depthFormat
            floraShDesc.rasterSampleCount = 1
            self.floraShadowPipeline = try device.makeRenderPipelineState(descriptor: floraShDesc)

            // Single-sample post-resolve translucent effects pipeline: blends RGB while preserving destination `.a` TAA mask!
            let fxDesc = MTLRenderPipelineDescriptor()
            fxDesc.vertexFunction = fxVert
            fxDesc.fragmentFunction = fxFrag
            fxDesc.vertexDescriptor = vertexDescriptor
            fxDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            fxDesc.colorAttachments[0].isBlendingEnabled = true
            fxDesc.colorAttachments[0].rgbBlendOperation = .add
            fxDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            fxDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            fxDesc.colorAttachments[0].alphaBlendOperation = .add
            fxDesc.colorAttachments[0].sourceAlphaBlendFactor = .zero
            fxDesc.colorAttachments[0].destinationAlphaBlendFactor = .one
            fxDesc.depthAttachmentPixelFormat = depthFormat
            fxDesc.rasterSampleCount = 1
            self.effectsPipeline = try device.makeRenderPipelineState(descriptor: fxDesc)
        } catch {
            return nil
        }
    }

    private func activePipelines(for sampleCount: Int) -> ScenePipelineSet {
        sampleCount == pipelines2x.sampleCount ? pipelines2x : pipelines4x
    }

    func resetTransientState() {
        farLODActiveIndices.removeAll(keepingCapacity: true)
        mantaAnimator.reset()
        chaseCamera.reset()
    }

    private func ensureRingBuffer(
        buffers: inout [MTLBuffer],
        capacity: inout Int,
        index: inout Int,
        vertexCount: Int
    ) -> MTLBuffer? {
        guard vertexCount > 0 else { return nil }
        if vertexCount > capacity || buffers.count < 3 {
            let nextCap = max(vertexCount + 256, max(4096, capacity * 2))
            let byteLen = nextCap * MemoryLayout<RideVertex>.stride
            var created: [MTLBuffer] = []
            created.reserveCapacity(3)
            for _ in 0..<3 {
                guard let buf = device.makeBuffer(length: byteLen, options: .storageModeShared) else { return nil }
                created.append(buf)
            }
            buffers = created
            capacity = nextCap
            index = 0
        }
        let buf = buffers[index]
        index = (index + 1) % buffers.count
        return buf
    }

    // MARK: - 1. Lazy Workout-ID-Keyed Upload

    func ensureUploaded(course: Course) {
        let key = course.workout.id
        if uploadedWorkoutID == key, field != nil {
            return
        }
        let built = KelpTerrainMeshBuilder.build(for: course)
        let structs = KelpStructuresMeshBuilder.build(for: built.field)
        let flora = KelpFloraMeshBuilder.build(for: built.field)
        field = built.field
        nearChunks = built.nearChunks
        farChunks = built.farChunks
        structureChunks = structs.structureChunks
        staticEffectsChunks = structs.effectChunks
        floraArchetypeRanges = flora.archetypeRanges
        floraChunkSlices = flora.chunkSlices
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
        structureVertexBuffer = structs.structureVertices.isEmpty ? nil : device.makeBuffer(
            bytes: structs.structureVertices,
            length: structs.structureVertices.count * MemoryLayout<RideVertex>.stride,
            options: .storageModeShared
        )
        staticEffectsVertexBuffer = structs.effectVertices.isEmpty ? nil : device.makeBuffer(
            bytes: structs.effectVertices,
            length: structs.effectVertices.count * MemoryLayout<RideVertex>.stride,
            options: .storageModeShared
        )
        floraVertexBuffer = flora.vertices.isEmpty ? nil : device.makeBuffer(
            bytes: flora.vertices,
            length: flora.vertices.count * MemoryLayout<RideVertex>.stride,
            options: .storageModeShared
        )
        floraInstanceBuffer = flora.instances.isEmpty ? nil : device.makeBuffer(
            bytes: flora.instances,
            length: flora.instances.count * MemoryLayout<KelpFloraInstance>.stride,
            options: .storageModeShared
        )
        faunaPass.ensurePopulation(workoutID: key, field: built.field)
        uploadedWorkoutID = key
        terrainUploadCount += 1
    }

    // MARK: - 2. Frame Preparation, Obstacle-Swept Chase Camera, Manta Ray & Dynamic Effects

    static func kelpFOVDegrees(
        speedMS: Double,
        currentMultiplier: Float,
        cue: SkyWorkoutCueState
    ) -> Float {
        KelpChaseCameraState.fovDegrees(speedMS: speedMS, currentMultiplier: currentMultiplier, cue: cue)
    }

    func computeKelpChaseCamera(
        mantaPosition: SIMD3<Float>,
        mantaForward: SIMD3<Float>,
        mantaRight: SIMD3<Float>,
        bankAngle: Float,
        pitchAngle: Float,
        field: KelpOceanField?,
        frameDelta: Float?
    ) -> (camPos: SIMD3<Float>, lookTarget: SIMD3<Float>, forward: SIMD3<Float>, gazeHorizFwd: SIMD3<Float>) {
        chaseCamera.compute(
            mantaPosition: mantaPosition,
            mantaForward: mantaForward,
            mantaRight: mantaRight,
            bankAngle: bankAngle,
            pitchAngle: pitchAngle,
            field: field,
            frameDelta: frameDelta
        )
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
        let currInt: Float = swim.isInitialized ? swim.currentIntensity : 0.0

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
        let effort: Float = cue.isInitialized ? max(0.0, min(1.0, cue.workoutEffort)) : 0.0
        let swell: Float = cue.isInitialized ? max(0.0, min(1.0, cue.transitionSwell)) : 0.0

        // Build manta rigid world transform (local -Z = forward, +X = right, +Y = up)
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

        // Step or deterministically snap giant manta ray pose & rebuild triple-buffered manta mesh
        let mantaPose: MantaRayPoseState
        if let dt = frameDelta {
            mantaPose = mantaAnimator.step(
                dt: dt,
                cadenceRPM: snapshot.cadenceRPM,
                powerWatts: snapshot.actualWatts,
                ftpWatts: snapshot.ftp,
                standingThresholdRPM: snapshot.standingCadenceThresholdRPM,
                bankAngle: bank,
                pitchAngle: pitch,
                workoutEffort: effort,
                currentIntensity: currInt,
                isPaused: snapshot.isPaused
            )
        } else {
            mantaPose = MantaRayAnimator.snapPose(
                visualTime: Float(snapshot.visualTime),
                cadenceRPM: snapshot.cadenceRPM,
                powerWatts: snapshot.actualWatts,
                ftpWatts: snapshot.ftp,
                standingThresholdRPM: snapshot.standingCadenceThresholdRPM,
                bankAngle: bank,
                pitchAngle: pitch,
                workoutEffort: effort,
                currentIntensity: currInt,
                isPaused: snapshot.isPaused
            )
        }
        MantaRayMeshBuilder.build(pose: mantaPose, into: &mantaScratchVerts)
        var mantaBufForFrame: MTLBuffer? = nil
        if !mantaScratchVerts.isEmpty,
           let mBuf = ensureRingBuffer(
               buffers: &mantaRingBuffers,
               capacity: &mantaRingCapacity,
               index: &mantaRingIndex,
               vertexCount: mantaScratchVerts.count
           ) {
            mantaScratchVerts.withUnsafeBytes { raw in
                if let src = raw.baseAddress {
                    memcpy(mBuf.contents(), src, raw.count)
                }
            }
            mantaBufForFrame = mBuf
        }

        // Build per-frame dynamic translucent effects (wingtip bubble trails + 25 s ahead-of-nose workout forecast current)
        dynamicFxScratchVerts.removeAll(keepingCapacity: true)
        let swimSpeed = KelpSwimController.kelpSwimSpeedMS(
            roadSpeedMS: Float(max(0.0, snapshot.speedMS)),
            workoutEffort: effort,
            transitionSwell: swell
        )
        if !snapshot.isPaused {
            MantaRayMeshBuilder.appendWingtipBubbleTrails(
                pose: mantaPose,
                mantaModelMatrix: mantaModelMatrix,
                speedMS: swimSpeed * currMult,
                currentIntensity: currInt,
                visualTime: Float(snapshot.visualTime),
                into: &dynamicFxScratchVerts
            )
        }
        if cue.isInitialized && !snapshot.isPaused {
            let sampleCount = 21
            var forecastSamples: [KelpForecastRibbonSample] = []
            forecastSamples.reserveCapacity(sampleCount)
            for i in 0..<sampleCount {
                let sec = Float(i) / Float(sampleCount - 1) * SkyWorkoutCueState.lookaheadHorizonSeconds
                let pFrac = cue.powerFraction(atLookaheadSeconds: sec)
                let col = SkyWorkoutCueState.windStreamColor(forPowerFraction: pFrac)
                let eff = SkyWorkoutCueState.normalizedEffort(forPowerFraction: pFrac)
                var wfSigned: Float = 0.0
                for tr in cue.upcomingTransitions {
                    let distSec = abs(sec - tr.seconds)
                    if distSec < 1.8 {
                        let w = 1.0 - (distSec / 1.8)
                        let s: Float = tr.delta >= 0.0 ? 1.0 : -1.0
                        if w > abs(wfSigned) { wfSigned = s * w }
                    }
                }
                forecastSamples.append(KelpForecastRibbonSample(colorSRGB: col, effort: eff, wavefrontSigned: wfSigned))
            }
            let ribbonProm = max(0.0, min(1.2, (0.34 + 0.66 * cue.transitionProminence) * (1.0 - cue.extendedBlend * 0.72)))
            let effectiveSwim = swim.isInitialized ? swim : KelpSwimRenderState(
                isInitialized: true, worldPosition: mantaPos, headingRadians: heading, bankTrimNotch: 0,
                swimDistanceMeters: 0, depthMeters: max(0, -mantaPos.y), worldY: mantaPos.y,
                verticalSpeedMS: 0, currentSpeedMultiplier: currMult, currentIntensity: currInt,
                activeVerticalCurrent: 0, bankAngle: bank, pitchAngle: pitch,
                shearIntensity: 0, shearDirection: 0, seabedClearanceMeters: 16
            )
            KelpStructuresMeshBuilder.appendWorkoutForecastCurrent(
                swim: effectiveSwim,
                field: field,
                baseSpeedMS: swimSpeed,
                prominence: ribbonProm,
                samples: forecastSamples,
                into: &dynamicFxScratchVerts
            )
        }

        // Always include calm camera-local suspended marine snow / sunlit plankton motes
        KelpWorldPostEffects.appendMarineSnow(
            camPos: cam.camPos,
            camForward: cam.forward,
            visualTime: Float(snapshot.visualTime),
            quality: snapshot.renderPerformance.quality,
            into: &dynamicFxScratchVerts
        )

        var dynFxBufForFrame: MTLBuffer? = nil
        if !dynamicFxScratchVerts.isEmpty,
           let dBuf = ensureRingBuffer(
               buffers: &dynamicFxRingBuffers,
               capacity: &dynamicFxRingCapacity,
               index: &dynamicFxRingIndex,
               vertexCount: dynamicFxScratchVerts.count
           ) {
            dynamicFxScratchVerts.withUnsafeBytes { raw in
                if let src = raw.baseAddress {
                    memcpy(dBuf.contents(), src, raw.count)
                }
            }
            dynFxBufForFrame = dBuf
        }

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

        let faunaData: KelpWorldFaunaPass.FrameData
        if let field {
            faunaData = faunaPass.prepareFrame(
                field: field,
                densities: snapshot.kelpFaunaDensities,
                visualTime: Float(snapshot.visualTime),
                camPos: cam.camPos,
                mantaPos: mantaPos
            )
        } else {
            faunaData = KelpWorldFaunaPass.FrameData(instanceBuffer: nil, slices: [])
        }

        return KelpFrameContext(
            camPos: cam.camPos,
            lookTarget: cam.lookTarget,
            forward: cam.forward,
            gazeHorizFwd: cam.gazeHorizFwd,
            fovDeg: fovDeg,
            mantaModelMatrix: mantaModelMatrix,
            kelpUniforms: kelpUniforms,
            sunDir: Self.sunDirection,
            riderPosition: mantaPos,
            mantaVertexBuffer: mantaBufForFrame,
            mantaVertexCount: mantaScratchVerts.count,
            dynamicEffectsBuffer: dynFxBufForFrame,
            dynamicEffectsVertexCount: dynamicFxScratchVerts.count,
            faunaFrameData: faunaData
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
        let focus = frame.riderPosition + frame.gazeHorizFwd * spec.forwardOffset
        let maxDist = spec.halfExtent + 160.0

        encoder.setRenderPipelineState(shadowPipeline)
        var ku = frame.kelpUniforms
        encoder.setVertexBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 3)

        var u = cascadeUniforms

        // 3a. Near-LOD seabed casters across all 3 cascades (eliminates Far-over-Near self-shadowing across 120..260 m)
        if let vBuf = nearVertexBuffer, let iBuf = nearIndexBuffer {
            encoder.setVertexBuffer(vBuf, offset: 0, index: 0)
            for chunk in nearChunks {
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

        // 3b. Freestanding coral arches & volcanic chimneys cast crisp underwater shadows across all cascades
        if let sBuf = structureVertexBuffer, !structureChunks.isEmpty {
            encoder.setVertexBuffer(sBuf, offset: 0, index: 0)
            for chunk in structureChunks {
                let shift = KelpOceanField.toroidalShiftXZ(for: chunk.center, near: focus)
                let shiftedCenter = SIMD3<Float>(chunk.center.x + shift.x, chunk.center.y, chunk.center.z + shift.y)
                let dx = shiftedCenter.x - focus.x
                let dz = shiftedCenter.z - focus.z
                let maxR = maxDist + chunk.boundingRadius
                if dx * dx + dz * dz > maxR * maxR { continue }

                u.modelMatrix = matrix_identity_float4x4
                u.modelMatrix.columns.3 = SIMD4<Float>(shift.x, 0.0, shift.y, 1.0)
                encoder.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: chunk.vertexStart, vertexCount: chunk.vertexCount)
            }
        }

        // 3c. Giant manta ray casts crisp animated shadow onto sunlit reefs & sandy seabed in Cascades 0 & 1!
        if cascadeIndex <= 1, let mBuf = frame.mantaVertexBuffer, frame.mantaVertexCount > 0 {
            u.modelMatrix = frame.mantaModelMatrix
            encoder.setVertexBuffer(mBuf, offset: 0, index: 0)
            encoder.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: frame.mantaVertexCount)
        }

        // 3d. Instanced giant kelp & reef coral depth-only shadows in Cascades 0 & 1 ONLY (excluded from Cascade 2!)
        if cascadeIndex <= 1,
           let fvBuf = floraVertexBuffer,
           let fiBuf = floraInstanceBuffer,
           !floraChunkSlices.isEmpty {
            encoder.setRenderPipelineState(floraShadowPipeline)
            encoder.setVertexBuffer(fvBuf, offset: 0, index: 0)
            encoder.setVertexBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 3)
            let floraMaxDist = spec.halfExtent + 60.0
            for idx in 0..<nearChunks.count {
                let slices = floraChunkSlices[idx]
                if slices.isEmpty { continue }
                let chunk = nearChunks[idx]
                let shift = KelpOceanField.toroidalShiftXZ(for: chunk.center, near: focus)
                let shiftedCenter = SIMD3<Float>(chunk.center.x + shift.x, chunk.center.y, chunk.center.z + shift.y)
                let dx = shiftedCenter.x - focus.x
                let dz = shiftedCenter.z - focus.z
                let maxR = floraMaxDist + chunk.boundingRadius
                if dx * dx + dz * dz > maxR * maxR { continue }

                u.modelMatrix = matrix_identity_float4x4
                u.modelMatrix.columns.3 = SIMD4<Float>(shift.x, 0.0, shift.y, 1.0)
                encoder.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
                for slice in slices where slice.archetype.castsKelpShadow {
                    guard let range = floraArchetypeRanges[slice.archetype], range.vertexCount > 0 else { continue }
                    let instOffset = slice.instanceStart * MemoryLayout<KelpFloraInstance>.stride
                    encoder.setVertexBuffer(fiBuf, offset: instOffset, index: 2)
                    encoder.drawPrimitives(
                        type: .triangle,
                        vertexStart: range.vertexStart,
                        vertexCount: range.vertexCount,
                        instanceCount: slice.instanceCount
                    )
                }
            }
        }

        // 3e. Marine fauna shadows (fish in Cascade 0; sharks/octopuses/squid in Cascades 0 & 1; whales in Cascades 0–2!)
        faunaPass.encodeShadowCascade(
            encoder: encoder,
            cascadeIndex: cascadeIndex,
            cascadeUniforms: cascadeUniforms,
            frameData: frame.faunaFrameData
        )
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
        var fragU = uniforms

        // 4a. Seabed Terrain Chunks with Near/Far LOD Hysteresis (260 m enter / 285 m exit)
        encoder.setRenderPipelineState(pipes.terrain)
        encoder.setDepthStencilState(worldDepthState)
        encoder.setCullMode(.none)
        encoder.setFragmentTexture(shadowTex, index: 0)
        encoder.setFragmentBytes(&fragU, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 1)
        encoder.setVertexBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 3)

        let frustumPlanes = KelpWorldPostEffects.extractFrustumPlanes(viewProjection: uniforms.viewProjection)
        let maxVisDist: Float = 590.0

        var nearToDraw: [(chunk: KelpMeshChunk, shift: SIMD2<Float>)] = []
        var farToDraw: [(chunk: KelpMeshChunk, shift: SIMD2<Float>)] = []
        var floraToDraw: [(idx: Int, shift: SIMD2<Float>)] = []
        nearToDraw.reserveCapacity(24)
        farToDraw.reserveCapacity(32)
        floraToDraw.reserveCapacity(20)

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

            // Test flora with elevated vertical sphere so 25 m giant kelp crowns stay visible even if seabed dips below viewport!
            if surfaceDist <= KelpFloraMeshBuilder.maxFloraRenderDistance, !floraChunkSlices.isEmpty, !floraChunkSlices[idx].isEmpty {
                let floraCenter = SIMD3<Float>(shiftedCenter.x, shiftedCenter.y + 12.0, shiftedCenter.z)
                if KelpWorldPostEffects.sphereInsideFrustum(center: floraCenter, radius: chunk.boundingRadius + 18.0, planes: frustumPlanes) {
                    floraToDraw.append((idx, shift))
                }
            }

            if !KelpWorldPostEffects.sphereInsideFrustum(center: shiftedCenter, radius: boundRadius, planes: frustumPlanes) {
                continue
            }

            let wasFar = farLODActiveIndices.contains(idx)
            let useFar: Bool = wasFar
                ? (surfaceDist >= KelpOceanField.nearLODEnterDist)
                : (surfaceDist > KelpOceanField.nearLODExitDist)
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

        // 4b. Freestanding Coral Arches & Volcanic Black-Smoker Chimneys
        if let sBuf = structureVertexBuffer, !structureChunks.isEmpty {
            encoder.setVertexBuffer(sBuf, offset: 0, index: 0)
            for chunk in structureChunks {
                let shift = KelpOceanField.toroidalShiftXZ(for: chunk.center, near: frame.camPos)
                let shiftedCenter = SIMD3<Float>(chunk.center.x + shift.x, chunk.center.y, chunk.center.z + shift.y)
                let surfaceDist = max(0.0, simd_length(shiftedCenter - frame.camPos) - chunk.boundingRadius)
                if surfaceDist > maxVisDist { continue }
                if !KelpWorldPostEffects.sphereInsideFrustum(center: shiftedCenter, radius: chunk.boundingRadius, planes: frustumPlanes) { continue }

                drawUniforms.modelMatrix = matrix_identity_float4x4
                drawUniforms.modelMatrix.columns.3 = SIMD4<Float>(shift.x, 0.0, shift.y, 1.0)
                encoder.setVertexBytes(&drawUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: chunk.vertexStart, vertexCount: chunk.vertexCount)
            }
        }

        // 4b-flora. Instanced Giant Kelp Forests, Coral Reefs, Sea Fans & Tube Worms (strictly < 248 m Near-LOD chunks!)
        if let fvBuf = floraVertexBuffer,
           let fiBuf = floraInstanceBuffer,
           !floraToDraw.isEmpty {
            encoder.setRenderPipelineState(pipes.flora)
            encoder.setVertexBuffer(fvBuf, offset: 0, index: 0)
            encoder.setVertexBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 3)
            encoder.setFragmentTexture(shadowTex, index: 0)
            encoder.setFragmentBytes(&fragU, length: MemoryLayout<RideUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 1)

            for item in floraToDraw {
                let slices = floraChunkSlices[item.idx]
                drawUniforms.modelMatrix = matrix_identity_float4x4
                drawUniforms.modelMatrix.columns.3 = SIMD4<Float>(item.shift.x, 0.0, item.shift.y, 1.0)
                encoder.setVertexBytes(&drawUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                for slice in slices {
                    guard let range = floraArchetypeRanges[slice.archetype], range.vertexCount > 0 else { continue }
                    let instOffset = slice.instanceStart * MemoryLayout<KelpFloraInstance>.stride
                    encoder.setVertexBuffer(fiBuf, offset: instOffset, index: 2)
                    encoder.drawPrimitives(
                        type: .triangle,
                        vertexStart: range.vertexStart,
                        vertexCount: range.vertexCount,
                        instanceCount: slice.instanceCount
                    )
                }
            }
        }

        // 4b-fauna. Marine Fauna Ecosystem (Whales, Sharks, Schooling Fish, Octopuses & Bioluminescent Squid)
        faunaPass.encodeMainScenePass(
            encoder: encoder,
            sampleCount: sampleCount,
            uniforms: uniforms,
            kelpUniforms: ku,
            shadowTex: shadowTex,
            frameData: frame.faunaFrameData
        )

        // 4c. Giant Oceanic Manta Ray Avatar (writes alpha = 0.0 for TAA rider reprojection + deformingRiderClip!)
        if let mBuf = frame.mantaVertexBuffer, frame.mantaVertexCount > 0 {
            encoder.setRenderPipelineState(pipes.manta)
            encoder.setFragmentTexture(shadowTex, index: 0)
            var mantaU = uniforms
            mantaU.modelMatrix = frame.mantaModelMatrix
            encoder.setVertexBuffer(mBuf, offset: 0, index: 0)
            encoder.setVertexBytes(&mantaU, length: MemoryLayout<RideUniforms>.stride, index: 1)
            encoder.setVertexBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 3)
            encoder.setFragmentBytes(&mantaU, length: MemoryLayout<RideUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: frame.mantaVertexCount)
        }

        // 4d. Fullscreen Underwater Sky & Overhead Snell's Window (drawn LAST at z = 0.0 with .equal early-Z!)
        encoder.setRenderPipelineState(pipes.sky)
        encoder.setDepthStencilState(skyDepthState)
        encoder.setCullMode(.none)
        var skyU = uniforms
        encoder.setVertexBytes(&skyU, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&skyU, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    // MARK: - 5. Post-Resolve Volumetric God-Rays (Pass A) + Translucent Effects Pass (Pass B)

    func encodePostResolvePass(
        commandBuffer: MTLCommandBuffer,
        postLightingHDRTex: MTLTexture,
        pingPongTargetTex: MTLTexture,
        depthResolveTex: MTLTexture,
        waterMaskResolveTex: MTLTexture,
        halfColorTex: MTLTexture,
        halfDepthTex: MTLTexture,
        effectsDepthState: MTLDepthStencilState,
        ssInvVPRel: simd_float4x4,
        uniforms: RideUniforms,
        frame: KelpFrameContext,
        quality: GraphicsQualityPreset,
        enableTAA: Bool,
        taaFrameIndex: Int
    ) -> MTLTexture {
        // Pass A: Volumetric underwater god-rays (High/Balanced half-res + MSAA bilateral composite; Quiet analytic zero-raymarch!)
        let hdrAfterRays = postEffects.encodeGodRayPass(
            commandBuffer: commandBuffer,
            sceneHDRTex: postLightingHDRTex,
            pingPongTargetTex: pingPongTargetTex,
            depthResolveTex: depthResolveTex,
            waterMaskResolveTex: waterMaskResolveTex,
            halfColorTex: halfColorTex,
            halfDepthTex: halfDepthTex,
            ssInvVPRel: ssInvVPRel,
            camPos: frame.camPos,
            sunDir: frame.sunDir,
            visualTime: uniforms.cameraPos.w,
            effort: frame.kelpUniforms.mantaVelAndEffort.w,
            quality: quality,
            enableTAA: enableTAA,
            taaFrameIndex: taaFrameIndex
        )

        let hasStatic = (staticEffectsVertexBuffer != nil && !staticEffectsChunks.isEmpty)
        let hasDynamic = (frame.dynamicEffectsBuffer != nil && frame.dynamicEffectsVertexCount > 0)
        guard hasStatic || hasDynamic else { return hdrAfterRays }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = hdrAfterRays
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depthResolveTex
        pass.depthAttachment.loadAction = .load
        pass.depthAttachment.storeAction = .store

        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            return hdrAfterRays
        }
        enc.setRenderPipelineState(effectsPipeline)
        enc.setDepthStencilState(effectsDepthState)
        enc.setCullMode(.none)

        var ku = frame.kelpUniforms
        var fragU = uniforms
        enc.setVertexBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 3)
        enc.setFragmentBytes(&fragU, length: MemoryLayout<RideUniforms>.stride, index: 0)
        enc.setFragmentBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 1)

        let frustumPlanes = KelpWorldPostEffects.extractFrustumPlanes(viewProjection: uniforms.viewProjection)
        let maxFxDist: Float = 470.0

        // Static world currents (hydrothermal plumes, cold downwellings, ocean jet currents)
        if let sBuf = staticEffectsVertexBuffer, !staticEffectsChunks.isEmpty {
            enc.setVertexBuffer(sBuf, offset: 0, index: 0)
            var drawU = uniforms
            for chunk in staticEffectsChunks {
                let shift = KelpOceanField.toroidalShiftXZ(for: chunk.center, near: frame.camPos)
                let shiftedCenter = SIMD3<Float>(chunk.center.x + shift.x, chunk.center.y, chunk.center.z + shift.y)
                let surfaceDist = max(0.0, simd_length(shiftedCenter - frame.camPos) - chunk.boundingRadius)
                if surfaceDist > maxFxDist { continue }
                if !KelpWorldPostEffects.sphereInsideFrustum(center: shiftedCenter, radius: chunk.boundingRadius, planes: frustumPlanes) { continue }

                drawU.modelMatrix = matrix_identity_float4x4
                drawU.modelMatrix.columns.3 = SIMD4<Float>(shift.x, 0.0, shift.y, 1.0)
                enc.setVertexBytes(&drawU, length: MemoryLayout<RideUniforms>.stride, index: 1)
                enc.drawPrimitives(type: .triangle, vertexStart: chunk.vertexStart, vertexCount: chunk.vertexCount)
            }
        }

        // Dynamic rider-attached effects (wingtip bubble trails & 0..25 s workout forecast current ribbons)
        if let dBuf = frame.dynamicEffectsBuffer, frame.dynamicEffectsVertexCount > 0 {
            var dynU = uniforms
            dynU.modelMatrix = matrix_identity_float4x4
            enc.setVertexBuffer(dBuf, offset: 0, index: 0)
            enc.setVertexBytes(&dynU, length: MemoryLayout<RideUniforms>.stride, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: frame.dynamicEffectsVertexCount)
        }

        enc.endEncoding()
        return hdrAfterRays
    }
}
