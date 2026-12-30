import Foundation
import Metal
import simd
import RideWorld
import RideKelpWorld

/// Owns Kelp World marine fauna Metal pipelines, static canonical species meshes, workout-ID-cached
/// `KelpFaunaPopulation`, and triple-buffered dynamic `KelpFaunaInstance` ring buffers.
@MainActor
final class KelpWorldFaunaPass {
    private let device: MTLDevice
    private let fauna4x: MTLRenderPipelineState
    private let fauna2x: MTLRenderPipelineState
    private let faunaShadowPipeline: MTLRenderPipelineState

    private let meshVertexBuffer: MTLBuffer
    private let speciesRanges: [KelpFaunaSpecies: (vertexStart: Int, vertexCount: Int)]

    private(set) var population: KelpFaunaPopulation?
    private var populationWorkoutID: UUID?

    private var scratchInstances: [KelpFaunaInstance] = []
    private var ringBuffers: [MTLBuffer] = []
    private var ringCapacity: Int = 0
    private var ringIndex: Int = 0

    struct FrameData {
        let instanceBuffer: MTLBuffer?
        let slices: [KelpFaunaDrawSlice]
    }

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
        guard let vFn = library.makeFunction(name: "kelpFaunaVertex"),
              let fFn = library.makeFunction(name: "kelpFaunaFragment"),
              let sFn = library.makeFunction(name: "kelpFaunaShadowVertex") else {
            return nil
        }

        func makeMain(samples: Int) throws -> MTLRenderPipelineState {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vFn
            desc.fragmentFunction = fFn
            desc.vertexDescriptor = vertexDescriptor
            desc.colorAttachments[0].pixelFormat = hdrPixelFormat
            desc.colorAttachments[1].pixelFormat = waterMaskFormat
            desc.depthAttachmentPixelFormat = depthFormat
            desc.rasterSampleCount = samples
            return try device.makeRenderPipelineState(descriptor: desc)
        }

        do {
            let p4 = try makeMain(samples: sampleCount4x)
            self.fauna4x = p4
            self.fauna2x = device.supportsTextureSampleCount(2) ? try makeMain(samples: 2) : p4

            let shDesc = MTLRenderPipelineDescriptor()
            shDesc.vertexFunction = sFn
            shDesc.fragmentFunction = nil
            shDesc.vertexDescriptor = vertexDescriptor
            shDesc.depthAttachmentPixelFormat = depthFormat
            shDesc.rasterSampleCount = 1
            self.faunaShadowPipeline = try device.makeRenderPipelineState(descriptor: shDesc)
        } catch {
            return nil
        }

