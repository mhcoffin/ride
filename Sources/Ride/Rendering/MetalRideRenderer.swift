import Foundation
import Metal
import MetalKit
import AppKit
import simd

struct RideUniforms {
    var viewProjection: simd_float4x4
    var invViewProjection: simd_float4x4
    var modelMatrix: simd_float4x4
    var lightViewProjection: simd_float4x4      // active cascade light VP during shadow passes
    var shadowLightVP0: simd_float4x4           // Cascade 0: near hero (0..32m, ~2.15cm/texel)
    var shadowLightVP1: simd_float4x4           // Cascade 1: mid valley (32..132m, ~7.8cm/texel)
    var shadowLightVP2: simd_float4x4           // Cascade 2: far peaks & forests (132..445m, ~24.4cm/texel)
    var shadowCascadeParams: SIMD4<Float>       // x = split0, y = split1, z = split2, w = reserved
    var cameraPos: SIMD4<Float>
    var forwardDir: SIMD4<Float>
    var zoneColor: SIMD4<Float>
    var rideParams: SIMD4<Float>
    var sunDir: SIMD4<Float>
    var wildlifeParams: SIMD4<Float>
    var markerParams: SIMD4<Float>
    var wildlifeLegIK: SIMD4<Float>             // x = frontHipY, y = frontHipZ, z = signedRearHipY (+knee / -hock), w = rearHipZ
    var wildlifeGaitParams: SIMD4<Float>        // x = walkDuty, y = runDuty, z = runStrideBoost, w = swingAmp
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

struct TAAParams {
    var reprojMatrix: simd_float4x4
    var riderReprojMatrix: simd_float4x4
    var texelSize: SIMD2<Float>
    var blendFactor: Float
    var _pad: Float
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
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let skyPipeline: MTLRenderPipelineState
    private let worldPipeline: MTLRenderPipelineState
    private let naturePipeline: MTLRenderPipelineState
    private let wildlifePipeline: MTLRenderPipelineState
    private let sectionSignPipeline: MTLRenderPipelineState
    private let pbrStaticPipeline: MTLRenderPipelineState
    private let pbrNaturePipeline: MTLRenderPipelineState
    private let pbrWildlifePipeline: MTLRenderPipelineState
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
    private let taaResolvePipeline: MTLRenderPipelineState
    private let bloomPrefilterPipeline: MTLRenderPipelineState
    private let bloomDownsamplePipeline: MTLRenderPipelineState
    private let bloomUpsamplePipeline: MTLRenderPipelineState
    private let tonemapPipeline: MTLRenderPipelineState
    private let skyDepthState: MTLDepthStencilState
    private let worldDepthState: MTLDepthStencilState
    private let shadowDepthState: MTLDepthStencilState
    private let shadowMapTexture: MTLTexture
    private let shadowMapSize = 2048
    private let worldPBRTextures: WorldPBRTextureLibrary
    private let pbrDefaultTextures: PBRAssetDefaultTextures
    private var pbrAssets: [AssetSlot: PBRAssetGPUModel] = [:]
    private var reloadAssetsObserver: NSObjectProtocol?

    private struct HDRRenderTargets {
        let width: Int
        let height: Int
        let hdrMSAATex: MTLTexture
        let hdrResolveTex: MTLTexture
        let hdrDepthTex: MTLTexture
        let hdrDepthResolveTex: MTLTexture
        let taaHistoryTextures: [MTLTexture]
        let bloomMips: [MTLTexture]
    }
    private var hdrTargets: HDRRenderTargets?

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

    private let emptyWaterObstacleBuffer: MTLBuffer

    // Articulated human cyclist + bike (triple-buffered shared vertex ring for zero-stall 120fps updates)
    private let riderAnimator = RiderAnimator()
    private var riderVertexBuffers: [MTLBuffer] = []
    private var riderBufferCapacity: Int = 0
    private var riderRingIndex: Int = 0
    private var riderScratchVerts: [RideVertex] = []

    // Shared reusable nature archetype meshes (Forest Valley & Alpine High)
    private var coniferMeshBuffer: MTLBuffer?
    private var coniferMeshCount: Int = 0
    private var broadleafMeshBuffer: MTLBuffer?
    private var broadleafMeshCount: Int = 0
    private var birchMeshBuffer: MTLBuffer?
    private var birchMeshCount: Int = 0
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
    private let forestGroundSimulator = WildlifeGroundAnimalSimulator()
    private let alpineGroundSimulator = WildlifeGroundAnimalSimulator()
    private var dynamicFlockRings: [WildlifeSpecies: (buffers: [MTLBuffer], capacity: Int, ringIndex: Int)] = [:]
    private var dynamicFlockScratch: [WildlifeInstance] = []
    private var dynamicRigBoneRings: [WildlifeSpecies: (buffers: [MTLBuffer], capacity: Int, ringIndex: Int)] = [:]
    private var dynamicRigBoneScratch: [simd_float4x4] = []
    private let identityRigBoneBuffer: MTLBuffer

    // Compact 3D roadside section sign mesh & high-DPI mipmapped texture array (refreshes when course/FTP/bias changes)
    private var signVertexBuffer: MTLBuffer?
    private var signVertexCount: Int = 0
    private var signGateSpans: [SectionSignBuilder.SignGateSpan] = []
    private var signTextureArray: MTLTexture?
    private var uploadedSignCourseVersion: Int = -1
    private var uploadedSignWattKey: Int = -1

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
        var coniferInstBuffer: MTLBuffer?
        var coniferDistances: [Float] = []
        var broadleafInstBuffer: MTLBuffer?
        var broadleafDistances: [Float] = []
        var birchInstBuffer: MTLBuffer?
        var birchDistances: [Float] = []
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
        var uploadedCourseVersion: Int = -1
    }

