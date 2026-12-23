import Metal
import simd

/// Sky Islands cloud data baked once on the GPU when the renderer starts. Each cloud layer (deck with towers, drifting puffs) has a
/// macro-shape volume and a sunlight volume in its own wind frame, periodic over the 6400 m world, so nothing is rebuilt per frame.
struct SkyCloudVolumes {
    /// Direction to the sun in Sky Islands. The sunlight volumes are baked for it, so it must stay fixed.
    static let sunDirection = simd_normalize(SIMD3<Float>(0.58, 0.62, -0.53))

    static let noiseSize = 192
    static let lightSize = MTLSize(width: 512, height: 64, depth: 512)

    /// One layer's macro grid: 6400 m square, `minY ..< minY + spanY` tall, drifting at `windSpeedMS`.
    struct MacroGrid {
        let size: MTLSize
        let minY: Float
        let spanY: Float
        let windSpeedMS: Float
        var voxel: SIMD3<Float> {
            SIMD3<Float>(6400 / Float(size.width), spanY / Float(size.height), 6400 / Float(size.depth))
        }
    }
    static let deckGrid = MacroGrid(size: MTLSize(width: 256, height: 64, depth: 256), minY: -200, spanY: 664, windSpeedMS: SkyIslandsField.cloudDeckWindSpeedMS)
    static let puffGrid = MacroGrid(size: MTLSize(width: 512, height: 32, depth: 512), minY: 36, spanY: 280, windSpeedMS: SkyIslandsField.cloudPuffWindSpeedMS)
    static let macroGrids = [deckGrid, puffGrid]

    /// Tileable cumulus lobes and wisps (mipmapped).
    let noise: MTLTexture
    let deckMacro: MTLTexture
    let puffMacro: MTLTexture
    let deckLight: MTLTexture
    let puffLight: MTLTexture

    /// Encodes and commits the bake. Later command buffers on the same queue see the finished volumes.
    init?(device: MTLDevice, library: MTLLibrary, queue: MTLCommandQueue) {
        func pipeline(_ name: String) -> MTLComputePipelineState? {
            library.makeFunction(name: name).flatMap { try? device.makeComputePipelineState(function: $0) }
        }
        func volume(_ format: MTLPixelFormat, _ size: MTLSize, mipmapped: Bool = false) -> MTLTexture? {
            let desc = MTLTextureDescriptor()
            desc.textureType = .type3D
            desc.pixelFormat = format
            desc.width = size.width
            desc.height = size.height
            desc.depth = size.depth
            if mipmapped {
                desc.mipmapLevelCount = Int(log2(Double(max(size.width, size.height, size.depth)))) + 1
            }
            desc.usage = [.shaderRead, .shaderWrite]
            desc.storageMode = .private
            return device.makeTexture(descriptor: desc)
        }
        let noiseDim = MTLSize(width: Self.noiseSize, height: Self.noiseSize, depth: Self.noiseSize)
        guard let noisePipe = pipeline("generateSkyCloudNoise3D"),
              let macroPipe = pipeline("bakeSkyCloudMacroVolume"),
              let clearancePipe = pipeline("bakeSkyCloudClearanceAxis"),
              let packPipe = pipeline("packSkyCloudMacroVolume"),
              let sunPipe = pipeline("bakeSkyCloudSunlight"),
              let noise = volume(.rgba8Unorm, noiseDim, mipmapped: true),
              let deckMacro = volume(.rgba8Unorm, Self.deckGrid.size),
              let puffMacro = volume(.rgba8Unorm, Self.puffGrid.size),
              let deckLight = volume(.r8Unorm, Self.lightSize),
              let puffLight = volume(.r8Unorm, Self.lightSize),
              let cmd = queue.makeCommandBuffer() else { return nil }

        let group = MTLSize(width: 8, height: 4, depth: 8)
        func compute(_ body: (MTLComputeCommandEncoder) -> Void) -> Bool {
            guard let enc = cmd.makeComputeCommandEncoder() else { return false }
            body(enc)
            enc.endEncoding()
            return true
        }

        guard compute({ enc in
            enc.setComputePipelineState(noisePipe)
            enc.setTexture(noise, index: 0)
            enc.dispatchThreads(noiseDim, threadsPerThreadgroup: MTLSize(width: 4, height: 4, depth: 4))
        }), let blit = cmd.makeBlitCommandEncoder() else { return nil }
        blit.generateMipmaps(for: noise)
        blit.endEncoding()

        let layers = [(grid: Self.deckGrid, macro: deckMacro, light: deckLight), (grid: Self.puffGrid, macro: puffMacro, light: puffLight)]
        for (index, layer) in layers.enumerated() {
            let size = layer.grid.size
            guard let raw = volume(.rgba8Unorm, size),
                  let distA = volume(.r16Float, size),
                  let distB = volume(.r16Float, size) else { return nil }
            var layerIndex = UInt32(index)
            var voxel = SIMD4<Float>(layer.grid.voxel, 0)
            var sun = SIMD4<Float>(Self.sunDirection, 0)
            guard compute({ enc in
                enc.setComputePipelineState(macroPipe)
                enc.setTexture(raw, index: 0)
                enc.setBytes(&layerIndex, length: MemoryLayout<UInt32>.stride, index: 0)
                enc.dispatchThreads(size, threadsPerThreadgroup: group)

                enc.setComputePipelineState(clearancePipe)
                enc.setTexture(raw, index: 0)
                enc.setBytes(&voxel, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                for axis in 0..<3 {
                    var axisAndReach = SIMD4<Int32>(Int32(axis), Int32((400 / voxel[axis]).rounded(.up)), axis == 0 ? 1 : 0, 0)
                    enc.setTexture(axis == 1 ? distA : distB, index: 1)
                    enc.setTexture(axis == 1 ? distB : distA, index: 2)
                    enc.setBytes(&axisAndReach, length: MemoryLayout<SIMD4<Int32>>.stride, index: 0)
                    enc.dispatchThreads(size, threadsPerThreadgroup: group)
                }

                enc.setComputePipelineState(packPipe)
                enc.setTexture(distA, index: 1)
                enc.setTexture(layer.macro, index: 2)
                enc.dispatchThreads(size, threadsPerThreadgroup: group)

                enc.setComputePipelineState(sunPipe)
                enc.setTexture(layer.macro, index: 0)
                enc.setTexture(noise, index: 1)
                enc.setTexture(layer.light, index: 2)
                enc.setBytes(&layerIndex, length: MemoryLayout<UInt32>.stride, index: 0)
                enc.setBytes(&sun, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                enc.dispatchThreads(Self.lightSize, threadsPerThreadgroup: group)
            }) else { return nil }
        }
        cmd.commit()

        self.noise = noise
        self.deckMacro = deckMacro
        self.puffMacro = puffMacro
        self.deckLight = deckLight
        self.puffLight = puffLight
    }
}