        let meshLib = KelpFaunaMeshLibrary.build()
        guard !meshLib.vertices.isEmpty,
              let vBuf = device.makeBuffer(
                  bytes: meshLib.vertices,
                  length: meshLib.vertices.count * MemoryLayout<RideVertex>.stride,
                  options: .storageModeShared
              ) else {
            return nil
        }
        self.meshVertexBuffer = vBuf
        self.speciesRanges = meshLib.speciesRanges
    }

    func ensurePopulation(workoutID: UUID, field: KelpOceanField) {
        if populationWorkoutID == workoutID, population != nil {
            return
        }
        population = KelpFaunaSimulator.generatePopulation(for: field)
        populationWorkoutID = workoutID
    }

    func prepareFrame(
        field: KelpOceanField,
        densities: KelpFaunaDensitySettings,
        visualTime: Float,
        camPos: SIMD3<Float>,
        mantaPos: SIMD3<Float>
    ) -> FrameData {
        guard let pop = population, densities.anyEnabled else {
            return FrameData(instanceBuffer: nil, slices: [])
        }
        let slices = KelpFaunaSimulator.evaluate(
            field: field,
            population: pop,
            densities: densities,
            visualTime: visualTime,
            camPos: camPos,
            mantaPos: mantaPos,
            into: &scratchInstances
        )
        guard !scratchInstances.isEmpty, !slices.isEmpty else {
            return FrameData(instanceBuffer: nil, slices: [])
        }
        let buf = ensureRingBuffer(count: scratchInstances.count)
        if let buf {
            scratchInstances.withUnsafeBytes { raw in
                if let src = raw.baseAddress {
                    memcpy(buf.contents(), src, raw.count)
                }
            }
        }
        return FrameData(instanceBuffer: buf, slices: slices)
    }

    func encodeShadowCascade(
        encoder: MTLRenderCommandEncoder,
        cascadeIndex: Int,
        cascadeUniforms: RideUniforms,
        frameData: FrameData
    ) {
        guard let instBuf = frameData.instanceBuffer, !frameData.slices.isEmpty else { return }
        encoder.setRenderPipelineState(faunaShadowPipeline)
        encoder.setVertexBuffer(meshVertexBuffer, offset: 0, index: 0)
        var u = cascadeUniforms
        u.modelMatrix = matrix_identity_float4x4
        encoder.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)

        for slice in frameData.slices {
            // Cascade 2: ONLY whales cast far shadows; Cascade 1: exclude small schooling fish (crisp shadows up to 36 m in Cascade 0!)
            if cascadeIndex >= 2 && slice.species != .whale { continue }
            if cascadeIndex >= 1 && slice.species == .fishSchool { continue }
            guard let range = speciesRanges[slice.species], range.vertexCount > 0 else { continue }
            let offset = slice.instanceStart * MemoryLayout<KelpFaunaInstance>.stride
            encoder.setVertexBuffer(instBuf, offset: offset, index: 2)
            encoder.drawPrimitives(
                type: .triangle,
                vertexStart: range.vertexStart,
                vertexCount: range.vertexCount,
                instanceCount: slice.instanceCount
            )
        }
    }

    func encodeMainScenePass(
        encoder: MTLRenderCommandEncoder,
        sampleCount: Int,
        uniforms: RideUniforms,
        kelpUniforms: KelpUniforms,
        shadowTex: MTLTexture,
        frameData: FrameData
    ) {
        guard let instBuf = frameData.instanceBuffer, !frameData.slices.isEmpty else { return }
        let pipe = (sampleCount == 2) ? fauna2x : fauna4x
        encoder.setRenderPipelineState(pipe)
        encoder.setVertexBuffer(meshVertexBuffer, offset: 0, index: 0)
        var u = uniforms
        u.modelMatrix = matrix_identity_float4x4
        var ku = kelpUniforms
        encoder.setVertexBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 1)
        encoder.setFragmentTexture(shadowTex, index: 0)
        encoder.setFragmentBytes(&u, length: MemoryLayout<RideUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&ku, length: MemoryLayout<KelpUniforms>.stride, index: 1)

        for slice in frameData.slices {
            guard let range = speciesRanges[slice.species], range.vertexCount > 0 else { continue }
            let offset = slice.instanceStart * MemoryLayout<KelpFaunaInstance>.stride
            encoder.setVertexBuffer(instBuf, offset: offset, index: 2)
            encoder.drawPrimitives(
                type: .triangle,
                vertexStart: range.vertexStart,
                vertexCount: range.vertexCount,
                instanceCount: slice.instanceCount
            )
        }
    }

    private func ensureRingBuffer(count: Int) -> MTLBuffer? {
        guard count > 0 else { return nil }
        if count > ringCapacity || ringBuffers.count < 3 {
            let nextCap = max(count + 128, max(2048, ringCapacity * 2))
            let byteLen = nextCap * MemoryLayout<KelpFaunaInstance>.stride
            var created: [MTLBuffer] = []
            created.reserveCapacity(3)
            for _ in 0..<3 {
                guard let b = device.makeBuffer(length: byteLen, options: .storageModeShared) else { return nil }
                created.append(b)
            }
            ringBuffers = created
            ringCapacity = nextCap
            ringIndex = 0
        }
        let b = ringBuffers[ringIndex]
        ringIndex = (ringIndex + 1) % ringBuffers.count
        return b
    }
}