    // Forest Valley (Style 0) and Alpine High (Style 1) per-course smooth terrain & distance-sorted instance buffers
    private var forestValleyBuffers = NatureWorldBuffers()
    private var alpineHighBuffers = NatureWorldBuffers()

    private weak var engine: RideEngine?
    private var lastFrameDate: Date = Date()
    private let sampleCount = 4
    internal var lastSnapshotGPUTimeMS: Double = 0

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
                  let shadowPBRMaskFrag = library.makeFunction(name: "shadowPBRAssetMaskFragment") else {
                return nil
            }

            let hdrPixelFormat: MTLPixelFormat = .rgba16Float
            let displayPixelFormat: MTLPixelFormat = .bgra8Unorm
            let depthFormat: MTLPixelFormat = .depth32Float

            // Sky pipeline (HDR RGBA16Float 4x MSAA)
            let skyDesc = MTLRenderPipelineDescriptor()
            skyDesc.vertexFunction = skyVert
            skyDesc.fragmentFunction = skyFrag
            skyDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            skyDesc.depthAttachmentPixelFormat = depthFormat
            skyDesc.rasterSampleCount = sampleCount
            self.skyPipeline = try device.makeRenderPipelineState(descriptor: skyDesc)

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

            let worldDesc = MTLRenderPipelineDescriptor()
            worldDesc.vertexFunction = worldVert
            worldDesc.fragmentFunction = worldFrag
            worldDesc.vertexDescriptor = vDesc
            worldDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            worldDesc.depthAttachmentPixelFormat = depthFormat
            worldDesc.rasterSampleCount = sampleCount
            self.worldPipeline = try device.makeRenderPipelineState(descriptor: worldDesc)

            let natureDesc = MTLRenderPipelineDescriptor()
            natureDesc.vertexFunction = natureVert
            natureDesc.fragmentFunction = natureFrag
            natureDesc.vertexDescriptor = vDesc
            natureDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            natureDesc.depthAttachmentPixelFormat = depthFormat
            natureDesc.rasterSampleCount = sampleCount
            natureDesc.isAlphaToCoverageEnabled = true
            natureDesc.isAlphaToOneEnabled = true
            self.naturePipeline = try device.makeRenderPipelineState(descriptor: natureDesc)

            let wildlifeDesc = MTLRenderPipelineDescriptor()
            wildlifeDesc.vertexFunction = wildlifeVert
            wildlifeDesc.fragmentFunction = wildlifeFrag
            wildlifeDesc.vertexDescriptor = vDesc
            wildlifeDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            wildlifeDesc.depthAttachmentPixelFormat = depthFormat
            wildlifeDesc.rasterSampleCount = sampleCount
            self.wildlifePipeline = try device.makeRenderPipelineState(descriptor: wildlifeDesc)

            let signDesc = MTLRenderPipelineDescriptor()
            signDesc.vertexFunction = signVert
            signDesc.fragmentFunction = signFrag
            signDesc.vertexDescriptor = vDesc
            signDesc.colorAttachments[0].pixelFormat = hdrPixelFormat
            signDesc.depthAttachmentPixelFormat = depthFormat
            signDesc.rasterSampleCount = sampleCount
            self.sectionSignPipeline = try device.makeRenderPipelineState(descriptor: signDesc)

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

            // Depth-only directional sun shadow map pipelines (2048x2048, single-sample)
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

            // USDZ / glTF 2.0 External PBR Asset Pipelines (Cook-Torrance GGX + 3-Cascade CSM Shadows)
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

