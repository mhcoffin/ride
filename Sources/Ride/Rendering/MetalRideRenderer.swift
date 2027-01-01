import Foundation
import Metal
import MetalKit
import AppKit
import QuartzCore
import simd
import RideKelpWorld

struct RideUniforms {
    var viewProjection: simd_float4x4
    var invViewProjection: simd_float4x4
    var modelMatrix: simd_float4x4
    var lightViewProjection: simd_float4x4      // active cascade light VP during shadow passes
    var shadowLightVP0: simd_float4x4           // Cascade 0: near hero (0..32m, ~2.15cm/texel)
    var shadowLightVP1: simd_float4x4           // Cascade 1: mid valley (32..132m, ~7.8cm/texel)
    var shadowLightVP2: simd_float4x4           // Cascade 2: far peaks & forests (132..445m, ~24.4cm/texel)
    var shadowCascadeParams: SIMD4<Float>       // x = split0, y = split1, z = split2, w = skyCurrentsProminence (0.5..2.5)
    var cameraPos: SIMD4<Float>
    var forwardDir: SIMD4<Float>
    var zoneColor: SIMD4<Float>
    var rideParams: SIMD4<Float>
    var sunDir: SIMD4<Float>
    var wildlifeParams: SIMD4<Float>
    var markerParams: SIMD4<Float>
    var wildlifeLegIK: SIMD4<Float>             // x = frontHipY, y = frontHipZ, z = signedRearHipY (+knee / -hock), w = rearHipZ
    var wildlifeGaitParams: SIMD4<Float>        // x = walkDuty, y = runDuty, z = runStrideBoost, w = swingAmp
    var skyWorkoutParams: SIMD4<Float> = .zero  // x = workoutEffort [0..1], y = transitionSwell [0..1], z = recoveryCalm [0..1], w = wispPhaseOffset
    var skyWeatherFront: SIMD4<Float> = .zero   // x = aheadWeatherEffort [0..1], y = frontDistanceMeters, z = frontBandMeters, w = frontIntensity [0..1]
    var riverFloorProfile = RiverValleyFloorProfile()
}

struct ShadowCascadeSpec {
    let forwardOffset: Float
    let halfExtent: Float
    let lightBackDist: Float
    let nearZ: Float
    let farZ: Float
    let splitDist: Float
    let depthBias: Float
    let slopeScale: Float
    let biasClamp: Float
    // Separate caster windows sized by max shadow throw (terrain wall ~100m -> ~205m throw; trees ~30m -> ~62m throw)
    let terrainBehind: Float
    let terrainAhead: Float
    let treeBehind: Float
    let treeAhead: Float
    let includeFineCasters: Bool   // ferns, cyclist
    let includeMediumCasters: Bool // road, shrubs, section signs
    let useAlphaCutoutTrees: Bool  // true for Cascades 0 & 1 (crisp foliage cutouts); false for Cascade 2 (zero-fragment HSR!)
}

enum ShadowCascadeBuilder {
    static let cascadeCount = 3
    static let usesDepthClamp = true
    static let specs: [ShadowCascadeSpec] = [
        // Cascade 0 (Near Hero): 44m x 44m (~2.15 cm/texel) — crisp bike spokes, limbs, signs, roadside detail
        ShadowCascadeSpec(
            forwardOffset: 14.0, halfExtent: 22.0,
            lightBackDist: 115.0, nearZ: 10.0, farZ: 240.0,
            splitDist: 32.0,
            depthBias: 0.55, slopeScale: 1.35, biasClamp: 0.006,
            terrainBehind: 220.0, terrainAhead: 250.0,
            treeBehind: 72.0, treeAhead: 104.0,
            includeFineCasters: true, includeMediumCasters: true, useAlphaCutoutTrees: true
        ),
        // Cascade 1 (Mid Valley): 160m x 160m (~7.8 cm/texel) — roadside forests, stone bridges, wildlife & dinosaurs
        ShadowCascadeSpec(
            forwardOffset: 66.0, halfExtent: 80.0,
            lightBackDist: 180.0, nearZ: 10.0, farZ: 370.0,
            splitDist: 132.0,
            depthBias: 0.75, slopeScale: 1.60, biasClamp: 0.008,
            terrainBehind: 225.0, terrainAhead: 360.0,
            treeBehind: 80.0, treeAhead: 215.0,
            includeFineCasters: false, includeMediumCasters: true, useAlphaCutoutTrees: true
        ),
        // Cascade 2 (Far Mountains & Valley): 500m x 500m (~24.4 cm/texel) — sweeping alpine ridges & distant forests to ~445m!
        ShadowCascadeSpec(
            forwardOffset: 220.0, halfExtent: 250.0,
            lightBackDist: 350.0, nearZ: 10.0, farZ: 720.0,
            splitDist: 445.0,
            depthBias: 1.15, slopeScale: 2.15, biasClamp: 0.012,
            terrainBehind: 240.0, terrainAhead: 680.0,
            treeBehind: 95.0, treeAhead: 535.0,
            includeFineCasters: false, includeMediumCasters: false, useAlphaCutoutTrees: false
        )
    ]

    static func buildLightVP(
        spec: ShadowCascadeSpec,
        riderPosition: SIMD3<Float>,
        horizForward: SIMD3<Float>,
        sunDir: SIMD3<Float>,
        shadowMapSize: Int
    ) -> simd_float4x4 {
        let focus = riderPosition + horizForward * spec.forwardOffset
        let lightView = lookAtRightHanded(
            eye: focus + sunDir * spec.lightBackDist,
            target: focus,
            up: SIMD3<Float>(0, 1, 0)
        )
        var lightProj = orthographicRightHanded(
            left: -spec.halfExtent,
            right: spec.halfExtent,
            bottom: -spec.halfExtent,
            top: spec.halfExtent,
            nearZ: spec.nearZ,
            farZ: spec.farZ
        )
        // Snap world origin in NDC to the exact shadow-map texel lattice so shadows never swim while riding!
        let originLightNDC = lightProj * lightView * SIMD4<Float>(0, 0, 0, 1)
        let texelStep = 2.0 / Float(max(1, shadowMapSize))
        let snapX = (originLightNDC.x / texelStep).rounded() * texelStep - originLightNDC.x
        let snapY = (originLightNDC.y / texelStep).rounded() * texelStep - originLightNDC.y
        lightProj.columns.3.x += snapX
        lightProj.columns.3.y += snapY
        return lightProj * lightView
    }
}

struct SSLightingParams {
    var viewProjection: simd_float4x4
    var invViewProjection: simd_float4x4
    var cameraPosAndTime: SIMD4<Float>
    var texelAndFrame: SIMD4<Float>
    var projAndStyle: SIMD4<Float>
}

struct SkyCloudVolumeParams {
    var invViewProjection: simd_float4x4
    var cameraPosAndTime: SIMD4<Float>
    var sunDirAndNearSplit: SIMD4<Float>
    var fullResAndFrame: SIMD4<Float>
    var halfResAndFarZ: SIMD4<Float>
    var cloudImmersion: SIMD4<Float>
    var weatherFront: SIMD4<Float>
    var forwardHoriz: SIMD4<Float>
}

struct TAAParams {
    var reprojMatrix: simd_float4x4
    var riderReprojMatrix: simd_float4x4
    var texelSize: SIMD2<Float>
    var blendFactor: Float
    var deformingRiderClip: Float
}

struct BloomParams {
    var texelSize: SIMD2<Float>
    var threshold: Float
    var knee: Float
}

struct TonemapParams {
    var exposure: Float
    var bloomStrength: Float
    var pad0: Float
    var pad1: Float
}

@MainActor
public final class MetalRideRenderer: NSObject, MTKViewDelegate {
    private struct ScenePipelineSet {
        let sampleCount: Int
        let sky: MTLRenderPipelineState
        let world: MTLRenderPipelineState
        let nature: MTLRenderPipelineState
        let wildlife: MTLRenderPipelineState
        let sectionSign: MTLRenderPipelineState
        let pbrStatic: MTLRenderPipelineState
        let pbrNature: MTLRenderPipelineState
        let pbrWildlife: MTLRenderPipelineState
    }

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let scenePipelines4x: ScenePipelineSet
    private let scenePipelines2x: ScenePipelineSet
    private let shadowWorldPipeline: MTLRenderPipelineState
    private let shadowNaturePipeline: MTLRenderPipelineState
    private let shadowNatureOpaquePipeline: MTLRenderPipelineState
    private let shadowWildlifePipeline: MTLRenderPipelineState
    private let shadowSignPipeline: MTLRenderPipelineState
    private let shadowPBRStaticOpaquePipeline: MTLRenderPipelineState
    private let shadowPBRStaticMaskPipeline: MTLRenderPipelineState
    private let shadowPBRNatureOpaquePipeline: MTLRenderPipelineState
    private let shadowPBRNatureMaskPipeline: MTLRenderPipelineState
    private let shadowPBRWildlifeOpaquePipeline: MTLRenderPipelineState
    private let shadowPBRWildlifeMaskPipeline: MTLRenderPipelineState
    private let gtaoPipeline: MTLRenderPipelineState
    private let gtaoBlurPipeline: MTLRenderPipelineState
    private let ssLightingCompositePipeline: MTLRenderPipelineState
    private let skyCloudRaymarchPipeline: MTLRenderPipelineState
    private let skyCloudCompositePipeline: MTLRenderPipelineState
    private let skyCloudNearOverlayPipeline: MTLRenderPipelineState
    private let skyEffectsVolumetricPipeline: MTLRenderPipelineState
    private let skyWingsVolumetricPipeline: MTLRenderPipelineState
    private let taaResolvePipeline: MTLRenderPipelineState
    private let bloomPrefilterPipeline: MTLRenderPipelineState
    private let bloomDownsamplePipeline: MTLRenderPipelineState
    private let bloomUpsamplePipeline: MTLRenderPipelineState
    private let tonemapPipeline: MTLRenderPipelineState
    private let skyDepthState: MTLDepthStencilState
    private let skyEffectsDepthState: MTLDepthStencilState
    private let worldDepthState: MTLDepthStencilState
    private let shadowDepthState: MTLDepthStencilState
    private var shadowMapTexture: MTLTexture
    private var shadowMapSize = 2048
    private let worldPBRTextures: WorldPBRTextureLibrary
    private let pbrDefaultTextures: PBRAssetDefaultTextures
    private let skyCloudVolumes: SkyCloudVolumes
    let kelpRenderer: KelpWorldRenderer
    private var pbrAssets: [AssetSlot: PBRAssetGPUModel] = [:]
    private var reloadAssetsObserver: NSObjectProtocol?

    private struct HDRRenderTargets {
        let width: Int
        let height: Int
        let sampleCount: Int
        let hdrMSAATex: MTLTexture
        let hdrResolveTex: MTLTexture
        let hdrCompositeTex: MTLTexture
        let waterMaskMSAATex: MTLTexture
        let waterMaskResolveTex: MTLTexture
        let hdrDepthTex: MTLTexture
        let hdrDepthResolveTex: MTLTexture
        let gtaoRawTex: MTLTexture
        let gtaoBlurTex: MTLTexture
        let skyCloudHalfColorTex: MTLTexture
        let skyCloudHalfDepthTex: MTLTexture
        let taaHistoryTextures: [MTLTexture]
        let bloomMips: [MTLTexture]
    }
    private var hdrTargets: HDRRenderTargets?
    private var lastFrameUsedScreenSpaceLighting: Bool = true
    private var lastPostLightingHDRTex: MTLTexture?

    /// Exposes allocated offscreen HDR, half-res GTAO, and dedicated water-mask target dimensions for unit tests.
    internal var currentRenderTargetDimensions: (width: Int, height: Int, aoWidth: Int, aoHeight: Int, waterWidth: Int, waterHeight: Int)? {
        guard let t = hdrTargets else { return nil }
        return (t.width, t.height, t.gtaoRawTex.width, t.gtaoRawTex.height, t.waterMaskResolveTex.width, t.waterMaskResolveTex.height)
    }

    /// Exposes active GPU render quality parameters (sample count, shadow size, SS lighting) for unit tests.
    internal var currentRenderQualityState: (sampleCount: Int, shadowMapSize: Int, usedScreenSpaceLighting: Bool)? {
        guard let t = hdrTargets else { return nil }
        return (t.sampleCount, shadowMapSize, lastFrameUsedScreenSpaceLighting)
    }

