import Foundation
import CoreGraphics
import ImageIO
import Metal
import MetalKit
import ModelIO
import simd

public enum PBRAssetLoadError: Error, LocalizedError {
    case unsupportedFormat(String)
    case emptyModel(String)
    case gpuUploadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext): return "Unsupported 3D asset format '.\(ext)'"
        case .emptyModel(let path): return "No renderable triangle geometry found in \(path)"
        case .gpuUploadFailed(let msg): return "Failed to upload PBR asset to Metal GPU: \(msg)"
        }
    }
}

// MARK: - GPU-Resident PBR Asset & Fallback Textures

public final class PBRAssetDefaultTextures {
    public let whiteSRGB: MTLTexture
    public let flatNormal: MTLTexture
    public let whiteLinear: MTLTexture
    public let blackSRGB: MTLTexture

    public init?(device: MTLDevice) {
        guard let wSRGB = Self.make1x1(device: device, format: .rgba8Unorm_srgb, rgba: (255, 255, 255, 255)),
              let flatN = Self.make1x1(device: device, format: .rgba8Unorm, rgba: (128, 128, 255, 255)),
              let wLin = Self.make1x1(device: device, format: .rgba8Unorm, rgba: (255, 255, 255, 255)),
              let bSRGB = Self.make1x1(device: device, format: .rgba8Unorm_srgb, rgba: (0, 0, 0, 255)) else {
            return nil
        }
        self.whiteSRGB = wSRGB
        self.flatNormal = flatN
        self.whiteLinear = wLin
        self.blackSRGB = bSRGB
    }

    private static func make1x1(
        device: MTLDevice,
        format: MTLPixelFormat,
        rgba: (UInt8, UInt8, UInt8, UInt8)
    ) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: 1, height: 1, mipmapped: false)
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        var bytes: [UInt8] = [rgba.0, rgba.1, rgba.2, rgba.3]
        tex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &bytes, bytesPerRow: 4)
        return tex
    }
}

public struct PBRAssetGPUSubmesh {
    public let vertexBuffer: MTLBuffer
    public let indexBuffer: MTLBuffer
    public let indexCount: Int
    public let materialUniforms: PBRMaterialUniforms
    public let baseColorTex: MTLTexture
    public let normalTex: MTLTexture
    public let metallicRoughnessTex: MTLTexture
    public let occlusionTex: MTLTexture
    public let emissiveTex: MTLTexture
    public let isAlphaMasked: Bool
    public let isDoubleSided: Bool
}

public final class PBRAssetGPUModel {
    public let name: String
    public let submeshes: [PBRAssetGPUSubmesh]
    public let boundsMin: SIMD3<Float>
    public let boundsMax: SIMD3<Float>

    public init(name: String, submeshes: [PBRAssetGPUSubmesh], boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>) {
        self.name = name
        self.submeshes = submeshes
        self.boundsMin = boundsMin
        self.boundsMax = boundsMax
    }
}

// MARK: - Unified USDZ / USDA / USDC / OBJ (ModelIO) + glTF / GLB Loader & GPU Uploader

public enum PBRAssetLoader {