            let msaaCount = 4
            func makePBRScenePipeline(vert: MTLFunction, alphaToCoverage: Bool) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = vert
                d.fragmentFunction = pbrFrag
                d.vertexDescriptor = pbrVDesc
                d.colorAttachments[0].pixelFormat = hdrPixelFormat
                d.depthAttachmentPixelFormat = depthFormat
                d.rasterSampleCount = msaaCount
                d.isAlphaToCoverageEnabled = alphaToCoverage
                // Force stored HDR alpha = 1.0 on all PBR assets so masked foliage/fences never trigger the TAA rider mask (alpha = 0.0)
                d.isAlphaToOneEnabled = true
                return try device.makeRenderPipelineState(descriptor: d)
            }
            func makePBRShadowPipeline(vert: MTLFunction, frag: MTLFunction?) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = vert
                d.fragmentFunction = frag
                d.vertexDescriptor = pbrVDesc
                d.depthAttachmentPixelFormat = depthFormat
                d.rasterSampleCount = 1
                return try device.makeRenderPipelineState(descriptor: d)
            }

            self.pbrStaticPipeline = try makePBRScenePipeline(vert: pbrStaticVert, alphaToCoverage: false)
            self.pbrNaturePipeline = try makePBRScenePipeline(vert: pbrNatureVert, alphaToCoverage: true)
            self.pbrWildlifePipeline = try makePBRScenePipeline(vert: pbrWildlifeVert, alphaToCoverage: false)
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

            let skyDepthDesc = MTLDepthStencilDescriptor()
            skyDepthDesc.depthCompareFunction = .always
            skyDepthDesc.isDepthWriteEnabled = false
            guard let skyDS = device.makeDepthStencilState(descriptor: skyDepthDesc) else { return nil }
            self.skyDepthState = skyDS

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
        (broadleafMeshBuffer, broadleafMeshCount) = makeVBuf(arch.broadleafVertices)
        (birchMeshBuffer, birchMeshCount) = makeVBuf(arch.birchVertices)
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
        (out.coniferInstBuffer, out.coniferDistances) = makeIBuf(data.coniferInstances)
        (out.broadleafInstBuffer, out.broadleafDistances) = makeIBuf(data.broadleafInstances)
        (out.birchInstBuffer, out.birchDistances) = makeIBuf(data.birchInstances)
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

    private func ensureSectionSigns(course: Course, version: Int, ftp: Double, intensityBias: Double, ergMode: ErgControlMode) {
        let wattKey = Int((ftp * intensityBias * 10.0).rounded()) * 4 + ergMode.rawValue
        if uploadedSignCourseVersion != version {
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
                ergControlMode: ergMode
            )
            uploadedSignCourseVersion = version
            uploadedSignWattKey = wattKey
        } else if uploadedSignWattKey != wattKey {
            signTextureArray = SectionSignBuilder.buildTextureArray(
                device: device,
                commandQueue: commandQueue,
                gates: course.gates,
                ftp: ftp,
                intensityBias: intensityBias,
                ergControlMode: ergMode
            )
            uploadedSignWattKey = wattKey
        }
    }

    public func configure(view: MTKView) {
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .invalid
        view.sampleCount = 1
        view.preferredFramesPerSecond = 60
        view.clearColor = MTLClearColor(red: 0.03, green: 0.02, blue: 0.08, alpha: 1.0)
        view.delegate = self
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    /// Resets frame timing and TAA history when waking from Freeze mode so the first frame has no time-delta jump.
    public func prepareForUnfreeze() {
        lastFrameDate = Date()
        taaHistoryValid = false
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

    private func ensureHDRTargets(width: Int, height: Int) -> HDRRenderTargets? {
        guard width > 0, height > 0 else { return nil }
        if let cached = hdrTargets, cached.width == width, cached.height == height {
            return cached
        }

        // Use tile-resident .memoryless MSAA targets on Apple Silicon (saves ~700MB at 5K & avoids MSAA DRAM writes);
        // fall back to .private on Intel/AMD discrete GPUs.
        let msaaStorageMode: MTLStorageMode = device.supportsFamily(.apple4) ? .memoryless : .private

        let msaaDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false
        )
        msaaDesc.textureType = .type2DMultisample
        msaaDesc.sampleCount = sampleCount
        msaaDesc.usage = [.renderTarget]
        msaaDesc.storageMode = msaaStorageMode

        let resolveDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false
        )
        resolveDesc.usage = [.renderTarget, .shaderRead]
        resolveDesc.storageMode = .private

        let depthDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: width, height: height, mipmapped: false
        )
        depthDesc.textureType = .type2DMultisample
        depthDesc.sampleCount = sampleCount
        depthDesc.usage = [.renderTarget]
        depthDesc.storageMode = msaaStorageMode

        let depthResolveDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: width, height: height, mipmapped: false
        )
        depthResolveDesc.usage = [.renderTarget, .shaderRead]
        depthResolveDesc.storageMode = .private

        guard let hdrMSAATex = device.makeTexture(descriptor: msaaDesc),
              let hdrResolveTex = device.makeTexture(descriptor: resolveDesc),
              let hdrDepthTex = device.makeTexture(descriptor: depthDesc),
              let hdrDepthResolveTex = device.makeTexture(descriptor: depthResolveDesc),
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
            hdrMSAATex: hdrMSAATex,
            hdrResolveTex: hdrResolveTex,
            hdrDepthTex: hdrDepthTex,
            hdrDepthResolveTex: hdrDepthResolveTex,
            taaHistoryTextures: [taaHist0, taaHist1],
            bloomMips: bloomMips
        )
        hdrTargets = targets
        taaHistoryValid = false
        return targets
    }

    public func draw(in view: MTKView) {
        guard let engine, !engine.isFrozen else { return }
        if engine.visualStyle == .forestValley && forestValleyBuffers.uploadedCourseVersion != engine.courseVersion {
            uploadNatureCourse(engine.course, version: engine.courseVersion)
        }
        if engine.visualStyle == .alpineHigh && alpineHighBuffers.uploadedCourseVersion != engine.courseVersion {
            uploadAlpineHighCourse(engine.course, version: engine.courseVersion)
        }
        if engine.sectionMarkerStyle == .roadSign {
            ensureSectionSigns(course: engine.course, version: engine.courseVersion, ftp: engine.ftp, intensityBias: engine.intensityBias, ergMode: engine.ergControlMode)
        }
        ensureCustomJerseyTexture(engine: engine)

        let now = Date()
        let dt = min(0.1, max(0, now.timeIntervalSince(lastFrameDate)))
        lastFrameDate = now

        guard let passDesc = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmdBuf = commandQueue.makeCommandBuffer() else { return }

        let targetW = drawable.texture.width
        let targetH = drawable.texture.height
        guard targetW > 1, targetH > 1 else { return }
        passDesc.colorAttachments[0].loadAction = .dontCare

        let snapshot = engine.makeRenderSnapshot(frameDelta: dt)
        guard encodeFrame(
            commandBuffer: cmdBuf,
            finalPassDescriptor: passDesc,
            targetWidth: targetW,
            targetHeight: targetH,
            course: engine.course,
            snapshot: snapshot,
            aspect: Float(targetW) / Float(targetH),
            frameDelta: Float(dt),
            enableTAA: true
        ) else {
            return
        }

        cmdBuf.present(drawable)
        cmdBuf.commit()
    }

    /// Renders an offscreen PNG-ready NSImage using the exact live HDR + Bloom + ACES Metal pipeline.
    /// Note: `enableTAA: true` exercises the renderer's shared ping-pong TAA history (intended for multi-frame tests).
    public func renderSnapshot(course: Course, snapshot: RideRenderSnapshot, width: Int = 1440, height: Int = 860, enableTAA: Bool = false) -> NSImage? {
        guard width > 0, height > 0 else { return nil }
        if snapshot.style == .forestValley && forestValleyBuffers.uploadedCourseVersion != -999 {
            uploadNatureCourse(course, version: -999)
        }
        if snapshot.style == .alpineHigh && alpineHighBuffers.uploadedCourseVersion != -999 {
            uploadAlpineHighCourse(course, version: -999)
        }
        if snapshot.sectionMarkerStyle == .roadSign {
            ensureSectionSigns(course: course, version: -999, ftp: snapshot.ftp, intensityBias: snapshot.intensityBias, ergMode: snapshot.ergControlMode)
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

        guard encodeFrame(
            commandBuffer: cmdBuf,
            finalPassDescriptor: finalPass,
            targetWidth: width,
            targetHeight: height,
            course: course,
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
        guard let targets = ensureHDRTargets(width: targetWidth, height: targetHeight),
              targets.bloomMips.count == 4 else { return false }
        let riderSample = snapshot.ergControlMode == .softERG
            ? course.sampleForRide(atDistance: snapshot.distance)
            : course.sampleForRide(atElapsed: snapshot.elapsed)
        let lookSample = course.sample(atDistance: riderSample.distance + 34.0)
        let dBehind = max(0.0, riderSample.distance - 10.0)
        let dAhead = min(course.totalDistance, riderSample.distance + 10.0)
        let curveBehind = course.sample(atDistance: dBehind)
        let curveAhead = course.sample(atDistance: dAhead)

        // Advance articulated rider pose FIRST so head turn, chase-camera glance pan, and shadow cascades stay 100% in sync!
        let arcSpan = Float(max(1.0, dAhead - dBehind))
        let tBehindH = simd_normalize(SIMD2<Float>(curveBehind.tangent.x, curveBehind.tangent.z))
        let tAheadH = simd_normalize(SIMD2<Float>(curveAhead.tangent.x, curveAhead.tangent.z))
        let rightH = simd_normalize(SIMD2<Float>(riderSample.right.x, riderSample.right.z))
        let signedCurvature = simd_dot(tAheadH - tBehindH, rightH) / arcSpan
        let pose: RiderPoseState
        if let dt = frameDelta {
            pose = riderAnimator.step(
                dt: dt,
                cadenceRPM: snapshot.cadenceRPM,
                speedMS: snapshot.speedMS,
                curvature: signedCurvature,
                powerFraction: snapshot.powerFraction,
                isPaused: snapshot.isPaused,
                visualTime: Float(snapshot.visualTime),
                lookYawTarget: snapshot.lookYaw
            )
        } else {
            let snapCrank = Float(snapshot.visualTime * (snapshot.cadenceRPM / 60.0) * .pi * 2.0)
                .truncatingRemainder(dividingBy: .pi * 2.0)
            pose = RiderAnimator.snapPose(
                cadenceRPM: snapshot.cadenceRPM,
                speedMS: snapshot.speedMS,
                curvature: signedCurvature,
                powerFraction: snapshot.powerFraction,
                crankAngle: snapshot.isPaused ? 1.05 : snapCrank,
                isPaused: snapshot.isPaused,
                visualTime: Float(snapshot.visualTime),
                lookYaw: snapshot.lookYaw
            )
        }

        let cam = Self.computeChaseCamera(
            riderPosition: riderSample.position,
            riderTangent: riderSample.tangent,
            lookPosition: lookSample.position,
            lookYaw: pose.lookYaw
        )
        let camPos = cam.camPos
        let lookTarget = cam.lookTarget
        let forward = cam.forward
        let camYaw = cam.camYaw

        // Dynamic FOV widens slightly on fast descents for exhilarating speed sense;
        // Reversed-Z (near = 1.0, far = 0.0) gives far superior float32 depth precision all the way to 1150m!
        let speedBoost = Float(max(0, min(1, (snapshot.speedMS - 7.5) / 10.0)))
        let fovDeg: Float = 62.0 + speedBoost * 9.0
        let unjitteredProj = Self.perspectiveRightHandedReversedZ(
            fovYRadians: fovDeg * .pi / 180.0, aspect: aspect, nearZ: 0.4, farZ: 1150.0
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
            // Golden late-afternoon 3/4 side-front sun to sculpt tree crowns & warm grass translucency
            sunDir = simd_normalize(SIMD3<Float>(0.62, 0.44, -0.65))
        case .alpineHigh:
            // Crisp high-altitude alpine sun angled across the pass to sculpt snow peaks & stone bridge arches
            sunDir = simd_normalize(SIMD3<Float>(0.54, 0.56, -0.63))
        }

        // Build 3 texel-snapped orthographic directional shadow cascades (Near 2.15cm/tx, Mid 7.8cm/tx, Far 24.4cm/tx)
        let cascadeSpecs = ShadowCascadeBuilder.specs
        let cascadeVPs = cascadeSpecs.map { spec in
            ShadowCascadeBuilder.buildLightVP(
                spec: spec,
                riderPosition: riderSample.position,
                horizForward: cam.gazeHorizFwd,
                sunDir: sunDir,
                shadowMapSize: shadowMapSize
            )
        }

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
                0.0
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
            wildlifeGaitParams: .zero
        )

        // Build articulated cyclist + bicycle geometry using the synchronized frame pose so it casts real shadows AND renders cleanly.
        RiderMeshBuilder.build(pose: pose, into: &riderScratchVerts)
        // Forward rider unclip & lean into wildlifeParams.zw so the road shader adds crisp ground contact occlusion under tires & planted shoe!
        uniforms.wildlifeParams.z = pose.unclipAmount * pose.unclipAmount * (3.0 - 2.0 * pose.unclipAmount)
        uniforms.wildlifeParams.w = pose.totalBikeLean

        var riderBufForFrame: MTLBuffer? = nil
        var riderUniforms = uniforms
        if !riderScratchVerts.isEmpty, let riderBuf = ensureRiderRingBuffers(vertexCount: riderScratchVerts.count) {
            riderScratchVerts.withUnsafeBytes { raw in
                if let src = raw.baseAddress {
                    memcpy(riderBuf.contents(), src, raw.count)
                }
            }
            let fwd = riderSample.tangent
            let worldUp = SIMD3<Float>(0, 1, 0)
            let rightBase = simd_normalize(simd_cross(fwd, worldUp))
            let upBase = simd_normalize(simd_cross(rightBase, fwd))

            // Positive leanAngle tilts top of bike (+up) toward +rightBase (leaning INTO a right curve!)
            let lean = pose.totalBikeLean
            let up = simd_normalize(upBase * cos(lean) + rightBase * sin(lean))
            let right = simd_normalize(simd_cross(fwd, up))

            // Rider local space faces -Z, so local +Z maps to -fwd; tires sit flush on road deck (y = 0)
            riderUniforms.modelMatrix = simd_float4x4(columns: (
                SIMD4<Float>(right, 0),
                SIMD4<Float>(up, 0),
                SIMD4<Float>(-fwd, 0),
                SIMD4<Float>(riderSample.position, 1)
            ))
            // Tag rider/bike pixels in HDR alpha (0.0 vs. 1.0 static world) for exact TAA rider motion reprojection
            riderUniforms.markerParams.z = 1.0
            riderUniforms.markerParams.w = (snapshot.customJerseyEnabled && customJerseyTexture != nil) ? 1.0 : 0.0
            riderBufForFrame = riderBuf
        }

        let riderDist = Float(riderSample.distance)
        let buffers = snapshot.style == .alpineHigh ? alpineHighBuffers : forestValleyBuffers

        // Update visible dynamic corvid flocks & terrain-walking ground wildlife once per frame before shadow & main passes
        var dynamicFlocksForFrame: [WildlifeSpecies: (buffer: MTLBuffer, count: Int, rigBuffer: MTLBuffer?)] = [:]
        if snapshot.wildlifeDensities.anyEnabled {
            let flockSim = snapshot.style == .alpineHigh ? alpineFlockSimulator : forestFlockSimulator
            let flockMinDist = riderDist - 120.0 - Float(abs(camYaw) > 0.0005 ? 50.0 : 0.0)
            let flockMaxDist = riderDist + 680.0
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

            let groundSim = snapshot.style == .alpineHigh ? alpineGroundSimulator : forestGroundSimulator
            let riderWorldPos = riderSample.position
            let riderSpeedF = Float(snapshot.speedMS)
            for species in WildlifeSpecies.allCases where species.isDynamicGroundWalker {
                let spDensity = Float(snapshot.wildlifeDensities[species])
                if spDensity <= 0.005 {
                    if frameDelta != nil {
                        forestGroundSimulator.clear(species: species)
                        alpineGroundSimulator.clear(species: species)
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
        } else if frameDelta != nil {
            forestGroundSimulator.reset()
            alpineGroundSimulator.reset()
        }

        // 0. 3-Cascade Directional Sun Shadow Map Passes (depth-only 2048x2048 x 3 array slices)
        for (cascadeIdx, spec) in cascadeSpecs.enumerated() {
            var cascadeUniforms = uniforms
            cascadeUniforms.lightViewProjection = cascadeVPs[cascadeIdx]

            let shadowPass = MTLRenderPassDescriptor()
            shadowPass.depthAttachment.texture = shadowMapTexture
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

            // World geometry (terrain mountains/ridges, stone bridges, gantry arches, road deck)
            shadowEnc.setRenderPipelineState(shadowWorldPipeline)
            shadowEnc.setVertexBytes(&cascadeUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
            if let natBuf = buffers.worldVertexBuffer, buffers.worldVertexCount > 0 {
                shadowEnc.setVertexBuffer(natBuf, offset: 0, index: 0)
                shadowEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: buffers.worldVertexCount)
            }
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

            // Instanced trees: feathered botanical alpha-cutout in Cascades 0 & 1; fast depth-only HSR in Cascade 2 (24 cm/tx)
            let treeShadowPipeline = spec.useAlphaCutoutTrees ? shadowNaturePipeline : shadowNatureOpaquePipeline
            shadowEnc.setRenderPipelineState(treeShadowPipeline)
            shadowEnc.setVertexBytes(&cascadeUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
            if spec.useAlphaCutoutTrees {
                shadowEnc.setFragmentTexture(worldPBRTextures.foliageAlbedoArray, index: 0)
            }
            drawNatureSlot(
                encoder: shadowEnc, slot: .conifer,
                fallbackMesh: coniferMeshBuffer, fallbackCount: coniferMeshCount,
                instanceBuffer: buffers.coniferInstBuffer, distances: buffers.coniferDistances,
                minDist: minTreeDist, maxDist: maxTreeDist,
                isShadowPass: true,
                restorePipeline: treeShadowPipeline
            )
            drawNatureSlot(
                encoder: shadowEnc, slot: .broadleaf,
                fallbackMesh: broadleafMeshBuffer, fallbackCount: broadleafMeshCount,
                instanceBuffer: buffers.broadleafInstBuffer, distances: buffers.broadleafDistances,
                minDist: minTreeDist, maxDist: maxTreeDist,
                isShadowPass: true,
                restorePipeline: treeShadowPipeline
            )
            drawNatureSlot(
                encoder: shadowEnc, slot: .birch,
                fallbackMesh: birchMeshBuffer, fallbackCount: birchMeshCount,
                instanceBuffer: buffers.birchInstBuffer, distances: buffers.birchDistances,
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

            // Animated wildlife, dinosaurs & soaring flyers cast real directional sun shadows across all cascades!
            if snapshot.wildlifeDensities.anyEnabled {
                shadowEnc.setRenderPipelineState(shadowWildlifePipeline)
                drawWildlifeWindow(
                    encoder: shadowEnc,
                    buffers: buffers,
                    dynamicFlocks: dynamicFlocksForFrame,
                    uniforms: cascadeUniforms,
                    densities: snapshot.wildlifeDensities,
                    minDist: minTreeDist,
                    maxDist: maxTreeDist,
                    isShadowPass: true
                )
            }

            // Compact 3D roadside section signs cast crisp shadows in near & mid cascades
            if spec.includeMediumCasters,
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

        // 1. Offscreen 4x MSAA Linear HDR Scene Pass (RGBA16Float -> resolves to hdrResolveTex; Reversed-Z depth)
        let hdrPass = MTLRenderPassDescriptor()
        hdrPass.colorAttachments[0].texture = targets.hdrMSAATex
        hdrPass.colorAttachments[0].resolveTexture = targets.hdrResolveTex
        hdrPass.colorAttachments[0].loadAction = .clear
        hdrPass.colorAttachments[0].storeAction = .multisampleResolve
        hdrPass.colorAttachments[0].clearColor = MTLClearColor(red: 0.02, green: 0.05, blue: 0.14, alpha: 1.0)
        hdrPass.depthAttachment.texture = targets.hdrDepthTex
        hdrPass.depthAttachment.loadAction = .clear
        hdrPass.depthAttachment.clearDepth = 0.0
        if enableTAA {
            hdrPass.depthAttachment.resolveTexture = targets.hdrDepthResolveTex
            hdrPass.depthAttachment.storeAction = .multisampleResolve
            // In Reversed-Z, .max picks the closest MSAA sample inside each pixel so thin poles preserve foreground depth
            hdrPass.depthAttachment.depthResolveFilter = (device.supportsFamily(.apple3) || device.supportsFamily(.mac2)) ? .max : .sample0
        } else {
            hdrPass.depthAttachment.storeAction = .dontCare
        }

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: hdrPass) else { return false }

        // 1. Sky Pass
        encoder.setRenderPipelineState(skyPipeline)
        encoder.setDepthStencilState(skyDepthState)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // 2. World Course Pass
        encoder.setRenderPipelineState(worldPipeline)
        encoder.setDepthStencilState(worldDepthState)
        encoder.setCullMode(.none)
        encoder.setFragmentTexture(shadowMapTexture, index: 0)
        bindWorldPBRTextures(to: encoder)
        var zeroObsRange = SIMD4<UInt32>(0, 0, 0, 0)
        encoder.setFragmentBuffer(emptyWaterObstacleBuffer, offset: 0, index: 1)
        encoder.setFragmentBytes(&zeroObsRange, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 2)

        encoder.setVertexBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
        if let natBuf = buffers.worldVertexBuffer, buffers.worldVertexCount > 0 {
            encoder.setVertexBuffer(natBuf, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: buffers.worldVertexCount)
        }
        // When glancing sideways, expand behind-rider course draw windows so side-edge trees/shrubs/terrain stay lush!
        let glanceBackExtra: Float = min(1.0, abs(camYaw) / 0.75) * 95.0

        drawIndexedMeshWindow(
            encoder: encoder,
            vertexBuffer: buffers.roadVertexBuffer,
            indexBuffer: buffers.roadIndexBuffer,
            ringDistances: buffers.roadRingDistances,
            indicesPerRingStrip: buffers.roadIndicesPerRingStrip,
            minDist: riderDist - 110 - glanceBackExtra,
            maxDist: riderDist + 1240
        )
        drawIndexedMeshWindow(
            encoder: encoder,
            vertexBuffer: buffers.terrainVertexBuffer,
            indexBuffer: buffers.terrainIndexBuffer,
            ringDistances: buffers.terrainRingDistances,
            indicesPerRingStrip: buffers.terrainIndicesPerRingStrip,
            minDist: riderDist - 110 - glanceBackExtra,
            maxDist: riderDist + 1240
        )
        drawWaterChunksWindow(
            encoder: encoder,
            vertexBuffer: buffers.waterVertexBuffer,
            indexBuffer: buffers.waterIndexBuffer,
            obstacleBuffer: buffers.waterObstacleBuffer,
            chunks: buffers.waterChunks,
            minDist: riderDist - 140 - glanceBackExtra,
            maxDist: riderDist + 1240
        )
        encoder.setFragmentBuffer(emptyWaterObstacleBuffer, offset: 0, index: 1)
        encoder.setFragmentBytes(&zeroObsRange, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 2)

        // 2b. Instanced Detailed Forest & Swaying Meadow Pass (with automatic USDZ / glTF PBR slot overrides!)
        encoder.setRenderPipelineState(naturePipeline)
        encoder.setDepthStencilState(worldDepthState)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.setFragmentTexture(shadowMapTexture, index: 0)
        bindWorldPBRTextures(to: encoder)

        drawNatureSlot(
            encoder: encoder, slot: .conifer,
            fallbackMesh: coniferMeshBuffer, fallbackCount: coniferMeshCount,
            instanceBuffer: buffers.coniferInstBuffer, distances: buffers.coniferDistances,
            minDist: riderDist - 35 - glanceBackExtra, maxDist: riderDist + 700,
            isShadowPass: false,
            restorePipeline: naturePipeline
        )
        drawNatureSlot(
            encoder: encoder, slot: .broadleaf,
            fallbackMesh: broadleafMeshBuffer, fallbackCount: broadleafMeshCount,
            instanceBuffer: buffers.broadleafInstBuffer, distances: buffers.broadleafDistances,
            minDist: riderDist - 35 - glanceBackExtra, maxDist: riderDist + 700,
            isShadowPass: false,
            restorePipeline: naturePipeline
        )
        drawNatureSlot(
            encoder: encoder, slot: .birch,
            fallbackMesh: birchMeshBuffer, fallbackCount: birchMeshCount,
            instanceBuffer: buffers.birchInstBuffer, distances: buffers.birchDistances,
            minDist: riderDist - 35 - glanceBackExtra, maxDist: riderDist + 685,
            isShadowPass: false,
            restorePipeline: naturePipeline
        )
        drawNatureSlot(
            encoder: encoder, slot: .boulder,
            fallbackMesh: boulderMeshBuffer, fallbackCount: boulderMeshCount,
            instanceBuffer: buffers.boulderInstBuffer, distances: buffers.boulderDistances,
            minDist: riderDist - 30 - glanceBackExtra, maxDist: riderDist + 480,
            isShadowPass: false,
            restorePipeline: naturePipeline
        )
        drawNatureSlot(
            encoder: encoder, slot: .shrub,
            fallbackMesh: shrubMeshBuffer, fallbackCount: shrubMeshCount,
            instanceBuffer: buffers.shrubInstBuffer, distances: buffers.shrubDistances,
            minDist: riderDist - 24 - glanceBackExtra * 0.65, maxDist: riderDist + 360,
            isShadowPass: false,
            restorePipeline: naturePipeline
        )
        drawInstancedWindow(
            encoder: encoder,
            meshBuffer: groundCoverMeshBuffer,
            meshVertexCount: groundCoverMeshCount,
            instanceBuffer: buffers.groundCoverInstBuffer,
            distances: buffers.groundCoverDistances,
            minDist: riderDist - 18 - glanceBackExtra * 0.45,
            maxDist: riderDist + 270
        )
        drawNatureSlot(
            encoder: encoder, slot: .fern,
            fallbackMesh: fernMeshBuffer, fallbackCount: fernMeshCount,
            instanceBuffer: buffers.fernInstBuffer, distances: buffers.fernDistances,
            minDist: riderDist - 20 - glanceBackExtra * 0.45, maxDist: riderDist + 245,
            isShadowPass: false,
            restorePipeline: naturePipeline
        )
        drawInstancedWindow(
            encoder: encoder,
            meshBuffer: grassMeshBuffer,
            meshVertexCount: grassMeshCount,
            instanceBuffer: buffers.grassInstBuffer,
            distances: buffers.grassDistances,
            minDist: riderDist - 14 - glanceBackExtra * 0.35,
            maxDist: riderDist + 178
        )
        drawInstancedWindow(
            encoder: encoder,
            meshBuffer: lupineMeshBuffer,
            meshVertexCount: lupineMeshCount,
            instanceBuffer: buffers.lupineInstBuffer,
            distances: buffers.lupineDistances,
            minDist: riderDist - 18 - glanceBackExtra * 0.45,
            maxDist: riderDist + 258
        )
        drawInstancedWindow(
            encoder: encoder,
            meshBuffer: wildflowerMeshBuffer,
            meshVertexCount: wildflowerMeshCount,
            instanceBuffer: buffers.wildflowerInstBuffer,
            distances: buffers.wildflowerDistances,
            minDist: riderDist - 18 - glanceBackExtra * 0.45,
            maxDist: riderDist + 258
        )

        // 2c. Animated Wildlife, Birds, Dinosaurs & Pterodactyls Pass (with automatic USDZ / glTF PBR slot overrides!)
        if snapshot.wildlifeDensities.anyEnabled {
            encoder.setRenderPipelineState(wildlifePipeline)
            encoder.setDepthStencilState(worldDepthState)
            encoder.setCullMode(.none)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
            encoder.setFragmentTexture(shadowMapTexture, index: 0)
            drawWildlifeWindow(
                encoder: encoder,
                buffers: buffers,
                dynamicFlocks: dynamicFlocksForFrame,
                uniforms: uniforms,
                densities: snapshot.wildlifeDensities,
                minDist: riderDist - 90 - glanceBackExtra * 0.5,
                maxDist: riderDist + 680,
                isShadowPass: false
            )
        }

        // Restore worldPipeline for cyclist avatar
        encoder.setRenderPipelineState(worldPipeline)
        encoder.setFragmentTexture(shadowMapTexture, index: 0)
        bindWorldPBRTextures(to: encoder)

        // 2d. Compact 3D Roadside Section Signs (when Road Sign marker style is selected)
        if snapshot.sectionMarkerStyle == .roadSign,
           let signBuf = signVertexBuffer, signVertexCount > 0,
           let signTex = signTextureArray {
            encoder.setRenderPipelineState(sectionSignPipeline)
            encoder.setDepthStencilState(worldDepthState)
            encoder.setFrontFacing(.counterClockwise)
            encoder.setCullMode(.back)
            encoder.setVertexBuffer(signBuf, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
            encoder.setFragmentTexture(shadowMapTexture, index: 0)
            encoder.setFragmentTexture(signTex, index: 1)
            drawSignWindow(
                encoder: encoder,
                minDist: riderDist - 110 - glanceBackExtra,
                maxDist: riderDist + 650
            )
            encoder.setFrontFacing(.clockwise)
            encoder.setCullMode(.none)
            encoder.setRenderPipelineState(worldPipeline)
            encoder.setFragmentTexture(shadowMapTexture, index: 0)
            bindWorldPBRTextures(to: encoder)
        }

        // 3. Articulated Human Cyclist & Bicycle Pass
        if let riderBuf = riderBufForFrame {
            encoder.setVertexBuffer(riderBuf, offset: 0, index: 0)
            encoder.setVertexBytes(&riderUniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&riderUniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: riderScratchVerts.count)
        }

        encoder.endEncoding()

        // 3b. Depth-Reprojected Temporal Anti-Aliasing (TAA) Resolve Pass (stabilizes subpixel poles, foliage, signs, rider & glints)
        var resolvedHDRTex: MTLTexture = targets.hdrResolveTex
        if enableTAA, targets.taaHistoryTextures.count == 2 {
            let currentCourseVer = engine?.courseVersion ?? -999
            let cameraCut = simd_length(camPos - prevCameraPos) > 8.0 || simd_dot(forward, prevCameraForward) < 0.85
            let shouldResetTAA = !taaHistoryValid || prevTAAStyle != snapshot.style || prevTAACourseVersion != currentCourseVer || cameraCut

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
                    eye: prevCameraPos - camPos,
                    target: prevCameraLookTarget - camPos,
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
                var prevRiderRel = prevRiderModelMatrix
                prevRiderRel.columns.3 = SIMD4<Float>(
                    prevRiderModelMatrix.columns.3.x - camPos.x,
                    prevRiderModelMatrix.columns.3.y - camPos.y,
                    prevRiderModelMatrix.columns.3.z - camPos.z,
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
                    _pad: 0.0
                )
                taaEnc.setRenderPipelineState(taaResolvePipeline)
                taaEnc.setFragmentTexture(targets.hdrResolveTex, index: 0)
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
        let indexStride = MemoryLayout<UInt32>.stride
        for chunk in chunks {
            if chunk.minDist > maxDist { break }
            if chunk.maxDist < minDist || chunk.indexCount <= 0 { continue }
            if !boundVertexBuffer {
                encoder.setVertexBuffer(vBuf, offset: 0, index: 0)
                encoder.setFragmentBuffer(obsBuf, offset: 0, index: 1)
                boundVertexBuffer = true
            }
            var obsRange = SIMD4<UInt32>(
                UInt32(max(0, chunk.obstacleStart)),
                obstacleBuffer != nil ? UInt32(max(0, chunk.obstacleCount)) : 0,
                0,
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
            bindWorldPBRTextures(to: encoder)
        }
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
              let targets = ensureHDRTargets(width: width, height: height),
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
            shadowCascadeParams: SIMD4<Float>(32, 132, 445, 0),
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
        hdrPass.depthAttachment.texture = targets.hdrDepthTex
        hdrPass.depthAttachment.loadAction = .clear
        hdrPass.depthAttachment.storeAction = .dontCare
        hdrPass.depthAttachment.clearDepth = 0.0
        guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: hdrPass) else { return nil }
        enc.setRenderPipelineState(pbrStaticPipeline)
        enc.setDepthStencilState(worldDepthState)
        enc.setFrontFacing(.counterClockwise)
        enc.setVertexBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 1)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<RideUniforms>.stride, index: 0)
        enc.setFragmentTexture(shadowMapTexture, index: 0)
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

    private func drawNatureSlot(
        encoder: MTLRenderCommandEncoder,
        slot: AssetSlot,
        fallbackMesh: MTLBuffer?,
        fallbackCount: Int,
        instanceBuffer: MTLBuffer?,
        distances: [Float],
        minDist: Float,
        maxDist: Float,
        isShadowPass: Bool,
        restorePipeline: MTLRenderPipelineState
    ) {
        if let pbrModel = pbrAssets[slot] {
            guard let instBuf = instanceBuffer else { return }
            let range = distanceWindowRange(distances: distances, minDist: minDist, maxDist: maxDist)
            guard range.count > 0 else { return }
            drawPBRGPUModelInstanced(
                encoder: encoder,
                model: pbrModel,
                instanceBuffer: instBuf,
                instanceOffsetBytes: range.start * MemoryLayout<NatureInstance>.stride,
                instanceCount: range.count,
                isShadowPass: isShadowPass,
                scenePipeline: pbrNaturePipeline,
                shadowOpaquePipeline: shadowPBRNatureOpaquePipeline,
                shadowMaskPipeline: shadowPBRNatureMaskPipeline
            )
            encoder.setRenderPipelineState(restorePipeline)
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
        isShadowPass: Bool
    ) {
        let strideBytes = MemoryLayout<WildlifeInstance>.stride
        var spUniforms = uniforms
        let restorePipeline = isShadowPass ? shadowWildlifePipeline : wildlifePipeline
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
            // 3 = dynamic CPU terrain-walking fallback, 4 = 25-bone biomechanical skeletal rig, 0 = default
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
                    scenePipeline: pbrWildlifePipeline,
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