    /// Test-only GPU readback of `hdrCompositeTex` (RGBA16F) and `waterMaskResolveTex` (R8Unorm) after `renderSnapshot`,
    /// verifying zero NaN/Inf, preserved rider TAA alpha coverage, and disjoint water-mask separation.
    internal func inspectLastCompositeMasks() -> (nanOrInfCount: Int, riderCorePixels: Int, riderEdgePixels: Int, waterPixels: Int, riderWaterOverlapPixels: Int)? {
        guard let t = hdrTargets,
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let blit = cmdBuf.makeBlitCommandEncoder() else {
            return nil
        }
        let w = t.width
        let h = t.height
        let hdrBytesPerRow = w * 8 // RGBA16Float = 4 * 2 bytes
        let maskBytesPerRow = w
        guard let hdrBuf = device.makeBuffer(length: hdrBytesPerRow * h, options: .storageModeShared),
              let maskBuf = device.makeBuffer(length: maskBytesPerRow * h, options: .storageModeShared) else {
            return nil
        }
        let sourceHDRTex = lastPostLightingHDRTex ?? (lastFrameUsedScreenSpaceLighting ? t.hdrCompositeTex : t.hdrResolveTex)
        blit.copy(
            from: sourceHDRTex, sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: w, height: h, depth: 1),
            to: hdrBuf, destinationOffset: 0,
            destinationBytesPerRow: hdrBytesPerRow,
            destinationBytesPerImage: hdrBytesPerRow * h
        )
        blit.copy(
            from: t.waterMaskResolveTex, sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: w, height: h, depth: 1),
            to: maskBuf, destinationOffset: 0,
            destinationBytesPerRow: maskBytesPerRow,
            destinationBytesPerImage: maskBytesPerRow * h
        )
        blit.endEncoding()
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()

        let hdrPtr = hdrBuf.contents().bindMemory(to: UInt16.self, capacity: w * h * 4)
        let maskPtr = maskBuf.contents().bindMemory(to: UInt8.self, capacity: w * h)

        // Portable IEEE-754 binary16 -> Float32 decoder (works on both Apple Silicon and Intel macOS without Float16)
        func decodeHalf(_ h: UInt16) -> Float {
            let sign = UInt32(h & 0x8000) << 16
            let exp = Int((h >> 10) & 0x1F)
            let mant = UInt32(h & 0x03FF)
            if exp == 0 {
                if mant == 0 { return Float(bitPattern: sign) }
                var m = mant
                var e = -14
                while (m & 0x0400) == 0 { m <<= 1; e -= 1 }
                let bits = sign | UInt32(e + 127) << 23 | ((m & 0x03FF) << 13)
                return Float(bitPattern: bits)
            } else if exp == 31 {
                let bits = sign | 0x7F80_0000 | (mant << 13)
                return Float(bitPattern: bits)
            }
            let bits = sign | UInt32(exp - 15 + 127) << 23 | (mant << 13)
            return Float(bitPattern: bits)
        }

        var nanOrInf = 0
        var riderCore = 0
        var riderEdge = 0
        var waterPx = 0
        var overlapPx = 0

        for idx in 0..<(w * h) {
            let base = idx * 4
            let r = decodeHalf(hdrPtr[base])
            let g = decodeHalf(hdrPtr[base + 1])
            let b = decodeHalf(hdrPtr[base + 2])
            let a = decodeHalf(hdrPtr[base + 3])
            if !r.isFinite || !g.isFinite || !b.isFinite || !a.isFinite {
                nanOrInf += 1
            }
            let wm = Float(maskPtr[idx]) / 255.0
            if a < 0.05 {
                riderCore += 1
            } else if a < 0.90 {
                riderEdge += 1
            }
            if wm > 0.25 {
                waterPx += 1
                if a < 0.05 {
                    overlapPx += 1
                }
            }
        }
        return (nanOrInf, riderCore, riderEdge, waterPx, overlapPx)
    }

    /// Test-only GPU readback of `skyCloudHalfColorTex` (half-res RGBA16F: rgb = premultiplied cloud radiance, a = transmittance)
    /// to verify zero NaN/Inf, genuine 3D volumetric cloud coverage, opaque cores, and clear sky openings.
    internal func inspectLastSkyCloudVolumeStats() -> (nanOrInfCount: Int, coveredPixels: Int, opaquePixels: Int, clearSkyPixels: Int, meanOpacity: Float)? {
        guard let t = hdrTargets,
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let blit = cmdBuf.makeBlitCommandEncoder() else {
            return nil
        }
        let tex = t.skyCloudHalfColorTex
        let w = tex.width
        let h = tex.height
        let bytesPerRow = w * 8
        guard let buf = device.makeBuffer(length: bytesPerRow * h, options: .storageModeShared) else {
            return nil
        }
        blit.copy(
            from: tex, sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: w, height: h, depth: 1),
            to: buf, destinationOffset: 0,
            destinationBytesPerRow: bytesPerRow,
            destinationBytesPerImage: bytesPerRow * h
        )
        blit.endEncoding()
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()

        let ptr = buf.contents().bindMemory(to: UInt16.self, capacity: w * h * 4)
        func decodeHalf(_ h: UInt16) -> Float {
            let sign = UInt32(h & 0x8000) << 16
            let exp = Int((h >> 10) & 0x1F)
            let mant = UInt32(h & 0x03FF)
            if exp == 0 {
                if mant == 0 { return Float(bitPattern: sign) }
                var m = mant
                var e = -14
                while (m & 0x0400) == 0 { m <<= 1; e -= 1 }
                let bits = sign | UInt32(e + 127) << 23 | ((m & 0x03FF) << 13)
                return Float(bitPattern: bits)
            } else if exp == 31 {
                let bits = sign | 0x7F80_0000 | (mant << 13)
                return Float(bitPattern: bits)
            }
            let bits = sign | UInt32(exp - 15 + 127) << 23 | (mant << 13)
            return Float(bitPattern: bits)
        }

        var nanOrInf = 0
        var covered = 0
        var opaque = 0
        var clearSky = 0
        var opacitySum: Double = 0
        for idx in 0..<(w * h) {
            let base = idx * 4
            let r = decodeHalf(ptr[base])
            let g = decodeHalf(ptr[base + 1])
            let b = decodeHalf(ptr[base + 2])
            let tr = decodeHalf(ptr[base + 3])
            if !r.isFinite || !g.isFinite || !b.isFinite || !tr.isFinite {
                nanOrInf += 1
                continue
            }
            let alpha = max(0.0, min(1.0, 1.0 - tr))
            opacitySum += Double(alpha)
            if alpha > 0.08 { covered += 1 }
            if alpha > 0.80 { opaque += 1 }
            if alpha < 0.02 { clearSky += 1 }
        }
        let meanOpacity = Float(opacitySum / Double(max(1, w * h)))
        return (nanOrInf, covered, opaque, clearSky, meanOpacity)
    }

    /// Test-only GPU readback of a normalized `[u, v]` region of `skyCloudHalfColorTex`
    /// so distant-tower reach regressions inspect actual volumetric cloud opacity directly (immune to bright horizon sky!).
    internal func inspectSkyCloudHalfRegion(
        normU: ClosedRange<Float>,
        normV: ClosedRange<Float>
    ) -> (maxAlpha: Float, meanAlpha: Float, sampleCount: Int)? {
        guard let t = hdrTargets,
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let blit = cmdBuf.makeBlitCommandEncoder() else {
            return nil
        }
        let tex = t.skyCloudHalfColorTex
        let w = tex.width
        let h = tex.height
        let x0 = max(0, min(w - 1, Int(floor(normU.lowerBound * Float(w)))))
        let x1 = max(x0, min(w - 1, Int(floor(normU.upperBound * Float(w)))))
        let y0 = max(0, min(h - 1, Int(floor(normV.lowerBound * Float(h)))))
        let y1 = max(y0, min(h - 1, Int(floor(normV.upperBound * Float(h)))))
        let rw = x1 - x0 + 1
        let rh = y1 - y0 + 1
        let bytesPerRow = rw * 8
        guard let buf = device.makeBuffer(length: bytesPerRow * rh, options: .storageModeShared) else {
            return nil
        }
        blit.copy(
            from: tex, sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: x0, y: y0, z: 0),
            sourceSize: MTLSize(width: rw, height: rh, depth: 1),
            to: buf, destinationOffset: 0,
            destinationBytesPerRow: bytesPerRow,
            destinationBytesPerImage: bytesPerRow * rh
        )
        blit.endEncoding()
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()

        let ptr = buf.contents().bindMemory(to: UInt16.self, capacity: rw * rh * 4)
        func decodeHalf(_ h: UInt16) -> Float {
            let sign = UInt32(h & 0x8000) << 16
            let exp = Int((h >> 10) & 0x1F)
            let mant = UInt32(h & 0x03FF)
            if exp == 0 {
                if mant == 0 { return Float(bitPattern: sign) }
                var m = mant
                var e = -14
                while (m & 0x0400) == 0 { m <<= 1; e -= 1 }
                let bits = sign | UInt32(e + 127) << 23 | ((m & 0x03FF) << 13)
                return Float(bitPattern: bits)
            } else if exp == 31 {
                let bits = sign | 0x7F80_0000 | (mant << 13)
                return Float(bitPattern: bits)
            }
            let bits = sign | UInt32(exp - 15 + 127) << 23 | (mant << 13)
            return Float(bitPattern: bits)
        }

        var maxAlpha: Float = 0
        var sumAlpha: Double = 0
        let count = rw * rh
        for idx in 0..<count {
            let tr = decodeHalf(ptr[idx * 4 + 3])
            let alpha = tr.isFinite ? max(0.0, min(1.0, 1.0 - tr)) : 0.0
            maxAlpha = max(maxAlpha, alpha)
            sumAlpha += Double(alpha)
        }
        return (maxAlpha, Float(sumAlpha / Double(max(1, count))), count)
    }

    // Depth-reprojected Temporal Anti-Aliasing (TAA) state (Halton 2,3 jitter + ping-pong HDR history)
    private static let taaHaltonJitter: [SIMD2<Float>] = [
        SIMD2<Float>( 0.000000, -0.166667),
        SIMD2<Float>(-0.250000,  0.166667),
        SIMD2<Float>( 0.250000, -0.388889),
        SIMD2<Float>(-0.375000, -0.055556),
        SIMD2<Float>( 0.125000,  0.277778),
        SIMD2<Float>(-0.125000, -0.277778),
        SIMD2<Float>( 0.375000,  0.055556),
        SIMD2<Float>(-0.437500,  0.388889)
    ]
    private var taaFrameIndex: Int = 0
    private var taaHistoryIndex: Int = 0
    private var taaHistoryValid: Bool = false
    internal private(set) var taaResetCount: Int = 0
    private var prevUnjitteredProj: simd_float4x4 = matrix_identity_float4x4
    private var prevCameraPos: SIMD3<Float> = .zero
    private var prevCameraLookTarget: SIMD3<Float> = SIMD3<Float>(0, 0, -1)
    private var prevCameraForward: SIMD3<Float> = SIMD3<Float>(0, 0, -1)
    private var prevRiderModelMatrix: simd_float4x4 = matrix_identity_float4x4
    private var prevTAAStyle: VisualStyle?
    private var prevTAACourseVersion: Int = -1
    private var prevTAARiderAppearance: RiderAppearanceSettings?
    private var prevTAAJerseyMode: Float?

    private let emptyWaterObstacleBuffer: MTLBuffer

    // Articulated human cyclist + bike (triple-buffered shared vertex ring for zero-stall 120fps updates)
    private let riderAnimator = RiderAnimator()
    private var riderVertexBuffers: [MTLBuffer] = []
    private var riderBufferCapacity: Int = 0
    private var riderRingIndex: Int = 0
    private var riderScratchVerts: [RideVertex] = []
    private var riderWingsBuffers: [MTLBuffer] = []
    private var riderWingsCapacity: Int = 0
    private var riderWingsRingIndex: Int = 0
    private var riderWingsScratchVerts: [RideVertex] = []
    private var skyDynamicFxBuffers: [MTLBuffer] = []
    private var skyDynamicFxCapacity: Int = 0
    private var skyDynamicFxRingIndex: Int = 0
    private var skyDynamicFxScratchVerts: [RideVertex] = []
    private var skyForecastLiftFilter = SkyIslandsMeshBuilder.SkyForecastLiftFilter()

    // Shared reusable nature archetype meshes (Forest Valley & Alpine High — with multi-silhouette tree variants!)
    private var coniferMeshBuffer: MTLBuffer?
    private var coniferMeshCount: Int = 0
    private var coniferVariantMeshes: [(buffer: MTLBuffer?, count: Int)] = []
    private var broadleafMeshBuffer: MTLBuffer?
    private var broadleafMeshCount: Int = 0
    private var broadleafVariantMeshes: [(buffer: MTLBuffer?, count: Int)] = []
    private var birchMeshBuffer: MTLBuffer?
    private var birchMeshCount: Int = 0
    private var birchVariantMeshes: [(buffer: MTLBuffer?, count: Int)] = []
    private var fernMeshBuffer: MTLBuffer?
    private var fernMeshCount: Int = 0
    private var grassMeshBuffer: MTLBuffer?
    private var grassMeshCount: Int = 0
    private var lupineMeshBuffer: MTLBuffer?
    private var lupineMeshCount: Int = 0
    private var wildflowerMeshBuffer: MTLBuffer?
    private var wildflowerMeshCount: Int = 0
    private var shrubMeshBuffer: MTLBuffer?
    private var shrubMeshCount: Int = 0
    private var groundCoverMeshBuffer: MTLBuffer?
    private var groundCoverMeshCount: Int = 0
    private var boulderMeshBuffer: MTLBuffer?
    private var boulderMeshCount: Int = 0

    // Wildlife & prehistoric reusable archetype meshes (uploaded once at startup)
    private var wildlifeMeshes: [WildlifeSpecies: (buffer: MTLBuffer, count: Int)] = [:]

    // Dynamic corvid flock & interactive land-animal simulators (triple-buffered shared GPU instance rings)
    private let forestFlockSimulator = WildlifeFlockSimulator()
    private let alpineFlockSimulator = WildlifeFlockSimulator()
    private let riverFlockSimulator = WildlifeFlockSimulator()
    private let skyIslandsFlockSimulator = WildlifeFlockSimulator()
    private let forestGroundSimulator = WildlifeGroundAnimalSimulator()
    private let alpineGroundSimulator = WildlifeGroundAnimalSimulator()
    private let riverGroundSimulator = WildlifeGroundAnimalSimulator()
    private let skyIslandsGroundSimulator = WildlifeGroundAnimalSimulator()
    private var dynamicFlockRings: [WildlifeSpecies: (buffers: [MTLBuffer], capacity: Int, ringIndex: Int)] = [:]
    private var dynamicFlockScratch: [WildlifeInstance] = []
    private var dynamicRigBoneRings: [WildlifeSpecies: (buffers: [MTLBuffer], capacity: Int, ringIndex: Int)] = [:]
    private var dynamicRigBoneScratch: [simd_float4x4] = []
    private var dynamicWaderScratch: [SIMD4<Float>] = []
    private let identityRigBoneBuffer: MTLBuffer

    // Compact 3D roadside section sign mesh & high-DPI mipmapped texture array (refreshes when course/FTP/bias changes)
    private var signVertexBuffer: MTLBuffer?
    private var signVertexCount: Int = 0
    private var signGateSpans: [SectionSignBuilder.SignGateSpan] = []
    private var signTextureArray: MTLTexture?
    private var uploadedSignCourseVersion: Int = -1
    private var uploadedSignUsesValleyCourse: Bool = false
    private var uploadedSignSnapshotKey: String? = nil
    internal struct SignCacheKey: Equatable {
        let ftpTenths: Int
        let biasPercent: Int
        let ergMode: ErgControlMode
        let unitSystem: MeasurementUnitSystem
    }
    private var uploadedSignCacheKey: SignCacheKey?
    private var lastSignTextureRebuildMediaTime: CFTimeInterval = -Double.greatestFiniteMagnitude
    internal nonisolated static let signBiasRebuildMinInterval: CFTimeInterval = 0.22

    internal nonisolated static func shouldRebuildSignTextures(
        geometryChanged: Bool,
        isSnapshot: Bool,
        previousKey: SignCacheKey?,
        newKey: SignCacheKey,
        now: CFTimeInterval,
        lastRebuildTime: CFTimeInterval,
        minBiasInterval: CFTimeInterval = signBiasRebuildMinInterval
    ) -> Bool {
        if geometryChanged { return true }
        guard let prev = previousKey else { return true }
        guard prev != newKey else { return false }
        if isSnapshot { return true }
        let onlyBiasChanged = prev.ftpTenths == newKey.ftpTenths
            && prev.ergMode == newKey.ergMode
            && prev.unitSystem == newKey.unitSystem
        if onlyBiasChanged {
            return (now - lastRebuildTime) >= minBiasInterval
        }
        return true
    }

    // Custom cycling jersey photo atlas (1024x1024 sRGB mipmapped texture bound at fragment slot 7)
    private let fallbackJerseyTexture: MTLTexture
    private var customJerseyTexture: MTLTexture?
    private let customJerseyBakeQueue = DispatchQueue(label: "ride.customJerseyBake", qos: .userInitiated)
    private var customJerseyBakeGeneration: Int = 0
    private var requestedCustomJerseyPhotoID: UUID?
    private var requestedCustomJerseySettings: CustomJerseySettings?

    private struct NatureWorldBuffers {
        var worldVertexBuffer: MTLBuffer?
        var worldVertexCount: Int = 0
        var terrainVertexBuffer: MTLBuffer?
        var terrainIndexBuffer: MTLBuffer?
        var terrainRingDistances: [Float] = []
        var terrainIndicesPerRingStrip: Int = 0
        var roadVertexBuffer: MTLBuffer?
        var roadIndexBuffer: MTLBuffer?
        var roadRingDistances: [Float] = []
        var roadIndicesPerRingStrip: Int = 0
        var waterVertexBuffer: MTLBuffer?
        var waterIndexBuffer: MTLBuffer?
        var waterObstacleBuffer: MTLBuffer?
        var waterChunks: [WaterMeshChunk] = []
        var coniferVariantBuffers: [(buffer: MTLBuffer?, distances: [Float])] = []
        var broadleafVariantBuffers: [(buffer: MTLBuffer?, distances: [Float])] = []
        var birchVariantBuffers: [(buffer: MTLBuffer?, distances: [Float])] = []
        var fernInstBuffer: MTLBuffer?
        var fernDistances: [Float] = []
        var grassInstBuffer: MTLBuffer?
        var grassDistances: [Float] = []
        var lupineInstBuffer: MTLBuffer?
        var lupineDistances: [Float] = []
        var wildflowerInstBuffer: MTLBuffer?
        var wildflowerDistances: [Float] = []
        var shrubInstBuffer: MTLBuffer?
        var shrubDistances: [Float] = []
        var groundCoverInstBuffer: MTLBuffer?
        var groundCoverDistances: [Float] = []
        var boulderInstBuffer: MTLBuffer?
        var boulderDistances: [Float] = []
        var wildlifeInstances: [WildlifeSpecies: (buffer: MTLBuffer, distances: [Float])] = [:]
        var flockPlans: [WildlifeSpecies: [FlockBirdFlightPlan]] = [:]
        var walkerPlans: [WildlifeSpecies: [GroundWalkPlan]] = [:]
        var wildlifeTerrainQuery: WildlifeTerrainQuery? = nil
        var adaptedCourse: Course? = nil
        var snapshotCourseKey: String? = nil
        var uploadedCourseVersion: Int = -1
    }

    // Forest Valley (Style 0), Alpine High (Style 1), River Valley (Style 2), and Sky Islands (Style 3)
    private var forestValleyBuffers = NatureWorldBuffers()
    private var alpineHighBuffers = NatureWorldBuffers()
    private var riverValleyBuffers = NatureWorldBuffers()
    private var riverValleyBackdrop: RiverValleyBackdrop?
    private var skyIslandsBuffers = NatureWorldBuffers()
    private var skyIslandsField: SkyIslandsField?
    private var skyOutcrops = SkyIslandOutcrops()
    private var skyIslandVertexBuffer: MTLBuffer?
    private var skyIslandChunks: [SkyMeshChunk] = []
    private var skyIslandFarLODVertexBuffer: MTLBuffer?
    private var skyIslandFarLODChunks: [SkyMeshChunk] = []
    private var skyEffectsVertexBuffer: MTLBuffer?
    private var skyIslandWaterChunks: [SkyMeshChunk] = []
    private var skyEffectsChunks: [SkyMeshChunk] = []
    private var skyIslandFloraSlices: [SkyIslandFloraSlices] = []

    private weak var engine: RideEngine?
    private var lastFrameDate: Date = Date()
    private let sampleCount = 4
    internal var lastSnapshotGPUTimeMS: Double = 0

    /// Deadline-based software frame pacer used when the requested FPS cap isn't an exact divisor of
    /// the display's hardware refresh rate (e.g., 40 FPS on 60 Hz, or 60 FPS on 144/160 Hz).
    /// Keeps `MTKView` on a clean hardware vsync divisor while matching the average target FPS accurately.
    public struct SoftwareFramePacer: Sendable, Equatable {
        public var targetInterval: CFTimeInterval
        public var displayTickInterval: CFTimeInterval
        private var nextRenderDeadline: CFTimeInterval = 0

        public init(targetInterval: CFTimeInterval = 0, displayTickInterval: CFTimeInterval = 1.0 / 60.0) {
            self.targetInterval = targetInterval
            self.displayTickInterval = displayTickInterval
        }

        public mutating func reset() {
            nextRenderDeadline = 0
        }

        public mutating func shouldRender(at now: CFTimeInterval) -> Bool {
            guard targetInterval > 0 else { return true }
            if nextRenderDeadline <= 0 {
                nextRenderDeadline = now + targetInterval
                return true
            }
            let tolerance = min(displayTickInterval * 0.5 + 1e-4, targetInterval * 0.48)
            if now + tolerance < nextRenderDeadline {
                return false
            }
            nextRenderDeadline += targetInterval
            if nextRenderDeadline < now - targetInterval {
                nextRenderDeadline = now + targetInterval
            }
            return true
        }
    }

    // Triple-buffered in-flight frame throttle + software frame-pacing gate (for non-divisor caps like 40 FPS on 60 Hz)
    private static let maxInFlightFrames = 3
    private let inFlightSemaphore = DispatchSemaphore(value: MetalRideRenderer.maxInFlightFrames)
    public var framePacer = SoftwareFramePacer()
    public var softwareTargetFrameInterval: CFTimeInterval {
        get { framePacer.targetInterval }
        set {
            if abs(framePacer.targetInterval - newValue) > 1e-9 {
                framePacer.targetInterval = newValue
                framePacer.reset()
            }
        }
    }
    public private(set) var lastDrawCallbackMediaTime: CFTimeInterval = 0
    public private(set) var consecutiveDroppedInFlightFrames: Int = 0
    public private(set) var consecutiveNilDrawables: Int = 0

    public func configureFramePacing(mtkViewFPS: Int, softwareInterval: CFTimeInterval) {
        let tickInterval = 1.0 / Double(max(1, mtkViewFPS))
        if abs(framePacer.targetInterval - softwareInterval) > 1e-9 ||
           abs(framePacer.displayTickInterval - tickInterval) > 1e-9 {
            framePacer = SoftwareFramePacer(targetInterval: softwareInterval, displayTickInterval: tickInterval)
        }
    }

    /// Resolves `MTKView.preferredFramesPerSecond` to a clean hardware divisor of `screenMaxFPS` so
    /// macOS Full-Screen Direct-to-Display never desyncs on non-divisor caps (e.g., 40 FPS on a 60 Hz panel).
    public nonisolated static func resolveFramePacing(
        targetFPS: Int,
        screenMaxFPS: Int
    ) -> (mtkViewFPS: Int, softwareInterval: CFTimeInterval) {
        let clampedTarget = max(1, targetFPS)
        let refresh = screenMaxFPS >= 24 ? screenMaxFPS : 60
        if clampedTarget >= refresh {
            return (refresh, 0.0)
        }
        if refresh % clampedTarget == 0 {
            return (clampedTarget, 0.0)
        }
        var best = refresh
        for div in 1...refresh where refresh % div == 0 {
            let candidate = refresh / div
            if candidate >= clampedTarget && candidate < best {
                best = candidate
            }
        }
        return (best, 1.0 / Double(clampedTarget))
    }

    public init?(engine: RideEngine? = nil, loadCustomAssets: Bool = true) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue
        self.engine = engine

        do {
            let library = try device.makeLibrary(source: RideShaders.source, options: nil)
            guard let skyVert = library.makeFunction(name: "skyVertex"),
                  let skyFrag = library.makeFunction(name: "skyFragment"),
                  let worldVert = library.makeFunction(name: "worldVertex"),
                  let worldFrag = library.makeFunction(name: "worldFragment"),
                  let natureVert = library.makeFunction(name: "natureVertex"),
                  let natureFrag = library.makeFunction(name: "natureFragment"),
                  let wildlifeVert = library.makeFunction(name: "wildlifeVertex"),
                  let wildlifeFrag = library.makeFunction(name: "wildlifeFragment"),
                  let signVert = library.makeFunction(name: "sectionSignVertex"),
                  let signFrag = library.makeFunction(name: "sectionSignFragment"),
                  let shadowWorldVert = library.makeFunction(name: "shadowWorldVertex"),
                  let shadowNatureVert = library.makeFunction(name: "shadowNatureVertex"),
                  let shadowNatureFrag = library.makeFunction(name: "shadowNatureFragment"),
                  let shadowWildlifeVert = library.makeFunction(name: "shadowWildlifeVertex"),
                  let shadowSignVert = library.makeFunction(name: "shadowSignVertex"),
                  let postVert = library.makeFunction(name: "postProcessVertex"),
                  let gtaoFrag = library.makeFunction(name: "gtaoFragment"),
                  let gtaoBlurFrag = library.makeFunction(name: "gtaoBlurFragment"),
                  let ssCompositeFrag = library.makeFunction(name: "ssLightingCompositeFragment"),
                  let taaResolveFrag = library.makeFunction(name: "taaResolveFragment"),
                  let bloomPrefilterFrag = library.makeFunction(name: "bloomPrefilterFragment"),
                  let bloomDownsampleFrag = library.makeFunction(name: "bloomDownsampleFragment"),
                  let bloomUpsampleFrag = library.makeFunction(name: "bloomUpsampleFragment"),
                  let tonemapFrag = library.makeFunction(name: "tonemapFragment"),
                  let pbrStaticVert = library.makeFunction(name: "pbrStaticVertex"),
                  let pbrNatureVert = library.makeFunction(name: "pbrNatureVertex"),
                  let pbrWildlifeVert = library.makeFunction(name: "pbrWildlifeVertex"),
                  let pbrFrag = library.makeFunction(name: "pbrAssetFragment"),
                  let shadowPBRStaticVert = library.makeFunction(name: "shadowPBRStaticVertex"),
                  let shadowPBRNatureVert = library.makeFunction(name: "shadowPBRNatureVertex"),
                  let shadowPBRWildlifeVert = library.makeFunction(name: "shadowPBRWildlifeVertex"),
                  let shadowPBRMaskFrag = library.makeFunction(name: "shadowPBRAssetMaskFragment"),
                  let skyEffectsVert = library.makeFunction(name: "skyEffectsVertex"),
                  let skyEffectsVolFrag = library.makeFunction(name: "skyEffectsVolumetricFragment"),
                  let skyCloudRaymarchFrag = library.makeFunction(name: "skyCloudRaymarchFragment"),
                  let skyCloudCompositeFrag = library.makeFunction(name: "skyCloudCompositeFragment"),
                  let skyCloudNearOverlayFrag = library.makeFunction(name: "skyCloudNearOverlayFragment") else {
                return nil
            }

            let hdrPixelFormat: MTLPixelFormat = .rgba16Float
            let waterMaskFormat: MTLPixelFormat = .r8Unorm
            let displayPixelFormat: MTLPixelFormat = .bgra8Unorm
            let depthFormat: MTLPixelFormat = .depth32Float

            // World & Nature shared Swift MemoryLayout vertex descriptor
            let vDesc = MTLVertexDescriptor()
            vDesc.attributes[0].format = .float3
            vDesc.attributes[0].offset = MemoryLayout<RideVertex>.offset(of: \.position)!
            vDesc.attributes[0].bufferIndex = 0

            vDesc.attributes[1].format = .float3
            vDesc.attributes[1].offset = MemoryLayout<RideVertex>.offset(of: \.normal)!
            vDesc.attributes[1].bufferIndex = 0

            vDesc.attributes[2].format = .float4
            vDesc.attributes[2].offset = MemoryLayout<RideVertex>.offset(of: \.color)!
            vDesc.attributes[2].bufferIndex = 0

            vDesc.attributes[3].format = .float2
            vDesc.attributes[3].offset = MemoryLayout<RideVertex>.offset(of: \.uv)!
            vDesc.attributes[3].bufferIndex = 0

            vDesc.attributes[4].format = .float4
            vDesc.attributes[4].offset = MemoryLayout<RideVertex>.offset(of: \.extra)!
            vDesc.attributes[4].bufferIndex = 0

            vDesc.layouts[0].stride = MemoryLayout<RideVertex>.stride
            vDesc.layouts[0].stepFunction = .perVertex

            // USDZ / glTF 2.0 External PBR Asset Vertex Descriptor
            let pbrVDesc = MTLVertexDescriptor()
            pbrVDesc.attributes[0].format = .float3
            pbrVDesc.attributes[0].offset = MemoryLayout<PBRAssetVertex>.offset(of: \.position)!
            pbrVDesc.attributes[0].bufferIndex = 0
            pbrVDesc.attributes[1].format = .float3
            pbrVDesc.attributes[1].offset = MemoryLayout<PBRAssetVertex>.offset(of: \.normal)!
            pbrVDesc.attributes[1].bufferIndex = 0
            pbrVDesc.attributes[2].format = .float4
            pbrVDesc.attributes[2].offset = MemoryLayout<PBRAssetVertex>.offset(of: \.tangent)!
            pbrVDesc.attributes[2].bufferIndex = 0
            pbrVDesc.attributes[3].format = .float4
            pbrVDesc.attributes[3].offset = MemoryLayout<PBRAssetVertex>.offset(of: \.color)!
            pbrVDesc.attributes[3].bufferIndex = 0
            pbrVDesc.attributes[4].format = .float2
            pbrVDesc.attributes[4].offset = MemoryLayout<PBRAssetVertex>.offset(of: \.uv)!
            pbrVDesc.attributes[4].bufferIndex = 0
            pbrVDesc.layouts[0].stride = MemoryLayout<PBRAssetVertex>.stride
            pbrVDesc.layouts[0].stepFunction = .perVertex

            func makeScenePipelineSet(rasterSampleCount: Int) throws -> ScenePipelineSet {
                // Sky pipeline (HDR RGBA16Float + R8Unorm water mask; drawn LAST at far Z=0 for hardware early-Z!)
                let skyDesc = MTLRenderPipelineDescriptor()
                skyDesc.vertexFunction = skyVert
                skyDesc.fragmentFunction = skyFrag
                skyDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
                skyDesc.colorAttachments[1].pixelFormat = waterMaskFormat
                skyDesc.depthAttachmentPixelFormat = depthFormat
                skyDesc.rasterSampleCount = rasterSampleCount
                let sky = try device.makeRenderPipelineState(descriptor: skyDesc)

                let worldDesc = MTLRenderPipelineDescriptor()
                worldDesc.vertexFunction = worldVert
                worldDesc.fragmentFunction = worldFrag
                worldDesc.vertexDescriptor = vDesc
                worldDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
                worldDesc.colorAttachments[1].pixelFormat = waterMaskFormat
                worldDesc.depthAttachmentPixelFormat = depthFormat
                worldDesc.rasterSampleCount = rasterSampleCount
                let world = try device.makeRenderPipelineState(descriptor: worldDesc)

                let natureDesc = MTLRenderPipelineDescriptor()
                natureDesc.vertexFunction = natureVert
                natureDesc.fragmentFunction = natureFrag
                natureDesc.vertexDescriptor = vDesc
                natureDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
                natureDesc.colorAttachments[1].pixelFormat = waterMaskFormat
                natureDesc.depthAttachmentPixelFormat = depthFormat
                natureDesc.rasterSampleCount = rasterSampleCount
                natureDesc.isAlphaToCoverageEnabled = true
                natureDesc.isAlphaToOneEnabled = true
                let nature = try device.makeRenderPipelineState(descriptor: natureDesc)

                let wildlifeDesc = MTLRenderPipelineDescriptor()
                wildlifeDesc.vertexFunction = wildlifeVert
                wildlifeDesc.fragmentFunction = wildlifeFrag
                wildlifeDesc.vertexDescriptor = vDesc
                wildlifeDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
                wildlifeDesc.colorAttachments[1].pixelFormat = waterMaskFormat
                wildlifeDesc.depthAttachmentPixelFormat = depthFormat
                wildlifeDesc.rasterSampleCount = rasterSampleCount
                let wildlife = try device.makeRenderPipelineState(descriptor: wildlifeDesc)

                let signDesc = MTLRenderPipelineDescriptor()
                signDesc.vertexFunction = signVert
                signDesc.fragmentFunction = signFrag
                signDesc.vertexDescriptor = vDesc
                signDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
                signDesc.colorAttachments[1].pixelFormat = waterMaskFormat
                signDesc.depthAttachmentPixelFormat = depthFormat
                signDesc.rasterSampleCount = rasterSampleCount
                let sectionSign = try device.makeRenderPipelineState(descriptor: signDesc)

                func makePBRScenePipeline(vert: MTLFunction, alphaToCoverage: Bool) throws -> MTLRenderPipelineState {
                    let d = MTLRenderPipelineDescriptor()
                    d.vertexFunction = vert
                    d.fragmentFunction = pbrFrag
                    d.vertexDescriptor = pbrVDesc
                    d.colorAttachments[0].pixelFormat = hdrPixelFormat
                    d.colorAttachments[1].pixelFormat = waterMaskFormat
                    d.depthAttachmentPixelFormat = depthFormat
                    d.rasterSampleCount = rasterSampleCount
                    d.isAlphaToCoverageEnabled = alphaToCoverage
                    // Force stored HDR alpha = 1.0 on all PBR assets so masked foliage/fences never trigger the TAA rider mask (alpha = 0.0)
                    d.isAlphaToOneEnabled = true
                    return try device.makeRenderPipelineState(descriptor: d)
                }

                return ScenePipelineSet(
                    sampleCount: rasterSampleCount,
                    sky: sky,
                    world: world,
                    nature: nature,
                    wildlife: wildlife,
                    sectionSign: sectionSign,
                    pbrStatic: try makePBRScenePipeline(vert: pbrStaticVert, alphaToCoverage: false),
                    pbrNature: try makePBRScenePipeline(vert: pbrNatureVert, alphaToCoverage: true),
                    pbrWildlife: try makePBRScenePipeline(vert: pbrWildlifeVert, alphaToCoverage: false)
                )
            }

            let pipelines4x = try makeScenePipelineSet(rasterSampleCount: sampleCount)
            self.scenePipelines4x = pipelines4x
            self.scenePipelines2x = device.supportsTextureSampleCount(2)
                ? try makeScenePipelineSet(rasterSampleCount: 2)
                : pipelines4x

            // Screen-Space Ground-Truth AO (GTAO) + Bilateral Blur + Water SSR Composite Pipelines
            let gtaoDesc = MTLRenderPipelineDescriptor()
            gtaoDesc.vertexFunction = postVert
            gtaoDesc.fragmentFunction = gtaoFrag
            gtaoDesc.colorAttachments[0].pixelFormat = .rg16Float
            gtaoDesc.rasterSampleCount = 1
            self.gtaoPipeline = try device.makeRenderPipelineState(descriptor: gtaoDesc)

            let gtaoBlurDesc = MTLRenderPipelineDescriptor()
            gtaoBlurDesc.vertexFunction = postVert
            gtaoBlurDesc.fragmentFunction = gtaoBlurFrag
            gtaoBlurDesc.colorAttachments[0].pixelFormat = .rg16Float
            gtaoBlurDesc.rasterSampleCount = 1
            self.gtaoBlurPipeline = try device.makeRenderPipelineState(descriptor: gtaoBlurDesc)

            let ssCompDesc = MTLRenderPipelineDescriptor()
            ssCompDesc.vertexFunction = postVert
            ssCompDesc.fragmentFunction = ssCompositeFrag
            ssCompDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            ssCompDesc.rasterSampleCount = 1
            self.ssLightingCompositePipeline = try device.makeRenderPipelineState(descriptor: ssCompDesc)

            // True 3D Volumetric Cloudscape Pipelines (Half-Res Raymarch -> Full-Res Bilateral Composite -> Near Whiteout + Translucent Effects/Wings)
            let cloudRayDesc = MTLRenderPipelineDescriptor()
            cloudRayDesc.vertexFunction = postVert
            cloudRayDesc.fragmentFunction = skyCloudRaymarchFrag
            cloudRayDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            cloudRayDesc.colorAttachments[1].pixelFormat = .r32Float
            cloudRayDesc.rasterSampleCount = 1
            self.skyCloudRaymarchPipeline = try device.makeRenderPipelineState(descriptor: cloudRayDesc)

            let cloudCompDesc = MTLRenderPipelineDescriptor()
            cloudCompDesc.vertexFunction = postVert
            cloudCompDesc.fragmentFunction = skyCloudCompositeFrag
            cloudCompDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            cloudCompDesc.rasterSampleCount = 1
            self.skyCloudCompositePipeline = try device.makeRenderPipelineState(descriptor: cloudCompDesc)

            let cloudNearDesc = MTLRenderPipelineDescriptor()
            cloudNearDesc.vertexFunction = postVert
            cloudNearDesc.fragmentFunction = skyCloudNearOverlayFrag
            cloudNearDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            cloudNearDesc.colorAttachments[0].isBlendingEnabled = true
            // Hardware premultiplied radiative transfer: dstRGB = nearRGB + dstRGB * nearT; preserve rider TAA alpha!
            cloudNearDesc.colorAttachments[0].sourceRGBBlendFactor = .one
            cloudNearDesc.colorAttachments[0].destinationRGBBlendFactor = .sourceAlpha
            cloudNearDesc.colorAttachments[0].rgbBlendOperation = .add
            cloudNearDesc.colorAttachments[0].sourceAlphaBlendFactor = .zero
            cloudNearDesc.colorAttachments[0].destinationAlphaBlendFactor = .one
            cloudNearDesc.colorAttachments[0].alphaBlendOperation = .add
            cloudNearDesc.rasterSampleCount = 1
            self.skyCloudNearOverlayPipeline = try device.makeRenderPipelineState(descriptor: cloudNearDesc)

            let skyFxVolDesc = MTLRenderPipelineDescriptor()
            skyFxVolDesc.vertexFunction = skyEffectsVert
            skyFxVolDesc.fragmentFunction = skyEffectsVolFrag
            skyFxVolDesc.vertexDescriptor = vDesc
            skyFxVolDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            skyFxVolDesc.colorAttachments[0].isBlendingEnabled = true
            skyFxVolDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            skyFxVolDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            skyFxVolDesc.colorAttachments[0].rgbBlendOperation = .add
            skyFxVolDesc.colorAttachments[0].sourceAlphaBlendFactor = .zero
            skyFxVolDesc.colorAttachments[0].destinationAlphaBlendFactor = .one
            skyFxVolDesc.colorAttachments[0].alphaBlendOperation = .add
            skyFxVolDesc.depthAttachmentPixelFormat = depthFormat
            skyFxVolDesc.rasterSampleCount = 1
            self.skyEffectsVolumetricPipeline = try device.makeRenderPipelineState(descriptor: skyFxVolDesc)

            // Translucent Gossamer wing sails attenuate destination HDR alpha so TAA tracks wing motion via riderReprojMatrix!
            skyFxVolDesc.colorAttachments[0].sourceAlphaBlendFactor = .zero
            skyFxVolDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            self.skyWingsVolumetricPipeline = try device.makeRenderPipelineState(descriptor: skyFxVolDesc)

            // HDR Post-Process Pipelines (Depth-Reprojected TAA + Dual-Kawase Bloom + Fitted ACES Filmic Tonemap)
            let taaDesc = MTLRenderPipelineDescriptor()
            taaDesc.vertexFunction = postVert
            taaDesc.fragmentFunction = taaResolveFrag
            taaDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            taaDesc.rasterSampleCount = 1
            self.taaResolvePipeline = try device.makeRenderPipelineState(descriptor: taaDesc)

            let prefilterDesc = MTLRenderPipelineDescriptor()
            prefilterDesc.vertexFunction = postVert
            prefilterDesc.fragmentFunction = bloomPrefilterFrag
            prefilterDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            prefilterDesc.rasterSampleCount = 1
            self.bloomPrefilterPipeline = try device.makeRenderPipelineState(descriptor: prefilterDesc)

            let downsampleDesc = MTLRenderPipelineDescriptor()
            downsampleDesc.vertexFunction = postVert
            downsampleDesc.fragmentFunction = bloomDownsampleFrag
            downsampleDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            downsampleDesc.rasterSampleCount = 1
            self.bloomDownsamplePipeline = try device.makeRenderPipelineState(descriptor: downsampleDesc)

            let upsampleDesc = MTLRenderPipelineDescriptor()
            upsampleDesc.vertexFunction = postVert
            upsampleDesc.fragmentFunction = bloomUpsampleFrag
            upsampleDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            upsampleDesc.colorAttachments[0].isBlendingEnabled = true
            upsampleDesc.colorAttachments[0].sourceRGBBlendFactor = .one
            upsampleDesc.colorAttachments[0].destinationRGBBlendFactor = .one
            upsampleDesc.colorAttachments[0].rgbBlendOperation = .add
            upsampleDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
            upsampleDesc.colorAttachments[0].destinationAlphaBlendFactor = .zero
            upsampleDesc.colorAttachments[0].alphaBlendOperation = .add
            upsampleDesc.rasterSampleCount = 1
            self.bloomUpsamplePipeline = try device.makeRenderPipelineState(descriptor: upsampleDesc)

            let tonemapDesc = MTLRenderPipelineDescriptor()
            tonemapDesc.vertexFunction = postVert
            tonemapDesc.fragmentFunction = tonemapFrag
            tonemapDesc.colorAttachments[0].pixelFormat = displayPixelFormat
            tonemapDesc.rasterSampleCount = 1
            self.tonemapPipeline = try device.makeRenderPipelineState(descriptor: tonemapDesc)

            // Depth-only directional sun shadow map pipelines (single-sample)
            let shadowWorldDesc = MTLRenderPipelineDescriptor()
            shadowWorldDesc.vertexFunction = shadowWorldVert
            shadowWorldDesc.fragmentFunction = nil
            shadowWorldDesc.vertexDescriptor = vDesc
            shadowWorldDesc.depthAttachmentPixelFormat = depthFormat
            shadowWorldDesc.rasterSampleCount = 1
            self.shadowWorldPipeline = try device.makeRenderPipelineState(descriptor: shadowWorldDesc)

            let shadowNatureDesc = MTLRenderPipelineDescriptor()
            shadowNatureDesc.vertexFunction = shadowNatureVert
            shadowNatureDesc.fragmentFunction = shadowNatureFrag
            shadowNatureDesc.vertexDescriptor = vDesc
            shadowNatureDesc.depthAttachmentPixelFormat = depthFormat
            shadowNatureDesc.rasterSampleCount = 1
            self.shadowNaturePipeline = try device.makeRenderPipelineState(descriptor: shadowNatureDesc)

            // Fast depth-only instanced nature shadow pipeline (fragmentFunction = nil -> full Apple GPU HSR for far cascade & boulders!)
            let shadowNatureOpaqueDesc = MTLRenderPipelineDescriptor()
            shadowNatureOpaqueDesc.vertexFunction = shadowNatureVert
            shadowNatureOpaqueDesc.fragmentFunction = nil
            shadowNatureOpaqueDesc.vertexDescriptor = vDesc
            shadowNatureOpaqueDesc.depthAttachmentPixelFormat = depthFormat
            shadowNatureOpaqueDesc.rasterSampleCount = 1
            self.shadowNatureOpaquePipeline = try device.makeRenderPipelineState(descriptor: shadowNatureOpaqueDesc)

            let shadowWildlifeDesc = MTLRenderPipelineDescriptor()
            shadowWildlifeDesc.vertexFunction = shadowWildlifeVert
            shadowWildlifeDesc.fragmentFunction = nil
            shadowWildlifeDesc.vertexDescriptor = vDesc
            shadowWildlifeDesc.depthAttachmentPixelFormat = depthFormat
            shadowWildlifeDesc.rasterSampleCount = 1
            self.shadowWildlifePipeline = try device.makeRenderPipelineState(descriptor: shadowWildlifeDesc)

            let shadowSignDesc = MTLRenderPipelineDescriptor()
            shadowSignDesc.vertexFunction = shadowSignVert
            shadowSignDesc.fragmentFunction = nil
            shadowSignDesc.vertexDescriptor = vDesc
            shadowSignDesc.depthAttachmentPixelFormat = depthFormat
            shadowSignDesc.rasterSampleCount = 1
            self.shadowSignPipeline = try device.makeRenderPipelineState(descriptor: shadowSignDesc)

            func makePBRShadowPipeline(vert: MTLFunction, frag: MTLFunction?) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = vert
                d.fragmentFunction = frag
                d.vertexDescriptor = pbrVDesc
                d.depthAttachmentPixelFormat = depthFormat
                d.rasterSampleCount = 1
                return try device.makeRenderPipelineState(descriptor: d)
            }

            self.shadowPBRStaticOpaquePipeline = try makePBRShadowPipeline(vert: shadowPBRStaticVert, frag: nil)
            self.shadowPBRStaticMaskPipeline = try makePBRShadowPipeline(vert: shadowPBRStaticVert, frag: shadowPBRMaskFrag)
            self.shadowPBRNatureOpaquePipeline = try makePBRShadowPipeline(vert: shadowPBRNatureVert, frag: nil)
            self.shadowPBRNatureMaskPipeline = try makePBRShadowPipeline(vert: shadowPBRNatureVert, frag: shadowPBRMaskFrag)
            self.shadowPBRWildlifeOpaquePipeline = try makePBRShadowPipeline(vert: shadowPBRWildlifeVert, frag: nil)
            self.shadowPBRWildlifeMaskPipeline = try makePBRShadowPipeline(vert: shadowPBRWildlifeVert, frag: shadowPBRMaskFrag)

            guard let defaultTex = PBRAssetDefaultTextures(device: device),
                  let fallbackJersey = CustomJerseyTextureBuilder.makeFallbackTexture(device: device) else { return nil }
            self.pbrDefaultTextures = defaultTex
            self.fallbackJerseyTexture = fallbackJersey
            self.worldPBRTextures = WorldPBRTextureLibrary(device: device, commandQueue: commandQueue)

            guard let skyCloudVolumes = SkyCloudVolumes(device: device, library: library, queue: queue) else { return nil }
            self.skyCloudVolumes = skyCloudVolumes

            guard let kelpRenderer = KelpWorldRenderer(
                device: device,
                library: library,
                vertexDescriptor: vDesc,
                hdrPixelFormat: hdrPixelFormat,
                waterMaskFormat: waterMaskFormat,
                depthFormat: depthFormat,
                sampleCount4x: sampleCount
            ) else { return nil }
            self.kelpRenderer = kelpRenderer

            let shadowTexDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: depthFormat,
                width: shadowMapSize,
                height: shadowMapSize,
                mipmapped: false
            )
            shadowTexDesc.textureType = .type2DArray
            shadowTexDesc.arrayLength = ShadowCascadeBuilder.cascadeCount
            shadowTexDesc.usage = [.renderTarget, .shaderRead]
            shadowTexDesc.storageMode = .private
            guard let shadowTex = device.makeTexture(descriptor: shadowTexDesc) else { return nil }
            self.shadowMapTexture = shadowTex

            // Sky runs LAST in Reversed-Z at far plane z = 0.0 -> .equal rejects 100% of covered world/foliage/rider samples in hardware!
            let skyDepthDesc = MTLDepthStencilDescriptor()
            skyDepthDesc.depthCompareFunction = .equal
            skyDepthDesc.isDepthWriteEnabled = false
            guard let skyDS = device.makeDepthStencilState(descriptor: skyDepthDesc) else { return nil }
            self.skyDepthState = skyDS

            // Translucent sky waterfalls, thermal spirals, jet streams & glider wing sails: read Reversed-Z depth, never overwrite!
            let skyFxDepthDesc = MTLDepthStencilDescriptor()
            skyFxDepthDesc.depthCompareFunction = .greaterEqual
            skyFxDepthDesc.isDepthWriteEnabled = false
            guard let skyFxDS = device.makeDepthStencilState(descriptor: skyFxDepthDesc) else { return nil }
            self.skyEffectsDepthState = skyFxDS

            // Reversed-Z depth state for main camera passes (near = 1.0, far = 0.0 -> far superior float32 depth precision at long range)
            let worldDepthDesc = MTLDepthStencilDescriptor()
            worldDepthDesc.depthCompareFunction = .greaterEqual
            worldDepthDesc.isDepthWriteEnabled = true
            guard let worldDS = device.makeDepthStencilState(descriptor: worldDepthDesc) else { return nil }
            self.worldDepthState = worldDS

            // Linear orthographic depth state for directional shadow map cascades (near = 0.0, far = 1.0)
            let shadowDepthDesc = MTLDepthStencilDescriptor()
            shadowDepthDesc.depthCompareFunction = .lessEqual
            shadowDepthDesc.isDepthWriteEnabled = true
            guard let shadowDS = device.makeDepthStencilState(descriptor: shadowDepthDesc) else { return nil }
            self.shadowDepthState = shadowDS

            var zeroObs = SIMD4<Float>(0, 0, 0, 0)
            guard let emptyObsBuf = device.makeBuffer(
                bytes: &zeroObs,
                length: MemoryLayout<SIMD4<Float>>.stride,
                options: .storageModeShared
            ) else { return nil }
            self.emptyWaterObstacleBuffer = emptyObsBuf

            var idBones = [simd_float4x4](repeating: matrix_identity_float4x4, count: LandAnimalRigSolver.boneCount)
            guard let idBoneBuf = device.makeBuffer(
                bytes: &idBones,
                length: idBones.count * MemoryLayout<simd_float4x4>.stride,
                options: .storageModeShared
            ) else { return nil }
            self.identityRigBoneBuffer = idBoneBuf
        } catch {
            NSLog("Ride Metal pipeline init error: \(error)")
            return nil
        }

        super.init()
        uploadNatureArchetypes()
        uploadWildlifeArchetypes()
        if loadCustomAssets {
            reloadCustomAssetsAsync()
            reloadAssetsObserver = NotificationCenter.default.addObserver(
                forName: Self.reloadAssetsNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.reloadCustomAssetsAsync()
                }
            }
        }
    }

    deinit {
        if let observer = reloadAssetsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public static let reloadAssetsNotification = Notification.Name("RideReloadCustomPBRAssets")

    public var loadedCustomAssetSlots: Set<AssetSlot> {
        Set(pbrAssets.keys)
    }

    /// Parses and normalizes external USDZ / glTF assets off the main thread, then uploads GPU textures on MainActor.
    public func reloadCustomAssetsAsync(searchDirectories: [URL]? = nil) {
        let entries = AssetCatalog.discoverAssets(searchDirectories: searchDirectories)
        guard !entries.isEmpty else {
            pbrAssets = [:]
            return
        }
        Task.detached(priority: .utility) { [weak self] in
            var decoded: [(AssetSlot, PBRModelData, Float)] = []
            for (slot, entry) in entries {
                do {
                    let raw = try PBRAssetLoader.loadModel(from: entry.url)
                    let normalized = raw.normalized(
                        targetHeight: entry.targetHeight,
                        yawDegrees: entry.yawDegrees,
                        yOffset: entry.yOffset,
                        groundAlign: slot.groundAlign
                    )
                    decoded.append((slot, normalized, entry.hueVariation))
                } catch {
                    NSLog("Ride PBR asset load failed for slot '\(slot.rawValue)' (\(entry.url.lastPathComponent)): \(error)")
                }
            }
            let finished = decoded
            await MainActor.run { [weak self] in
                guard let self else { return }
                var uploaded: [AssetSlot: PBRAssetGPUModel] = [:]
                for (slot, model, hueVar) in finished {
                    do {
                        uploaded[slot] = try PBRAssetLoader.uploadToGPU(
                            model: model,
                            device: self.device,
                            defaults: self.pbrDefaultTextures,
                            hueVariation: hueVar
                        )
                    } catch {
                        NSLog("Ride PBR GPU upload failed for slot '\(slot.rawValue)': \(error)")
                    }
                }
                self.pbrAssets = uploaded
            }
        }
    }

    /// Synchronously scans `AssetCatalog` directories and uploads any `.usdz`, `.glb`, `.gltf`, `.usda`, `.usdc`, or `.obj` overrides.
    @discardableResult
    public func reloadCustomAssets(searchDirectories: [URL]? = nil) -> Int {
        let entries = AssetCatalog.discoverAssets(searchDirectories: searchDirectories)
        var loaded: [AssetSlot: PBRAssetGPUModel] = [:]
        for (slot, entry) in entries {
            do {
                let raw = try PBRAssetLoader.loadModel(from: entry.url)
                let normalized = raw.normalized(
                    targetHeight: entry.targetHeight,
                    yawDegrees: entry.yawDegrees,
                    yOffset: entry.yOffset,
                    groundAlign: slot.groundAlign
                )
                let gpuModel = try PBRAssetLoader.uploadToGPU(
                    model: normalized,
                    device: device,
                    defaults: pbrDefaultTextures,
                    hueVariation: entry.hueVariation
                )
                loaded[slot] = gpuModel
            } catch {
                NSLog("Ride PBR asset load failed for slot '\(slot.rawValue)' (\(entry.url.lastPathComponent)): \(error)")
            }
        }
        pbrAssets = loaded
        return loaded.count
    }

    /// Programmatically uploads and binds a loaded `PBRModelData` onto a semantic `AssetSlot`.
    public func installCustomAsset(_ model: PBRModelData, for slot: AssetSlot, hueVariation: Float? = nil) throws {
        let normalized = model.normalized(
            targetHeight: slot.defaultTargetHeight,
            yawDegrees: 0,
            yOffset: 0,
            groundAlign: slot.groundAlign
        )
        let gpuModel = try PBRAssetLoader.uploadToGPU(
            model: normalized,
            device: device,
            defaults: pbrDefaultTextures,
            hueVariation: hueVariation ?? slot.defaultHueVariation
        )
        pbrAssets[slot] = gpuModel
    }

    public func clearCustomAsset(for slot: AssetSlot) {
        pbrAssets.removeValue(forKey: slot)
    }

    private func uploadWildlifeArchetypes() {
        let arch = WildlifeSystem.buildArchetypes()
        var uploaded: [WildlifeSpecies: (buffer: MTLBuffer, count: Int)] = [:]
        for species in WildlifeSpecies.allCases {
            guard let verts = arch.meshes[species], !verts.isEmpty else { continue }
            if let buf = device.makeBuffer(
                bytes: verts,
                length: verts.count * MemoryLayout<RideVertex>.stride,
                options: .storageModeShared
            ) {
                uploaded[species] = (buf, verts.count)
            }
        }
        wildlifeMeshes = uploaded
    }

    private func uploadNatureArchetypes() {
        let arch = NatureMeshBuilder.buildArchetypes()
        func makeVBuf(_ verts: [RideVertex]) -> (MTLBuffer?, Int) {
            guard !verts.isEmpty else { return (nil, 0) }
            let buf = device.makeBuffer(
                bytes: verts,
                length: verts.count * MemoryLayout<RideVertex>.stride,
                options: .storageModeShared
            )
            return (buf, verts.count)
        }
        (coniferMeshBuffer, coniferMeshCount) = makeVBuf(arch.coniferVertices)
        coniferVariantMeshes = arch.coniferVariants.map { makeVBuf($0) }
        (broadleafMeshBuffer, broadleafMeshCount) = makeVBuf(arch.broadleafVertices)
        broadleafVariantMeshes = arch.broadleafVariants.map { makeVBuf($0) }
        (birchMeshBuffer, birchMeshCount) = makeVBuf(arch.birchVertices)
        birchVariantMeshes = arch.birchVariants.map { makeVBuf($0) }
        (fernMeshBuffer, fernMeshCount) = makeVBuf(arch.fernShrubVertices)
        (grassMeshBuffer, grassMeshCount) = makeVBuf(arch.grassClumpVertices)
        (lupineMeshBuffer, lupineMeshCount) = makeVBuf(arch.lupineVertices)
        (wildflowerMeshBuffer, wildflowerMeshCount) = makeVBuf(arch.wildflowerVertices)
        (shrubMeshBuffer, shrubMeshCount) = makeVBuf(arch.shrubVertices)
        (groundCoverMeshBuffer, groundCoverMeshCount) = makeVBuf(arch.groundCoverVertices)
        (boulderMeshBuffer, boulderMeshCount) = makeVBuf(arch.boulderVertices)
    }

    private func makeNatureWorldBuffers(from data: NatureCourseData, version: Int) -> NatureWorldBuffers {
        var out = NatureWorldBuffers()
        out.worldVertexCount = data.worldVertices.count
        if out.worldVertexCount > 0 {
            out.worldVertexBuffer = device.makeBuffer(
                bytes: data.worldVertices,
                length: out.worldVertexCount * MemoryLayout<RideVertex>.stride,
                options: .storageModeShared
            )
        }
        if !data.terrainMesh.vertices.isEmpty && !data.terrainMesh.indices.isEmpty {
            out.terrainVertexBuffer = device.makeBuffer(
                bytes: data.terrainMesh.vertices,
                length: data.terrainMesh.vertices.count * MemoryLayout<RideVertex>.stride,
                options: .storageModeShared
            )
            out.terrainIndexBuffer = device.makeBuffer(
                bytes: data.terrainMesh.indices,
                length: data.terrainMesh.indices.count * MemoryLayout<UInt32>.stride,
                options: .storageModeShared
            )
            out.terrainRingDistances = data.terrainMesh.ringDistances
            out.terrainIndicesPerRingStrip = data.terrainMesh.indicesPerRingStrip
        }
        if !data.roadMesh.vertices.isEmpty && !data.roadMesh.indices.isEmpty {
            out.roadVertexBuffer = device.makeBuffer(
                bytes: data.roadMesh.vertices,
                length: data.roadMesh.vertices.count * MemoryLayout<RideVertex>.stride,
                options: .storageModeShared
            )
            out.roadIndexBuffer = device.makeBuffer(
                bytes: data.roadMesh.indices,
                length: data.roadMesh.indices.count * MemoryLayout<UInt32>.stride,
                options: .storageModeShared
            )
            out.roadRingDistances = data.roadMesh.ringDistances
            out.roadIndicesPerRingStrip = data.roadMesh.indicesPerRingStrip
        }
        if !data.waterMesh.vertices.isEmpty && !data.waterMesh.indices.isEmpty {
            out.waterVertexBuffer = device.makeBuffer(
                bytes: data.waterMesh.vertices,
                length: data.waterMesh.vertices.count * MemoryLayout<RideVertex>.stride,
                options: .storageModeShared
            )
            out.waterIndexBuffer = device.makeBuffer(
                bytes: data.waterMesh.indices,
                length: data.waterMesh.indices.count * MemoryLayout<UInt32>.stride,
                options: .storageModeShared
            )
            if !data.waterMesh.obstacles.isEmpty {
                out.waterObstacleBuffer = device.makeBuffer(
                    bytes: data.waterMesh.obstacles,
                    length: data.waterMesh.obstacles.count * MemoryLayout<SIMD4<Float>>.stride,
                    options: .storageModeShared
                )
            }
            out.waterChunks = data.waterMesh.chunks
        }

        func makeIBuf(_ instances: [NatureInstance]) -> (MTLBuffer?, [Float]) {
            guard !instances.isEmpty else { return (nil, []) }
            let buf = device.makeBuffer(
                bytes: instances,
                length: instances.count * MemoryLayout<NatureInstance>.stride,
                options: .storageModeShared
            )
            return (buf, instances.map { $0.params.w })
        }
        func makeVariantIBufs(_ instances: [NatureInstance], variantCount: Int) -> [(MTLBuffer?, [Float])] {
            let buckets = Self.partitionVariantInstances(instances, variantCount: variantCount)
            return buckets.map { makeIBuf($0) }
        }
        out.coniferVariantBuffers = makeVariantIBufs(data.coniferInstances, variantCount: max(1, coniferVariantMeshes.count))
        out.broadleafVariantBuffers = makeVariantIBufs(data.broadleafInstances, variantCount: max(1, broadleafVariantMeshes.count))
        out.birchVariantBuffers = makeVariantIBufs(data.birchInstances, variantCount: max(1, birchVariantMeshes.count))
        (out.fernInstBuffer, out.fernDistances) = makeIBuf(data.fernInstances)
        (out.grassInstBuffer, out.grassDistances) = makeIBuf(data.grassInstances)
        (out.lupineInstBuffer, out.lupineDistances) = makeIBuf(data.lupineInstances)
        (out.wildflowerInstBuffer, out.wildflowerDistances) = makeIBuf(data.wildflowerInstances)
        (out.shrubInstBuffer, out.shrubDistances) = makeIBuf(data.shrubInstances)
        (out.groundCoverInstBuffer, out.groundCoverDistances) = makeIBuf(data.groundCoverInstances)
        (out.boulderInstBuffer, out.boulderDistances) = makeIBuf(data.boulderInstances)

        for species in WildlifeSpecies.allCases {
            // Dynamic corvid flocks & terrain-walking ground wildlife stream per-frame via triple-buffered shared rings
            if species.isDynamicFlock || species.isDynamicGroundWalker { continue }
            guard let instances = data.wildlife.instances[species], !instances.isEmpty else { continue }
            if let buf = device.makeBuffer(
                bytes: instances,
                length: instances.count * MemoryLayout<WildlifeInstance>.stride,
                options: .storageModeShared
            ) {
                out.wildlifeInstances[species] = (buf, instances.map { $0.motionParams.w })
            }
        }
        out.flockPlans = data.wildlife.flockPlans
        out.walkerPlans = data.wildlife.walkerPlans
        out.wildlifeTerrainQuery = data.wildlife.terrainQuery

        out.uploadedCourseVersion = version
        return out
    }

    private func uploadNatureCourse(_ course: Course, version: Int) {
        let data = NatureMeshBuilder.buildCourseData(course: course)
        forestValleyBuffers = makeNatureWorldBuffers(from: data, version: version)
        forestFlockSimulator.reset()
        forestGroundSimulator.reset()
    }

    private func uploadAlpineHighCourse(_ course: Course, version: Int) {
        let data = AlpineHighMeshBuilder.buildCourseData(course: course)
        alpineHighBuffers = makeNatureWorldBuffers(from: data, version: version)
        alpineFlockSimulator.reset()
        alpineGroundSimulator.reset()
    }

    private func uploadRiverValleyCourse(_ course: Course, version: Int, snapshotKey: String? = nil) {
        let built = RiverValleyMeshBuilder.build(for: course)
        riverValleyBackdrop = RiverValleyBackdrop(terrain: built.terrain)
        var buffers = makeNatureWorldBuffers(from: built.data, version: version)
        buffers.adaptedCourse = built.adaptedCourse
        buffers.snapshotCourseKey = snapshotKey
        riverValleyBuffers = buffers
        riverFlockSimulator.reset()
        riverGroundSimulator.reset()
    }

    private func uploadSkyIslandsCourse(_ course: Course, version: Int, snapshotKey: String? = nil) {
        skyForecastLiftFilter.reset()
        let coniferVarCount = max(1, coniferVariantMeshes.count)
        let broadleafVarCount = max(1, broadleafVariantMeshes.count)
        let birchVarCount = max(1, birchVariantMeshes.count)
        let built = SkyIslandsMeshBuilder.build(
            for: course,
            coniferVariantCount: coniferVarCount,
            broadleafVariantCount: broadleafVarCount,
            birchVariantCount: birchVarCount
        )
        var buffers = makeNatureWorldBuffers(from: built.data, version: version)
        buffers.snapshotCourseKey = snapshotKey

        func makeOrderedVariantBufs(_ buckets: [[NatureInstance]]) -> [(MTLBuffer?, [Float])] {
            buckets.map { instances in
                guard !instances.isEmpty else { return (nil, []) }
                let buf = device.makeBuffer(
                    bytes: instances,
                    length: instances.count * MemoryLayout<NatureInstance>.stride,
                    options: .storageModeShared
                )
                return (buf, instances.map { $0.params.w })
            }
        }
        buffers.coniferVariantBuffers = makeOrderedVariantBufs(built.coniferVariantInstances)
        buffers.broadleafVariantBuffers = makeOrderedVariantBufs(built.broadleafVariantInstances)
        buffers.birchVariantBuffers = makeOrderedVariantBufs(built.birchVariantInstances)

        skyIslandsBuffers = buffers
        skyIslandsField = built.field
        skyIslandFloraSlices = built.islandFloraSlices

        if !built.islandVertices.isEmpty {
            skyIslandVertexBuffer = device.makeBuffer(
                bytes: built.islandVertices,
                length: built.islandVertices.count * MemoryLayout<RideVertex>.stride,
                options: .storageModeShared
            )
        } else {
            skyIslandVertexBuffer = nil
        }
        skyOutcrops = SkyIslandOutcrops()
        skyIslandChunks = built.islandChunks

        if !built.islandFarLODVertices.isEmpty {
            skyIslandFarLODVertexBuffer = device.makeBuffer(
                bytes: built.islandFarLODVertices,
                length: built.islandFarLODVertices.count * MemoryLayout<RideVertex>.stride,
                options: .storageModeShared
            )
        } else {
            skyIslandFarLODVertexBuffer = nil
        }
        skyIslandFarLODChunks = built.islandFarLODChunks
        skyIslandFarLODActiveIndices.removeAll(keepingCapacity: true)
        lastSkyIslandNearDrawCount = 0
        lastSkyIslandFarDrawCount = 0

        if !built.effectsVertices.isEmpty {
            skyEffectsVertexBuffer = device.makeBuffer(
                bytes: built.effectsVertices,
                length: built.effectsVertices.count * MemoryLayout<RideVertex>.stride,
                options: .storageModeShared
            )
        } else {
            skyEffectsVertexBuffer = nil
        }
        skyIslandWaterChunks = built.islandWaterChunks
        skyEffectsChunks = built.effectsChunks
        skyIslandsFlockSimulator.reset()
        skyIslandsGroundSimulator.reset()
    }

    private static func snapshotCourseKey(for course: Course) -> String {
        var hash: UInt64 = 14695981039346656037
        @inline(__always) func mix(_ v: UInt64) {
            hash ^= v
            hash &*= 1099511628211
        }
        @inline(__always) func mixString(_ s: String) {
            for b in s.utf8 { mix(UInt64(b)) }
            mix(0xFF)
        }
        mixString(course.workout.id.uuidString)
        mixString(course.workout.name)
        mix(course.sampleStep.bitPattern)
        mix(UInt64(course.samples.count))
        mix(course.totalDistance.bitPattern)
        mix(course.workoutEndDistance.bitPattern)
        for iv in course.workout.intervals {
            mix(iv.duration.bitPattern)
            mix(iv.startPowerFraction.bitPattern)
            mix(iv.endPowerFraction.bitPattern)
            mixString(iv.name)
        }
        return String(format: "%016llx", hash)
    }

    private func ensureDynamicFlockBuffer(for species: WildlifeSpecies, instanceCount: Int) -> MTLBuffer? {
        guard instanceCount > 0 else { return nil }
        let needed = max(instanceCount, 64)
        var entry = dynamicFlockRings[species] ?? (buffers: [], capacity: 0, ringIndex: 0)
        if entry.buffers.count < 3 || needed > entry.capacity {
            let allocCount = Int(Double(needed) * 1.35)
            let byteLen = allocCount * MemoryLayout<WildlifeInstance>.stride
            var bufs: [MTLBuffer] = []
            for _ in 0..<3 {
                guard let b = device.makeBuffer(length: byteLen, options: .storageModeShared) else { return nil }
                bufs.append(b)
            }
            entry = (buffers: bufs, capacity: allocCount, ringIndex: 0)
        }
        let buf = entry.buffers[entry.ringIndex % entry.buffers.count]
        entry.ringIndex = (entry.ringIndex + 1) % entry.buffers.count
        dynamicFlockRings[species] = entry
        return buf
    }

    private func ensureDynamicRigBoneBuffer(for species: WildlifeSpecies, matrixCount: Int) -> MTLBuffer? {
        guard matrixCount > 0 else { return nil }
        let needed = max(matrixCount, LandAnimalRigSolver.boneCount * 16)
        var entry = dynamicRigBoneRings[species] ?? (buffers: [], capacity: 0, ringIndex: 0)
        if entry.buffers.count < 3 || needed > entry.capacity {
            let allocCount = Int(Double(needed) * 1.35)
            let byteLen = allocCount * MemoryLayout<simd_float4x4>.stride
            var bufs: [MTLBuffer] = []
            for _ in 0..<3 {
                guard let b = device.makeBuffer(length: byteLen, options: .storageModeShared) else { return nil }
                bufs.append(b)
            }
            entry = (buffers: bufs, capacity: allocCount, ringIndex: 0)
        }
        let buf = entry.buffers[entry.ringIndex % entry.buffers.count]
        entry.ringIndex = (entry.ringIndex + 1) % entry.buffers.count
        dynamicRigBoneRings[species] = entry
        return buf
    }

    private func ensureSectionSigns(
        course: Course,
        version: Int,
        usesValleyCourse: Bool,
        snapshotKey: String? = nil,
        ftp: Double,
        intensityBias: Double,
        ergMode: ErgControlMode,
        unitSystem: MeasurementUnitSystem = .metric
    ) {
        let cacheKey = SignCacheKey(
            ftpTenths: Int((ftp * 10.0).rounded()),
            biasPercent: Int((intensityBias * 100.0).rounded()),
            ergMode: ergMode,
            unitSystem: unitSystem
        )
        let isSnapshot = (version == -999)
        let geometryChanged = uploadedSignCourseVersion != version
            || uploadedSignUsesValleyCourse != usesValleyCourse
            || (isSnapshot && uploadedSignSnapshotKey != snapshotKey)
        let now = CACurrentMediaTime()
        if geometryChanged {
            let mesh = SectionSignBuilder.buildMesh(gates: course.gates)
            signVertexCount = mesh.vertices.count
            signGateSpans = mesh.gateSpans
            if signVertexCount > 0 {
                signVertexBuffer = device.makeBuffer(
                    bytes: mesh.vertices,
                    length: signVertexCount * MemoryLayout<RideVertex>.stride,
                    options: .storageModeShared
                )
            } else {
                signVertexBuffer = nil
            }
            signTextureArray = SectionSignBuilder.buildTextureArray(
                device: device,
                commandQueue: commandQueue,
                gates: course.gates,
                ftp: ftp,
                intensityBias: intensityBias,
                ergControlMode: ergMode,
                unitSystem: unitSystem
            )
            uploadedSignCourseVersion = version
            uploadedSignUsesValleyCourse = usesValleyCourse
            uploadedSignSnapshotKey = snapshotKey
            uploadedSignCacheKey = cacheKey
            lastSignTextureRebuildMediaTime = now
        } else if Self.shouldRebuildSignTextures(
            geometryChanged: false,
            isSnapshot: isSnapshot,
            previousKey: uploadedSignCacheKey,
            newKey: cacheKey,
            now: now,
            lastRebuildTime: lastSignTextureRebuildMediaTime
        ) {
            signTextureArray = SectionSignBuilder.buildTextureArray(
                device: device,
                commandQueue: commandQueue,
                gates: course.gates,
                ftp: ftp,
                intensityBias: intensityBias,
                ergControlMode: ergMode,
                unitSystem: unitSystem
            )
            uploadedSignCacheKey = cacheKey
            lastSignTextureRebuildMediaTime = now
        }
    }

    public func configure(view: MTKView) {
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .invalid
        view.sampleCount = 1
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 60
        view.clearColor = MTLClearColor(red: 0.03, green: 0.02, blue: 0.08, alpha: 1.0)
        if let metalLayer = view.layer as? CAMetalLayer {
            metalLayer.isOpaque = true
            metalLayer.maximumDrawableCount = Self.maxInFlightFrames
            metalLayer.displaySyncEnabled = true
            metalLayer.allowsNextDrawableTimeout = true
        }
        lastDrawCallbackMediaTime = CACurrentMediaTime()
        view.delegate = self
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    /// Resets frame timing and TAA history when waking from Freeze, Safe Mode, or a full-screen transition.
    public func prepareForUnfreeze() {
        lastFrameDate = Date()
        framePacer.reset()
        lastDrawCallbackMediaTime = CACurrentMediaTime()
        taaHistoryValid = false
    }

    /// Exposed for deterministic unit tests to simulate a stalled MTKView display link.
    public func setLastDrawCallbackMediaTimeForTesting(_ mediaTime: CFTimeInterval) {
        lastDrawCallbackMediaTime = mediaTime
    }

    /// Uploads (or clears) a baked custom jersey photo atlas directly (used by headless rendering and unit tests).
    public func setCustomJerseyImage(_ source: CGImage?, settings: CustomJerseySettings = .default) {
        customJerseyBakeGeneration += 1
        if let source, settings.isEnabled {
            customJerseyTexture = CustomJerseyTextureBuilder.buildTexture(
                device: device,
                commandQueue: commandQueue,
                source: source,
                settings: settings
            )
            requestedCustomJerseySettings = settings
        } else {
            customJerseyTexture = nil
            requestedCustomJerseySettings = nil
        }
        requestedCustomJerseyPhotoID = nil
        taaHistoryValid = false
    }

    private func ensureCustomJerseyTexture(engine: RideEngine) {
        guard engine.customJersey.isEnabled,
              let photoID = engine.customJerseyPhotoID,
              let source = engine.customJerseySourceCGImage else {
            if customJerseyTexture != nil || requestedCustomJerseyPhotoID != nil {
                customJerseyBakeGeneration += 1
                customJerseyTexture = nil
                requestedCustomJerseyPhotoID = nil
                requestedCustomJerseySettings = nil
                taaHistoryValid = false
            }
            return
        }
        guard requestedCustomJerseyPhotoID != photoID || requestedCustomJerseySettings != engine.customJersey else {
            return
        }
        requestedCustomJerseyPhotoID = photoID
        requestedCustomJerseySettings = engine.customJersey
        customJerseyBakeGeneration += 1
        let gen = customJerseyBakeGeneration
        let settings = engine.customJersey
        let device = self.device
        let queue = self.commandQueue

        customJerseyBakeQueue.async { [weak self] in
            guard let rgba = CustomJerseyTextureBuilder.bakeAtlasRGBA(source: source, settings: settings) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.customJerseyBakeGeneration == gen else { return }
                self.customJerseyTexture = CustomJerseyTextureBuilder.uploadAtlasRGBA(rgba, device: device, commandQueue: queue)
                self.taaHistoryValid = false
            }
        }
    }

    private func activeScenePipelines(for quality: GraphicsQualityPreset) -> ScenePipelineSet {
        switch quality {
        case .high:
            return scenePipelines4x
        case .balanced, .quiet:
            return scenePipelines2x
        }
    }

    private func ensureShadowMapTexture(size: Int) -> MTLTexture? {
        let clampedSize = max(512, size)
        if shadowMapSize == clampedSize {
            return shadowMapTexture
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: clampedSize,
            height: clampedSize,
            mipmapped: false
        )
        desc.textureType = .type2DArray
        desc.arrayLength = ShadowCascadeBuilder.cascadeCount
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        shadowMapTexture = tex
        shadowMapSize = clampedSize
        taaHistoryValid = false
        return tex
    }

    private func ensureHDRTargets(width: Int, height: Int, sampleCount targetSampleCount: Int = 4) -> HDRRenderTargets? {
        guard width > 0, height > 0 else { return nil }
        if let cached = hdrTargets,
           cached.width == width,
           cached.height == height,
           cached.sampleCount == targetSampleCount {
            return cached
        }

        // Use tile-resident .memoryless MSAA targets on Apple Silicon (saves ~700MB at 5K & avoids MSAA DRAM writes);
        // fall back to .private on Intel/AMD discrete GPUs.
        let msaaStorageMode: MTLStorageMode = device.supportsFamily(.apple4) ? .memoryless : .private

        let msaaDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false
        )
        msaaDesc.textureType = .type2DMultisample
        msaaDesc.sampleCount = targetSampleCount
        msaaDesc.usage = [.renderTarget]
        msaaDesc.storageMode = msaaStorageMode

        let resolveDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false
        )
        resolveDesc.usage = [.renderTarget, .shaderRead]
        resolveDesc.storageMode = .private

        let waterMSAADesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false
        )
        waterMSAADesc.textureType = .type2DMultisample
        waterMSAADesc.sampleCount = targetSampleCount
        waterMSAADesc.usage = [.renderTarget]
        waterMSAADesc.storageMode = msaaStorageMode

        let waterResolveDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false
        )
        waterResolveDesc.usage = [.renderTarget, .shaderRead]
        waterResolveDesc.storageMode = .private

        let depthDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: width, height: height, mipmapped: false
        )
        depthDesc.textureType = .type2DMultisample
        depthDesc.sampleCount = targetSampleCount
        depthDesc.usage = [.renderTarget]
        depthDesc.storageMode = msaaStorageMode

        let depthResolveDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: width, height: height, mipmapped: false
        )
        depthResolveDesc.usage = [.renderTarget, .shaderRead]
        depthResolveDesc.storageMode = .private

        let aoW = max(1, width >> 1)
        let aoH = max(1, height >> 1)
        let aoDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rg16Float, width: aoW, height: aoH, mipmapped: false
        )
        aoDesc.usage = [.renderTarget, .shaderRead]
        aoDesc.storageMode = .private

        let cloudHalfColorDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: aoW, height: aoH, mipmapped: false
        )
        cloudHalfColorDesc.usage = [.renderTarget, .shaderRead]
        cloudHalfColorDesc.storageMode = .private

        let cloudHalfDepthDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r32Float, width: aoW, height: aoH, mipmapped: false
        )
        cloudHalfDepthDesc.usage = [.renderTarget, .shaderRead]
        cloudHalfDepthDesc.storageMode = .private

        guard let hdrMSAATex = device.makeTexture(descriptor: msaaDesc),
              let hdrResolveTex = device.makeTexture(descriptor: resolveDesc),
              let hdrCompositeTex = device.makeTexture(descriptor: resolveDesc),
              let waterMaskMSAATex = device.makeTexture(descriptor: waterMSAADesc),
              let waterMaskResolveTex = device.makeTexture(descriptor: waterResolveDesc),
              let hdrDepthTex = device.makeTexture(descriptor: depthDesc),
              let hdrDepthResolveTex = device.makeTexture(descriptor: depthResolveDesc),
              let gtaoRawTex = device.makeTexture(descriptor: aoDesc),
              let gtaoBlurTex = device.makeTexture(descriptor: aoDesc),
              let skyCloudHalfColorTex = device.makeTexture(descriptor: cloudHalfColorDesc),
              let skyCloudHalfDepthTex = device.makeTexture(descriptor: cloudHalfDepthDesc),
              let taaHist0 = device.makeTexture(descriptor: resolveDesc),
              let taaHist1 = device.makeTexture(descriptor: resolveDesc) else {
            return nil
        }

        var bloomMips: [MTLTexture] = []
        var mipW = max(1, width >> 1)
        var mipH = max(1, height >> 1)
        for _ in 0..<4 {
            let bDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float, width: mipW, height: mipH, mipmapped: false
            )
            bDesc.usage = [.renderTarget, .shaderRead]
            bDesc.storageMode = .private
            guard let bTex = device.makeTexture(descriptor: bDesc) else { return nil }
            bloomMips.append(bTex)
            mipW = max(1, mipW >> 1)
            mipH = max(1, mipH >> 1)
        }

        let targets = HDRRenderTargets(
            width: width,
            height: height,
            sampleCount: targetSampleCount,
            hdrMSAATex: hdrMSAATex,
            hdrResolveTex: hdrResolveTex,
            hdrCompositeTex: hdrCompositeTex,
            waterMaskMSAATex: waterMaskMSAATex,
            waterMaskResolveTex: waterMaskResolveTex,
            hdrDepthTex: hdrDepthTex,
            hdrDepthResolveTex: hdrDepthResolveTex,
            gtaoRawTex: gtaoRawTex,
            gtaoBlurTex: gtaoBlurTex,
            skyCloudHalfColorTex: skyCloudHalfColorTex,
            skyCloudHalfDepthTex: skyCloudHalfDepthTex,
            taaHistoryTextures: [taaHist0, taaHist1],
            bloomMips: bloomMips
        )
        hdrTargets = targets
        lastPostLightingHDRTex = nil
        taaHistoryValid = false
        return targets
    }

    public func draw(in view: MTKView) {
        let mediaNow = CACurrentMediaTime()
        lastDrawCallbackMediaTime = mediaNow

        guard let engine, !engine.isFrozen, !engine.isSafeMode2D else { return }

        // Stamp again when returning so a heavy first-frame course upload never triggers a spurious watchdog restart.
        defer { lastDrawCallbackMediaTime = CACurrentMediaTime() }

        // Deadline-based software frame-pacing gate when the requested FPS cap isn't a clean display divisor.
        if !framePacer.shouldRender(at: mediaNow) {
            return
        }

        // Non-blocking triple-buffered frame cap: never block AppKit's main thread or overrun CAMetalLayer's
        // 3-drawable pool in Direct-to-Display full-screen mode if a heavy frame takes longer than one vsync.
        guard inFlightSemaphore.wait(timeout: .now()) == .success else {
            consecutiveDroppedInFlightFrames += 1
            if consecutiveDroppedInFlightFrames == 60 || (consecutiveDroppedInFlightFrames > 60 && consecutiveDroppedInFlightFrames % 300 == 0) {
                NSLog("[Ride] Metal GPU saturated: %d consecutive frames dropped waiting for in-flight completion", consecutiveDroppedInFlightFrames)
            }
            return
        }
        consecutiveDroppedInFlightFrames = 0
        var semaphoreHandedToGPU = false
        defer {
            if !semaphoreHandedToGPU {
                inFlightSemaphore.signal()
            }
        }

        if engine.visualStyle == .forestValley && forestValleyBuffers.uploadedCourseVersion != engine.courseVersion {
            uploadNatureCourse(engine.course, version: engine.courseVersion)
        }
        if engine.visualStyle == .alpineHigh && alpineHighBuffers.uploadedCourseVersion != engine.courseVersion {
            uploadAlpineHighCourse(engine.course, version: engine.courseVersion)
        }
        if engine.visualStyle == .riverValley && riverValleyBuffers.uploadedCourseVersion != engine.courseVersion {
            uploadRiverValleyCourse(engine.course, version: engine.courseVersion)
        }
        if engine.visualStyle == .skyIslands && skyIslandsBuffers.uploadedCourseVersion != engine.courseVersion {
            uploadSkyIslandsCourse(engine.course, version: engine.courseVersion)
        }
        if engine.visualStyle == .kelpWorld {
            kelpRenderer.ensureUploaded(course: engine.course)
        }
        let activeCourse = engine.visualStyle == .riverValley
            ? (riverValleyBuffers.adaptedCourse ?? engine.course)
            : engine.course
        if engine.sectionMarkerStyle == .roadSign && !engine.visualStyle.usesFree3DNavigation {
            ensureSectionSigns(
                course: activeCourse,
                version: engine.courseVersion,
                usesValleyCourse: engine.visualStyle == .riverValley,
                ftp: engine.ftp,
                intensityBias: engine.intensityBias,
                ergMode: engine.ergControlMode,
                unitSystem: engine.unitSystem
            )
        }
        ensureCustomJerseyTexture(engine: engine)

        let now = Date()
        let dt = min(0.1, max(0, now.timeIntervalSince(lastFrameDate)))
        lastFrameDate = now

        guard let passDesc = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            consecutiveNilDrawables += 1
            if consecutiveNilDrawables == 30 || (consecutiveNilDrawables > 30 && consecutiveNilDrawables % 180 == 0) {
                NSLog("[Ride] CAMetalLayer returned nil drawable %d times in a row", consecutiveNilDrawables)
            }
            return
        }
        consecutiveNilDrawables = 0

        let drawableW = drawable.texture.width
        let drawableH = drawable.texture.height
        guard drawableW > 1, drawableH > 1 else { return }
        passDesc.colorAttachments[0].loadAction = .dontCare

        let snapshot = engine.makeRenderSnapshot(frameDelta: dt)
        let scaled = snapshot.renderPerformance.scaledDimensions(forDrawableWidth: drawableW, height: drawableH)
        guard encodeFrame(
            commandBuffer: cmdBuf,
            finalPassDescriptor: passDesc,
            targetWidth: scaled.width,
            targetHeight: scaled.height,
            course: activeCourse,
            snapshot: snapshot,
            aspect: Float(drawableW) / Float(drawableH),
            frameDelta: Float(dt),
            enableTAA: true
        ) else {
            return
        }

        let sem = inFlightSemaphore
        cmdBuf.addCompletedHandler { buf in
            if buf.status == .error, let err = buf.error {
                NSLog("[Ride] Metal command buffer error: %@", err.localizedDescription)
            }
            sem.signal()
        }
        semaphoreHandedToGPU = true
        cmdBuf.present(drawable)
        cmdBuf.commit()
    }

    /// Renders an offscreen PNG-ready NSImage using the exact live HDR + Bloom + ACES Metal pipeline.
    /// Note: `enableTAA: true` exercises the renderer's shared ping-pong TAA history (intended for multi-frame tests).
    public func renderSnapshot(course: Course, snapshot: RideRenderSnapshot, width: Int = 1440, height: Int = 860, enableTAA: Bool = false) -> NSImage? {
        guard width > 0, height > 0 else { return nil }
        let snapKey = Self.snapshotCourseKey(for: course)
        if snapshot.style == .forestValley && (forestValleyBuffers.uploadedCourseVersion != -999 || forestValleyBuffers.snapshotCourseKey != snapKey) {
            uploadNatureCourse(course, version: -999)
            forestValleyBuffers.snapshotCourseKey = snapKey
        }
        if snapshot.style == .alpineHigh && (alpineHighBuffers.uploadedCourseVersion != -999 || alpineHighBuffers.snapshotCourseKey != snapKey) {
            uploadAlpineHighCourse(course, version: -999)
            alpineHighBuffers.snapshotCourseKey = snapKey
        }
        if snapshot.style == .riverValley && (riverValleyBuffers.uploadedCourseVersion != -999 || riverValleyBuffers.snapshotCourseKey != snapKey) {
            uploadRiverValleyCourse(course, version: -999, snapshotKey: snapKey)
        }
        if snapshot.style == .skyIslands && (skyIslandsBuffers.uploadedCourseVersion != -999 || skyIslandsBuffers.snapshotCourseKey != snapKey) {
            uploadSkyIslandsCourse(course, version: -999, snapshotKey: snapKey)
        }
        if snapshot.style == .kelpWorld {
            kelpRenderer.ensureUploaded(course: course)
        }
        let activeCourse = snapshot.style == .riverValley
            ? (riverValleyBuffers.adaptedCourse ?? course)
            : course
        if snapshot.sectionMarkerStyle == .roadSign && !snapshot.style.usesFree3DNavigation {
            ensureSectionSigns(
                course: activeCourse,
                version: -999,
                usesValleyCourse: snapshot.style == .riverValley,
                snapshotKey: snapKey,
                ftp: snapshot.ftp,
                intensityBias: snapshot.intensityBias,
                ergMode: snapshot.ergControlMode,
                unitSystem: snapshot.unitSystem
            )
        }

        let outputDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        outputDesc.usage = [.renderTarget]
        outputDesc.storageMode = .shared

        guard let outputTex = device.makeTexture(descriptor: outputDesc),
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            return nil
        }

        let finalPass = MTLRenderPassDescriptor()
        finalPass.colorAttachments[0].texture = outputTex
        finalPass.colorAttachments[0].loadAction = .dontCare
        finalPass.colorAttachments[0].storeAction = .store

        let scaled = snapshot.renderPerformance.scaledDimensions(forDrawableWidth: width, height: height)
        guard encodeFrame(
            commandBuffer: cmdBuf,
            finalPassDescriptor: finalPass,
            targetWidth: scaled.width,
            targetHeight: scaled.height,
            course: activeCourse,
            snapshot: snapshot,
            aspect: Float(width) / Float(height),
            frameDelta: nil,
            enableTAA: enableTAA
        ) else {
            return nil
        }
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        if cmdBuf.gpuEndTime > cmdBuf.gpuStartTime {
            lastSnapshotGPUTimeMS = (cmdBuf.gpuEndTime - cmdBuf.gpuStartTime) * 1000.0
        }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        outputTex.getBytes(&pixels, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)

        // Convert BGRA -> RGBA for CGImage
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let b = pixels[i]
            pixels[i] = pixels[i + 2]
            pixels[i + 2] = b
        }

        let srgbColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: srgbColorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
    }

    // MARK: - Frame Encoding & Camera Math

    private func ensureRiderRingBuffers(vertexCount: Int) -> MTLBuffer? {
        guard vertexCount > 0 else { return nil }
        let needed = max(vertexCount, 1024)
        if riderVertexBuffers.count < 3 || needed > riderBufferCapacity {
            let allocCount = Int(Double(needed) * 1.25)
            let byteLen = allocCount * MemoryLayout<RideVertex>.stride
            var bufs: [MTLBuffer] = []
            for _ in 0..<3 {
                guard let b = device.makeBuffer(length: byteLen, options: .storageModeShared) else { return nil }
                bufs.append(b)
            }
            riderVertexBuffers = bufs
            riderBufferCapacity = allocCount
        }
        let buf = riderVertexBuffers[riderRingIndex % riderVertexBuffers.count]
        riderRingIndex = (riderRingIndex + 1) % riderVertexBuffers.count
        return buf
    }

    private func ensureRiderWingsRingBuffers(vertexCount: Int) -> MTLBuffer? {
        guard vertexCount > 0 else { return nil }
        let needed = max(vertexCount, 256)
        if riderWingsBuffers.count < 3 || needed > riderWingsCapacity {
            let allocCount = Int(Double(needed) * 1.25)
            let byteLen = allocCount * MemoryLayout<RideVertex>.stride
            var bufs: [MTLBuffer] = []
            for _ in 0..<3 {
                guard let b = device.makeBuffer(length: byteLen, options: .storageModeShared) else { return nil }
                bufs.append(b)
            }
            riderWingsBuffers = bufs
            riderWingsCapacity = allocCount
        }
        let buf = riderWingsBuffers[riderWingsRingIndex % riderWingsBuffers.count]
        riderWingsRingIndex = (riderWingsRingIndex + 1) % riderWingsBuffers.count
        return buf
    }

    private func ensureSkyDynamicFxRingBuffers(vertexCount: Int) -> MTLBuffer? {
        guard vertexCount > 0 else { return nil }
        let needed = max(vertexCount, 256)
        if skyDynamicFxBuffers.count < 3 || needed > skyDynamicFxCapacity {
            let allocCount = Int(Double(needed) * 1.35)
            let byteLen = allocCount * MemoryLayout<RideVertex>.stride
            var bufs: [MTLBuffer] = []
            for _ in 0..<3 {
                guard let b = device.makeBuffer(length: byteLen, options: .storageModeShared) else { return nil }
                bufs.append(b)
            }
            skyDynamicFxBuffers = bufs
            skyDynamicFxCapacity = allocCount
        }
        let buf = skyDynamicFxBuffers[skyDynamicFxRingIndex % skyDynamicFxBuffers.count]
        skyDynamicFxRingIndex = (skyDynamicFxRingIndex + 1) % skyDynamicFxBuffers.count
        return buf
    }

    private struct SkyFrustumPlanes {
        let planes: [SIMD4<Float>]

        init(viewProjection vp: simd_float4x4) {
            let r0 = SIMD4<Float>(vp.columns.0.x, vp.columns.1.x, vp.columns.2.x, vp.columns.3.x)
            let r1 = SIMD4<Float>(vp.columns.0.y, vp.columns.1.y, vp.columns.2.y, vp.columns.3.y)
            let r2 = SIMD4<Float>(vp.columns.0.z, vp.columns.1.z, vp.columns.2.z, vp.columns.3.z)
            let r3 = SIMD4<Float>(vp.columns.0.w, vp.columns.1.w, vp.columns.2.w, vp.columns.3.w)
            let raw = [
                r3 + r0, // Left:   x >= -w
                r3 - r0, // Right:  x <= +w
                r3 + r1, // Bottom: y >= -w
                r3 - r1, // Top:    y <= +w
                r2,      // Far:    z >= 0 (Reversed-Z)
                r3 - r2  // Near:   z <= w (Reversed-Z)
            ]
            self.planes = raw.map { p in
                let len = simd_length(SIMD3<Float>(p.x, p.y, p.z))
                return len > 1e-6 ? (p / len) : SIMD4<Float>(0, 1, 0, 1e6)
            }
        }

        @inline(__always)
        func intersectsSphere(center: SIMD3<Float>, radius: Float) -> Bool {
            for p in planes {
                if p.x * center.x + p.y * center.y + p.z * center.z + p.w < -radius {
                    return false
                }
            }
            return true
        }
    }

    private struct VisibleSkyIsland {
        let index: Int
        let shiftXZ: SIMD2<Float>
        let dist: Float
    }

    /// Visits all periodic 6400×6400 m toroidal shifts for `center` whose bounding sphere falls within `maxDist + boundR`
    /// of `referencePos` (eliminates ±3200 m wrap pop when colossal mega-islands are visible 3–4 km across the sky!).
    @inline(__always)
    private func forEachToroidalImage(
        center: SIMD3<Float>,
        boundR: Float,
        near referencePos: SIMD3<Float>,
        maxDist: Float,
        _ body: (_ shiftXZ: SIMD2<Float>, _ shiftedCenter: SIMD3<Float>, _ dist: Float) -> Void
    ) {
        let extent = SkyIslandsField.worldExtent
        let baseShift = SkyIslandsField.toroidalShiftXZ(for: center, near: referencePos)
        let baseCenter = SIMD3<Float>(center.x + baseShift.x, center.y, center.z + baseShift.y)
        let reach = maxDist + boundR
        let baseDist = simd_distance(baseCenter, referencePos)
        if baseDist <= reach {
            body(baseShift, baseCenter, baseDist)
        }
        // Only check adjacent periodic copies if reach can cross the ±3200 m half-world seam!
        let seamMargin = extent - reach
        let dx = baseCenter.x - referencePos.x
        let dz = baseCenter.z - referencePos.z
        let needX = abs(dx) > seamMargin
        let needZ = abs(dz) > seamMargin
        if !needX && !needZ { return }

        let xStep: Float = dx >= 0 ? -extent : extent
        let zStep: Float = dz >= 0 ? -extent : extent
        if needX {
            let sX = SIMD2<Float>(baseShift.x + xStep, baseShift.y)
            let cX = SIMD3<Float>(center.x + sX.x, center.y, center.z + sX.y)
            let dX = simd_distance(cX, referencePos)
            if dX <= reach { body(sX, cX, dX) }
        }
        if needZ {
            let sZ = SIMD2<Float>(baseShift.x, baseShift.y + zStep)
            let cZ = SIMD3<Float>(center.x + sZ.x, center.y, center.z + sZ.y)
            let dZ = simd_distance(cZ, referencePos)
            if dZ <= reach { body(sZ, cZ, dZ) }
        }
        if needX && needZ {
            let sXZ = SIMD2<Float>(baseShift.x + xStep, baseShift.y + zStep)
            let cXZ = SIMD3<Float>(center.x + sXZ.x, center.y, center.z + sXZ.y)
            let dXZ = simd_distance(cXZ, referencePos)
            if dXZ <= reach { body(sXZ, cXZ, dXZ) }
        }
    }

    private func collectVisibleSkyIslands(
        referencePos: SIMD3<Float>,
        maxDist: Float,
        frustum: SkyFrustumPlanes? = nil,
        useBirdBounds: Bool = false
    ) -> [VisibleSkyIsland] {
        var visible: [VisibleSkyIsland] = []
        visible.reserveCapacity(48)
        for (idx, slice) in skyIslandFloraSlices.enumerated() {
            let boundR = useBirdBounds ? slice.birdBoundingRadius : slice.boundingRadius
            forEachToroidalImage(center: slice.center, boundR: boundR, near: referencePos, maxDist: maxDist) { shiftXZ, shiftedCenter, dist in
                if let frustum, !frustum.intersectsSphere(center: shiftedCenter, radius: boundR) {
                    return
                }
                visible.append(VisibleSkyIsland(index: idx, shiftXZ: shiftXZ, dist: dist))
            }
        }
        visible.sort {
            if $0.shiftXZ.x != $1.shiftXZ.x { return $0.shiftXZ.x < $1.shiftXZ.x }
            if $0.shiftXZ.y != $1.shiftXZ.y { return $0.shiftXZ.y < $1.shiftXZ.y }
            return $0.index < $1.index
        }
        return visible
    }

    /// Far-LOD switch thresholds coordinated strictly beyond the `2150 m` tree alpha fade-out (with 100 m hysteresis)
    /// so trees NEVER float above Far LOD terrain and boundary motion never oscillates!
    nonisolated internal static let skyIslandFarLODExitDist: Float = 2150.0
    nonisolated internal static let skyIslandFarLODEnterDist: Float = 2250.0
    nonisolated internal static let skyIslandWaterMaxDist: Float = 2150.0
    /// Toroidal-wrap-invariant hysteresis set keyed by canonical island index for each island's nearest periodic image.
    /// (Any non-nearest periodic image across the 6400 m torus is >= 3250 m away, so always strictly in Far LOD!)
    private var skyIslandFarLODActiveIndices: Set<Int> = []
    private var lastSkyIslandNearDrawCount: Int = 0
    private var lastSkyIslandFarDrawCount: Int = 0

    /// Returns the number of Near LOD vs Far LOD island chunks drawn in the most recent Sky Islands scene pass.
    internal func inspectLastSkyIslandLODCounts() -> (nearCount: Int, farCount: Int) {
        (lastSkyIslandNearDrawCount, lastSkyIslandFarDrawCount)
    }

    /// Returns whether canonical island `index`'s nearest periodic image is currently latched in Far LOD hysteresis.
    internal func isSkyIslandLatchedFarLOD(index: Int) -> Bool {
        skyIslandFarLODActiveIndices.contains(index)
    }

    /// Renders Sky Islands using automatic 2-level LOD with wrap-invariant 100 m hysteresis coordinated beyond the `2150 m`
    /// tree fade so trees never float on Far LOD terrain and camera wrap across ±3200 m never resets hysteresis!
    private func drawSkyIslandLODChunks3D(
        encoder: MTLRenderCommandEncoder,
        nearBuffer: MTLBuffer?,
        nearChunks: [SkyMeshChunk],
        farBuffer: MTLBuffer?,
        farChunks: [SkyMeshChunk],
        baseUniforms: RideUniforms,
        referencePos: SIMD3<Float>,
        maxDist: Float,
        farLODEnterDist: Float = MetalRideRenderer.skyIslandFarLODEnterDist,
        farLODExitDist: Float = MetalRideRenderer.skyIslandFarLODExitDist,
        frustum: SkyFrustumPlanes? = nil
    ) {
        guard let nearVB = nearBuffer, !nearChunks.isEmpty else {
            lastSkyIslandNearDrawCount = 0
            lastSkyIslandFarDrawCount = 0
            return
        }
        let hasFar = (farBuffer != nil && farChunks.count == nearChunks.count)

        var nearDraws: [(chunk: SkyMeshChunk, shiftXZ: SIMD2<Float>)] = []
        var farDraws: [(chunk: SkyMeshChunk, shiftXZ: SIMD2<Float>)] = []
        nearDraws.reserveCapacity(32)
        farDraws.reserveCapacity(48)
        var nextFarIndices: Set<Int> = []
        nextFarIndices.reserveCapacity(max(16, skyIslandFarLODActiveIndices.count))

        for idx in 0..<nearChunks.count {
            let nearChunk = nearChunks[idx]
            guard nearChunk.vertexCount > 0 else { continue }
            // Wrap-invariant nearest periodic image distance (continuous across ±3200 m camera wrap!)
            let nearestDelta = SkyIslandsField.wrapDelta3D(from: referencePos, to: nearChunk.center)
            let nearestSurfaceDist = simd_length(nearestDelta) - nearChunk.boundingRadius
            let wasFar = skyIslandFarLODActiveIndices.contains(idx)
            let nearestIsFar = hasFar && farChunks[idx].vertexCount > 0
                && (wasFar ? (nearestSurfaceDist > farLODExitDist) : (nearestSurfaceDist > farLODEnterDist))
            if nearestIsFar {
                nextFarIndices.insert(idx)
            }

            forEachToroidalImage(center: nearChunk.center, boundR: nearChunk.boundingRadius, near: referencePos, maxDist: maxDist) { shiftXZ, shiftedCenter, dist in
                if let frustum, !frustum.intersectsSphere(center: shiftedCenter, radius: nearChunk.boundingRadius) {
                    return
                }
                let surfaceDist = dist - nearChunk.boundingRadius
                let isNearestCopy = abs(surfaceDist - nearestSurfaceDist) < 1.0
                let useFar = hasFar && farChunks[idx].vertexCount > 0
                    && (isNearestCopy ? nearestIsFar : (surfaceDist > farLODEnterDist))
                if useFar {
                    farDraws.append((farChunks[idx], shiftXZ))
                } else {
                    nearDraws.append((nearChunk, shiftXZ))
                }
            }
        }
        skyIslandFarLODActiveIndices = nextFarIndices
        lastSkyIslandNearDrawCount = nearDraws.count
        lastSkyIslandFarDrawCount = farDraws.count

        var lastShift = SIMD2<Float>(Float.nan, Float.nan)
        var didModifyUniforms = false

        func emitDraws(_ draws: [(chunk: SkyMeshChunk, shiftXZ: SIMD2<Float>)], buffer: MTLBuffer) {
            guard !draws.isEmpty else { return }
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            for item in draws {
                if item.shiftXZ != lastShift {
                    var chunkUniforms = baseUniforms
                    chunkUniforms.modelMatrix.columns.3 = SIMD4<Float>(item.shiftXZ.x, 0, item.shiftXZ.y, 1)
                    encoder.setVertexBytes(&chunkUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                    lastShift = item.shiftXZ
                    didModifyUniforms = true
                }
                encoder.drawPrimitives(type: .triangle, vertexStart: item.chunk.vertexStart, vertexCount: item.chunk.vertexCount)
            }
        }

        emitDraws(nearDraws, buffer: nearVB)
        if let farVB = farBuffer {
            emitDraws(farDraws, buffer: farVB)
        }

        if didModifyUniforms {
            var restored = baseUniforms
            encoder.setVertexBytes(&restored, length: MemoryLayout<RideUniforms>.stride, index: 1)
        }
    }

    private func drawSkyMeshChunks3D(
        encoder: MTLRenderCommandEncoder,
        vertexBuffer: MTLBuffer?,
        chunks: [SkyMeshChunk],
        baseUniforms: RideUniforms,
        referencePos: SIMD3<Float>,
        maxDist: Float,
        frustum: SkyFrustumPlanes? = nil
    ) {
        guard let vb = vertexBuffer, !chunks.isEmpty else { return }
        encoder.setVertexBuffer(vb, offset: 0, index: 0)
        var lastShift = SIMD2<Float>(Float.nan, Float.nan)
        var didModifyUniforms = false
        for chunk in chunks where chunk.vertexCount > 0 {
            forEachToroidalImage(center: chunk.center, boundR: chunk.boundingRadius, near: referencePos, maxDist: maxDist) { shiftXZ, shiftedCenter, _ in
                if let frustum, !frustum.intersectsSphere(center: shiftedCenter, radius: chunk.boundingRadius) {
                    return
                }
                if shiftXZ != lastShift {
                    var chunkUniforms = baseUniforms
                    chunkUniforms.modelMatrix.columns.3 = SIMD4<Float>(shiftXZ.x, 0, shiftXZ.y, 1)
                    encoder.setVertexBytes(&chunkUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                    lastShift = shiftXZ
                    didModifyUniforms = true
                }
                encoder.drawPrimitives(type: .triangle, vertexStart: chunk.vertexStart, vertexCount: chunk.vertexCount)
            }
        }
        if didModifyUniforms {
            var restored = baseUniforms
            encoder.setVertexBytes(&restored, length: MemoryLayout<RideUniforms>.stride, index: 1)
        }
    }

    private func drawSkyNatureSlot3D(
        encoder: MTLRenderCommandEncoder,
        slot: AssetSlot,
        visibleIslands: [VisibleSkyIsland],
        maxDist: Float,
        fallbackMesh: MTLBuffer?,
        fallbackCount: Int,
        instanceBuffer: MTLBuffer?,
        variantMeshes: [(buffer: MTLBuffer?, count: Int)] = [],
        variantInstances: [(buffer: MTLBuffer?, distances: [Float])] = [],
        sliceProvider: (SkyIslandFloraSlices) -> SkyInstanceSlice?,
        variantSliceProvider: ((SkyIslandFloraSlices, Int) -> SkyInstanceSlice)? = nil,
        baseUniforms: RideUniforms,
        isShadowPass: Bool,
        restorePipeline: MTLRenderPipelineState,
        pbrScenePipeline: MTLRenderPipelineState? = nil,
        skyPBRFade: (Float, Float)? = nil
    ) {
        let strideBytes = MemoryLayout<NatureInstance>.stride
        var didModifyUniforms = false
        var lastShift = SIMD2<Float>(Float.nan, Float.nan)

        func bindShiftUniforms(_ shiftXZ: SIMD2<Float>, includeFade: Bool) {
            guard shiftXZ != lastShift else { return }
            var u = baseUniforms
            u.modelMatrix.columns.3 = SIMD4<Float>(shiftXZ.x, 0, shiftXZ.y, 1)
            if includeFade, let fade = skyPBRFade {
                u.wildlifeGaitParams = SIMD4<Float>(fade.0, fade.1, 0, 0)
            }
            encoder.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
            lastShift = shiftXZ
            didModifyUniforms = true
        }

        if let pbrModel = pbrAssets[slot] {
            let activePBRPipeline = pbrScenePipeline ?? scenePipelines4x.pbrNature
            let useFade = (!isShadowPass && skyPBRFade != nil)
            var drewAny = false
            for vis in visibleIslands {
                let flora = skyIslandFloraSlices[vis.index]
                guard vis.dist <= maxDist + flora.boundingRadius else { continue }
                if let instBuf = instanceBuffer, let sl = sliceProvider(flora), sl.count > 0 {
                    bindShiftUniforms(vis.shiftXZ, includeFade: useFade)
                    drawPBRGPUModelInstanced(
                        encoder: encoder,
                        model: pbrModel,
                        instanceBuffer: instBuf,
                        instanceOffsetBytes: sl.start * strideBytes,
                        instanceCount: sl.count,
                        isShadowPass: isShadowPass,
                        scenePipeline: activePBRPipeline,
                        shadowOpaquePipeline: shadowPBRNatureOpaquePipeline,
                        shadowMaskPipeline: shadowPBRNatureMaskPipeline
                    )
                    drewAny = true
                } else if let vProvider = variantSliceProvider, !variantInstances.isEmpty {
                    for vIdx in 0..<variantInstances.count {
                        guard let instBuf = variantInstances[vIdx].buffer else { continue }
                        let sl = vProvider(flora, vIdx)
                        guard sl.count > 0 else { continue }
                        bindShiftUniforms(vis.shiftXZ, includeFade: useFade)
                        drawPBRGPUModelInstanced(
                            encoder: encoder,
                            model: pbrModel,
                            instanceBuffer: instBuf,
                            instanceOffsetBytes: sl.start * strideBytes,
                            instanceCount: sl.count,
                            isShadowPass: isShadowPass,
                            scenePipeline: activePBRPipeline,
                            shadowOpaquePipeline: shadowPBRNatureOpaquePipeline,
                            shadowMaskPipeline: shadowPBRNatureMaskPipeline
                        )
                        drewAny = true
                    }
                }
            }
            if drewAny {
                encoder.setRenderPipelineState(restorePipeline)
            }
            if didModifyUniforms {
                var restored = baseUniforms
                encoder.setVertexBytes(&restored, length: MemoryLayout<RideUniforms>.stride, index: 1)
            }
            return
        }

        if let vProvider = variantSliceProvider, !variantMeshes.isEmpty, variantMeshes.count == variantInstances.count {
            for vIdx in 0..<variantMeshes.count {
                guard let meshBuf = variantMeshes[vIdx].buffer,
                      variantMeshes[vIdx].count > 0,
                      let instBuf = variantInstances[vIdx].buffer else { continue }
                var boundMesh = false
                for vis in visibleIslands {
                    let flora = skyIslandFloraSlices[vis.index]
                    guard vis.dist <= maxDist + flora.boundingRadius else { continue }
                    let sl = vProvider(flora, vIdx)
                    guard sl.count > 0 else { continue }
                    if !boundMesh {
                        encoder.setVertexBuffer(meshBuf, offset: 0, index: 0)
                        boundMesh = true
                    }
                    bindShiftUniforms(vis.shiftXZ, includeFade: false)
                    encoder.setVertexBuffer(instBuf, offset: sl.start * strideBytes, index: 2)
                    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: variantMeshes[vIdx].count, instanceCount: sl.count)
                }
            }
        } else if let meshBuf = fallbackMesh, fallbackCount > 0, let instBuf = instanceBuffer {
            var boundMesh = false
            for vis in visibleIslands {
                let flora = skyIslandFloraSlices[vis.index]
                guard vis.dist <= maxDist + flora.boundingRadius else { continue }
                guard let sl = sliceProvider(flora), sl.count > 0 else { continue }
                if !boundMesh {
                    encoder.setVertexBuffer(meshBuf, offset: 0, index: 0)
                    boundMesh = true
                }
                bindShiftUniforms(vis.shiftXZ, includeFade: false)
                encoder.setVertexBuffer(instBuf, offset: sl.start * strideBytes, index: 2)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: fallbackCount, instanceCount: sl.count)
            }
        }

        if didModifyUniforms {
            var restored = baseUniforms
            encoder.setVertexBytes(&restored, length: MemoryLayout<RideUniforms>.stride, index: 1)
        }
    }

    private func drawSkyInstancedSlot3D(
        encoder: MTLRenderCommandEncoder,
        visibleIslands: [VisibleSkyIsland],
        maxDist: Float,
        meshBuffer: MTLBuffer?,
        meshVertexCount: Int,
        instanceBuffer: MTLBuffer?,
        sliceProvider: (SkyIslandFloraSlices) -> SkyInstanceSlice,
        baseUniforms: RideUniforms
    ) {
        guard let meshBuf = meshBuffer, meshVertexCount > 0, let instBuf = instanceBuffer else { return }
        let strideBytes = MemoryLayout<NatureInstance>.stride
        var boundMesh = false
        var lastShift = SIMD2<Float>(Float.nan, Float.nan)
        var didModifyUniforms = false
        for vis in visibleIslands {
            let flora = skyIslandFloraSlices[vis.index]
            guard vis.dist <= maxDist + flora.boundingRadius else { continue }
            let sl = sliceProvider(flora)
            guard sl.count > 0 else { continue }
            if !boundMesh {
                encoder.setVertexBuffer(meshBuf, offset: 0, index: 0)
                boundMesh = true
            }
            if vis.shiftXZ != lastShift {
                var u = baseUniforms
                u.modelMatrix.columns.3 = SIMD4<Float>(vis.shiftXZ.x, 0, vis.shiftXZ.y, 1)
                encoder.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
                lastShift = vis.shiftXZ
                didModifyUniforms = true
            }
            encoder.setVertexBuffer(instBuf, offset: sl.start * strideBytes, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: meshVertexCount, instanceCount: sl.count)
        }
        if didModifyUniforms {
            var restored = baseUniforms
            encoder.setVertexBytes(&restored, length: MemoryLayout<RideUniforms>.stride, index: 1)
        }
    }

    private func drawSkyIslandsBirds3D(
        encoder: MTLRenderCommandEncoder,
        buffers: NatureWorldBuffers,
        referencePos: SIMD3<Float>,
        maxDist: Float,
        frustum: SkyFrustumPlanes? = nil,
        uniforms: RideUniforms,
        densities: WildlifeDensitySettings,
        isShadowPass: Bool,
        scenePipelines: ScenePipelineSet
    ) {
        let visibleIslands = collectVisibleSkyIslands(
            referencePos: referencePos,
            maxDist: maxDist,
            frustum: frustum,
            useBirdBounds: true
        )
        let strideBytes = MemoryLayout<WildlifeInstance>.stride
        let restorePipeline = isShadowPass ? shadowWildlifePipeline : scenePipelines.wildlife
        let skySpecies: [(WildlifeSpecies, (SkyIslandFloraSlices) -> SkyInstanceSlice)] = [
            (.eagle, { $0.eagle }),
            (.vulture, { $0.vulture })
        ]
        var spUniforms = uniforms
        spUniforms.wildlifeParams.y = 1.0
        spUniforms.wildlifeParams.z = 0.0
        spUniforms.wildlifeParams.w = 0.0
        spUniforms.wildlifeLegIK = .zero
        spUniforms.wildlifeGaitParams = .zero

        for (species, sliceOf) in skySpecies {
            let density = densities[species]
            guard density > 0.005, let bucket = buffers.wildlifeInstances[species] else { continue }
            spUniforms.wildlifeParams.x = Float(density)

            var lastShift = SIMD2<Float>(Float.nan, Float.nan)
            if let slot = AssetSlot(wildlifeSpecies: species), let pbrModel = pbrAssets[slot] {
                var drewAny = false
                for vis in visibleIslands {
                    let flora = skyIslandFloraSlices[vis.index]
                    guard vis.dist <= maxDist + flora.birdBoundingRadius else { continue }
                    let sl = sliceOf(flora)
                    guard sl.count > 0 else { continue }
                    if vis.shiftXZ != lastShift {
                        spUniforms.modelMatrix.columns.3 = SIMD4<Float>(vis.shiftXZ.x, 0, vis.shiftXZ.y, 1)
                        encoder.setVertexBytes(&spUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                        lastShift = vis.shiftXZ
                    }
                    drawPBRGPUModelInstanced(
                        encoder: encoder,
                        model: pbrModel,
                        instanceBuffer: bucket.buffer,
                        instanceOffsetBytes: sl.start * strideBytes,
                        instanceCount: sl.count,
                        isShadowPass: isShadowPass,
                        scenePipeline: scenePipelines.pbrWildlife,
                        shadowOpaquePipeline: shadowPBRWildlifeOpaquePipeline,
                        shadowMaskPipeline: shadowPBRWildlifeMaskPipeline
                    )
                    drewAny = true
                }
                if drewAny {
                    encoder.setRenderPipelineState(restorePipeline)
                }
                continue
            }

            guard let mesh = wildlifeMeshes[species], mesh.count > 0 else { continue }
            var boundMesh = false
            for vis in visibleIslands {
                let flora = skyIslandFloraSlices[vis.index]
                guard vis.dist <= maxDist + flora.birdBoundingRadius else { continue }
                let sl = sliceOf(flora)
                guard sl.count > 0 else { continue }
                if !boundMesh {
                    if !isShadowPass {
                        encoder.setFrontFacing(.counterClockwise)
                    }
                    encoder.setVertexBuffer(mesh.buffer, offset: 0, index: 0)
                    encoder.setVertexBuffer(identityRigBoneBuffer, offset: 0, index: 3)
                    boundMesh = true
                }
                if vis.shiftXZ != lastShift {
                    spUniforms.modelMatrix.columns.3 = SIMD4<Float>(vis.shiftXZ.x, 0, vis.shiftXZ.y, 1)
                    encoder.setVertexBytes(&spUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                    lastShift = vis.shiftXZ
                }
                encoder.setVertexBuffer(bucket.buffer, offset: sl.start * strideBytes, index: 2)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: mesh.count, instanceCount: sl.count)
            }
        }
        if !isShadowPass {
            encoder.setFrontFacing(.clockwise)
        }
        var restored = uniforms
        encoder.setVertexBytes(&restored, length: MemoryLayout<RideUniforms>.stride, index: 1)
    }

    /// Computes smooth coordinated-turn aircraft nose anticipation yaw from wing bank angle (zero single-frame snap).
    nonisolated static func skyAircraftYawAngle(bankAngle: Float) -> Float {
        max(-0.08, min(0.08, bankAngle * (0.08 / 0.5236)))
    }

    /// Panoramic aerial chase camera for the Sky Islands world: frames the broad 10m Gossamer human-powered airplane
    /// cleanly in 360° free flight, anticipates banked turns smoothly, and tilts gently downward at panoramic altitudes.
    static func computeSkyChaseCamera(
        riderPosition: SIMD3<Float>,
        riderForward: SIMD3<Float>,
        riderRight: SIMD3<Float>,
        altitudeAboveClouds: Float,
        bankAngle: Float,
        lookYaw: Float
    ) -> (camPos: SIMD3<Float>, lookTarget: SIMD3<Float>, forward: SIMD3<Float>, gazeHorizFwd: SIMD3<Float>, camYaw: Float) {
        let rawHorizFwd = SIMD3<Float>(riderForward.x, 0, riderForward.z)
        let horizFwd = simd_length_squared(rawHorizFwd) > 1e-6 ? simd_normalize(rawHorizFwd) : SIMD3<Float>(0, 0, -1)
        let panT = max(0.0, min(1.0, (altitudeAboveClouds - 32.0) / 88.0))
        let backDist: Float = 10.6 + panT * 2.2
        let heightOff: Float = 4.35 + panT * 1.25
        let leadLat = bankAngle * 6.4
        let camPos = riderPosition - horizFwd * backDist + riderRight * (-bankAngle * 2.3) + SIMD3<Float>(0, heightOff, 0)
        let lookDropY: Float = 1.35 - panT * 11.5
        let lookTarget = riderPosition + horizFwd * 52.0 + riderRight * leadLat + SIMD3<Float>(0, lookDropY, 0)
        let forward = simd_normalize(lookTarget - camPos)
        return (camPos, lookTarget, forward, horizFwd, lookYaw * 0.45)
    }

    /// Pure chase-camera framing helper with smooth horizontal glance-left/right orbit around the rider.
    /// Positive `lookYaw` turns the gaze right (+right) while orbiting the camera slightly left-rear so the rider
    /// stays nicely framed in profile looking out over the scenery.
    static func computeChaseCamera(
        riderPosition: SIMD3<Float>,
        riderTangent: SIMD3<Float>,
        lookPosition: SIMD3<Float>,
        lookYaw: Float
    ) -> (camPos: SIMD3<Float>, lookTarget: SIMD3<Float>, forward: SIMD3<Float>, gazeHorizFwd: SIMD3<Float>, camYaw: Float) {
        func rotateHoriz(_ v: SIMD3<Float>, yaw: Float) -> SIMD3<Float> {
            let c = cos(yaw), s = sin(yaw)
            return SIMD3<Float>(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
        }

        let camYaw = lookYaw * 0.82
        let baseCamBack = riderTangent * 6.3
        let baseLookVec = (lookPosition + SIMD3<Float>(0, 2.15, 0)) - riderPosition
        let camPos: SIMD3<Float>
        let lookTarget: SIMD3<Float>
        if abs(camYaw) > 0.0005 {
            let panBack = rotateHoriz(baseCamBack, yaw: camYaw)
            let rawPanLook = rotateHoriz(baseLookVec, yaw: camYaw)
            // Gently level vertical look pitch toward horizon when gazing sideways so steep climbs look across the valley
            let sideBlend = min(1.0, abs(camYaw) / 0.75)
            let leveledY = rawPanLook.y * (1.0 - sideBlend * 0.65) + 2.15 * (sideBlend * 0.65)
            camPos = riderPosition - panBack + SIMD3<Float>(0, 2.85, 0)
            lookTarget = riderPosition + SIMD3<Float>(rawPanLook.x, leveledY, rawPanLook.z)
        } else {
            camPos = riderPosition - baseCamBack + SIMD3<Float>(0, 2.85, 0)
            lookTarget = lookPosition + SIMD3<Float>(0, 2.15, 0)
        }
        let forward = simd_normalize(lookTarget - camPos)
        let rawHorizFwd = SIMD3<Float>(riderTangent.x, 0, riderTangent.z)
        let horizFwd = simd_length_squared(rawHorizFwd) > 1e-6 ? simd_normalize(rawHorizFwd) : SIMD3<Float>(0, 0, -1)
        let gazeHorizFwd = abs(camYaw) > 0.0005 ? simd_normalize(rotateHoriz(horizFwd, yaw: camYaw)) : horizFwd
        return (camPos, lookTarget, forward, gazeHorizFwd, camYaw)
    }

    /// Computes Sky Islands dynamic vertical FOV (degrees): serene ~62.5° in recovery -> exhilarating ~71° in VO2/anaerobic,
    /// smoothly and boundedly combining workout effort, anticipation swell, speed, and jet-stream slipstream boost.
    public static func skyIslandsFOVDegrees(
        speedMS: Double,
        jetStreamMultiplier: Float,
        cue: SkyWorkoutCueState
    ) -> Float {
        let safeSpeed = speedMS.isFinite ? speedMS : 0.0
        let speedBoost = Float(max(0.0, min(1.0, (safeSpeed - 7.5) / 10.0)))
        let safeJet = jetStreamMultiplier.isFinite ? max(1.0, jetStreamMultiplier) : 1.0
        if !cue.isInitialized {
            let jetFOVBoost = max(0.0, min(11.0, (safeJet - 1.0) * 12.5))
            return min(84.0, 64.0 + speedBoost * 9.0 + jetFOVBoost)
        }
        let effort = max(0.0, min(1.0, cue.workoutEffort.isFinite ? cue.workoutEffort : 0.0))
        let swell = max(0.0, min(1.0, cue.transitionSwell.isFinite ? cue.transitionSwell : 0.0))
        let calm = max(0.0, min(1.0, cue.recoveryCalm.isFinite ? cue.recoveryCalm : 0.0))
        let effortFOV = 62.5 + effort * 8.5 + swell * 1.35 - calm * 0.65
        let gentleSpeedFOV = speedBoost * 2.4
        let jetFOVBoost = max(0.0, min(8.5, (safeJet - 1.0) * 9.5))
        return max(60.0, min(82.0, effortFOV + gentleSpeedFOV + jetFOVBoost))
    }

    /// Right-handed Reversed-Z perspective projection for Metal depth [0, 1] (`near -> 1.0`, `far -> 0.0`).
    static func perspectiveRightHandedReversedZ(fovYRadians: Float, aspect: Float, nearZ: Float, farZ: Float) -> simd_float4x4 {
        let ys = 1.0 / tan(fovYRadians * 0.5)
        let xs = ys / max(0.01, aspect)
        let denom = max(1e-4, farZ - nearZ)
        return simd_float4x4(columns: (
            SIMD4<Float>(xs, 0, 0, 0),
            SIMD4<Float>(0, ys, 0, 0),
            SIMD4<Float>(0, 0, nearZ / denom, -1),
            SIMD4<Float>(0, 0, (nearZ * farZ) / denom, 0)
        ))
    }

    /// Applies subpixel Halton jitter (in pixels) to a right-handed projection matrix (`w_clip = -z_eye`).
    static func applyProjectionJitter(_ proj: simd_float4x4, jitterPixels: SIMD2<Float>, width: Int, height: Int) -> simd_float4x4 {
        var jittered = proj
        let jx = jitterPixels.x * 2.0 / Float(max(1, width))
        let jy = jitterPixels.y * 2.0 / Float(max(1, height))
        jittered.columns.2.x -= jx
        jittered.columns.2.y -= jy
        return jittered
    }

    private func encodeFrame(
        commandBuffer: MTLCommandBuffer,
        finalPassDescriptor: MTLRenderPassDescriptor,
        targetWidth: Int,
        targetHeight: Int,
        course: Course,
        snapshot: RideRenderSnapshot,
        aspect: Float,
        frameDelta: Float?,
        enableTAA: Bool = false
    ) -> Bool {
        let quality = snapshot.renderPerformance.quality
        let scenePipelines = activeScenePipelines(for: quality)
        guard let activeShadowTex = ensureShadowMapTexture(size: quality.shadowMapSize),
              let targets = ensureHDRTargets(width: targetWidth, height: targetHeight, sampleCount: scenePipelines.sampleCount),
              targets.bloomMips.count == 4 else { return false }
        let isSkyIslands = (snapshot.style == .skyIslands)
        let isKelpWorld = (snapshot.style == .kelpWorld)
        if isKelpWorld && prevTAAStyle != .kelpWorld {
            kelpRenderer.resetTransientState()
        }
        let kelpFrame: KelpFrameContext? = isKelpWorld
            ? kelpRenderer.prepareFrame(course: course, snapshot: snapshot, frameDelta: frameDelta)
            : nil
        let riderSample: CourseSample = snapshot.ergControlMode == .softERG
            ? course.sampleForRide(atDistance: snapshot.distance)
            : course.sampleForRide(atElapsed: snapshot.elapsed)
        let lookSample = course.sample(atDistance: riderSample.distance + 34.0)
        let dBehind = max(0.0, riderSample.distance - 10.0)
        let dAhead = min(course.totalDistance, riderSample.distance + 10.0)
        let curveBehind = course.sample(atDistance: dBehind)
        let curveAhead = course.sample(atDistance: dAhead)

        // Compute actual 3D rider world position & flight attitude (in Sky Islands/Kelp World, true 3D toroidal position + heading!)
        let skyHeading: Float = (isSkyIslands && snapshot.skyFlight.isInitialized) ? snapshot.skyFlight.headingRadians : 0.0
        let skyHorizFwd = SkyFlightController.forwardVector(forHeading: skyHeading)
        let skyHorizRight = SkyFlightController.rightVector(forHeading: skyHeading)
        let riderWorldPosition: SIMD3<Float>
        let skyAltAboveClouds: Float
        let skyBank: Float
        let skyPitch: Float
        let skyJetMult: Float
        if let kf = kelpFrame {
            riderWorldPosition = kf.riderPosition
            skyAltAboveClouds = 0.0
            skyBank = 0.0
            skyPitch = 0.0
            skyJetMult = 1.0
        } else if isSkyIslands {
            if snapshot.skyFlight.isInitialized {
                riderWorldPosition = snapshot.skyFlight.worldPosition
                skyAltAboveClouds = snapshot.skyFlight.altitudeAboveClouds
                skyBank = snapshot.skyFlight.bankAngle
                skyPitch = snapshot.skyFlight.pitchAngle
                skyJetMult = snapshot.skyFlight.jetStreamMultiplier
            } else {
                let defaultCloudY = skyIslandsField?.cloudSurfaceHeight(atWorldXZ: .zero) ?? SkyIslandsField.baseCloudDeckY
                riderWorldPosition = SIMD3<Float>(0, defaultCloudY + SkyIslandsField.defaultSpawnAltitudeAboveDeck, 0)
                skyAltAboveClouds = SkyIslandsField.defaultSpawnAltitudeAboveDeck
                skyBank = 0.0
                skyPitch = 0.0
                skyJetMult = 1.0
            }
        } else {
            riderWorldPosition = riderSample.position
            skyAltAboveClouds = 0.0
            skyBank = 0.0
            skyPitch = 0.0
            skyJetMult = 1.0
        }

        // Advance articulated rider pose FIRST so head turn, chase-camera glance pan, and shadow cascades stay 100% in sync!
        let arcSpan = Float(max(1.0, dAhead - dBehind))
        let tBehindH = simd_normalize(SIMD2<Float>(curveBehind.tangent.x, curveBehind.tangent.z))
        let tAheadH = simd_normalize(SIMD2<Float>(curveAhead.tangent.x, curveAhead.tangent.z))
        let rightH = simd_normalize(SIMD2<Float>(riderSample.right.x, riderSample.right.z))
        let signedCurvature = isSkyIslands ? 0.0 : (simd_dot(tAheadH - tBehindH, rightH) / arcSpan)
        let effectiveLookYaw: Float = isSkyIslands
            ? max(-0.30, min(0.30, skyBank * 0.55))
            : snapshot.lookYaw
        let pose: RiderPoseState
        if let dt = frameDelta {
            pose = riderAnimator.step(
                dt: dt,
                cadenceRPM: snapshot.cadenceRPM,
                speedMS: snapshot.speedMS * Double(skyJetMult),
                curvature: signedCurvature,
                powerFraction: snapshot.powerFraction,
                isPaused: snapshot.isPaused,
                visualTime: Float(snapshot.visualTime),
                lookYawTarget: effectiveLookYaw,
                standingCadenceThresholdRPM: snapshot.standingCadenceThresholdRPM
            )
        } else {
            let snapCrank = Float(snapshot.visualTime * (snapshot.cadenceRPM / 60.0) * .pi * 2.0)
                .truncatingRemainder(dividingBy: .pi * 2.0)
            pose = RiderAnimator.snapPose(
                cadenceRPM: snapshot.cadenceRPM,
                speedMS: snapshot.speedMS * Double(skyJetMult),
                curvature: signedCurvature,
                powerFraction: snapshot.powerFraction,
                crankAngle: snapshot.isPaused ? 1.05 : snapCrank,
                isPaused: snapshot.isPaused,
                visualTime: Float(snapshot.visualTime),
                lookYaw: effectiveLookYaw,
                standingCadenceThresholdRPM: snapshot.standingCadenceThresholdRPM
            )
        }

        let cam: (camPos: SIMD3<Float>, lookTarget: SIMD3<Float>, forward: SIMD3<Float>, gazeHorizFwd: SIMD3<Float>, camYaw: Float)
        if let kf = kelpFrame {
            cam = (kf.camPos, kf.lookTarget, kf.forward, kf.gazeHorizFwd, 0.0)
        } else if isSkyIslands {
            cam = Self.computeSkyChaseCamera(
                riderPosition: riderWorldPosition,
                riderForward: skyHorizFwd,
                riderRight: skyHorizRight,
                altitudeAboveClouds: skyAltAboveClouds,
                bankAngle: skyBank,
                lookYaw: pose.lookYaw
            )
        } else {
            cam = Self.computeChaseCamera(
                riderPosition: riderWorldPosition,
                riderTangent: riderSample.tangent,
                lookPosition: lookSample.position,
                lookYaw: pose.lookYaw
            )
        }
        let camPos = cam.camPos
        let lookTarget = cam.lookTarget
        let forward = cam.forward
        let camYaw = cam.camYaw

        // Dynamic FOV widens smoothly with workout effort (62.5° calm recovery -> 71° VO2), speed, and jet streams!
        // Reversed-Z (near = 1.0, far = 0.0) gives far superior float32 depth precision all the way to 4500m!
        let speedBoost = Float(max(0, min(1, (snapshot.speedMS - 7.5) / 10.0)))
        let fovDeg: Float
        if let kf = kelpFrame {
            fovDeg = kf.fovDeg
        } else if isSkyIslands {
            fovDeg = Self.skyIslandsFOVDegrees(speedMS: snapshot.speedMS, jetStreamMultiplier: skyJetMult, cue: snapshot.skyWorkoutCue)
        } else {
            fovDeg = 62.0 + speedBoost * 9.0
        }
        let farZ: Float = isKelpWorld ? KelpWorldRenderer.farZ : (isSkyIslands ? 4500.0 : 1150.0)
        let unjitteredProj = Self.perspectiveRightHandedReversedZ(
            fovYRadians: fovDeg * .pi / 180.0, aspect: aspect, nearZ: 0.4, farZ: farZ
        )
        let view = lookAtRightHanded(eye: camPos, target: lookTarget, up: SIMD3<Float>(0, 1, 0))
        let proj: simd_float4x4
        if enableTAA {
            let jitterPx = Self.taaHaltonJitter[taaFrameIndex % Self.taaHaltonJitter.count]
            proj = Self.applyProjectionJitter(unjitteredProj, jitterPixels: jitterPx, width: targetWidth, height: targetHeight)
        } else {
            proj = unjitteredProj
        }
        let vp = proj * view
        let invVP = simd_inverse(vp)

        let sunDir: SIMD3<Float>
        switch snapshot.style {
        case .forestValley:
            // Golden late-afternoon 3/4 cross-sun: sculpts trees & mountain relief while staying cleanly off the center HUD
            sunDir = simd_normalize(SIMD3<Float>(0.78, 0.44, -0.44))
        case .alpineHigh:
            // Crisp high-altitude afternoon cross-sun: carves sharp snow/granite ridges & bridge arches cleanly off the HUD
            sunDir = simd_normalize(SIMD3<Float>(0.73, 0.50, -0.46))
        case .riverValley:
            // Warm golden afternoon cross-sun high enough to flood the broad valley floor, rivers & wooded hills with light
            sunDir = simd_normalize(SIMD3<Float>(0.62, 0.58, -0.52))
        case .skyIslands:
            // Bright high-altitude midday/afternoon sunshine: crisp white cumulus tops, azure sky & vivid sunlit meadows
            sunDir = SkyCloudVolumes.sunDirection // baked into the cloud light volumes
        case .kelpWorld:
            // Tilted underwater sun (~28° off zenith): stays inside Snell's critical cone & avoids shadow zenith degeneracy
            sunDir = KelpWorldRenderer.sunDirection
        }

        // Build 3 texel-snapped orthographic directional shadow cascades
        let cascadeSpecs = isKelpWorld ? KelpWorldRenderer.shadowCascadeSpecs : ShadowCascadeBuilder.specs
        let cascadeVPs = cascadeSpecs.map { spec in
            ShadowCascadeBuilder.buildLightVP(
                spec: spec,
                riderPosition: riderWorldPosition,
                horizForward: cam.gazeHorizFwd,
                sunDir: sunDir,
                shadowMapSize: shadowMapSize
            )
        }

        let skyCurrentsProminence: Float = snapshot.skyCurrentsProminence.isFinite
            ? Float(max(RideEngine.minSkyCurrentsProminence, min(RideEngine.maxSkyCurrentsProminence, snapshot.skyCurrentsProminence)))
            : Float(RideEngine.defaultSkyCurrentsProminence)

        let skyCueActive = isSkyIslands && snapshot.skyWorkoutCue.isInitialized
        let skyEffort: Float = skyCueActive
            ? max(0.0, min(1.0, snapshot.skyWorkoutCue.workoutEffort.isFinite ? snapshot.skyWorkoutCue.workoutEffort : 0.0))
            : 0.0
        let skySwell: Float = skyCueActive
            ? max(0.0, min(1.0, snapshot.skyWorkoutCue.transitionSwell.isFinite ? snapshot.skyWorkoutCue.transitionSwell : 0.0))
            : 0.0
        let skyCalm: Float = skyCueActive
            ? max(0.0, min(1.0, snapshot.skyWorkoutCue.recoveryCalm.isFinite ? snapshot.skyWorkoutCue.recoveryCalm : 0.0))
            : 0.0
        let skyWispOffset: Float = skyCueActive
            ? (snapshot.skyWorkoutCue.wispPhaseOffset.isFinite ? snapshot.skyWorkoutCue.wispPhaseOffset : 0.0)
            : 0.0
        let skyAheadWeather: Float = skyCueActive
            ? max(0.0, min(1.0, snapshot.skyWorkoutCue.aheadWeatherEffort.isFinite ? snapshot.skyWorkoutCue.aheadWeatherEffort : skyEffort))
            : 0.0
        let skyFrontDist: Float = skyCueActive
            ? max(0.0, snapshot.skyWorkoutCue.weatherFrontDistanceMeters.isFinite ? snapshot.skyWorkoutCue.weatherFrontDistanceMeters : 0.0)
            : 0.0
        let skyFrontBand: Float = 65.0 + 195.0 * min(1.0, skyFrontDist / 1400.0)
        let skyFrontIntensity: Float = skyCueActive
            ? max(0.0, min(1.0, snapshot.skyWorkoutCue.weatherFrontIntensity.isFinite ? snapshot.skyWorkoutCue.weatherFrontIntensity : 0.0))
            : 0.0
        let skyWeatherFrontVec = SIMD4<Float>(skyAheadWeather, skyFrontDist, skyFrontBand, skyFrontIntensity)

        var uniforms = RideUniforms(
            viewProjection: vp,
            invViewProjection: invVP,
            modelMatrix: matrix_identity_float4x4,
            lightViewProjection: cascadeVPs[0],
            shadowLightVP0: cascadeVPs[0],
            shadowLightVP1: cascadeVPs[1],
            shadowLightVP2: cascadeVPs[2],
            shadowCascadeParams: SIMD4<Float>(
                cascadeSpecs[0].splitDist,
                cascadeSpecs[1].splitDist,
                cascadeSpecs[2].splitDist,
                skyCurrentsProminence
            ),
            cameraPos: SIMD4<Float>(camPos, Float(snapshot.visualTime)),
            forwardDir: SIMD4<Float>(forward, Float(snapshot.style.rawValue)),
            zoneColor: SIMD4<Float>(snapshot.zone.rgb, Float(snapshot.powerFraction)),
            rideParams: SIMD4<Float>(
                Float(riderSample.distance),
                Float(snapshot.speedMS),
                Float(snapshot.cadenceRPM),
                snapshot.ergCompliance
            ),
            sunDir: SIMD4<Float>(sunDir, Float(snapshot.grade)),
            wildlifeParams: SIMD4<Float>(
                Float(snapshot.wildlifeDensities.averageDensity),
                1.0,
                0,
                0
            ),
            markerParams: SIMD4<Float>(
                Float(snapshot.sectionMarkerStyle.rawValue),
                Float(course.gates.count),
                0,
                0
            ),
            wildlifeLegIK: .zero,
            wildlifeGaitParams: .zero,
            skyWorkoutParams: SIMD4<Float>(skyEffort, skySwell, skyCalm, skyWispOffset),
            skyWeatherFront: skyWeatherFrontVec,
            riverFloorProfile: riverValleyBackdrop?.profile ?? RiverValleyFloorProfile()
        )

        // Build articulated cyclist + bicycle geometry (or full Gossamer human-powered airplane in Sky Islands!)
        let cloudWingFlex: Float = isSkyIslands
            ? (snapshot.skyFlight.cloudUpdraftMS * 0.045 + snapshot.skyFlight.cloudDensity * 0.18)
            : 0.0
        let visualTForFlex = Float(snapshot.visualTime)
        let effortAirFlutter: Float = (skyCueActive && !snapshot.isPaused)
            ? skyEffort * (0.068 * sin(visualTForFlex * 8.4) + 0.036 * cos(visualTForFlex * 13.7))
            : 0.0
        let effortWingLoad: Float = skyCueActive
            ? (skyEffort * 0.44 + skySwell * 0.14 - skyCalm * 0.08 + effortAirFlutter)
            : 0.0
        let skyWingFlex: Float = isSkyIslands
            ? max(-0.8, min(1.0, snapshot.skyFlight.verticalSpeedMS * 0.08 + abs(skyBank) * 0.45 + (skyJetMult - 1.0) * 0.25 + cloudWingFlex + effortWingLoad))
            : 0.0
        let liveCadence = Float(snapshot.isPaused ? 0.0 : snapshot.cadenceRPM)
        if !isKelpWorld {
            RiderMeshBuilder.build(
                pose: pose,
                appearance: snapshot.riderAppearance,
                gliderWings: isSkyIslands,
                wingFlex: skyWingFlex,
                cadenceRPM: liveCadence,
                into: &riderScratchVerts
            )
        } else {
            riderScratchVerts.removeAll(keepingCapacity: true)
        }
        var riderWingsBufForFrame: MTLBuffer? = nil
        if isSkyIslands {
            RiderMeshBuilder.buildGliderWingSails(
                wingFlex: skyWingFlex,
                crankAngle: pose.crankAngle,
                cadenceRPM: liveCadence,
                isPaused: snapshot.isPaused,
                workoutEffort: skyEffort,
                visualTime: visualTForFlex,
                wispPhaseOffset: skyWispOffset,
                into: &riderWingsScratchVerts
            )
            if !riderWingsScratchVerts.isEmpty, let wingBuf = ensureRiderWingsRingBuffers(vertexCount: riderWingsScratchVerts.count) {
                riderWingsScratchVerts.withUnsafeBytes { raw in
                    if let src = raw.baseAddress {
                        memcpy(wingBuf.contents(), src, raw.count)
                    }
                }
                riderWingsBufForFrame = wingBuf
            }
        }
        // Forward rider unclip & lean into wildlifeParams.zw so the road shader adds crisp ground contact occlusion under tires & planted shoe!
        uniforms.wildlifeParams.z = pose.unclipAmount * pose.unclipAmount * (3.0 - 2.0 * pose.unclipAmount)
        uniforms.wildlifeParams.w = pose.totalBikeLean

        var riderBufForFrame: MTLBuffer? = nil
        var riderUniforms = uniforms
        if let kf = kelpFrame {
            riderUniforms.modelMatrix = kf.mantaModelMatrix
        }
        if !isKelpWorld, !riderScratchVerts.isEmpty, let riderBuf = ensureRiderRingBuffers(vertexCount: riderScratchVerts.count) {
            riderScratchVerts.withUnsafeBytes { raw in
                if let src = raw.baseAddress {
                    memcpy(riderBuf.contents(), src, raw.count)
                }
            }
            let worldUp = SIMD3<Float>(0, 1, 0)
            let fwd: SIMD3<Float>
            let lean: Float
            if isSkyIslands {
                // Pitch nose up in climbs / down in descents along the aircraft's true 3D heading with coordinated bank roll
                // plus subtle taut aerodynamic micro-energy during hard efforts vs tranquil glide in recovery
                let briskEnergy = (skyCueActive && !snapshot.isPaused && skyEffort > 0.30)
                    ? ((skyEffort - 0.30) / 0.70)
                    : 0.0
                let airPitch = cos(visualTForFlex * 6.8) * 0.0035 * briskEnergy
                let airRoll = sin(visualTForFlex * 5.4) * 0.0070 * briskEnergy
                let effPitch = max(-0.36, min(0.38, skyPitch + airPitch))
                fwd = simd_normalize(skyHorizFwd * cos(effPitch) + worldUp * sin(effPitch))
                lean = skyBank + pose.cadenceLean * 0.06 + airRoll
            } else {
                fwd = riderSample.tangent
                lean = pose.totalBikeLean
            }
            let rightBase = simd_normalize(simd_cross(fwd, worldUp))
            let upBase = simd_normalize(simd_cross(rightBase, fwd))

            // Positive leanAngle tilts top of bike (+up) toward +rightBase (leaning INTO a right turn!)
            let up = simd_normalize(upBase * cos(lean) + rightBase * sin(lean))
            let right = simd_normalize(simd_cross(fwd, up))

            // Rider local space faces -Z, so local +Z maps to -fwd
            riderUniforms.modelMatrix = simd_float4x4(columns: (
                SIMD4<Float>(right, 0),
                SIMD4<Float>(up, 0),
                SIMD4<Float>(-fwd, 0),
                SIMD4<Float>(riderWorldPosition, 1)
            ))
            // Tag rider/bike pixels in HDR alpha (0.0 vs. 1.0 static world) for exact TAA rider motion reprojection
            riderUniforms.markerParams.z = 1.0
            if snapshot.customJerseyEnabled && customJerseyTexture != nil {
                riderUniforms.markerParams.w = 1.0
            } else if snapshot.riderAppearance.useCustomJerseyColor {
                riderUniforms.markerParams.w = 2.0
            } else {
                riderUniforms.markerParams.w = 0.0
            }
            riderBufForFrame = riderBuf
        }

        // Build dynamic Sky Islands diegetic weather-front curtain (9), subtle forecast wind-stream (7),
        // wingtip airflow slipstreams (8) & headwind streaks (10)
        var skyDynamicFxBufForFrame: MTLBuffer? = nil
        skyDynamicFxScratchVerts.removeAll(keepingCapacity: true)
        if skyCueActive {
            let effectiveFlight = SkyFlightRenderState(
                isInitialized: true,
                worldPosition: riderWorldPosition,
                headingRadians: skyHeading,
                bankTrimNotch: snapshot.skyFlight.bankTrimNotch,
                flightDistanceMeters: snapshot.skyFlight.flightDistanceMeters,
                altitudeAboveClouds: skyAltAboveClouds,
                worldY: riderWorldPosition.y,
                verticalSpeedMS: snapshot.skyFlight.isInitialized ? snapshot.skyFlight.verticalSpeedMS : 0.0,
                jetStreamMultiplier: skyJetMult,
                jetStreamIntensity: snapshot.skyFlight.isInitialized ? snapshot.skyFlight.jetStreamIntensity : 0.0,
                activeThermal: snapshot.skyFlight.activeThermal,
                bankAngle: skyBank,
                pitchAngle: skyPitch,
                shearIntensity: snapshot.skyFlight.shearIntensity,
                shearDirection: snapshot.skyFlight.shearDirection,
                cloudDensity: snapshot.skyFlight.cloudDensity,
                cloudUpdraftMS: snapshot.skyFlight.cloudUpdraftMS,
                isInsideCloud: snapshot.skyFlight.isInsideCloud
            )
            // Atmospheric horizon front curtain persists smoothly when paused (matching frozen storm sky & clouds)
            SkyIslandsMeshBuilder.appendWeatherFrontCurtain(
                flight: effectiveFlight,
                cue: snapshot.skyWorkoutCue,
                cameraPos: camPos,
                isPaused: snapshot.isPaused,
                into: &skyDynamicFxScratchVerts
            )
            if !snapshot.isPaused {
                let rawSpeed = Float(max(0.0, snapshot.speedMS.isFinite ? snapshot.speedMS : 10.0))
                let skyAirspeed = SkyFlightController.skyAirspeedMS(roadSpeedMS: rawSpeed, workoutEffort: skyEffort, transitionSwell: skySwell)
                if let liveDt = frameDelta {
                    SkyIslandsMeshBuilder.appendForecastWindStream(
                        flight: effectiveFlight,
                        cue: snapshot.skyWorkoutCue,
                        field: skyIslandsField,
                        baseSpeedMS: skyAirspeed,
                        cameraPos: camPos,
                        isPaused: snapshot.isPaused,
                        frameDelta: liveDt,
                        liftFilter: &skyForecastLiftFilter,
                        into: &skyDynamicFxScratchVerts
                    )
                } else {
                    SkyIslandsMeshBuilder.appendForecastWindStream(
                        flight: effectiveFlight,
                        cue: snapshot.skyWorkoutCue,
                        field: skyIslandsField,
                        baseSpeedMS: skyAirspeed,
                        cameraPos: camPos,
                        isPaused: snapshot.isPaused,
                        into: &skyDynamicFxScratchVerts
                    )
                }
                if riderBufForFrame != nil {
                    SkyIslandsMeshBuilder.appendWingtipSlipstreams(
                        aircraftModelMatrix: riderUniforms.modelMatrix,
                        flight: effectiveFlight,
                        cue: snapshot.skyWorkoutCue,
                        baseSpeedMS: skyAirspeed,
                        wingFlex: skyWingFlex,
                        cameraPos: camPos,
                        isPaused: snapshot.isPaused,
                        into: &skyDynamicFxScratchVerts
                    )
                }
                SkyIslandsMeshBuilder.appendHeadwindStreaks(
                    flight: effectiveFlight,
                    cue: snapshot.skyWorkoutCue,
                    cameraPos: camPos,
                    visualTime: visualTForFlex,
                    isPaused: snapshot.isPaused,
                    into: &skyDynamicFxScratchVerts
                )
            } else if frameDelta != nil {
                skyForecastLiftFilter.reset()
            }
            if !skyDynamicFxScratchVerts.isEmpty,
               let dynBuf = ensureSkyDynamicFxRingBuffers(vertexCount: skyDynamicFxScratchVerts.count) {
                skyDynamicFxScratchVerts.withUnsafeBytes { raw in
                    if let src = raw.baseAddress {
                        memcpy(dynBuf.contents(), src, raw.count)
                    }
                }
                skyDynamicFxBufForFrame = dynBuf
            }
        } else if frameDelta != nil {
            skyForecastLiftFilter.reset()
        }

        let riderDist = Float(riderSample.distance)
        let buffers: NatureWorldBuffers
        let flockSim: WildlifeFlockSimulator
        let groundSim: WildlifeGroundAnimalSimulator
        switch snapshot.style {
        case .forestValley:
            buffers = forestValleyBuffers
            flockSim = forestFlockSimulator
            groundSim = forestGroundSimulator
        case .alpineHigh:
            buffers = alpineHighBuffers
            flockSim = alpineFlockSimulator
            groundSim = alpineGroundSimulator
        case .riverValley:
            buffers = riverValleyBuffers
            flockSim = riverFlockSimulator
            groundSim = riverGroundSimulator
        case .skyIslands:
            buffers = skyIslandsBuffers
            flockSim = skyIslandsFlockSimulator
            groundSim = skyIslandsGroundSimulator
        case .kelpWorld:
            buffers = skyIslandsBuffers
            flockSim = skyIslandsFlockSimulator
            groundSim = skyIslandsGroundSimulator
        }

        func sceneRange(behind: Float, ahead: Float) -> ClosedRange<Float> {
            if snapshot.style == .riverValley {
                let halfY: Float = tan(fovDeg * .pi / 360)
                let halfAngle: Float = atan(halfY * sqrt(1 + aspect * aspect))
                return RiverValleyDrawWindows.visibleRange(course: course, u: -riderSample.position.z,
                    radius: ahead + 16, minimumBehind: behind,
                    forward: cam.forward, coneHalfAngle: halfAngle)
            }
            return (riderDist - behind)...(riderDist + ahead)
        }
        // Update visible dynamic corvid flocks & terrain-walking ground wildlife once per frame before shadow & main passes
        var dynamicFlocksForFrame: [WildlifeSpecies: (buffer: MTLBuffer, count: Int, rigBuffer: MTLBuffer?)] = [:]
        if !isKelpWorld && snapshot.wildlifeDensities.anyEnabled {
            let flockRange = sceneRange(behind: 120 + Float(abs(camYaw) > 0.0005 ? 50 : 0), ahead: 680)
            let flockMinDist = flockRange.lowerBound
            let flockMaxDist = flockRange.upperBound
            for species in WildlifeSpecies.allCases where species.isDynamicFlock {
                guard snapshot.wildlifeDensities[species] > 0.005,
                      let plans = buffers.flockPlans[species], !plans.isEmpty else { continue }
                if let dt = frameDelta {
                    flockSim.step(
                        species: species,
                        plans: plans,
                        riderDist: riderDist,
                        dt: dt,
                        minDist: flockMinDist,
                        maxDist: flockMaxDist,
                        into: &dynamicFlockScratch
                    )
                } else {
                    WildlifeFlockSimulator.evaluateSnapshot(
                        plans: plans,
                        riderDist: riderDist,
                        minDist: flockMinDist,
                        maxDist: flockMaxDist,
                        into: &dynamicFlockScratch
                    )
                }
                if !dynamicFlockScratch.isEmpty,
                   let buf = ensureDynamicFlockBuffer(for: species, instanceCount: dynamicFlockScratch.count) {
                    dynamicFlockScratch.withUnsafeBytes { raw in
                        if let src = raw.baseAddress {
                            memcpy(buf.contents(), src, raw.count)
                        }
                    }
                    dynamicFlocksForFrame[species] = (buf, dynamicFlockScratch.count, nil)
                }
            }

            let riderWorldPos = riderSample.position
            let riderSpeedF = Float(snapshot.speedMS)
            for species in WildlifeSpecies.allCases where species.isDynamicGroundWalker {
                let spDensity = Float(snapshot.wildlifeDensities[species])
                if spDensity <= 0.005 {
                    if frameDelta != nil {
                        forestGroundSimulator.clear(species: species)
                        alpineGroundSimulator.clear(species: species)
                        riverGroundSimulator.clear(species: species)
                    }
                    continue
                }
                guard let plans = buffers.walkerPlans[species], !plans.isEmpty else { continue }
                let hasPBROverride = AssetSlot(wildlifeSpecies: species).flatMap { pbrAssets[$0] } != nil
                if let dt = frameDelta {
                    groundSim.stepWithRig(
                        species: species,
                        plans: plans,
                        course: course,
                        terrainQuery: buffers.wildlifeTerrainQuery,
                        riderPos: riderWorldPos,
                        riderDist: riderDist,
                        riderSpeed: riderSpeedF,
                        worldTime: snapshot.visualTime,
                        dt: dt,
                        minDist: flockMinDist,
                        maxDist: flockMaxDist,
                        density: spDensity,
                        into: &dynamicFlockScratch,
                        outRigBones: &dynamicRigBoneScratch,
                        emitRigBones: !hasPBROverride,
                        applyRigidSideSlopeSink: hasPBROverride
                    )
                } else {
                    WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                        species: species,
                        plans: plans,
                        course: course,
                        terrainQuery: buffers.wildlifeTerrainQuery,
                        riderPos: riderWorldPos,
                        riderSpeed: riderSpeedF,
                        worldTime: snapshot.visualTime,
                        minDist: flockMinDist,
                        maxDist: flockMaxDist,
                        density: spDensity,
                        into: &dynamicFlockScratch,
                        outRigBones: &dynamicRigBoneScratch,
                        emitRigBones: !hasPBROverride,
                        applyRigidSideSlopeSink: hasPBROverride
                    )
                }
                if !dynamicFlockScratch.isEmpty,
                   let buf = ensureDynamicFlockBuffer(for: species, instanceCount: dynamicFlockScratch.count) {
                    dynamicFlockScratch.withUnsafeBytes { raw in
                        if let src = raw.baseAddress {
                            memcpy(buf.contents(), src, raw.count)
                        }
                    }
                    var rigBuf: MTLBuffer? = nil
                    if !hasPBROverride,
                       dynamicRigBoneScratch.count == dynamicFlockScratch.count * LandAnimalRigSolver.boneCount,
                       let rb = ensureDynamicRigBoneBuffer(for: species, matrixCount: dynamicRigBoneScratch.count) {
                        dynamicRigBoneScratch.withUnsafeBytes { raw in
                            if let src = raw.baseAddress {
                                memcpy(rb.contents(), src, raw.count)
                            }
                        }
                        rigBuf = rb
                    }
                    dynamicFlocksForFrame[species] = (buf, dynamicFlockScratch.count, rigBuf)
                }
            }
            if frameDelta != nil {
                groundSim.collectWadingRipples(near: riderWorldPos, into: &dynamicWaderScratch, maxCount: 16)
            } else {
                dynamicWaderScratch.removeAll(keepingCapacity: true)
            }
        } else {
            dynamicWaderScratch.removeAll(keepingCapacity: true)
            if frameDelta != nil {
                forestGroundSimulator.reset()
                alpineGroundSimulator.reset()
                riverGroundSimulator.reset()
            }
        }

        if isSkyIslands, let field = skyIslandsField, let terrain = skyIslandVertexBuffer, let effects = skyEffectsVertexBuffer {
            skyOutcrops.prepare(camera: camPos, field: field, terrain: terrain, islands: skyIslandChunks,
                                effects: effects, water: skyIslandWaterChunks, falls: skyEffectsChunks)
        }

        // 0. 3-Cascade Directional Sun Shadow Map Passes (depth-only 2048x2048 x 3 array slices)
        for (cascadeIdx, spec) in cascadeSpecs.enumerated() {
            var cascadeUniforms = uniforms
            cascadeUniforms.lightViewProjection = cascadeVPs[cascadeIdx]

            let shadowPass = MTLRenderPassDescriptor()
            shadowPass.depthAttachment.texture = activeShadowTex
            shadowPass.depthAttachment.slice = cascadeIdx
            shadowPass.depthAttachment.loadAction = .clear
            shadowPass.depthAttachment.storeAction = .store
            shadowPass.depthAttachment.clearDepth = 1.0

            guard let shadowEnc = commandBuffer.makeRenderCommandEncoder(descriptor: shadowPass) else { continue }
            shadowEnc.setDepthStencilState(shadowDepthState)
            shadowEnc.setCullMode(.none)
            // Depth clamping (pancaking) prevents tall up-sun mountains/ridges from clipping the near plane and leaving holes!
            if ShadowCascadeBuilder.usesDepthClamp {
                shadowEnc.setDepthClipMode(.clamp)
            }
            shadowEnc.setDepthBias(spec.depthBias, slopeScale: spec.slopeScale, clamp: spec.biasClamp)

            let minTerrainDist = riderDist - spec.terrainBehind
            let maxTerrainDist = riderDist + spec.terrainAhead
            let minTreeDist = riderDist - spec.treeBehind
            let maxTreeDist = riderDist + spec.treeAhead

            // World geometry (terrain mountains/ridges, stone bridges, gantry arches, road deck, 3D Sky Islands, or Kelp World)
            if let kf = kelpFrame {
                kelpRenderer.encodeShadowCascade(
                    encoder: shadowEnc,
                    cascadeIndex: cascadeIdx,
                    spec: spec,
                    cascadeUniforms: cascadeUniforms,
                    frame: kf
                )
                shadowEnc.endEncoding()
                continue
            }
            shadowEnc.setRenderPipelineState(shadowWorldPipeline)
            shadowEnc.setVertexBytes(&cascadeUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
            if let natBuf = buffers.worldVertexBuffer, buffers.worldVertexCount > 0 {
                shadowEnc.setVertexBuffer(natBuf, offset: 0, index: 0)
                shadowEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: buffers.worldVertexCount)
            }
            let shadowFocus = riderWorldPosition + cam.gazeHorizFwd * spec.forwardOffset
            let shadowSkyRadius = spec.halfExtent + 165.0
            let shadowSkyIslands: [VisibleSkyIsland] = isSkyIslands
                ? collectVisibleSkyIslands(referencePos: shadowFocus, maxDist: shadowSkyRadius, frustum: nil)
                : []
            if isSkyIslands {
                // Shadow cascades cull strictly within `shadowSkyRadius <= 415 m`, so shadows always use crisp Near LOD geometry.
                drawSkyMeshChunks3D(
                    encoder: shadowEnc,
                    vertexBuffer: skyIslandVertexBuffer,
                    chunks: skyIslandChunks,
                    baseUniforms: cascadeUniforms,
                    referencePos: shadowFocus,
                    maxDist: shadowSkyRadius
                )
                skyOutcrops.draw(shadowEnc, uniforms: cascadeUniforms, camera: camPos)
            } else {
                drawIndexedMeshWindow(
                    encoder: shadowEnc,
                    vertexBuffer: buffers.terrainVertexBuffer,
                    indexBuffer: buffers.terrainIndexBuffer,
                    ringDistances: buffers.terrainRingDistances,
                    indicesPerRingStrip: buffers.terrainIndicesPerRingStrip,
                    minDist: minTerrainDist,
                    maxDist: maxTerrainDist
                )
                if spec.includeMediumCasters {
                    drawIndexedMeshWindow(
                        encoder: shadowEnc,
                        vertexBuffer: buffers.roadVertexBuffer,
                        indexBuffer: buffers.roadIndexBuffer,
                        ringDistances: buffers.roadRingDistances,
                        indicesPerRingStrip: buffers.roadIndicesPerRingStrip,
                        minDist: minTreeDist,
                        maxDist: maxTreeDist
                    )
                }
            }

            // Instanced trees: feathered botanical alpha-cutout in Cascades 0 & 1; fast depth-only HSR in Cascade 2 (24 cm/tx)
            let treeShadowPipeline = spec.useAlphaCutoutTrees ? shadowNaturePipeline : shadowNatureOpaquePipeline
            shadowEnc.setRenderPipelineState(treeShadowPipeline)
            shadowEnc.setVertexBytes(&cascadeUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
            if spec.useAlphaCutoutTrees {
                shadowEnc.setFragmentTexture(worldPBRTextures.foliageAlbedoArray, index: 0)
            }
            if isSkyIslands {
                drawSkyNatureSlot3D(
                    encoder: shadowEnc, slot: .conifer,
                    visibleIslands: shadowSkyIslands, maxDist: shadowSkyRadius,
                    fallbackMesh: coniferMeshBuffer, fallbackCount: coniferMeshCount,
                    instanceBuffer: nil,
                    variantMeshes: coniferVariantMeshes, variantInstances: buffers.coniferVariantBuffers,
                    sliceProvider: { _ in nil }, variantSliceProvider: { $0.conifer[$1] },
                    baseUniforms: cascadeUniforms, isShadowPass: true, restorePipeline: treeShadowPipeline
                )
                drawSkyNatureSlot3D(
                    encoder: shadowEnc, slot: .broadleaf,
                    visibleIslands: shadowSkyIslands, maxDist: shadowSkyRadius,
                    fallbackMesh: broadleafMeshBuffer, fallbackCount: broadleafMeshCount,
                    instanceBuffer: nil,
                    variantMeshes: broadleafVariantMeshes, variantInstances: buffers.broadleafVariantBuffers,
                    sliceProvider: { _ in nil }, variantSliceProvider: { $0.broadleaf[$1] },
                    baseUniforms: cascadeUniforms, isShadowPass: true, restorePipeline: treeShadowPipeline
                )
                drawSkyNatureSlot3D(
                    encoder: shadowEnc, slot: .birch,
                    visibleIslands: shadowSkyIslands, maxDist: shadowSkyRadius,
                    fallbackMesh: birchMeshBuffer, fallbackCount: birchMeshCount,
                    instanceBuffer: nil,
                    variantMeshes: birchVariantMeshes, variantInstances: buffers.birchVariantBuffers,
                    sliceProvider: { _ in nil }, variantSliceProvider: { $0.birch[$1] },
                    baseUniforms: cascadeUniforms, isShadowPass: true, restorePipeline: treeShadowPipeline
                )
                if spec.includeFineCasters {
                    drawSkyNatureSlot3D(
                        encoder: shadowEnc, slot: .fern,
                        visibleIslands: shadowSkyIslands, maxDist: min(shadowSkyRadius, 100.0),
                        fallbackMesh: fernMeshBuffer, fallbackCount: fernMeshCount,
                        instanceBuffer: buffers.fernInstBuffer,
                        sliceProvider: { $0.fern },
                        baseUniforms: cascadeUniforms, isShadowPass: true, restorePipeline: treeShadowPipeline
                    )
                }
                if spec.includeMediumCasters {
                    drawSkyNatureSlot3D(
                        encoder: shadowEnc, slot: .shrub,
                        visibleIslands: shadowSkyIslands, maxDist: min(shadowSkyRadius, 195.0),
                        fallbackMesh: shrubMeshBuffer, fallbackCount: shrubMeshCount,
                        instanceBuffer: buffers.shrubInstBuffer,
                        sliceProvider: { $0.shrub },
                        baseUniforms: cascadeUniforms, isShadowPass: true, restorePipeline: treeShadowPipeline
                    )
                }
                shadowEnc.setRenderPipelineState(shadowNatureOpaquePipeline)
                drawSkyNatureSlot3D(
                    encoder: shadowEnc, slot: .boulder,
                    visibleIslands: shadowSkyIslands, maxDist: shadowSkyRadius,
                    fallbackMesh: boulderMeshBuffer, fallbackCount: boulderMeshCount,
                    instanceBuffer: buffers.boulderInstBuffer,
                    sliceProvider: { $0.boulder },
                    baseUniforms: cascadeUniforms, isShadowPass: true, restorePipeline: shadowNatureOpaquePipeline
                )
            } else {
                drawNatureSlot(
                    encoder: shadowEnc, slot: .conifer,
                    fallbackMesh: coniferMeshBuffer, fallbackCount: coniferMeshCount,
                    instanceBuffer: nil, distances: [],
                    variantMeshes: coniferVariantMeshes, variantInstances: buffers.coniferVariantBuffers,
                    minDist: minTreeDist, maxDist: maxTreeDist,
                    isShadowPass: true,
                    restorePipeline: treeShadowPipeline
                )
                drawNatureSlot(
                    encoder: shadowEnc, slot: .broadleaf,
                    fallbackMesh: broadleafMeshBuffer, fallbackCount: broadleafMeshCount,
                    instanceBuffer: nil, distances: [],
                    variantMeshes: broadleafVariantMeshes, variantInstances: buffers.broadleafVariantBuffers,
                    minDist: minTreeDist, maxDist: maxTreeDist,
                    isShadowPass: true,
                    restorePipeline: treeShadowPipeline
                )
                drawNatureSlot(
                    encoder: shadowEnc, slot: .birch,
                    fallbackMesh: birchMeshBuffer, fallbackCount: birchMeshCount,
                    instanceBuffer: nil, distances: [],
                    variantMeshes: birchVariantMeshes, variantInstances: buffers.birchVariantBuffers,
                    minDist: minTreeDist, maxDist: maxTreeDist,
                    isShadowPass: true,
                    restorePipeline: treeShadowPipeline
                )
                if spec.includeFineCasters {
                    drawNatureSlot(
                        encoder: shadowEnc, slot: .fern,
                        fallbackMesh: fernMeshBuffer, fallbackCount: fernMeshCount,
                        instanceBuffer: buffers.fernInstBuffer, distances: buffers.fernDistances,
                        minDist: riderDist - 25, maxDist: riderDist + 65,
                        isShadowPass: true,
                        restorePipeline: treeShadowPipeline
                    )
                }
                if spec.includeMediumCasters {
                    drawNatureSlot(
                        encoder: shadowEnc, slot: .shrub,
                        fallbackMesh: shrubMeshBuffer, fallbackCount: shrubMeshCount,
                        instanceBuffer: buffers.shrubInstBuffer, distances: buffers.shrubDistances,
                        minDist: minTreeDist, maxDist: min(maxTreeDist, riderDist + 165),
                        isShadowPass: true,
                        restorePipeline: treeShadowPipeline
                    )
                }
                // River & shoreline boulders are opaque solid rock -> always use zero-fragment HSR pipeline across all 3 cascades!
                shadowEnc.setRenderPipelineState(shadowNatureOpaquePipeline)
                drawNatureSlot(
                    encoder: shadowEnc, slot: .boulder,
                    fallbackMesh: boulderMeshBuffer, fallbackCount: boulderMeshCount,
                    instanceBuffer: buffers.boulderInstBuffer, distances: buffers.boulderDistances,
                    minDist: minTreeDist, maxDist: min(maxTreeDist, riderDist + 480),
                    isShadowPass: true,
                    restorePipeline: shadowNatureOpaquePipeline
                )
            }

            // Animated wildlife, dinosaurs & soaring flyers cast real directional sun shadows across all cascades!
            if snapshot.wildlifeDensities.anyEnabled {
                shadowEnc.setRenderPipelineState(shadowWildlifePipeline)
                if isSkyIslands {
                    drawSkyIslandsBirds3D(
                        encoder: shadowEnc,
                        buffers: buffers,
                        referencePos: riderWorldPosition,
                        maxDist: shadowSkyRadius,
                        frustum: nil,
                        uniforms: cascadeUniforms,
                        densities: snapshot.wildlifeDensities,
                        isShadowPass: true,
                        scenePipelines: scenePipelines
                    )
                } else {
                    drawWildlifeWindow(
                        encoder: shadowEnc,
                        buffers: buffers,
                        dynamicFlocks: dynamicFlocksForFrame,
                        uniforms: cascadeUniforms,
                        densities: snapshot.wildlifeDensities,
                        minDist: minTreeDist,
                        maxDist: maxTreeDist,
                        isShadowPass: true,
                        scenePipelines: scenePipelines
                    )
                }
            }

            // Compact 3D roadside section signs cast crisp shadows in near & mid cascades
            if !isSkyIslands,
               spec.includeMediumCasters,
               snapshot.sectionMarkerStyle == .roadSign,
               let signBuf = signVertexBuffer, signVertexCount > 0 {
                shadowEnc.setRenderPipelineState(shadowSignPipeline)
                shadowEnc.setFrontFacing(.counterClockwise)
                shadowEnc.setCullMode(.back)
                shadowEnc.setVertexBuffer(signBuf, offset: 0, index: 0)
                shadowEnc.setVertexBytes(&cascadeUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                drawSignWindow(encoder: shadowEnc, minDist: minTreeDist, maxDist: maxTreeDist)
                shadowEnc.setFrontFacing(.clockwise)
                shadowEnc.setCullMode(.none)
            }

            // Articulated human cyclist + bike casts ultra-sharp 2.15 cm/texel shadow in Cascade 0!
            if spec.includeFineCasters, let riderBuf = riderBufForFrame {
                var cascadeRiderUniforms = riderUniforms
                cascadeRiderUniforms.lightViewProjection = cascadeVPs[cascadeIdx]
                shadowEnc.setRenderPipelineState(shadowWorldPipeline)
                shadowEnc.setVertexBuffer(riderBuf, offset: 0, index: 0)
                shadowEnc.setVertexBytes(&cascadeRiderUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                shadowEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: riderScratchVerts.count)
            }

            shadowEnc.endEncoding()
        }

        // 1. Offscreen 4x MSAA Linear HDR Scene Pass (RGBA16Float + R8Unorm water mask -> resolves; Reversed-Z depth)
        let hdrPass = MTLRenderPassDescriptor()
        hdrPass.colorAttachments[0].texture = targets.hdrMSAATex
        hdrPass.colorAttachments[0].resolveTexture = targets.hdrResolveTex
        hdrPass.colorAttachments[0].loadAction = .clear
        hdrPass.colorAttachments[0].storeAction = .multisampleResolve
        hdrPass.colorAttachments[0].clearColor = MTLClearColor(red: 0.02, green: 0.05, blue: 0.14, alpha: 1.0)
        hdrPass.colorAttachments[1].texture = targets.waterMaskMSAATex
        hdrPass.colorAttachments[1].resolveTexture = targets.waterMaskResolveTex
        hdrPass.colorAttachments[1].loadAction = .clear
        hdrPass.colorAttachments[1].storeAction = .multisampleResolve
        hdrPass.colorAttachments[1].clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        hdrPass.depthAttachment.texture = targets.hdrDepthTex
        hdrPass.depthAttachment.loadAction = .clear
        hdrPass.depthAttachment.clearDepth = 0.0
        // Always resolve Reversed-Z depth so GTAO contact grounding, Water SSR & TAA all share exact depth!
        hdrPass.depthAttachment.resolveTexture = targets.hdrDepthResolveTex
        hdrPass.depthAttachment.storeAction = .multisampleResolve
        // In Reversed-Z, .max picks the closest MSAA sample inside each pixel so thin poles preserve foreground depth
        hdrPass.depthAttachment.depthResolveFilter = (device.supportsFamily(.apple3) || device.supportsFamily(.mac2)) ? .max : .sample0

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: hdrPass) else { return false }
        let skyFrustum: SkyFrustumPlanes? = isSkyIslands ? SkyFrustumPlanes(viewProjection: vp) : nil
        if let kf = kelpFrame {
            kelpRenderer.encodeMainScenePass(
                encoder: encoder,
                sampleCount: scenePipelines.sampleCount,
                worldDepthState: worldDepthState,
                skyDepthState: skyDepthState,
                uniforms: uniforms,
                frame: kf,
                shadowTex: activeShadowTex
            )
            encoder.endEncoding()
        } else {
        bindSkyCloudSunlight(to: encoder)

        // 1. World Course Pass (sky runs LAST at z = 0.0 with .equal depth test so early-Z skips covered terrain/trees/rider!)
        encoder.setRenderPipelineState(scenePipelines.world)
        encoder.setDepthStencilState(worldDepthState)
        encoder.setCullMode(.none)
        encoder.setFragmentTexture(activeShadowTex, index: 0)
        bindWorldPBRTextures(to: encoder)
        var zeroObsRange = SIMD4<UInt32>(0, 0, 0, 0)
        encoder.setFragmentBuffer(emptyWaterObstacleBuffer, offset: 0, index: 1)
        encoder.setFragmentBytes(&zeroObsRange, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 2)
        encoder.setFragmentBuffer(emptyWaterObstacleBuffer, offset: 0, index: 3)

        encoder.setVertexBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
        if let natBuf = buffers.worldVertexBuffer, buffers.worldVertexCount > 0 {
            encoder.setVertexBuffer(natBuf, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: buffers.worldVertexCount)
        }
        // When glancing sideways, expand behind-rider course draw windows so side-edge trees/shrubs/terrain stay lush!
        let glanceBackExtra: Float = min(1.0, abs(camYaw) / 0.75) * 95.0
        let terrainDraw = sceneRange(behind: 110 + glanceBackExtra, ahead: 1240)
        let waterDraw = sceneRange(behind: 140 + glanceBackExtra, ahead: 1240)
        let coniferDraw = sceneRange(behind: 35 + glanceBackExtra, ahead: 700)
        let birchDraw = sceneRange(behind: 35 + glanceBackExtra, ahead: 685)
        let boulderDraw = sceneRange(behind: 30 + glanceBackExtra, ahead: 480)
        let shrubDraw = sceneRange(behind: 24 + glanceBackExtra * 0.65, ahead: 360)
        let coverDraw = sceneRange(behind: 18 + glanceBackExtra * 0.45, ahead: 270)
        let fernDraw = sceneRange(behind: 20 + glanceBackExtra * 0.45, ahead: 245)
        let grassDraw = sceneRange(behind: 14 + glanceBackExtra * 0.35, ahead: 178)
        let wildlifeDraw = sceneRange(behind: 90 + glanceBackExtra * 0.5, ahead: 680)
        let flowerDraw = sceneRange(behind: 18 + glanceBackExtra * 0.45, ahead: 258)
        let visibleSkyIslands: [VisibleSkyIsland] = isSkyIslands
            ? collectVisibleSkyIslands(referencePos: camPos, maxDist: 2400.0, frustum: skyFrustum)
            : []

        if isSkyIslands {
            drawSkyIslandLODChunks3D(
                encoder: encoder,
                nearBuffer: skyIslandVertexBuffer,
                nearChunks: skyIslandChunks,
                farBuffer: skyIslandFarLODVertexBuffer,
                farChunks: skyIslandFarLODChunks,
                baseUniforms: uniforms,
                referencePos: camPos,
                maxDist: 4200.0,
                frustum: skyFrustum
            )
            skyOutcrops.draw(encoder, uniforms: uniforms, camera: camPos)
        } else {
            drawIndexedMeshWindow(
                encoder: encoder,
                vertexBuffer: buffers.roadVertexBuffer,
                indexBuffer: buffers.roadIndexBuffer,
                ringDistances: buffers.roadRingDistances,
                indicesPerRingStrip: buffers.roadIndicesPerRingStrip,
                minDist: terrainDraw.lowerBound,
                maxDist: terrainDraw.upperBound
            )
            drawIndexedMeshWindow(
                encoder: encoder,
                vertexBuffer: buffers.terrainVertexBuffer,
                indexBuffer: buffers.terrainIndexBuffer,
                ringDistances: buffers.terrainRingDistances,
                indicesPerRingStrip: buffers.terrainIndicesPerRingStrip,
                minDist: terrainDraw.lowerBound,
                maxDist: terrainDraw.upperBound
            )
            drawWaterChunksWindow(
                encoder: encoder,
                vertexBuffer: buffers.waterVertexBuffer,
                indexBuffer: buffers.waterIndexBuffer,
                obstacleBuffer: buffers.waterObstacleBuffer,
                dynamicWaders: dynamicWaderScratch,
                chunks: buffers.waterChunks,
                minDist: waterDraw.lowerBound,
                maxDist: waterDraw.upperBound
            )
        }
        encoder.setFragmentBuffer(emptyWaterObstacleBuffer, offset: 0, index: 1)
        encoder.setFragmentBytes(&zeroObsRange, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 2)
        encoder.setFragmentBuffer(emptyWaterObstacleBuffer, offset: 0, index: 3)

        // 2b. Instanced Detailed Forest & Swaying Meadow Pass (with automatic USDZ / glTF PBR slot overrides!)
        encoder.setRenderPipelineState(scenePipelines.nature)
        encoder.setDepthStencilState(worldDepthState)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.setFragmentTexture(activeShadowTex, index: 0)
        bindWorldPBRTextures(to: encoder)

        if isSkyIslands {
            drawSkyNatureSlot3D(
                encoder: encoder, slot: .conifer,
                visibleIslands: visibleSkyIslands, maxDist: 2200.0,
                fallbackMesh: coniferMeshBuffer, fallbackCount: coniferMeshCount,
                instanceBuffer: nil,
                variantMeshes: coniferVariantMeshes, variantInstances: buffers.coniferVariantBuffers,
                sliceProvider: { _ in nil }, variantSliceProvider: { $0.conifer[$1] },
                baseUniforms: uniforms, isShadowPass: false,
                restorePipeline: scenePipelines.nature, pbrScenePipeline: scenePipelines.pbrNature,
                skyPBRFade: (1800.0, 2150.0)
            )
            drawSkyNatureSlot3D(
                encoder: encoder, slot: .broadleaf,
                visibleIslands: visibleSkyIslands, maxDist: 2200.0,
                fallbackMesh: broadleafMeshBuffer, fallbackCount: broadleafMeshCount,
                instanceBuffer: nil,
                variantMeshes: broadleafVariantMeshes, variantInstances: buffers.broadleafVariantBuffers,
                sliceProvider: { _ in nil }, variantSliceProvider: { $0.broadleaf[$1] },
                baseUniforms: uniforms, isShadowPass: false,
                restorePipeline: scenePipelines.nature, pbrScenePipeline: scenePipelines.pbrNature,
                skyPBRFade: (1800.0, 2150.0)
            )
            drawSkyNatureSlot3D(
                encoder: encoder, slot: .birch,
                visibleIslands: visibleSkyIslands, maxDist: 2200.0,
                fallbackMesh: birchMeshBuffer, fallbackCount: birchMeshCount,
                instanceBuffer: nil,
                variantMeshes: birchVariantMeshes, variantInstances: buffers.birchVariantBuffers,
                sliceProvider: { _ in nil }, variantSliceProvider: { $0.birch[$1] },
                baseUniforms: uniforms, isShadowPass: false,
                restorePipeline: scenePipelines.nature, pbrScenePipeline: scenePipelines.pbrNature,
                skyPBRFade: (1800.0, 2150.0)
            )
            drawSkyNatureSlot3D(
                encoder: encoder, slot: .boulder,
                visibleIslands: visibleSkyIslands, maxDist: 960.0,
                fallbackMesh: boulderMeshBuffer, fallbackCount: boulderMeshCount,
                instanceBuffer: buffers.boulderInstBuffer,
                sliceProvider: { $0.boulder },
                baseUniforms: uniforms, isShadowPass: false,
                restorePipeline: scenePipelines.nature, pbrScenePipeline: scenePipelines.pbrNature,
                skyPBRFade: (720.0, 920.0)
            )
            drawSkyNatureSlot3D(
                encoder: encoder, slot: .shrub,
                visibleIslands: visibleSkyIslands, maxDist: 920.0,
                fallbackMesh: shrubMeshBuffer, fallbackCount: shrubMeshCount,
                instanceBuffer: buffers.shrubInstBuffer,
                sliceProvider: { $0.shrub },
                baseUniforms: uniforms, isShadowPass: false,
                restorePipeline: scenePipelines.nature, pbrScenePipeline: scenePipelines.pbrNature,
                skyPBRFade: (680.0, 880.0)
            )
            drawSkyInstancedSlot3D(
                encoder: encoder, visibleIslands: visibleSkyIslands, maxDist: 560.0,
                meshBuffer: groundCoverMeshBuffer, meshVertexCount: groundCoverMeshCount,
                instanceBuffer: buffers.groundCoverInstBuffer,
                sliceProvider: { $0.groundCover }, baseUniforms: uniforms
            )
            drawSkyNatureSlot3D(
                encoder: encoder, slot: .fern,
                visibleIslands: visibleSkyIslands, maxDist: 560.0,
                fallbackMesh: fernMeshBuffer, fallbackCount: fernMeshCount,
                instanceBuffer: buffers.fernInstBuffer,
                sliceProvider: { $0.fern },
                baseUniforms: uniforms, isShadowPass: false,
                restorePipeline: scenePipelines.nature, pbrScenePipeline: scenePipelines.pbrNature,
                skyPBRFade: (380.0, 530.0)
            )
            drawSkyInstancedSlot3D(
                encoder: encoder, visibleIslands: visibleSkyIslands, maxDist: 420.0,
                meshBuffer: grassMeshBuffer, meshVertexCount: grassMeshCount,
                instanceBuffer: buffers.grassInstBuffer,
                sliceProvider: { $0.grass }, baseUniforms: uniforms
            )
            drawSkyInstancedSlot3D(
                encoder: encoder, visibleIslands: visibleSkyIslands, maxDist: 560.0,
                meshBuffer: lupineMeshBuffer, meshVertexCount: lupineMeshCount,
                instanceBuffer: buffers.lupineInstBuffer,
                sliceProvider: { $0.lupine }, baseUniforms: uniforms
            )
            drawSkyInstancedSlot3D(
                encoder: encoder, visibleIslands: visibleSkyIslands, maxDist: 560.0,
                meshBuffer: wildflowerMeshBuffer, meshVertexCount: wildflowerMeshCount,
                instanceBuffer: buffers.wildflowerInstBuffer,
                sliceProvider: { $0.wildflower }, baseUniforms: uniforms
            )
        } else {
            drawNatureSlot(
                encoder: encoder, slot: .conifer,
                fallbackMesh: coniferMeshBuffer, fallbackCount: coniferMeshCount,
                instanceBuffer: nil, distances: [],
                variantMeshes: coniferVariantMeshes, variantInstances: buffers.coniferVariantBuffers,
                minDist: coniferDraw.lowerBound, maxDist: coniferDraw.upperBound,
                isShadowPass: false,
                restorePipeline: scenePipelines.nature,
                pbrScenePipeline: scenePipelines.pbrNature
            )
            drawNatureSlot(
                encoder: encoder, slot: .broadleaf,
                fallbackMesh: broadleafMeshBuffer, fallbackCount: broadleafMeshCount,
                instanceBuffer: nil, distances: [],
                variantMeshes: broadleafVariantMeshes, variantInstances: buffers.broadleafVariantBuffers,
                minDist: coniferDraw.lowerBound, maxDist: coniferDraw.upperBound,
                isShadowPass: false,
                restorePipeline: scenePipelines.nature,
                pbrScenePipeline: scenePipelines.pbrNature
            )
            drawNatureSlot(
                encoder: encoder, slot: .birch,
                fallbackMesh: birchMeshBuffer, fallbackCount: birchMeshCount,
                instanceBuffer: nil, distances: [],
                variantMeshes: birchVariantMeshes, variantInstances: buffers.birchVariantBuffers,
                minDist: birchDraw.lowerBound, maxDist: birchDraw.upperBound,
                isShadowPass: false,
                restorePipeline: scenePipelines.nature,
                pbrScenePipeline: scenePipelines.pbrNature
            )
            drawNatureSlot(
                encoder: encoder, slot: .boulder,
                fallbackMesh: boulderMeshBuffer, fallbackCount: boulderMeshCount,
                instanceBuffer: buffers.boulderInstBuffer, distances: buffers.boulderDistances,
                minDist: boulderDraw.lowerBound, maxDist: boulderDraw.upperBound,
                isShadowPass: false,
                restorePipeline: scenePipelines.nature,
                pbrScenePipeline: scenePipelines.pbrNature,
                skyPBRFade: nil,
                baseUniforms: uniforms
            )
            drawNatureSlot(
                encoder: encoder, slot: .shrub,
                fallbackMesh: shrubMeshBuffer, fallbackCount: shrubMeshCount,
                instanceBuffer: buffers.shrubInstBuffer, distances: buffers.shrubDistances,
                minDist: shrubDraw.lowerBound, maxDist: shrubDraw.upperBound,
                isShadowPass: false,
                restorePipeline: scenePipelines.nature,
                pbrScenePipeline: scenePipelines.pbrNature,
                skyPBRFade: nil,
                baseUniforms: uniforms
            )
            drawInstancedWindow(
                encoder: encoder,
                meshBuffer: groundCoverMeshBuffer,
                meshVertexCount: groundCoverMeshCount,
                instanceBuffer: buffers.groundCoverInstBuffer,
                distances: buffers.groundCoverDistances,
                minDist: coverDraw.lowerBound,
                maxDist: coverDraw.upperBound
            )
            drawNatureSlot(
                encoder: encoder, slot: .fern,
                fallbackMesh: fernMeshBuffer, fallbackCount: fernMeshCount,
                instanceBuffer: buffers.fernInstBuffer, distances: buffers.fernDistances,
                minDist: fernDraw.lowerBound, maxDist: fernDraw.upperBound,
                isShadowPass: false,
                restorePipeline: scenePipelines.nature,
                pbrScenePipeline: scenePipelines.pbrNature,
                skyPBRFade: nil,
                baseUniforms: uniforms
            )
            drawInstancedWindow(
                encoder: encoder,
                meshBuffer: grassMeshBuffer,
                meshVertexCount: grassMeshCount,
                instanceBuffer: buffers.grassInstBuffer,
                distances: buffers.grassDistances,
                minDist: grassDraw.lowerBound,
                maxDist: grassDraw.upperBound
            )
            drawInstancedWindow(
                encoder: encoder,
                meshBuffer: lupineMeshBuffer,
                meshVertexCount: lupineMeshCount,
                instanceBuffer: buffers.lupineInstBuffer,
                distances: buffers.lupineDistances,
                minDist: flowerDraw.lowerBound,
                maxDist: flowerDraw.upperBound
            )
            drawInstancedWindow(
                encoder: encoder,
                meshBuffer: wildflowerMeshBuffer,
                meshVertexCount: wildflowerMeshCount,
                instanceBuffer: buffers.wildflowerInstBuffer,
                distances: buffers.wildflowerDistances,
                minDist: flowerDraw.lowerBound,
                maxDist: flowerDraw.upperBound
            )
        }

        // 2c. Animated Wildlife, Birds, Dinosaurs & Pterodactyls Pass (with automatic USDZ / glTF PBR slot overrides!)
        if snapshot.wildlifeDensities.anyEnabled {
            encoder.setRenderPipelineState(scenePipelines.wildlife)
            encoder.setDepthStencilState(worldDepthState)
            encoder.setCullMode(.none)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
            encoder.setFragmentTexture(activeShadowTex, index: 0)
            if isSkyIslands {
                drawSkyIslandsBirds3D(
                    encoder: encoder,
                    buffers: buffers,
                    referencePos: camPos,
                    maxDist: 980.0,
                    frustum: skyFrustum,
                    uniforms: uniforms,
                    densities: snapshot.wildlifeDensities,
                    isShadowPass: false,
                    scenePipelines: scenePipelines
                )
            } else {
                drawWildlifeWindow(
                    encoder: encoder,
                    buffers: buffers,
                    dynamicFlocks: dynamicFlocksForFrame,
                    uniforms: uniforms,
                    densities: snapshot.wildlifeDensities,
                    minDist: wildlifeDraw.lowerBound,
                    maxDist: wildlifeDraw.upperBound,
                    isShadowPass: false,
                    scenePipelines: scenePipelines
                )
            }
        }

        // Restore worldPipeline for cyclist avatar
        encoder.setRenderPipelineState(scenePipelines.world)
        encoder.setFragmentTexture(activeShadowTex, index: 0)
        bindWorldPBRTextures(to: encoder)

        // 2d. Compact 3D Roadside Section Signs (when Road Sign marker style is selected; skipped in Sky Islands)
        if !isSkyIslands,
           snapshot.sectionMarkerStyle == .roadSign,
           let signBuf = signVertexBuffer, signVertexCount > 0,
           let signTex = signTextureArray {
            encoder.setRenderPipelineState(scenePipelines.sectionSign)
            encoder.setDepthStencilState(worldDepthState)
            encoder.setFrontFacing(.counterClockwise)
            encoder.setCullMode(.back)
            encoder.setVertexBuffer(signBuf, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
            encoder.setFragmentTexture(activeShadowTex, index: 0)
            encoder.setFragmentTexture(signTex, index: 1)
            drawSignWindow(
                encoder: encoder,
                minDist: riderDist - 110 - glanceBackExtra,
                maxDist: riderDist + 650
            )
            encoder.setFrontFacing(.clockwise)
            encoder.setCullMode(.none)
            encoder.setRenderPipelineState(scenePipelines.world)
            encoder.setFragmentTexture(activeShadowTex, index: 0)
            bindWorldPBRTextures(to: encoder)
        }

        // 3. Articulated Human Cyclist & Bicycle Pass
        if let riderBuf = riderBufForFrame {
            encoder.setVertexBuffer(riderBuf, offset: 0, index: 0)
            encoder.setVertexBytes(&riderUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&riderUniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: riderScratchVerts.count)
        }

        // 3b. Sky, Volumetric Clouds & 3D Distant Alpine Cordillera Pass (drawn LAST at far Z=0.0 with .equal depth test
        //     so hardware early-Z skips ~65% of covered screen pixels on BOTH Apple Silicon and Intel/AMD GPUs!)
        encoder.setRenderPipelineState(scenePipelines.sky)
        encoder.setDepthStencilState(skyDepthState)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        encoder.endEncoding()
        }

        // 3a. Screen-Space Ground-Truth AO (Half-Res GTAO -> Bilateral Blur) + Full-Res AO & Water SSR Composite
        //     Skipped in Quiet quality mode to minimize GPU shading power & fan noise!
        var postLightingHDRTex: MTLTexture = targets.hdrResolveTex
        var usedScreenSpaceLighting = false
        // Camera-relative VP/invVP shared by GTAO/SSR and Sky Islands 3D Volumetric Cloud passes (exact float32 precision!)
        let ssViewRel = lookAtRightHanded(eye: .zero, target: lookTarget - camPos, up: SIMD3<Float>(0, 1, 0))
        let ssVPRel = proj * ssViewRel
        let ssInvVPRel = simd_inverse(ssVPRel)

        if quality.enableScreenSpaceLighting {
            var ssParams = SSLightingParams(
                viewProjection: ssVPRel,
                invViewProjection: ssInvVPRel,
                cameraPosAndTime: SIMD4<Float>(camPos, Float(snapshot.visualTime)),
                texelAndFrame: SIMD4<Float>(
                    1.0 / Float(targetWidth),
                    1.0 / Float(targetHeight),
                    Float(enableTAA ? (taaFrameIndex % 64) : 0),
                    0.0
                ),
                projAndStyle: SIMD4<Float>(
                    proj.columns.0.x,
                    proj.columns.1.y,
                    farZ,
                    Float(snapshot.style.rawValue)
                )
            )

            let gtaoPass = MTLRenderPassDescriptor()
            gtaoPass.colorAttachments[0].texture = targets.gtaoRawTex
            gtaoPass.colorAttachments[0].loadAction = .dontCare
            gtaoPass.colorAttachments[0].storeAction = .store
            if let aoEnc = commandBuffer.makeRenderCommandEncoder(descriptor: gtaoPass) {
                aoEnc.setRenderPipelineState(gtaoPipeline)
                aoEnc.setFragmentTexture(targets.hdrDepthResolveTex, index: 0)
                aoEnc.setFragmentBytes(&ssParams, length: MemoryLayout<SSLightingParams>.stride, index: 0)
                aoEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                aoEnc.endEncoding()
            }

            let gtaoBlurPass = MTLRenderPassDescriptor()
            gtaoBlurPass.colorAttachments[0].texture = targets.gtaoBlurTex
            gtaoBlurPass.colorAttachments[0].loadAction = .dontCare
            gtaoBlurPass.colorAttachments[0].storeAction = .store
            if let blurEnc = commandBuffer.makeRenderCommandEncoder(descriptor: gtaoBlurPass) {
                blurEnc.setRenderPipelineState(gtaoBlurPipeline)
                blurEnc.setFragmentTexture(targets.gtaoRawTex, index: 0)
                blurEnc.setFragmentBytes(&ssParams, length: MemoryLayout<SSLightingParams>.stride, index: 0)
                blurEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                blurEnc.endEncoding()
            }

            let ssCompPass = MTLRenderPassDescriptor()
            ssCompPass.colorAttachments[0].texture = targets.hdrCompositeTex
            ssCompPass.colorAttachments[0].loadAction = .dontCare
            ssCompPass.colorAttachments[0].storeAction = .store
            if let compEnc = commandBuffer.makeRenderCommandEncoder(descriptor: ssCompPass) {
                compEnc.setRenderPipelineState(ssLightingCompositePipeline)
                compEnc.setFragmentTexture(targets.hdrResolveTex, index: 0)
                compEnc.setFragmentTexture(targets.hdrDepthResolveTex, index: 1)
                compEnc.setFragmentTexture(targets.gtaoBlurTex, index: 2)
                compEnc.setFragmentTexture(targets.waterMaskResolveTex, index: 3)
                compEnc.setFragmentBytes(&ssParams, length: MemoryLayout<SSLightingParams>.stride, index: 0)
                compEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                compEnc.endEncoding()
                postLightingHDRTex = targets.hdrCompositeTex
                usedScreenSpaceLighting = true
            }
        }
        let ssLightingChanged = (usedScreenSpaceLighting != lastFrameUsedScreenSpaceLighting)
        lastFrameUsedScreenSpaceLighting = usedScreenSpaceLighting

        // 3a-sky. True 3D Depth-Composited Volumetric Cloudscape Pipeline (Sky Islands only):
        //   Pass 3:  Half-Res 3D Volumetric Cloud Raymarch ([18m .. min(sceneDist, 4400m)], checkerboard min/max depth)
        //   Pass 4A: Full-Res Depth-Aware Bilateral Upsample & HDR Composite (zero halos around islands & aircraft!)
        //   Pass 4B: Post-Far-Cloud Translucent Ponds, Brooks, Waterfalls, Thermals, Jet Streams & Gossamer Mylar Wing Sails
        //   Pass 4C: Full-Res Near-Camera Volumetric Cloud & Whiteout Overlay ([0.4m .. min(fullDist, 18m)])
        if isSkyIslands {
            let cloudRungScale: Float
            switch quality {
            case .high: cloudRungScale = 1.0
            case .balanced: cloudRungScale = 1.4
            case .quiet: cloudRungScale = 2.0
            }
            let visualT = Float(snapshot.visualTime)
            let camCloudSample = SkyIslandsField.sampleCloudVolume(at: camPos, time: visualT)
            let camAheadSample = SkyIslandsField.sampleCloudVolume(at: camPos + forward * 5.0, time: visualT)
            let rawImm = max(camCloudSample.density, camAheadSample.density * 0.72)
            let immT = max(0.0, min(1.0, (rawImm - 0.06) / 0.46))
            let camImmersion = immT * immT * (3.0 - 2.0 * immT)
            var cloudParams = SkyCloudVolumeParams(
                invViewProjection: ssInvVPRel,
                cameraPosAndTime: SIMD4<Float>(camPos, visualT),
                sunDirAndNearSplit: SIMD4<Float>(sunDir, 18.0),
                fullResAndFrame: SIMD4<Float>(
                    Float(targetWidth),
                    Float(targetHeight),
                    Float(enableTAA ? (taaFrameIndex % 64) : 0),
                    cloudRungScale
                ),
                halfResAndFarZ: SIMD4<Float>(
                    Float(targets.skyCloudHalfColorTex.width),
                    Float(targets.skyCloudHalfColorTex.height),
                    4500.0,
                    enableTAA ? 1.0 : 0.0
                ),
                cloudImmersion: SIMD4<Float>(camImmersion, skyEffort, skySwell - skyCalm, skyWispOffset),
                weatherFront: skyWeatherFrontVec,
                forwardHoriz: SIMD4<Float>(cam.gazeHorizFwd, 0.0)
            )

            // Pass 3: Half-Res 3D Volumetric Cloud Raymarch
            let cloudRayPass = MTLRenderPassDescriptor()
            cloudRayPass.colorAttachments[0].texture = targets.skyCloudHalfColorTex
            cloudRayPass.colorAttachments[0].loadAction = .dontCare
            cloudRayPass.colorAttachments[0].storeAction = .store
            cloudRayPass.colorAttachments[1].texture = targets.skyCloudHalfDepthTex
            cloudRayPass.colorAttachments[1].loadAction = .dontCare
            cloudRayPass.colorAttachments[1].storeAction = .store
            if let rayEnc = commandBuffer.makeRenderCommandEncoder(descriptor: cloudRayPass) {
                rayEnc.setRenderPipelineState(skyCloudRaymarchPipeline)
                rayEnc.setFragmentTexture(targets.hdrDepthResolveTex, index: 0)
                rayEnc.setFragmentTexture(skyCloudVolumes.noise, index: 1)
                rayEnc.setFragmentTexture(skyCloudVolumes.deckMacro, index: 2)
                rayEnc.setFragmentTexture(skyCloudVolumes.puffMacro, index: 3)
                rayEnc.setFragmentTexture(skyCloudVolumes.deckLight, index: 4)
                rayEnc.setFragmentTexture(skyCloudVolumes.puffLight, index: 5)
                rayEnc.setFragmentBytes(&cloudParams, length: MemoryLayout<SkyCloudVolumeParams>.stride, index: 0)
                rayEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                rayEnc.endEncoding()
            }

            // Ping-pong destination for full-res cloud composite without allocating an extra full-res RGBA16F texture!
            let cloudCompositeTarget = (postLightingHDRTex === targets.hdrCompositeTex)
                ? targets.hdrResolveTex
                : targets.hdrCompositeTex

            // Pass 4A: Full-Res Depth-Aware Bilateral Upsample & HDR Composite
            let cloudCompPass = MTLRenderPassDescriptor()
            cloudCompPass.colorAttachments[0].texture = cloudCompositeTarget
            cloudCompPass.colorAttachments[0].loadAction = .dontCare
            cloudCompPass.colorAttachments[0].storeAction = .store
            if let compEnc = commandBuffer.makeRenderCommandEncoder(descriptor: cloudCompPass) {
                compEnc.setRenderPipelineState(skyCloudCompositePipeline)
                compEnc.setFragmentTexture(postLightingHDRTex, index: 0)
                compEnc.setFragmentTexture(targets.hdrDepthResolveTex, index: 1)
                compEnc.setFragmentTexture(targets.skyCloudHalfColorTex, index: 2)
                compEnc.setFragmentTexture(targets.skyCloudHalfDepthTex, index: 3)
                compEnc.setFragmentBytes(&cloudParams, length: MemoryLayout<SkyCloudVolumeParams>.stride, index: 0)
                compEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                compEnc.endEncoding()
            }

            // Pass 4B: Post-Far-Cloud Translucent Ponds, Brooks, Waterfalls, Thermals, Jet Streams & Gossamer Mylar Wing Sails
            // (distant clouds behind them never bleed on top; foreground clouds in front of distant effects occlude them!)
            let skyFxPass = MTLRenderPassDescriptor()
            skyFxPass.colorAttachments[0].texture = cloudCompositeTarget
            skyFxPass.colorAttachments[0].loadAction = .load
            skyFxPass.colorAttachments[0].storeAction = .store
            skyFxPass.depthAttachment.texture = targets.hdrDepthResolveTex
            skyFxPass.depthAttachment.loadAction = .load
            skyFxPass.depthAttachment.storeAction = .store
            if let fxEnc = commandBuffer.makeRenderCommandEncoder(descriptor: skyFxPass) {
                fxEnc.setRenderPipelineState(skyEffectsVolumetricPipeline)
                fxEnc.setDepthStencilState(skyEffectsDepthState)
                fxEnc.setCullMode(.none)
                fxEnc.setVertexBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                fxEnc.setFragmentTexture(skyCloudVolumes.deckMacro, index: 0)
                fxEnc.setFragmentTexture(skyCloudVolumes.puffMacro, index: 1)
                bindSkyCloudSunlight(to: fxEnc)
                fxEnc.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
                // Keep both shared edges (pond → brook → fall) in the same
                // sample and cloud pass. Surface water still ends at near LOD.
                drawSkyMeshChunks3D(
                    encoder: fxEnc,
                    vertexBuffer: skyEffectsVertexBuffer,
                    chunks: skyIslandWaterChunks,
                    baseUniforms: uniforms,
                    referencePos: camPos,
                    maxDist: MetalRideRenderer.skyIslandWaterMaxDist,
                    frustum: skyFrustum
                )
                drawSkyMeshChunks3D(
                    encoder: fxEnc,
                    vertexBuffer: skyEffectsVertexBuffer,
                    chunks: skyEffectsChunks,
                    baseUniforms: uniforms,
                    referencePos: camPos,
                    maxDist: 3800.0,
                    frustum: skyFrustum
                )
                if let dynBuf = skyDynamicFxBufForFrame, !skyDynamicFxScratchVerts.isEmpty {
                    var dynUniforms = uniforms
                    dynUniforms.modelMatrix = matrix_identity_float4x4
                    fxEnc.setVertexBuffer(dynBuf, offset: 0, index: 0)
                    fxEnc.setVertexBytes(&dynUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                    fxEnc.setFragmentBytes(&dynUniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
                    fxEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: skyDynamicFxScratchVerts.count)
                }
                if riderBufForFrame != nil, let wingBuf = riderWingsBufForFrame, !riderWingsScratchVerts.isEmpty {
                    fxEnc.setRenderPipelineState(skyWingsVolumetricPipeline)
                    fxEnc.setVertexBuffer(wingBuf, offset: 0, index: 0)
                    fxEnc.setVertexBytes(&riderUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                    fxEnc.setFragmentBytes(&riderUniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
                    fxEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: riderWingsScratchVerts.count)
                }
                fxEnc.endEncoding()
            }

            // Pass 4C: Full-Res Near-Camera Volumetric Cloud & Whiteout Overlay ([0.4m .. min(fullDist, 18m)])
            // Dispatched only when camera/aircraft approaches or enters clouds (0.00 ms in clear open air!).
            if SkyIslandsField.hasNearCameraCloudProximity(
                cameraPos: camPos,
                forward: forward,
                fovYRadians: fovDeg * .pi / 180.0,
                aspect: aspect,
                time: visualT
            ) {
                let nearPass = MTLRenderPassDescriptor()
                nearPass.colorAttachments[0].texture = cloudCompositeTarget
                nearPass.colorAttachments[0].loadAction = .load
                nearPass.colorAttachments[0].storeAction = .store
                if let nearEnc = commandBuffer.makeRenderCommandEncoder(descriptor: nearPass) {
                    nearEnc.setRenderPipelineState(skyCloudNearOverlayPipeline)
                    nearEnc.setFragmentTexture(targets.hdrDepthResolveTex, index: 0)
                    nearEnc.setFragmentTexture(skyCloudVolumes.noise, index: 1)
                    nearEnc.setFragmentTexture(skyCloudVolumes.deckMacro, index: 2)
                    nearEnc.setFragmentTexture(skyCloudVolumes.puffMacro, index: 3)
                    nearEnc.setFragmentTexture(skyCloudVolumes.deckLight, index: 4)
                    nearEnc.setFragmentTexture(skyCloudVolumes.puffLight, index: 5)
                    nearEnc.setFragmentBytes(&cloudParams, length: MemoryLayout<SkyCloudVolumeParams>.stride, index: 0)
                    nearEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                    nearEnc.endEncoding()
                }
            }

            postLightingHDRTex = cloudCompositeTarget
        } else if let kf = kelpFrame {
            let kelpPingPongTex = (postLightingHDRTex === targets.hdrCompositeTex)
                ? targets.hdrResolveTex
                : targets.hdrCompositeTex
            postLightingHDRTex = kelpRenderer.encodePostResolvePass(
                commandBuffer: commandBuffer,
                postLightingHDRTex: postLightingHDRTex,
                pingPongTargetTex: kelpPingPongTex,
                depthResolveTex: targets.hdrDepthResolveTex,
                waterMaskResolveTex: targets.waterMaskResolveTex,
                halfColorTex: targets.skyCloudHalfColorTex,
                halfDepthTex: targets.skyCloudHalfDepthTex,
                effectsDepthState: skyEffectsDepthState,
                ssInvVPRel: ssInvVPRel,
                uniforms: uniforms,
                frame: kf,
                quality: quality,
                enableTAA: enableTAA,
                taaFrameIndex: taaFrameIndex
            )
        }
        lastPostLightingHDRTex = postLightingHDRTex

        // 3b. Depth-Reprojected Temporal Anti-Aliasing (TAA) Resolve Pass (stabilizes subpixel poles, foliage, signs, rider & glints)
        var resolvedHDRTex: MTLTexture = postLightingHDRTex
        if enableTAA, targets.taaHistoryTextures.count == 2 {
            let currentCourseVer = engine?.courseVersion ?? -999
            // Adjust previous camera/rider world coords across the ±3200 m toroidal wrap so TAA stays seamless!
            var adjPrevCameraPos = prevCameraPos
            var adjPrevLookTarget = prevCameraLookTarget
            var adjPrevRiderMatrix = prevRiderModelMatrix
            if isSkyIslands && prevTAAStyle == .skyIslands {
                let wrapShift = SkyIslandsField.toroidalShiftXZ(for: prevCameraPos, near: camPos)
                if abs(wrapShift.x) > 1.0 || abs(wrapShift.y) > 1.0 {
                    let delta = SIMD3<Float>(wrapShift.x, 0, wrapShift.y)
                    adjPrevCameraPos += delta
                    adjPrevLookTarget += delta
                    adjPrevRiderMatrix.columns.3.x += wrapShift.x
                    adjPrevRiderMatrix.columns.3.z += wrapShift.y
                }
            } else if isKelpWorld && prevTAAStyle == .kelpWorld {
                let wrapShift = KelpOceanField.toroidalShiftXZ(for: prevCameraPos, near: camPos)
                if abs(wrapShift.x) > 1.0 || abs(wrapShift.y) > 1.0 {
                    let delta = SIMD3<Float>(wrapShift.x, 0, wrapShift.y)
                    adjPrevCameraPos += delta
                    adjPrevLookTarget += delta
                    adjPrevRiderMatrix.columns.3.x += wrapShift.x
                    adjPrevRiderMatrix.columns.3.z += wrapShift.y
                }
            }
            let cameraCut = simd_length(camPos - adjPrevCameraPos) > 8.0 || simd_dot(forward, prevCameraForward) < 0.85
            let appearanceChanged = !isKelpWorld && ((prevTAARiderAppearance != nil && prevTAARiderAppearance != snapshot.riderAppearance)
                || (prevTAAJerseyMode != nil && prevTAAJerseyMode != riderUniforms.markerParams.w))
            let shouldResetTAA = !taaHistoryValid || ssLightingChanged || prevTAAStyle != snapshot.style || prevTAACourseVersion != currentCourseVer || cameraCut || appearanceChanged

            let readIdx = taaHistoryIndex
            let writeIdx = 1 - taaHistoryIndex
            let historyReadTex = targets.taaHistoryTextures[readIdx]
            let historyWriteTex = targets.taaHistoryTextures[writeIdx]

            // Build camera-relative reprojection matrices so float32 precision stays exact even 50km+ from world origin!
            let reprojMatrix: simd_float4x4
            let riderReprojMatrix: simd_float4x4
            if shouldResetTAA {
                reprojMatrix = matrix_identity_float4x4
                riderReprojMatrix = matrix_identity_float4x4
            } else {
                let viewRel = lookAtRightHanded(eye: .zero, target: lookTarget - camPos, up: SIMD3<Float>(0, 1, 0))
                let currVPRel = unjitteredProj * viewRel
                let invCurrVPRel = simd_inverse(currVPRel)
                let prevViewRel = lookAtRightHanded(
                    eye: adjPrevCameraPos - camPos,
                    target: adjPrevLookTarget - camPos,
                    up: SIMD3<Float>(0, 1, 0)
                )
                let prevVPRel = prevUnjitteredProj * prevViewRel
                reprojMatrix = prevVPRel * invCurrVPRel

                var currRiderRel = riderUniforms.modelMatrix
                currRiderRel.columns.3 = SIMD4<Float>(
                    riderUniforms.modelMatrix.columns.3.x - camPos.x,
                    riderUniforms.modelMatrix.columns.3.y - camPos.y,
                    riderUniforms.modelMatrix.columns.3.z - camPos.z,
                    1.0
                )
                var prevRiderRel = adjPrevRiderMatrix
                prevRiderRel.columns.3 = SIMD4<Float>(
                    adjPrevRiderMatrix.columns.3.x - camPos.x,
                    adjPrevRiderMatrix.columns.3.y - camPos.y,
                    adjPrevRiderMatrix.columns.3.z - camPos.z,
                    1.0
                )
                riderReprojMatrix = prevVPRel * prevRiderRel * simd_inverse(currRiderRel) * invCurrVPRel
            }

            let taaPass = MTLRenderPassDescriptor()
            taaPass.colorAttachments[0].texture = historyWriteTex
            taaPass.colorAttachments[0].loadAction = .dontCare
            taaPass.colorAttachments[0].storeAction = .store

            if let taaEnc = commandBuffer.makeRenderCommandEncoder(descriptor: taaPass) {
                var tp = TAAParams(
                    reprojMatrix: reprojMatrix,
                    riderReprojMatrix: riderReprojMatrix,
                    texelSize: SIMD2<Float>(1.0 / Float(targetWidth), 1.0 / Float(targetHeight)),
                    blendFactor: shouldResetTAA ? 1.0 : 0.14,
                    deformingRiderClip: isKelpWorld ? 1.0 : 0.0
                )
                taaEnc.setRenderPipelineState(taaResolvePipeline)
                taaEnc.setFragmentTexture(postLightingHDRTex, index: 0)
                taaEnc.setFragmentTexture(historyReadTex, index: 1)
                taaEnc.setFragmentTexture(targets.hdrDepthResolveTex, index: 2)
                taaEnc.setFragmentBytes(&tp, length: MemoryLayout<TAAParams>.stride, index: 0)
                taaEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                taaEnc.endEncoding()

                if shouldResetTAA {
                    taaResetCount += 1
                }
                taaHistoryIndex = writeIdx
                taaHistoryValid = true
                taaFrameIndex &+= 1
                prevUnjitteredProj = unjitteredProj
                prevCameraPos = camPos
                prevCameraLookTarget = lookTarget
                prevCameraForward = forward
                prevRiderModelMatrix = riderUniforms.modelMatrix
                prevTAAStyle = snapshot.style
                prevTAACourseVersion = currentCourseVer
                prevTAARiderAppearance = snapshot.riderAppearance
                prevTAAJerseyMode = riderUniforms.markerParams.w
                resolvedHDRTex = historyWriteTex
            }
        }

        // 4. 4-Level Dual-Kawase Soft Physical Bloom Pass (Prefilter -> Downsample -> Additive Tent Upsample)
        let bloomMips = targets.bloomMips
        // 4a. Karis-weighted soft-knee HDR highlight prefilter (resolvedHDRTex -> bloomMips[0])
        let prePass = MTLRenderPassDescriptor()
        prePass.colorAttachments[0].texture = bloomMips[0]
        prePass.colorAttachments[0].loadAction = .dontCare
        prePass.colorAttachments[0].storeAction = .store
        if let bEnc = commandBuffer.makeRenderCommandEncoder(descriptor: prePass) {
            var bp = BloomParams(
                texelSize: SIMD2<Float>(1.0 / Float(resolvedHDRTex.width), 1.0 / Float(resolvedHDRTex.height)),
                threshold: 1.35,
                knee: 0.55
            )
            bEnc.setRenderPipelineState(bloomPrefilterPipeline)
            bEnc.setFragmentTexture(resolvedHDRTex, index: 0)
            bEnc.setFragmentBytes(&bp, length: MemoryLayout<BloomParams>.stride, index: 0)
            bEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            bEnc.endEncoding()
        }

        // 4b. Downsample chain (0 -> 1 -> 2 -> 3)
        for i in 0..<3 {
            let src = bloomMips[i]
            let dst = bloomMips[i + 1]
            let downPass = MTLRenderPassDescriptor()
            downPass.colorAttachments[0].texture = dst
            downPass.colorAttachments[0].loadAction = .dontCare
            downPass.colorAttachments[0].storeAction = .store
            if let bEnc = commandBuffer.makeRenderCommandEncoder(descriptor: downPass) {
                var bp = BloomParams(
                    texelSize: SIMD2<Float>(1.0 / Float(src.width), 1.0 / Float(src.height)),
                    threshold: 0,
                    knee: 0
                )
                bEnc.setRenderPipelineState(bloomDownsamplePipeline)
                bEnc.setFragmentTexture(src, index: 0)
                bEnc.setFragmentBytes(&bp, length: MemoryLayout<BloomParams>.stride, index: 0)
                bEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                bEnc.endEncoding()
            }
        }

        // 4c. Additive tent upsample chain (3 -> 2 -> 1 -> 0)
        for i in stride(from: 3, through: 1, by: -1) {
            let src = bloomMips[i]
            let dst = bloomMips[i - 1]
            let upPass = MTLRenderPassDescriptor()
            upPass.colorAttachments[0].texture = dst
            upPass.colorAttachments[0].loadAction = .load
            upPass.colorAttachments[0].storeAction = .store
            if let bEnc = commandBuffer.makeRenderCommandEncoder(descriptor: upPass) {
                var bp = BloomParams(
                    texelSize: SIMD2<Float>(1.0 / Float(src.width), 1.0 / Float(src.height)),
                    threshold: 0,
                    knee: 0
                )
                bEnc.setRenderPipelineState(bloomUpsamplePipeline)
                bEnc.setFragmentTexture(src, index: 0)
                bEnc.setFragmentBytes(&bp, length: MemoryLayout<BloomParams>.stride, index: 0)
                bEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                bEnc.endEncoding()
            }
        }

        // 5. Final Fitted ACES Filmic Tonemapping + Dithered IEC sRGB Pass -> Display Drawable / Snapshot
        guard let toneEnc = commandBuffer.makeRenderCommandEncoder(descriptor: finalPassDescriptor) else { return false }
        var tp = TonemapParams(
            exposure: 1.0,
            bloomStrength: 0.055,
            pad0: 0.0,
            pad1: 0.0
        )
        toneEnc.setRenderPipelineState(tonemapPipeline)
        toneEnc.setFragmentTexture(resolvedHDRTex, index: 0)
        toneEnc.setFragmentTexture(bloomMips[0], index: 1)
        toneEnc.setFragmentBytes(&tp, length: MemoryLayout<TonemapParams>.stride, index: 0)
        toneEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        toneEnc.endEncoding()
        return true
    }

    private func drawIndexedMeshWindow(
        encoder: MTLRenderCommandEncoder,
        vertexBuffer: MTLBuffer?,
        indexBuffer: MTLBuffer?,
        ringDistances: [Float],
        indicesPerRingStrip: Int,
        minDist: Float,
        maxDist: Float
    ) {
        guard let vBuf = vertexBuffer,
              let iBuf = indexBuffer,
              indicesPerRingStrip > 0 else {
            return
        }

        let strips = IndexedTerrainMesh.stripRange(
            ringDistances: ringDistances,
            minDist: minDist,
            maxDist: maxDist
        )
        guard !strips.isEmpty else { return }

        let indexCount = strips.count * indicesPerRingStrip
        let indexByteOffset = strips.lowerBound * indicesPerRingStrip * MemoryLayout<UInt32>.stride
        encoder.setVertexBuffer(vBuf, offset: 0, index: 0)
        encoder.drawIndexedPrimitives(
            type: .triangle,
            indexCount: indexCount,
            indexType: .uint32,
            indexBuffer: iBuf,
            indexBufferOffset: indexByteOffset
        )
    }

    private func drawWaterChunksWindow(
        encoder: MTLRenderCommandEncoder,
        vertexBuffer: MTLBuffer?,
        indexBuffer: MTLBuffer?,
        obstacleBuffer: MTLBuffer?,
        dynamicWaders: [SIMD4<Float>],
        chunks: [WaterMeshChunk],
        minDist: Float,
        maxDist: Float
    ) {
        guard let vBuf = vertexBuffer,
              let iBuf = indexBuffer,
              !chunks.isEmpty else {
            return
        }
        var boundVertexBuffer = false
        let obsBuf = obstacleBuffer ?? emptyWaterObstacleBuffer
        let waderCount = UInt32(min(dynamicWaders.count, 16))
        let indexStride = MemoryLayout<UInt32>.stride
        for chunk in chunks {
            if chunk.minDist > maxDist { break }
            if chunk.maxDist < minDist || chunk.indexCount <= 0 { continue }
            if !boundVertexBuffer {
                encoder.setVertexBuffer(vBuf, offset: 0, index: 0)
                encoder.setFragmentBuffer(obsBuf, offset: 0, index: 1)
                if waderCount > 0 {
                    dynamicWaders.withUnsafeBytes { raw in
                        if let base = raw.baseAddress {
                            encoder.setFragmentBytes(base, length: Int(waderCount) * MemoryLayout<SIMD4<Float>>.stride, index: 3)
                        }
                    }
                } else {
                    encoder.setFragmentBuffer(emptyWaterObstacleBuffer, offset: 0, index: 3)
                }
                boundVertexBuffer = true
            }
            var obsRange = SIMD4<UInt32>(
                UInt32(max(0, chunk.obstacleStart)),
                obstacleBuffer != nil ? UInt32(max(0, chunk.obstacleCount)) : 0,
                waderCount,
                0
            )
            encoder.setFragmentBytes(&obsRange, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 2)
            encoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: chunk.indexCount,
                indexType: .uint32,
                indexBuffer: iBuf,
                indexBufferOffset: chunk.indexStart * indexStride
            )
        }
    }

    private func distanceWindowRange(distances: [Float], minDist: Float, maxDist: Float) -> (start: Int, count: Int) {
        guard !distances.isEmpty else { return (0, 0) }
        var lo = 0
        var hi = distances.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if distances[mid] < minDist {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let startIdx = lo
        lo = startIdx
        hi = distances.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if distances[mid] <= maxDist {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return (startIdx, max(0, lo - startIdx))
    }

    private func drawPBRGPUModelInstanced(
        encoder: MTLRenderCommandEncoder,
        model: PBRAssetGPUModel,
        instanceBuffer: MTLBuffer,
        instanceOffsetBytes: Int,
        instanceCount: Int,
        isShadowPass: Bool,
        scenePipeline: MTLRenderPipelineState,
        shadowOpaquePipeline: MTLRenderPipelineState,
        shadowMaskPipeline: MTLRenderPipelineState
    ) {
        // glTF 2.0, USDZ, and OBJ assets all use right-handed counter-clockwise front-face winding!
        encoder.setFrontFacing(.counterClockwise)
        encoder.setVertexBuffer(instanceBuffer, offset: instanceOffsetBytes, index: 2)
        for sub in model.submeshes {
            var matUniforms = sub.materialUniforms
            if isShadowPass {
                // Always honor alpha-masked cutouts in every cascade so leaf cards never cast solid rectangle shadows!
                let useMask = sub.isAlphaMasked
                encoder.setRenderPipelineState(useMask ? shadowMaskPipeline : shadowOpaquePipeline)
                if useMask {
                    encoder.setFragmentBytes(&matUniforms, length: MemoryLayout<PBRMaterialUniforms>.stride, index: 1)
                    encoder.setFragmentTexture(sub.baseColorTex, index: 1)
                }
            } else {
                encoder.setRenderPipelineState(scenePipeline)
                encoder.setCullMode(sub.isDoubleSided ? .none : .back)
                encoder.setFragmentBytes(&matUniforms, length: MemoryLayout<PBRMaterialUniforms>.stride, index: 1)
                encoder.setFragmentTexture(sub.baseColorTex, index: 1)
                encoder.setFragmentTexture(sub.normalTex, index: 2)
                encoder.setFragmentTexture(sub.metallicRoughnessTex, index: 3)
                encoder.setFragmentTexture(sub.occlusionTex, index: 4)
                encoder.setFragmentTexture(sub.emissiveTex, index: 5)
            }
            encoder.setVertexBuffer(sub.vertexBuffer, offset: 0, index: 0)
            encoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: sub.indexCount,
                indexType: .uint32,
                indexBuffer: sub.indexBuffer,
                indexBufferOffset: 0,
                instanceCount: instanceCount
            )
        }
        encoder.setFrontFacing(.clockwise)
        if !isShadowPass {
            encoder.setCullMode(.none)
            encoder.setFragmentBuffer(emptyWaterObstacleBuffer, offset: 0, index: 1)
            encoder.setFragmentBuffer(emptyWaterObstacleBuffer, offset: 0, index: 3)
            bindWorldPBRTextures(to: encoder)
        }
    }

    /// Slots 8 and 9 of every lit surface shader hold the baked cloud sunlight that casts Sky Islands cloud shadows.
    private func bindSkyCloudSunlight(to encoder: MTLRenderCommandEncoder) {
        encoder.setFragmentTexture(skyCloudVolumes.deckLight, index: 8)
        encoder.setFragmentTexture(skyCloudVolumes.puffLight, index: 9)
    }

    private func bindWorldPBRTextures(to encoder: MTLRenderCommandEncoder) {
        encoder.setFragmentTexture(worldPBRTextures.albedoArray, index: 1)
        encoder.setFragmentTexture(worldPBRTextures.normalArray, index: 2)
        encoder.setFragmentTexture(worldPBRTextures.armArray, index: 3)
        encoder.setFragmentTexture(worldPBRTextures.foliageAlbedoArray, index: 4)
        encoder.setFragmentTexture(worldPBRTextures.foliageNormalArray, index: 5)
        encoder.setFragmentTexture(worldPBRTextures.foliageArmArray, index: 6)
        encoder.setFragmentTexture(customJerseyTexture ?? fallbackJerseyTexture, index: 7)
    }

    /// Renders a single standalone `PBRModelData` through the static PBR Cook-Torrance GGX + HDR + ACES pipeline.
    internal func renderStandalonePBRModel(
        _ model: PBRModelData,
        cameraPos: SIMD3<Float>,
        lookTarget: SIMD3<Float>,
        sunDir: SIMD3<Float>,
        width: Int = 128,
        height: Int = 128
    ) -> NSImage? {
        guard width > 0, height > 0,
              let gpuModel = try? PBRAssetLoader.uploadToGPU(model: model, device: device, defaults: pbrDefaultTextures),
              let targets = ensureHDRTargets(width: width, height: height, sampleCount: scenePipelines4x.sampleCount),
              targets.bloomMips.count == 4 else { return nil }

        let outputDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        outputDesc.usage = [.renderTarget]
        outputDesc.storageMode = .shared
        guard let outputTex = device.makeTexture(descriptor: outputDesc),
              let cmdBuf = commandQueue.makeCommandBuffer() else { return nil }

        let aspect = Float(width) / Float(height)
        let proj = Self.perspectiveRightHandedReversedZ(fovYRadians: 50.0 * .pi / 180.0, aspect: aspect, nearZ: 0.1, farZ: 200.0)
        let view = lookAtRightHanded(eye: cameraPos, target: lookTarget, up: SIMD3<Float>(0, 1, 0))
        let vp = proj * view
        let nSun = simd_normalize(sunDir)
        let cascadeVPs = ShadowCascadeBuilder.specs.map {
            ShadowCascadeBuilder.buildLightVP(spec: $0, riderPosition: lookTarget, horizForward: SIMD3<Float>(0, 0, -1), sunDir: nSun, shadowMapSize: shadowMapSize)
        }
        var uniforms = RideUniforms(
            viewProjection: vp,
            invViewProjection: simd_inverse(vp),
            modelMatrix: matrix_identity_float4x4,
            lightViewProjection: cascadeVPs[0],
            shadowLightVP0: cascadeVPs[0],
            shadowLightVP1: cascadeVPs[1],
            shadowLightVP2: cascadeVPs[2],
            shadowCascadeParams: SIMD4<Float>(32, 132, 445, 1.0),
            cameraPos: SIMD4<Float>(cameraPos, 0),
            forwardDir: SIMD4<Float>(simd_normalize(lookTarget - cameraPos), 1.0),
            zoneColor: SIMD4<Float>(1, 1, 1, 1),
            rideParams: .zero,
            sunDir: SIMD4<Float>(nSun, 0),
            wildlifeParams: SIMD4<Float>(1, 1, 0, 0),
            markerParams: .zero,
            wildlifeLegIK: .zero,
            wildlifeGaitParams: .zero
        )

        // Shadow pass into slice 0 (and clear slices 1..2)
        for slice in 0..<ShadowCascadeBuilder.cascadeCount {
            let sp = MTLRenderPassDescriptor()
            sp.depthAttachment.texture = shadowMapTexture
            sp.depthAttachment.slice = slice
            sp.depthAttachment.loadAction = .clear
            sp.depthAttachment.storeAction = .store
            sp.depthAttachment.clearDepth = 1.0
            if let sEnc = cmdBuf.makeRenderCommandEncoder(descriptor: sp) {
                if slice == 0 {
                    sEnc.setDepthStencilState(shadowDepthState)
                    sEnc.setFrontFacing(.counterClockwise)
                    sEnc.setCullMode(.none)
                    sEnc.setDepthClipMode(.clamp)
                    sEnc.setVertexBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
                    for sub in gpuModel.submeshes {
                        var matU = sub.materialUniforms
                        sEnc.setRenderPipelineState(sub.isAlphaMasked ? shadowPBRStaticMaskPipeline : shadowPBRStaticOpaquePipeline)
                        if sub.isAlphaMasked {
                            sEnc.setFragmentBytes(&matU, length: MemoryLayout<PBRMaterialUniforms>.stride, index: 1)
                            sEnc.setFragmentTexture(sub.baseColorTex, index: 1)
                        }
                        sEnc.setVertexBuffer(sub.vertexBuffer, offset: 0, index: 0)
                        sEnc.drawIndexedPrimitives(type: .triangle, indexCount: sub.indexCount, indexType: .uint32, indexBuffer: sub.indexBuffer, indexBufferOffset: 0)
                    }
                }
                sEnc.endEncoding()
            }
        }

        // HDR scene pass with black background so any visible pixel is strictly from the PBR model!
        let hdrPass = MTLRenderPassDescriptor()
        hdrPass.colorAttachments[0].texture = targets.hdrMSAATex
        hdrPass.colorAttachments[0].resolveTexture = targets.hdrResolveTex
        hdrPass.colorAttachments[0].loadAction = .clear
        hdrPass.colorAttachments[0].storeAction = .multisampleResolve
        hdrPass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        hdrPass.colorAttachments[1].texture = targets.waterMaskMSAATex
        hdrPass.colorAttachments[1].loadAction = .clear
        hdrPass.colorAttachments[1].storeAction = .dontCare
        hdrPass.colorAttachments[1].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        hdrPass.depthAttachment.texture = targets.hdrDepthTex
        hdrPass.depthAttachment.loadAction = .clear
        hdrPass.depthAttachment.storeAction = .dontCare
        hdrPass.depthAttachment.clearDepth = 0.0
        guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: hdrPass) else { return nil }
        enc.setRenderPipelineState(scenePipelines4x.pbrStatic)
        enc.setDepthStencilState(worldDepthState)
        enc.setFrontFacing(.counterClockwise)
        enc.setVertexBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
        enc.setFragmentTexture(shadowMapTexture, index: 0)
        bindSkyCloudSunlight(to: enc)
        for sub in gpuModel.submeshes {
            var matU = sub.materialUniforms
            enc.setCullMode(sub.isDoubleSided ? .none : .back)
            enc.setVertexBuffer(sub.vertexBuffer, offset: 0, index: 0)
            enc.setFragmentBytes(&matU, length: MemoryLayout<PBRMaterialUniforms>.stride, index: 1)
            enc.setFragmentTexture(sub.baseColorTex, index: 1)
            enc.setFragmentTexture(sub.normalTex, index: 2)
            enc.setFragmentTexture(sub.metallicRoughnessTex, index: 3)
            enc.setFragmentTexture(sub.occlusionTex, index: 4)
            enc.setFragmentTexture(sub.emissiveTex, index: 5)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: sub.indexCount, indexType: .uint32, indexBuffer: sub.indexBuffer, indexBufferOffset: 0)
        }
        enc.endEncoding()

        // Tonemap directly to sRGB output (bloomStrength = 0 so pixel colors stay crisp & exact for inspection)
        let finalPass = MTLRenderPassDescriptor()
        finalPass.colorAttachments[0].texture = outputTex
        finalPass.colorAttachments[0].loadAction = .dontCare
        finalPass.colorAttachments[0].storeAction = .store
        guard let tEnc = cmdBuf.makeRenderCommandEncoder(descriptor: finalPass) else { return nil }
        var tp = TonemapParams(exposure: 1.0, bloomStrength: 0.0, pad0: 0, pad1: 0)
        tEnc.setRenderPipelineState(tonemapPipeline)
        tEnc.setFragmentTexture(targets.hdrResolveTex, index: 0)
        tEnc.setFragmentTexture(targets.bloomMips[0], index: 1)
        tEnc.setFragmentBytes(&tp, length: MemoryLayout<TonemapParams>.stride, index: 0)
        tEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        tEnc.endEncoding()

        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        outputTex.getBytes(&pixels, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let b = pixels[i]; pixels[i] = pixels[i + 2]; pixels[i + 2] = b
        }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                               space: srgb, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
    }

    /// Deterministically partitions distance-sorted instances across `variantCount` buckets using world XZ spatial hash,
    /// preserving monotonic distance ordering within every bucket and covering every instance exactly once.
    internal static func partitionVariantInstances(_ instances: [NatureInstance], variantCount: Int) -> [[NatureInstance]] {
        let count = max(1, variantCount)
        guard count > 1, !instances.isEmpty else { return [instances] }
        var buckets = [[NatureInstance]](repeating: [], count: count)
        for inst in instances {
            let xq = Int((inst.positionAndScale.x * 13.7).rounded(.towardZero))
            let zq = Int((inst.positionAndScale.z * 29.3).rounded(.towardZero))
            let raw = xq &* 73856093 ^ zq &* 19349663
            let bucketIdx = Int(UInt(bitPattern: raw) % UInt(count))
            buckets[bucketIdx].append(inst)
        }
        return buckets
    }

    private func drawNatureSlot(
        encoder: MTLRenderCommandEncoder,
        slot: AssetSlot,
        fallbackMesh: MTLBuffer?,
        fallbackCount: Int,
        instanceBuffer: MTLBuffer?,
        distances: [Float],
        variantMeshes: [(buffer: MTLBuffer?, count: Int)] = [],
        variantInstances: [(buffer: MTLBuffer?, distances: [Float])] = [],
        minDist: Float,
        maxDist: Float,
        isShadowPass: Bool,
        restorePipeline: MTLRenderPipelineState,
        pbrScenePipeline: MTLRenderPipelineState? = nil,
        skyPBRFade: (Float, Float)? = nil,
        baseUniforms: RideUniforms? = nil
    ) {
        if let pbrModel = pbrAssets[slot] {
            let activePBRNaturePipeline = pbrScenePipeline ?? scenePipelines4x.pbrNature
            let overrideFade = (!isShadowPass && skyPBRFade != nil && baseUniforms != nil)
            if overrideFade, let fade = skyPBRFade, var u = baseUniforms {
                u.wildlifeGaitParams = SIMD4<Float>(fade.0, fade.1, 0, 0)
                encoder.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
            }
            if let instBuf = instanceBuffer {
                let range = distanceWindowRange(distances: distances, minDist: minDist, maxDist: maxDist)
                if range.count > 0 {
                    drawPBRGPUModelInstanced(
                        encoder: encoder,
                        model: pbrModel,
                        instanceBuffer: instBuf,
                        instanceOffsetBytes: range.start * MemoryLayout<NatureInstance>.stride,
                        instanceCount: range.count,
                        isShadowPass: isShadowPass,
                        scenePipeline: activePBRNaturePipeline,
                        shadowOpaquePipeline: shadowPBRNatureOpaquePipeline,
                        shadowMaskPipeline: shadowPBRNatureMaskPipeline
                    )
                    encoder.setRenderPipelineState(restorePipeline)
                }
            } else if !variantInstances.isEmpty {
                var drewAny = false
                for bucket in variantInstances {
                    guard let instBuf = bucket.buffer else { continue }
                    let range = distanceWindowRange(distances: bucket.distances, minDist: minDist, maxDist: maxDist)
                    guard range.count > 0 else { continue }
                    drawPBRGPUModelInstanced(
                        encoder: encoder,
                        model: pbrModel,
                        instanceBuffer: instBuf,
                        instanceOffsetBytes: range.start * MemoryLayout<NatureInstance>.stride,
                        instanceCount: range.count,
                        isShadowPass: isShadowPass,
                        scenePipeline: activePBRNaturePipeline,
                        shadowOpaquePipeline: shadowPBRNatureOpaquePipeline,
                        shadowMaskPipeline: shadowPBRNatureMaskPipeline
                    )
                    drewAny = true
                }
                if drewAny {
                    encoder.setRenderPipelineState(restorePipeline)
                }
            }
            if overrideFade, var u = baseUniforms {
                encoder.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
            }
            return
        }
        if !variantMeshes.isEmpty && variantMeshes.count == variantInstances.count {
            for idx in 0..<variantMeshes.count {
                drawInstancedWindow(
                    encoder: encoder,
                    meshBuffer: variantMeshes[idx].buffer,
                    meshVertexCount: variantMeshes[idx].count,
                    instanceBuffer: variantInstances[idx].buffer,
                    distances: variantInstances[idx].distances,
                    minDist: minDist,
                    maxDist: maxDist
                )
            }
            return
        }
        drawInstancedWindow(
            encoder: encoder,
            meshBuffer: fallbackMesh,
            meshVertexCount: fallbackCount,
            instanceBuffer: instanceBuffer,
            distances: distances,
            minDist: minDist,
            maxDist: maxDist
        )
    }

    private func drawInstancedWindow(
        encoder: MTLRenderCommandEncoder,
        meshBuffer: MTLBuffer?,
        meshVertexCount: Int,
        instanceBuffer: MTLBuffer?,
        distances: [Float],
        minDist: Float,
        maxDist: Float
    ) {
        guard let meshBuf = meshBuffer, meshVertexCount > 0,
              let instBuf = instanceBuffer, !distances.isEmpty else { return }
        let range = distanceWindowRange(distances: distances, minDist: minDist, maxDist: maxDist)
        guard range.count > 0 else { return }

        let instOffset = range.start * MemoryLayout<NatureInstance>.stride
        encoder.setVertexBuffer(meshBuf, offset: 0, index: 0)
        encoder.setVertexBuffer(instBuf, offset: instOffset, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: meshVertexCount, instanceCount: range.count)
    }

    private func drawWildlifeWindow(
        encoder: MTLRenderCommandEncoder,
        buffers: NatureWorldBuffers,
        dynamicFlocks: [WildlifeSpecies: (buffer: MTLBuffer, count: Int, rigBuffer: MTLBuffer?)],
        uniforms: RideUniforms,
        densities: WildlifeDensitySettings,
        minDist: Float,
        maxDist: Float,
        isShadowPass: Bool,
        scenePipelines: ScenePipelineSet
    ) {
        let strideBytes = MemoryLayout<WildlifeInstance>.stride
        var spUniforms = uniforms
        let restorePipeline = isShadowPass ? shadowWildlifePipeline : scenePipelines.wildlife
        for species in WildlifeSpecies.allCases {
            let density = densities[species]
            guard density > 0.005 else { continue }

            let instBuffer: MTLBuffer
            let instOffsetBytes: Int
            let instCount: Int
            var activeRigBuffer: MTLBuffer? = nil
            if species.isDynamicFlock || species.isDynamicGroundWalker {
                guard let dyn = dynamicFlocks[species], dyn.count > 0 else { continue }
                instBuffer = dyn.buffer
                instOffsetBytes = 0
                instCount = dyn.count
                activeRigBuffer = dyn.rigBuffer
            } else {
                guard let bucket = buffers.wildlifeInstances[species], !bucket.distances.isEmpty else { continue }
                let range = distanceWindowRange(distances: bucket.distances, minDist: minDist, maxDist: maxDist)
                guard range.count > 0 else { continue }
                instBuffer = bucket.buffer
                instOffsetBytes = range.start * strideBytes
                instCount = range.count
            }

            spUniforms.wildlifeParams.x = Float(density)
            spUniforms.wildlifeParams.y = 1.0
            // Explicit animation/PBR mode hint in wildlifeParams.z:
            // 1 = dynamic CPU flock (crow/jay), 2 = songbird flit (bluebird/wren),
            // 3 = dynamic CPU terrain-walking fallback, 4 = 25-bone biomechanical skeletal rig,
            // 5 = shore/wading birds (heron/ibis), 6 = swimming/bank water wildlife (goose/otter/beaver/muskrat), 0 = default
            if species.isDynamicFlock {
                spUniforms.wildlifeParams.z = 1.0
                spUniforms.wildlifeParams.w = 0.0
                spUniforms.wildlifeLegIK = .zero
                spUniforms.wildlifeGaitParams = .zero
            } else if species == .bluebird || species == .wren {
                spUniforms.wildlifeParams.z = 2.0
                spUniforms.wildlifeParams.w = 0.0
                spUniforms.wildlifeLegIK = .zero
                spUniforms.wildlifeGaitParams = .zero
            } else if species.isDynamicGroundWalker, let spec = species.groundWalkSpec {
                spUniforms.wildlifeParams.z = (activeRigBuffer != nil) ? 4.0 : 3.0
                spUniforms.wildlifeParams.w = spec.swingAmp
                spUniforms.wildlifeLegIK = spec.legIKParams
                spUniforms.wildlifeGaitParams = SIMD4<Float>(spec.duty, spec.runDuty, spec.runStrideBoost, spec.swingAmp)
            } else if species.isWader {
                spUniforms.wildlifeParams.z = 5.0
                spUniforms.wildlifeParams.w = 0.0
                spUniforms.wildlifeLegIK = .zero
                spUniforms.wildlifeGaitParams = .zero
            } else if species.isSwimmer {
                spUniforms.wildlifeParams.z = 6.0
                spUniforms.wildlifeParams.w = 0.0
                spUniforms.wildlifeLegIK = .zero
                spUniforms.wildlifeGaitParams = .zero
            } else {
                spUniforms.wildlifeParams.z = 0.0
                spUniforms.wildlifeParams.w = 0.0
                spUniforms.wildlifeLegIK = .zero
                spUniforms.wildlifeGaitParams = .zero
            }
            encoder.setVertexBytes(&spUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)

            if let slot = AssetSlot(wildlifeSpecies: species), let pbrModel = pbrAssets[slot] {
                drawPBRGPUModelInstanced(
                    encoder: encoder,
                    model: pbrModel,
                    instanceBuffer: instBuffer,
                    instanceOffsetBytes: instOffsetBytes,
                    instanceCount: instCount,
                    isShadowPass: isShadowPass,
                    scenePipeline: scenePipelines.pbrWildlife,
                    shadowOpaquePipeline: shadowPBRWildlifeOpaquePipeline,
                    shadowMaskPipeline: shadowPBRWildlifeMaskPipeline
                )
                encoder.setRenderPipelineState(restorePipeline)
                continue
            }

            guard let mesh = wildlifeMeshes[species], mesh.count > 0 else { continue }
            if !isShadowPass {
                // Single-sheet wings & tail fans are wound CCW from above so [[front_facing]] identifies dorsal vs. ventral sides
                encoder.setFrontFacing(.counterClockwise)
            }
            encoder.setVertexBuffer(mesh.buffer, offset: 0, index: 0)
            encoder.setVertexBuffer(instBuffer, offset: instOffsetBytes, index: 2)
            encoder.setVertexBuffer(activeRigBuffer ?? identityRigBoneBuffer, offset: 0, index: 3)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: mesh.count, instanceCount: instCount)
        }
        if !isShadowPass {
            encoder.setFrontFacing(.clockwise)
        }
    }

    private func drawSignWindow(encoder: MTLRenderCommandEncoder, minDist: Float, maxDist: Float) {
        var batchStart = -1
        var batchCount = 0
        for span in signGateSpans {
            if span.distance >= minDist && span.distance <= maxDist {
                if batchStart < 0 {
                    batchStart = span.vertexStart
                    batchCount = span.vertexCount
                } else if span.vertexStart == batchStart + batchCount {
                    batchCount += span.vertexCount
                } else {
                    encoder.drawPrimitives(type: .triangle, vertexStart: batchStart, vertexCount: batchCount)
                    batchStart = span.vertexStart
                    batchCount = span.vertexCount
                }
            }
        }
        if batchStart >= 0 && batchCount > 0 {
            encoder.drawPrimitives(type: .triangle, vertexStart: batchStart, vertexCount: batchCount)
        }
    }
}

// MARK: - Right-Handed Metal Matrix Helpers (Depth [0, 1])

private func lookAtRightHanded(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
    let z = simd_normalize(eye - target)
    let x = simd_normalize(simd_cross(up, z))
    let y = simd_cross(z, x)
    return simd_float4x4(columns: (
        SIMD4<Float>(x.x, y.x, z.x, 0),
        SIMD4<Float>(x.y, y.y, z.y, 0),
        SIMD4<Float>(x.z, y.z, z.z, 0),
        SIMD4<Float>(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)
    ))
}

private func orthographicRightHanded(
    left: Float,
    right: Float,
    bottom: Float,
    top: Float,
    nearZ: Float,
    farZ: Float
) -> simd_float4x4 {
    let xs = 2.0 / (right - left)
    let ys = 2.0 / (top - bottom)
    let zs = -1.0 / (farZ - nearZ)
    return simd_float4x4(columns: (
        SIMD4<Float>(xs, 0, 0, 0),
        SIMD4<Float>(0, ys, 0, 0),
        SIMD4<Float>(0, 0, zs, 0),
        SIMD4<Float>(-(right + left) / (right - left), -(top + bottom) / (top - bottom), -nearZ / (farZ - nearZ), 1)
    ))
}