    /// Loads any supported 3D asset (`.usdz`, `.usda`, `.usdc`, `.usd`, `.obj`, `.glb`, `.gltf`) into CPU `PBRModelData`.
    public static func loadModel(from url: URL) throws -> PBRModelData {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "glb", "gltf":
            return try GLTF2Parser.parse(url: url)
        case "usdz", "usda", "usdc", "usd", "obj":
            return try loadModelIOAsset(from: url)
        default:
            throw PBRAssetLoadError.unsupportedFormat(ext)
        }
    }

    /// Uploads a CPU `PBRModelData` (including mipmapped sRGB/linear PBR textures) to Metal GPU buffers & textures.
    public static func uploadToGPU(
        model: PBRModelData,
        device: MTLDevice,
        defaults: PBRAssetDefaultTextures,
        hueVariation: Float = 0.0
    ) throws -> PBRAssetGPUModel {
        let loader = MTKTextureLoader(device: device)
        var gpuSubmeshes: [PBRAssetGPUSubmesh] = []
        gpuSubmeshes.reserveCapacity(model.submeshes.count)

        for sub in model.submeshes {
            guard !sub.vertices.isEmpty, !sub.indices.isEmpty else { continue }
            guard let vBuf = device.makeBuffer(
                bytes: sub.vertices,
                length: sub.vertices.count * MemoryLayout<PBRAssetVertex>.stride,
                options: .storageModeShared
            ),
            let iBuf = device.makeBuffer(
                bytes: sub.indices,
                length: sub.indices.count * MemoryLayout<UInt32>.stride,
                options: .storageModeShared
            ) else {
                throw PBRAssetLoadError.gpuUploadFailed("Could not allocate vertex/index buffer for \(model.name)")
            }

            let mat = sub.material
            let baseTex = uploadTexture(mat.baseColorTexture, loader: loader, isSRGB: true, fallback: defaults.whiteSRGB)
            let normTex = uploadTexture(mat.normalTexture, loader: loader, isSRGB: false, fallback: defaults.flatNormal)
            let mrTex = uploadTexture(mat.metallicRoughnessTexture, loader: loader, isSRGB: false, fallback: defaults.whiteLinear)
            let aoTex = uploadTexture(mat.occlusionTexture, loader: loader, isSRGB: false, fallback: defaults.whiteLinear)
            // If an emissive texture was specified, fall back to black on decode failure (avoiding a full-white glow!);
            // if only an emissive factor was specified with no texture, bind white so the factor passes through.
            let emFallback = (mat.emissiveTexture == nil && simd_length_squared(mat.emissiveFactor) > 1e-6)
                ? defaults.whiteSRGB
                : defaults.blackSRGB
            let emTex = uploadTexture(mat.emissiveTexture, loader: loader, isSRGB: true, fallback: emFallback)

            var uniforms = mat.makeUniforms(hueVariation: hueVariation)
            // Reflect actual GPU texture presence (if decode failed and fell back, disable normal-map perturbation)
            if normTex === defaults.flatNormal {
                uniforms.flags.x = 0.0
            }
            if mrTex === defaults.whiteLinear {
                uniforms.flags.y = 0.0
            }

            gpuSubmeshes.append(PBRAssetGPUSubmesh(
                vertexBuffer: vBuf,
                indexBuffer: iBuf,
                indexCount: sub.indices.count,
                materialUniforms: uniforms,
                baseColorTex: baseTex,
                normalTex: normTex,
                metallicRoughnessTex: mrTex,
                occlusionTex: aoTex,
                emissiveTex: emTex,
                isAlphaMasked: mat.alphaMode == .mask,
                isDoubleSided: mat.doubleSided
            ))
        }

        guard !gpuSubmeshes.isEmpty else {
            throw PBRAssetLoadError.emptyModel(model.name)
        }
        return PBRAssetGPUModel(
            name: model.name,
            submeshes: gpuSubmeshes,
            boundsMin: model.boundsMin,
            boundsMax: model.boundsMax
        )
    }

    // MARK: - ModelIO Loader (.usdz, .usda, .usdc, .usd, .obj)

    private static func loadModelIOAsset(from url: URL) throws -> PBRModelData {
        let asset = MDLAsset(url: url)
        asset.loadTextures()

        // Convert Z-up USD assets to Ride's Y-up coordinate space automatically (-90 deg around X)
        let rootTransform: simd_float4x4
        if abs(asset.upAxis.z) > 0.5 && abs(asset.upAxis.y) < 0.5 {
            let s: Float = asset.upAxis.z > 0 ? -1.0 : 1.0
            rootTransform = simd_float4x4(columns: (
                SIMD4<Float>(1, 0, 0, 0),
                SIMD4<Float>(0, 0, s, 0),
                SIMD4<Float>(0, -s, 0, 0),
                SIMD4<Float>(0, 0, 0, 1)
            ))
        } else {
            rootTransform = matrix_identity_float4x4
        }

        var submeshes: [PBRSubmeshData] = []
        let count = asset.count
        for i in 0..<count {
            let obj = asset.object(at: i)
            collectModelIOObject(obj, parentTransform: rootTransform, into: &submeshes)
        }

        guard !submeshes.isEmpty else {
            throw PBRAssetLoadError.emptyModel(url.path)
        }
        return PBRModelData(name: url.deletingPathExtension().lastPathComponent, submeshes: submeshes)
    }

    private static func collectModelIOObject(
        _ object: MDLObject,
        parentTransform: simd_float4x4,
        into out: inout [PBRSubmeshData]
    ) {
        let localMatrix = object.transform?.matrix ?? matrix_identity_float4x4
        let worldMatrix = parentTransform * localMatrix

        if let mesh = object as? MDLMesh {
            extractModelIOMesh(mesh, worldTransform: worldMatrix, into: &out)
        }

        for child in object.children.objects {
            collectModelIOObject(child, parentTransform: worldMatrix, into: &out)
        }
    }

    private static func extractModelIOMesh(
        _ mesh: MDLMesh,
        worldTransform: simd_float4x4,
        into out: inout [PBRSubmeshData]
    ) {
        let vCount = mesh.vertexCount
        guard vCount > 0,
              let posData = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3) else {
            return
        }

        let normData = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeNormal, as: .float3)
        let uvData = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeTextureCoordinate, as: .float2)
        let tanData = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeTangent, as: .float4)
        let colData = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeColor, as: .float4)

        let m3 = simd_float3x3(
            SIMD3<Float>(worldTransform.columns.0.x, worldTransform.columns.0.y, worldTransform.columns.0.z),
            SIMD3<Float>(worldTransform.columns.1.x, worldTransform.columns.1.y, worldTransform.columns.1.z),
            SIMD3<Float>(worldTransform.columns.2.x, worldTransform.columns.2.y, worldTransform.columns.2.z)
        )
        let det = simd_determinant(m3)
        let flipWinding = det < 0
        let normalMat: simd_float3x3 = abs(det) > 1e-8 ? simd_transpose(simd_inverse(m3)) : matrix_identity_float4x3Identity()

        var baseVerts = [PBRAssetVertex]()
        baseVerts.reserveCapacity(vCount)
        for i in 0..<vCount {
            let pRaw = readFloat3(posData, index: i)
            let wp = worldTransform * SIMD4<Float>(pRaw, 1.0)
            let nRaw = normData != nil ? (normalMat * readFloat3(normData!, index: i)) : SIMD3<Float>(0, 1, 0)
            let n = simd_length_squared(nRaw) > 1e-8 ? simd_normalize(nRaw) : SIMD3<Float>(0, 1, 0)

            var uv = uvData != nil ? readFloat2(uvData!, index: i) : .zero
            // Convert ModelIO bottom-left V convention to Metal top-left V convention (matching glTF 2.0 & MTKTextureLoader .topLeft)
            uv.y = 1.0 - uv.y

            var t = SIMD4<Float>(1, 0, 0, 1)
            if let tanData {
                let rawT = readFloat4(tanData, index: i)
                let tr = m3 * SIMD3<Float>(rawT.x, rawT.y, rawT.z)
                let tUnit = simd_length_squared(tr) > 1e-8 ? simd_normalize(tr) : SIMD3<Float>(1, 0, 0)
                // Textures are uploaded top-left (unflipped), so +Y in tangent-space normal maps still points toward
                // the top of the image; preserve ModelIO tangent handedness and only flip if world transform mirrors.
                let sign: Float = (rawT.w >= 0 ? 1.0 : -1.0) * (flipWinding ? -1.0 : 1.0)
                t = SIMD4<Float>(tUnit, sign)
            }

            let col = colData != nil ? readFloat4(colData!, index: i) : SIMD4<Float>(1, 1, 1, 1)
            baseVerts.append(PBRAssetVertex(
                position: SIMD3<Float>(wp.x, wp.y, wp.z),
                normal: n,
                tangent: t,
                color: col,
                uv: uv
            ))
        }

        guard let mdlSubmeshes = mesh.submeshes as? [MDLSubmesh], !mdlSubmeshes.isEmpty else { return }
        for mdlSub in mdlSubmeshes {
            var rawIndices = extractModelIOIndices(from: mdlSub, vertexCount: vCount)
            guard rawIndices.count >= 3 else { continue }
            if flipWinding {
                for t in stride(from: 0, to: rawIndices.count, by: 3) {
                    rawIndices.swapAt(t + 1, t + 2)
                }
            }

            // Compact submesh vertices so multi-material meshes only retain vertices referenced by this submesh
            var remap = [UInt32: UInt32]()
            remap.reserveCapacity(min(rawIndices.count, vCount))
            var verts = [PBRAssetVertex]()
            var indices = [UInt32]()
            indices.reserveCapacity(rawIndices.count)
            for oldIdx in rawIndices {
                if let mapped = remap[oldIdx] {
                    indices.append(mapped)
                } else {
                    let newIdx = UInt32(verts.count)
                    remap[oldIdx] = newIdx
                    verts.append(baseVerts[Int(oldIdx)])
                    indices.append(newIdx)
                }
            }

            if normData == nil {
                PBRTangentGenerator.generateNormals(vertices: &verts, indices: indices)
            }
            if tanData == nil {
                PBRTangentGenerator.generateTangents(vertices: &verts, indices: indices)
            }
            let mat = extractModelIOMaterial(mdlSub.material)
            out.append(PBRSubmeshData(vertices: verts, indices: indices, material: mat))
        }
    }

    private static func matrix_identity_float4x3Identity() -> simd_float3x3 {
        matrix_identity_float3x3
    }

    private static func extractModelIOIndices(from submesh: MDLSubmesh, vertexCount: Int) -> [UInt32] {
        let count = submesh.indexCount
        guard count >= 3 else { return [] }
        let map = submesh.indexBuffer.map()
        let rawPtr = map.bytes

        var rawIndices = [UInt32]()
        rawIndices.reserveCapacity(count)
        switch submesh.indexType {
        case .uInt8:
            let p = rawPtr.bindMemory(to: UInt8.self, capacity: count)
            for i in 0..<count { rawIndices.append(UInt32(p[i])) }
        case .uInt16:
            let p = rawPtr.bindMemory(to: UInt16.self, capacity: count)
            for i in 0..<count { rawIndices.append(UInt32(p[i])) }
        case .uInt32:
            let p = rawPtr.bindMemory(to: UInt32.self, capacity: count)
            for i in 0..<count { rawIndices.append(p[i]) }
        default:
            return []
        }

        // Convert topology to pure triangle list
        var tris: [UInt32] = []
        switch submesh.geometryType {
        case .triangles:
            let triIndices = (rawIndices.count / 3) * 3
            tris = Array(rawIndices.prefix(triIndices))
        case .quads:
            tris.reserveCapacity((rawIndices.count / 4) * 6)
            for q in stride(from: 0, to: (rawIndices.count / 4) * 4, by: 4) {
                let i0 = rawIndices[q], i1 = rawIndices[q + 1], i2 = rawIndices[q + 2], i3 = rawIndices[q + 3]
                tris.append(contentsOf: [i0, i1, i2, i0, i2, i3])
            }
        case .triangleStrips:
            guard rawIndices.count >= 3 else { return [] }
            tris.reserveCapacity((rawIndices.count - 2) * 3)
            for i in 0..<(rawIndices.count - 2) {
                if i % 2 == 0 {
                    tris.append(contentsOf: [rawIndices[i], rawIndices[i + 1], rawIndices[i + 2]])
                } else {
                    tris.append(contentsOf: [rawIndices[i + 1], rawIndices[i], rawIndices[i + 2]])
                }
            }
        default:
            return []
        }

        // Validate every index is within bounds
        for idx in tris {
            guard Int(idx) < vertexCount else { return [] }
        }
        return tris
    }

    private static func extractModelIOMaterial(_ mdlMat: MDLMaterial?) -> PBRMaterialData {
        guard let mdlMat else { return PBRMaterialData() }
        var mat = PBRMaterialData(name: mdlMat.name)

        // Base color
        var baseColorCG: CGImage?
        if let prop = mdlMat.property(with: .baseColor) {
            if let img = extractMDLImage(prop) {
                baseColorCG = img
                mat.baseColorTexture = .cgImage(img)
                mat.baseColorFactor = SIMD4<Float>(1, 1, 1, 1)
            } else if let c = extractMDLColor(prop) {
                mat.baseColorFactor = c
            }
        }

        // Metallic & Roughness (USDZ stores them separately -> pack into unified linear G=roughness, B=metallic texture!)
        var metallicImg: CGImage?
        var roughnessImg: CGImage?
        if let prop = mdlMat.property(with: .metallic) {
            if let img = extractMDLImage(prop) {
                metallicImg = img
                mat.metallicFactor = 1.0
            } else if prop.type == .float {
                mat.metallicFactor = prop.floatValue
            }
        }
        if let prop = mdlMat.property(with: .roughness) {
            if let img = extractMDLImage(prop) {
                roughnessImg = img
                mat.roughnessFactor = 1.0
            } else if prop.type == .float {
                mat.roughnessFactor = prop.floatValue
            }
        }
        if metallicImg != nil || roughnessImg != nil {
            if let packed = packMetallicRoughness(
                metallicImage: metallicImg,
                roughnessImage: roughnessImg,
                defaultMetallic: mat.metallicFactor,
                defaultRoughness: mat.roughnessFactor
            ) {
                mat.metallicRoughnessTexture = .cgImage(packed)
                mat.metallicFactor = 1.0
                mat.roughnessFactor = 1.0
            }
        }

        // Tangent-space normal map
        if let prop = mdlMat.property(with: .tangentSpaceNormal) ?? mdlMat.property(with: .objectSpaceNormal),
           let img = extractMDLImage(prop) {
            mat.normalTexture = .cgImage(img)
        }

        // Ambient occlusion
        if let prop = mdlMat.property(with: .ambientOcclusion),
           let img = extractMDLImage(prop) {
            mat.occlusionTexture = .cgImage(img)
        }

        // Emission
        if let prop = mdlMat.property(with: .emission) {
            if let img = extractMDLImage(prop) {
                mat.emissiveTexture = .cgImage(img)
                mat.emissiveFactor = SIMD3<Float>(1, 1, 1)
            } else if let c = extractMDLColor(prop) {
                mat.emissiveFactor = SIMD3<Float>(c.x, c.y, c.z)
            }
        }

        // Opacity / alpha-masked foliage cards: composite separate opacity texture into baseColor alpha channel!
        if let prop = mdlMat.property(with: .opacity) {
            if let opacityImg = extractMDLImage(prop) {
                if let composited = packBaseColorWithOpacity(
                    baseColorImage: baseColorCG,
                    baseColorFactor: mat.baseColorFactor,
                    opacityImage: opacityImg
                ) {
                    mat.baseColorTexture = .cgImage(composited)
                    mat.baseColorFactor = SIMD4<Float>(1, 1, 1, 1)
                    mat.alphaMode = .mask
                    mat.alphaCutoff = 0.45
                    mat.doubleSided = true
                }
            } else if prop.type == .float && prop.floatValue < 0.99 {
                mat.baseColorFactor.w = max(0, min(1, prop.floatValue))
                mat.alphaMode = .mask
                mat.alphaCutoff = 0.45
                mat.doubleSided = true
            }
        }

        return mat
    }

    private static func extractMDLImage(_ property: MDLMaterialProperty) -> CGImage? {
        if let tex = property.textureSamplerValue?.texture {
            // IMPORTANT: -[MDLTexture imageFromTexture] returns an autoreleased (+0) Unmanaged<CGImage>;
            // must use takeUnretainedValue() to avoid over-releasing and crashing!
            return tex.imageFromTexture()?.takeUnretainedValue()
        }
        if let url = property.urlValue,
           let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
            return CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
        return nil
    }

    private static func extractMDLColor(_ property: MDLMaterialProperty) -> SIMD4<Float>? {
        switch property.type {
        case .color:
            guard let cg = property.color else { return nil }
            let linearCS = CGColorSpace(name: CGColorSpace.linearSRGB)
            let converted = linearCS.flatMap { cg.converted(to: $0, intent: .defaultIntent, options: nil) } ?? cg
            guard let comps = converted.components, comps.count >= 3 else { return nil }
            let a = comps.count >= 4 ? Float(comps[3]) : 1.0
            return SIMD4<Float>(Float(comps[0]), Float(comps[1]), Float(comps[2]), a)
        case .float3:
            let v = property.float3Value
            return SIMD4<Float>(v.x, v.y, v.z, 1.0)
        case .float4:
            return property.float4Value
        case .float:
            let f = property.floatValue
            return SIMD4<Float>(f, f, f, 1.0)
        default:
            return nil
        }
    }

    /// Packs USDZ separate metallic & roughness textures into a single linear RGBA image
    /// matching glTF 2.0's channel layout (`G = roughness`, `B = metallic`).
    /// Preserves raw channel values for ORM-packed textures (reading G for roughness, B for metallic when color-packed,
    /// or R when grayscale) without luminance blending or gamma shifting.
    internal static func packMetallicRoughness(
        metallicImage: CGImage?,
        roughnessImage: CGImage?,
        defaultMetallic: Float,
        defaultRoughness: Float
    ) -> CGImage? {
        let w = max(metallicImage?.width ?? 1, roughnessImage?.width ?? 1)
        let h = max(metallicImage?.height ?? 1, roughnessImage?.height ?? 1)
        guard w > 0, h > 0 else { return nil }

        let metalRGBA = metallicImage.flatMap { rasterizeRGBA8($0, width: w, height: h) }
        let roughRGBA = roughnessImage.flatMap { rasterizeRGBA8($0, width: w, height: h) }
        let defM = UInt8(max(0, min(255, (defaultMetallic * 255.0).rounded())))
        let defR = UInt8(max(0, min(255, (defaultRoughness * 255.0).rounded())))

        let metalIsColor = metalRGBA.map { isColorChannelPacked($0) } ?? false
        let roughIsColor = roughRGBA.map { isColorChannelPacked($0) } ?? false

        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) {
            let p = i * 4
            let rVal = roughRGBA.map { roughIsColor ? $0[p + 1] : $0[p + 0] } ?? defR
            let mVal = metalRGBA.map { metalIsColor ? $0[p + 2] : $0[p + 0] } ?? defM
            rgba[p + 0] = 255
            rgba[p + 1] = rVal
            rgba[p + 2] = mVal
            rgba[p + 3] = 255
        }

        let cs = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private static func packBaseColorWithOpacity(
        baseColorImage: CGImage?,
        baseColorFactor: SIMD4<Float>,
        opacityImage: CGImage
    ) -> CGImage? {
        let w = max(baseColorImage?.width ?? 1, opacityImage.width)
        let h = max(baseColorImage?.height ?? 1, opacityImage.height)
        guard w > 0, h > 0 else { return nil }
        let baseRGBA = baseColorImage.flatMap { rasterizeRGBA8($0, width: w, height: h) }
        guard let opRGBA = rasterizeRGBA8(opacityImage, width: w, height: h) else { return nil }

        let defR = UInt8(max(0, min(255, (pow(max(0, baseColorFactor.x), 1.0 / 2.2) * 255.0).rounded())))
        let defG = UInt8(max(0, min(255, (pow(max(0, baseColorFactor.y), 1.0 / 2.2) * 255.0).rounded())))
        let defB = UInt8(max(0, min(255, (pow(max(0, baseColorFactor.z), 1.0 / 2.2) * 255.0).rounded())))

        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) {
            let p = i * 4
            rgba[p + 0] = baseRGBA?[p + 0] ?? defR
            rgba[p + 1] = baseRGBA?[p + 1] ?? defG
            rgba[p + 2] = baseRGBA?[p + 2] ?? defB
            rgba[p + 3] = opRGBA[p + 0]
        }

        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private static func isColorChannelPacked(_ rgba: [UInt8]) -> Bool {
        let count = rgba.count / 4
        let step = max(1, count / 64)
        for i in stride(from: 0, to: count, by: step) {
            let p = i * 4
            if abs(Int(rgba[p]) - Int(rgba[p + 1])) > 2 || abs(Int(rgba[p + 1]) - Int(rgba[p + 2])) > 2 {
                return true
            }
        }
        return false
    }

    private static func rasterizeRGBA8(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bytes
    }

    // MARK: - Metal Texture Upload Helper

    private static func uploadTexture(
        _ source: PBRTextureSource?,
        loader: MTKTextureLoader,
        isSRGB: Bool,
        fallback: MTLTexture
    ) -> MTLTexture {
        guard let source else { return fallback }
        let options: [MTKTextureLoader.Option: Any] = [
            .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
            .textureStorageMode: NSNumber(value: MTLStorageMode.private.rawValue),
            .generateMipmaps: NSNumber(value: true),
            .SRGB: NSNumber(value: isSRGB),
            .origin: MTKTextureLoader.Origin.topLeft
        ]
        do {
            switch source {
            case .encodedData(let data):
                return try loader.newTexture(data: data, options: options)
            case .cgImage(let cg):
                return try loader.newTexture(cgImage: cg, options: options)
            }
        } catch {
            return fallback
        }
    }

    // MARK: - ModelIO Attribute Readers

    private static func readFloat2(_ attr: MDLVertexAttributeData, index: Int) -> SIMD2<Float> {
        let p = attr.dataStart.advanced(by: index * attr.stride).assumingMemoryBound(to: Float.self)
        return SIMD2<Float>(p[0], p[1])
    }

    private static func readFloat3(_ attr: MDLVertexAttributeData, index: Int) -> SIMD3<Float> {
        let p = attr.dataStart.advanced(by: index * attr.stride).assumingMemoryBound(to: Float.self)
        return SIMD3<Float>(p[0], p[1], p[2])
    }

    private static func readFloat4(_ attr: MDLVertexAttributeData, index: Int) -> SIMD4<Float> {
        let p = attr.dataStart.advanced(by: index * attr.stride).assumingMemoryBound(to: Float.self)
        return SIMD4<Float>(p[0], p[1], p[2], p[3])
    }
}
