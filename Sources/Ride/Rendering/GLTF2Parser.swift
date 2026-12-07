import Foundation
import simd

public enum GLTF2Error: Error, LocalizedError {
    case unreadableFile(String)
    case invalidGLBHeader
    case missingJSONChunk
    case invalidJSON(String)
    case invalidBufferReference(Int)
    case invalidAccessor(Int)
    case unsupportedPrimitiveMode(Int)
    case emptyModel

    public var errorDescription: String? {
        switch self {
        case .unreadableFile(let p): return "Unable to read glTF/GLB file at \(p)"
        case .invalidGLBHeader: return "Invalid GLB binary header or version"
        case .missingJSONChunk: return "GLB file is missing required JSON chunk"
        case .invalidJSON(let msg): return "Invalid glTF JSON: \(msg)"
        case .invalidBufferReference(let idx): return "Invalid glTF buffer index \(idx)"
        case .invalidAccessor(let idx): return "Invalid glTF accessor index \(idx)"
        case .unsupportedPrimitiveMode(let m): return "Unsupported glTF primitive mode \(m)"
        case .emptyModel: return "glTF/GLB file contains no triangle geometry"
        }
    }
}

/// Zero-dependency native Swift glTF 2.0 (`.gltf` + `.glb`) asset parser.
/// Decodes scene node hierarchies, transforms, indexed/unindexed triangle meshes,
/// PBR metallic-roughness materials, and embedded/external textures.
public enum GLTF2Parser {

    // MARK: - glTF 2.0 JSON Schema

    private struct Root: Decodable {
        let scene: Int?
        let scenes: [Scene]?
        let nodes: [Node]?
        let meshes: [Mesh]?
        let accessors: [Accessor]?
        let bufferViews: [BufferView]?
        let buffers: [Buffer]?
        let materials: [Material]?
        let textures: [Texture]?
        let images: [Image]?
    }

    private struct Scene: Decodable {
        let nodes: [Int]?
    }

    private struct Node: Decodable {
        let name: String?
        let children: [Int]?
        let mesh: Int?
        let matrix: [Float]?
        let translation: [Float]?
        let rotation: [Float]?
        let scale: [Float]?
    }

    private struct Mesh: Decodable {
        let name: String?
        let primitives: [Primitive]
    }

    private struct Primitive: Decodable {
        let attributes: [String: Int]
        let indices: Int?
        let material: Int?
        let mode: Int?
    }

    private struct Accessor: Decodable {
        let bufferView: Int?
        let byteOffset: Int?
        let componentType: Int
        let normalized: Bool?
        let count: Int
        let type: String
    }

    private struct BufferView: Decodable {
        let buffer: Int
        let byteOffset: Int?
        let byteLength: Int
        let byteStride: Int?
    }

    private struct Buffer: Decodable {
        let uri: String?
        let byteLength: Int
    }

    private struct Material: Decodable {
        let name: String?
        let pbrMetallicRoughness: PBRMetallicRoughness?
        let normalTexture: NormalTextureInfo?
        let occlusionTexture: OcclusionTextureInfo?
        let emissiveTexture: TextureInfo?
        let emissiveFactor: [Float]?
        let alphaMode: String?
        let alphaCutoff: Float?
        let doubleSided: Bool?
    }

    private struct PBRMetallicRoughness: Decodable {
        let baseColorFactor: [Float]?
        let baseColorTexture: TextureInfo?
        let metallicFactor: Float?
        let roughnessFactor: Float?
        let metallicRoughnessTexture: TextureInfo?
    }

    private struct TextureInfo: Decodable {
        let index: Int
    }

    private struct NormalTextureInfo: Decodable {
        let index: Int
        let scale: Float?
    }

    private struct OcclusionTextureInfo: Decodable {
        let index: Int
        let strength: Float?
    }

    private struct Texture: Decodable {
        let source: Int?
    }

    private struct Image: Decodable {
        let uri: String?
        let mimeType: String?
        let bufferView: Int?
    }

    // MARK: - Public Entry Points

    public static func parse(url: URL) throws -> PBRModelData {
        guard let rawData = try? Data(contentsOf: url) else {
            throw GLTF2Error.unreadableFile(url.path)
        }
        let baseDir = url.deletingLastPathComponent().standardizedFileURL
        let ext = url.pathExtension.lowercased()
        if ext == "glb" || isGLB(rawData) {
            return try parseGLB(data: rawData, name: url.deletingPathExtension().lastPathComponent, baseDirectory: baseDir)
        } else {
            return try parseGLTF(jsonData: rawData, embeddedBin: nil, name: url.deletingPathExtension().lastPathComponent, baseDirectory: baseDir)
        }
    }

    public static func parseGLB(data rawInput: Data, name: String = "GLBModel", baseDirectory: URL? = nil) throws -> PBRModelData {
        // Ensure zero-based byte indexing even if caller passes a Data subslice
        let data = rawInput.startIndex == 0 ? rawInput : Data(rawInput)
        guard data.count >= 12 else { throw GLTF2Error.invalidGLBHeader }
        let magic = readUInt32LE(data, offset: 0)
        let version = readUInt32LE(data, offset: 4)
        let totalLength = Int(readUInt32LE(data, offset: 8))
        guard magic == 0x46546C67, version == 2, totalLength >= 12, totalLength <= data.count else {
            throw GLTF2Error.invalidGLBHeader
        }

        var jsonData: Data?
        var binData: Data?
        var cursor = 12
        while cursor + 8 <= totalLength {
            let chunkLenU32 = readUInt32LE(data, offset: cursor)
            let chunkType = readUInt32LE(data, offset: cursor + 4)
            cursor += 8
            guard let chunkLen = Int(exactly: chunkLenU32), chunkLen >= 0 else {
                throw GLTF2Error.invalidGLBHeader
            }
            let (chunkEnd, overflow) = cursor.addingReportingOverflow(chunkLen)
            guard !overflow, chunkEnd <= totalLength else {
                throw GLTF2Error.invalidGLBHeader
            }
            let slice = Data(data.subdata(in: cursor..<chunkEnd))
            if chunkType == 0x4E4F534A && jsonData == nil {
                jsonData = slice
            } else if chunkType == 0x004E4942 && binData == nil {
                binData = slice
            }
            cursor = chunkEnd
        }

        guard let json = jsonData else { throw GLTF2Error.missingJSONChunk }
        return try parseGLTF(jsonData: json, embeddedBin: binData, name: name, baseDirectory: baseDirectory)
    }

    private static func isGLB(_ data: Data) -> Bool {
        data.count >= 12 && readUInt32LE(data, offset: 0) == 0x46546C67
    }

    // MARK: - Core glTF 2.0 Decoding

    private static func parseGLTF(
        jsonData: Data,
        embeddedBin: Data?,
        name: String,
        baseDirectory: URL?
    ) throws -> PBRModelData {
        let root: Root
        do {
            root = try JSONDecoder().decode(Root.self, from: jsonData)
        } catch {
            throw GLTF2Error.invalidJSON(error.localizedDescription)
        }

        let buffers = try resolveBuffers(root.buffers ?? [], embeddedBin: embeddedBin, baseDirectory: baseDirectory)
        let bufferViews = root.bufferViews ?? []
        let accessors = root.accessors ?? []
        let images = resolveImages(root.images ?? [], bufferViews: bufferViews, buffers: buffers, baseDirectory: baseDirectory)
        let materials = buildMaterials(root.materials ?? [], textures: root.textures ?? [], images: images)

        var submeshes: [PBRSubmeshData] = []
        let nodes = root.nodes ?? []
        let meshes = root.meshes ?? []

        // Determine root node indices from active scene (or infer roots if scenes array is omitted)
        let rootNodes: [Int]
        if let scenes = root.scenes, !scenes.isEmpty {
            let activeIdx = min(max(0, root.scene ?? 0), scenes.count - 1)
            rootNodes = scenes[activeIdx].nodes ?? []
        } else {
            var childSet = Set<Int>()
            for n in nodes {
                for c in n.children ?? [] { childSet.insert(c) }
            }
            rootNodes = nodes.indices.filter { !childSet.contains($0) }
        }

        var totalVisitedNodes = 0
        let maxVisitedNodes = 4096
        let maxDepth = 64

        func visitNode(_ nodeIdx: Int, parentTransform: simd_float4x4, depth: Int, visited: inout Set<Int>) throws {
            guard depth < maxDepth, totalVisitedNodes < maxVisitedNodes,
                  nodeIdx >= 0, nodeIdx < nodes.count, !visited.contains(nodeIdx) else { return }
            totalVisitedNodes += 1
            visited.insert(nodeIdx)
            defer { visited.remove(nodeIdx) }

            let node = nodes[nodeIdx]
            let worldTransform = parentTransform * nodeLocalMatrix(node)

            if let meshIdx = node.mesh, meshIdx >= 0, meshIdx < meshes.count {
                let mesh = meshes[meshIdx]
                for prim in mesh.primitives {
                    let mode = prim.mode ?? 4
                    guard mode == 4 else { continue } // Only TRIANGLES primitives
                    if let sub = try decodePrimitive(
                        prim,
                        worldTransform: worldTransform,
                        accessors: accessors,
                        bufferViews: bufferViews,
                        buffers: buffers,
                        materials: materials
                    ) {
                        submeshes.append(sub)
                    }
                }
            }

            for childIdx in node.children ?? [] {
                try visitNode(childIdx, parentTransform: worldTransform, depth: depth + 1, visited: &visited)
            }
        }

        var visited = Set<Int>()
        for rn in rootNodes {
            try visitNode(rn, parentTransform: matrix_identity_float4x4, depth: 0, visited: &visited)
        }

        // Fallback: if a minimal glTF has meshes without a scene/node hierarchy, emit them at identity
        if submeshes.isEmpty && !meshes.isEmpty && nodes.isEmpty {
            for mesh in meshes {
                for prim in mesh.primitives where (prim.mode ?? 4) == 4 {
                    if let sub = try decodePrimitive(
                        prim,
                        worldTransform: matrix_identity_float4x4,
                        accessors: accessors,
                        bufferViews: bufferViews,
                        buffers: buffers,
                        materials: materials
                    ) {
                        submeshes.append(sub)
                    }
                }
            }
        }

        guard !submeshes.isEmpty else { throw GLTF2Error.emptyModel }
        return PBRModelData(name: name, submeshes: submeshes)
    }

    private static func decodePrimitive(
        _ prim: Primitive,
        worldTransform: simd_float4x4,
        accessors: [Accessor],
        bufferViews: [BufferView],
        buffers: [Data],
        materials: [PBRMaterialData]
    ) throws -> PBRSubmeshData? {
        guard let posIdx = prim.attributes["POSITION"] else { return nil }
        let positions = try readVec3(accessorIndex: posIdx, accessors: accessors, bufferViews: bufferViews, buffers: buffers)
        guard !positions.isEmpty else { return nil }

        let normals: [SIMD3<Float>]? = try prim.attributes["NORMAL"].map {
            try readVec3(accessorIndex: $0, accessors: accessors, bufferViews: bufferViews, buffers: buffers)
        }
        let tangents: [SIMD4<Float>]? = try prim.attributes["TANGENT"].map {
            try readVec4(accessorIndex: $0, accessors: accessors, bufferViews: bufferViews, buffers: buffers)
        }
        let uvs: [SIMD2<Float>]? = try prim.attributes["TEXCOORD_0"].map {
            try readVec2(accessorIndex: $0, accessors: accessors, bufferViews: bufferViews, buffers: buffers)
        }
        let colors: [SIMD4<Float>]? = try prim.attributes["COLOR_0"].map {
            try readColor(accessorIndex: $0, accessors: accessors, bufferViews: bufferViews, buffers: buffers)
        }

        var indices: [UInt32]
        if let idxAccessor = prim.indices {
            indices = try readIndices(accessorIndex: idxAccessor, accessors: accessors, bufferViews: bufferViews, buffers: buffers)
        } else {
            indices = (0..<positions.count).map { UInt32($0) }
        }
        guard indices.count >= 3 else { return nil }
        // Trim any trailing incomplete triangle indices
        let validTriIndices = (indices.count / 3) * 3
        if validTriIndices < indices.count {
            indices = Array(indices.prefix(validTriIndices))
        }
        // Validate all indices are in bounds
        for idx in indices {
            guard Int(idx) < positions.count else { return nil }
        }

        // Upper 3x3 world linear transform & inverse-transpose normal matrix
        let m3 = simd_float3x3(
            SIMD3<Float>(worldTransform.columns.0.x, worldTransform.columns.0.y, worldTransform.columns.0.z),
            SIMD3<Float>(worldTransform.columns.1.x, worldTransform.columns.1.y, worldTransform.columns.1.z),
            SIMD3<Float>(worldTransform.columns.2.x, worldTransform.columns.2.y, worldTransform.columns.2.z)
        )
        let det = simd_determinant(m3)
        let flipWinding = det < 0
        let normalMat: simd_float3x3 = abs(det) > 1e-8 ? simd_transpose(simd_inverse(m3)) : matrix_identity_float3x3

        var verts = [PBRAssetVertex]()
        verts.reserveCapacity(positions.count)
        for i in 0..<positions.count {
            let wp = worldTransform * SIMD4<Float>(positions[i], 1.0)
            let nRaw = (normals != nil && i < normals!.count) ? (normalMat * normals![i]) : SIMD3<Float>(0, 1, 0)
            let n = simd_length_squared(nRaw) > 1e-8 ? simd_normalize(nRaw) : SIMD3<Float>(0, 1, 0)
            var t = SIMD4<Float>(1, 0, 0, 1)
            if let tangents, i < tangents.count {
                let tr = m3 * SIMD3<Float>(tangents[i].x, tangents[i].y, tangents[i].z)
                let tUnit = simd_length_squared(tr) > 1e-8 ? simd_normalize(tr) : SIMD3<Float>(1, 0, 0)
                let sign: Float = (tangents[i].w >= 0 ? 1.0 : -1.0) * (flipWinding ? -1.0 : 1.0)
                t = SIMD4<Float>(tUnit, sign)
            }
            let uv = (uvs != nil && i < uvs!.count) ? uvs![i] : .zero
            let col = (colors != nil && i < colors!.count) ? colors![i] : SIMD4<Float>(1, 1, 1, 1)
            verts.append(PBRAssetVertex(
                position: SIMD3<Float>(wp.x, wp.y, wp.z),
                normal: n,
                tangent: t,
                color: col,
                uv: uv
            ))
        }

        if flipWinding {
            for t in stride(from: 0, to: indices.count, by: 3) {
                indices.swapAt(t + 1, t + 2)
            }
        }

        if normals == nil {
            PBRTangentGenerator.generateNormals(vertices: &verts, indices: indices)
        }
        if tangents == nil {
            PBRTangentGenerator.generateTangents(vertices: &verts, indices: indices)
        }

        let mat: PBRMaterialData
        if let mIdx = prim.material, mIdx >= 0, mIdx < materials.count {
            mat = materials[mIdx]
        } else {
            mat = PBRMaterialData()
        }
        return PBRSubmeshData(vertices: verts, indices: indices, material: mat)
    }

    // MARK: - Materials & Resources

    private static func resolveBuffers(_ defs: [Buffer], embeddedBin: Data?, baseDirectory: URL?) throws -> [Data] {
        var out: [Data] = []
        for (i, def) in defs.enumerated() {
            if let uri = def.uri {
                if let decoded = decodeDataURI(uri) {
                    out.append(decoded)
                } else if let base = baseDirectory, let fileData = loadRelativeFile(uri: uri, baseDirectory: base) {
                    out.append(fileData)
                } else {
                    throw GLTF2Error.invalidBufferReference(i)
                }
            } else if i == 0, let bin = embeddedBin {
                out.append(bin)
            } else {
                throw GLTF2Error.invalidBufferReference(i)
            }
        }
        return out
    }

    private static func resolveImages(
        _ defs: [Image],
        bufferViews: [BufferView],
        buffers: [Data],
        baseDirectory: URL?
    ) -> [Data?] {
        defs.map { img in
            if let bvIdx = img.bufferView, bvIdx >= 0, bvIdx < bufferViews.count {
                let bv = bufferViews[bvIdx]
                guard bv.buffer >= 0, bv.buffer < buffers.count, bv.byteLength >= 0 else { return nil }
                let buf = buffers[bv.buffer]
                let start = bv.byteOffset ?? 0
                guard start >= 0 else { return nil }
                let (end, ov) = start.addingReportingOverflow(bv.byteLength)
                guard !ov, end <= buf.count else { return nil }
                return Data(buf.subdata(in: start..<end))
            }
            if let uri = img.uri {
                if let decoded = decodeDataURI(uri) { return decoded }
                if let base = baseDirectory { return loadRelativeFile(uri: uri, baseDirectory: base) }
            }
            return nil
        }
    }

    private static func buildMaterials(_ defs: [Material], textures: [Texture], images: [Data?]) -> [PBRMaterialData] {
        func textureSource(for texIndex: Int?) -> PBRTextureSource? {
            guard let tIdx = texIndex, tIdx >= 0, tIdx < textures.count,
                  let imgIdx = textures[tIdx].source, imgIdx >= 0, imgIdx < images.count,
                  let data = images[imgIdx] else { return nil }
            return .encodedData(data)
        }

        return defs.map { m in
            let pbr = m.pbrMetallicRoughness
            let bc = pbr?.baseColorFactor
            let baseColor = (bc != nil && bc!.count >= 4)
                ? SIMD4<Float>(bc![0], bc![1], bc![2], bc![3])
                : SIMD4<Float>(1, 1, 1, 1)
            let em = m.emissiveFactor
            let emissive = (em != nil && em!.count >= 3)
                ? SIMD3<Float>(em![0], em![1], em![2])
                : .zero
            let alphaMode: PBRAlphaMode
            switch m.alphaMode?.uppercased() {
            case "MASK": alphaMode = .mask
            case "BLEND": alphaMode = .blend
            default: alphaMode = .opaque
            }
            return PBRMaterialData(
                name: m.name ?? "glTFMaterial",
                baseColorFactor: baseColor,
                metallicFactor: pbr?.metallicFactor ?? 1.0,
                roughnessFactor: pbr?.roughnessFactor ?? 1.0,
                normalScale: m.normalTexture?.scale ?? 1.0,
                occlusionStrength: m.occlusionTexture?.strength ?? 1.0,
                emissiveFactor: emissive,
                alphaMode: alphaMode,
                alphaCutoff: m.alphaCutoff ?? 0.5,
                doubleSided: m.doubleSided ?? false,
                baseColorTexture: textureSource(for: pbr?.baseColorTexture?.index),
                normalTexture: textureSource(for: m.normalTexture?.index),
                metallicRoughnessTexture: textureSource(for: pbr?.metallicRoughnessTexture?.index),
                occlusionTexture: textureSource(for: m.occlusionTexture?.index),
                emissiveTexture: textureSource(for: m.emissiveTexture?.index)
            )
        }
    }

    private static func decodeDataURI(_ uri: String) -> Data? {
        guard uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ",") else { return nil }
        let header = uri[uri.startIndex..<comma]
        let payload = String(uri[uri.index(after: comma)...])
        if header.contains(";base64") {
            return Data(base64Encoded: payload, options: .ignoreUnknownCharacters)
        }
        return payload.removingPercentEncoding?.data(using: .utf8)
    }

    private static func loadRelativeFile(uri: String, baseDirectory: URL) -> Data? {
        let decoded = uri.removingPercentEncoding ?? uri
        let candidate = baseDirectory.appendingPathComponent(decoded).standardizedFileURL
        // Guard against directory traversal outside the asset's folder
        guard candidate.path.hasPrefix(baseDirectory.path + "/") else { return nil }
        return try? Data(contentsOf: candidate)
    }

    // MARK: - Node Transform Math

    private static func nodeLocalMatrix(_ node: Node) -> simd_float4x4 {
        if let m = node.matrix, m.count == 16 {
            return simd_float4x4(columns: (
                SIMD4<Float>(m[0], m[1], m[2], m[3]),
                SIMD4<Float>(m[4], m[5], m[6], m[7]),
                SIMD4<Float>(m[8], m[9], m[10], m[11]),
                SIMD4<Float>(m[12], m[13], m[14], m[15])
            ))
        }
        let t = (node.translation != nil && node.translation!.count == 3)
            ? SIMD3<Float>(node.translation![0], node.translation![1], node.translation![2])
            : .zero
        let s = (node.scale != nil && node.scale!.count == 3)
            ? SIMD3<Float>(node.scale![0], node.scale![1], node.scale![2])
            : SIMD3<Float>(1, 1, 1)
        let q: simd_quatf
        if let r = node.rotation, r.count == 4 {
            let raw = simd_quatf(ix: r[0], iy: r[1], iz: r[2], r: r[3])
            q = raw.length > 1e-6 ? raw.normalized : simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        } else {
            q = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
        }
        let rotMat = simd_float4x4(q)
        var out = simd_float4x4(columns: (
            rotMat.columns.0 * s.x,
            rotMat.columns.1 * s.y,
            rotMat.columns.2 * s.z,
            SIMD4<Float>(t.x, t.y, t.z, 1.0)
        ))
        out.columns.0.w = 0
        out.columns.1.w = 0
        out.columns.2.w = 0
        return out
    }

    // MARK: - Binary Accessor Readers

    private static func accessorSlice(
        index: Int,
        accessors: [Accessor],
        bufferViews: [BufferView],
        buffers: [Data],
        expectedComponents: Int
    ) throws -> (data: Data, baseOffset: Int, stride: Int, count: Int, componentType: Int, normalized: Bool) {
        guard index >= 0, index < accessors.count else { throw GLTF2Error.invalidAccessor(index) }
        let acc = accessors[index]
        guard let bvIdx = acc.bufferView, bvIdx >= 0, bvIdx < bufferViews.count else {
            throw GLTF2Error.invalidAccessor(index)
        }
        let bv = bufferViews[bvIdx]
        guard bv.buffer >= 0, bv.buffer < buffers.count, bv.byteLength >= 0 else {
            throw GLTF2Error.invalidAccessor(index)
        }
        let buf = buffers[bv.buffer]
        let compSize = componentByteSize(acc.componentType)
        guard compSize > 0 else { throw GLTF2Error.invalidAccessor(index) }
        let elementBytes = compSize * expectedComponents
        let bvOffset = bv.byteOffset ?? 0
        let accOffset = acc.byteOffset ?? 0
        guard bvOffset >= 0, accOffset >= 0, acc.count >= 0 else {
            throw GLTF2Error.invalidAccessor(index)
        }
        let (bvEnd, bvEndOv) = bvOffset.addingReportingOverflow(bv.byteLength)
        guard !bvEndOv, bvEnd <= buf.count else { throw GLTF2Error.invalidAccessor(index) }

        let stride: Int
        if let rawStride = bv.byteStride {
            guard rawStride >= elementBytes else { throw GLTF2Error.invalidAccessor(index) }
            stride = rawStride
        } else {
            stride = elementBytes
        }

        let (baseOffset, baseOv) = bvOffset.addingReportingOverflow(accOffset)
        guard !baseOv, baseOffset <= bvEnd else { throw GLTF2Error.invalidAccessor(index) }
        if acc.count > 0 {
            let (spanBytes, mulOv) = (acc.count - 1).multipliedReportingOverflow(by: stride)
            guard !mulOv else { throw GLTF2Error.invalidAccessor(index) }
            let (withSpan, add1Ov) = baseOffset.addingReportingOverflow(spanBytes)
            guard !add1Ov else { throw GLTF2Error.invalidAccessor(index) }
            let (lastEnd, add2Ov) = withSpan.addingReportingOverflow(elementBytes)
            guard !add2Ov, lastEnd <= bvEnd else { throw GLTF2Error.invalidAccessor(index) }
        }
        return (buf, baseOffset, stride, acc.count, acc.componentType, acc.normalized ?? false)
    }

    private static func componentByteSize(_ componentType: Int) -> Int {
        switch componentType {
        case 5120, 5121: return 1
        case 5122, 5123: return 2
        case 5125, 5126: return 4
        default: return 0
        }
    }

    private static func readComponentFloat(_ data: Data, offset: Int, componentType: Int, normalized: Bool) -> Float {
        switch componentType {
        case 5126: // FLOAT
            return Float(bitPattern: readUInt32LE(data, offset: offset))
        case 5121: // UNSIGNED_BYTE
            let v = Float(data[offset])
            return normalized ? v / 255.0 : v
        case 5120: // BYTE
            let v = Float(Int8(bitPattern: data[offset]))
            return normalized ? max(-1.0, v / 127.0) : v
        case 5123: // UNSIGNED_SHORT
            let v = Float(readUInt16LE(data, offset: offset))
            return normalized ? v / 65535.0 : v
        case 5122: // SHORT
            let v = Float(Int16(bitPattern: readUInt16LE(data, offset: offset)))
            return normalized ? max(-1.0, v / 32767.0) : v
        case 5125: // UNSIGNED_INT
            return Float(readUInt32LE(data, offset: offset))
        default:
            return 0
        }
    }

    private static func readIndices(
        accessorIndex: Int,
        accessors: [Accessor],
        bufferViews: [BufferView],
        buffers: [Data]
    ) throws -> [UInt32] {
        let s = try accessorSlice(index: accessorIndex, accessors: accessors, bufferViews: bufferViews, buffers: buffers, expectedComponents: 1)
        var out = [UInt32]()
        out.reserveCapacity(s.count)
        for i in 0..<s.count {
            let off = s.baseOffset + i * s.stride
            switch s.componentType {
            case 5121: out.append(UInt32(s.data[off]))
            case 5123: out.append(UInt32(readUInt16LE(s.data, offset: off)))
            case 5125: out.append(readUInt32LE(s.data, offset: off))
            default: throw GLTF2Error.invalidAccessor(accessorIndex)
            }
        }
        return out
    }

    private static func readVec2(
        accessorIndex: Int,
        accessors: [Accessor],
        bufferViews: [BufferView],
        buffers: [Data]
    ) throws -> [SIMD2<Float>] {
        let s = try accessorSlice(index: accessorIndex, accessors: accessors, bufferViews: bufferViews, buffers: buffers, expectedComponents: 2)
        let cs = componentByteSize(s.componentType)
        var out = [SIMD2<Float>]()
        out.reserveCapacity(s.count)
        for i in 0..<s.count {
            let off = s.baseOffset + i * s.stride
            out.append(SIMD2<Float>(
                readComponentFloat(s.data, offset: off, componentType: s.componentType, normalized: s.normalized),
                readComponentFloat(s.data, offset: off + cs, componentType: s.componentType, normalized: s.normalized)
            ))
        }
        return out
    }

    private static func readVec3(
        accessorIndex: Int,
        accessors: [Accessor],
        bufferViews: [BufferView],
        buffers: [Data]
    ) throws -> [SIMD3<Float>] {
        let s = try accessorSlice(index: accessorIndex, accessors: accessors, bufferViews: bufferViews, buffers: buffers, expectedComponents: 3)
        let cs = componentByteSize(s.componentType)
        var out = [SIMD3<Float>]()
        out.reserveCapacity(s.count)
        for i in 0..<s.count {
            let off = s.baseOffset + i * s.stride
            out.append(SIMD3<Float>(
                readComponentFloat(s.data, offset: off, componentType: s.componentType, normalized: s.normalized),
                readComponentFloat(s.data, offset: off + cs, componentType: s.componentType, normalized: s.normalized),
                readComponentFloat(s.data, offset: off + cs * 2, componentType: s.componentType, normalized: s.normalized)
            ))
        }
        return out
    }

    private static func readVec4(
        accessorIndex: Int,
        accessors: [Accessor],
        bufferViews: [BufferView],
        buffers: [Data]
    ) throws -> [SIMD4<Float>] {
        let s = try accessorSlice(index: accessorIndex, accessors: accessors, bufferViews: bufferViews, buffers: buffers, expectedComponents: 4)
        let cs = componentByteSize(s.componentType)
        var out = [SIMD4<Float>]()
        out.reserveCapacity(s.count)
        for i in 0..<s.count {
            let off = s.baseOffset + i * s.stride
            out.append(SIMD4<Float>(
                readComponentFloat(s.data, offset: off, componentType: s.componentType, normalized: s.normalized),
                readComponentFloat(s.data, offset: off + cs, componentType: s.componentType, normalized: s.normalized),
                readComponentFloat(s.data, offset: off + cs * 2, componentType: s.componentType, normalized: s.normalized),
                readComponentFloat(s.data, offset: off + cs * 3, componentType: s.componentType, normalized: s.normalized)
            ))
        }
        return out
    }

    private static func readColor(
        accessorIndex: Int,
        accessors: [Accessor],
        bufferViews: [BufferView],
        buffers: [Data]
    ) throws -> [SIMD4<Float>] {
        guard accessorIndex >= 0, accessorIndex < accessors.count else { throw GLTF2Error.invalidAccessor(accessorIndex) }
        if accessors[accessorIndex].type == "VEC3" {
            return try readVec3(accessorIndex: accessorIndex, accessors: accessors, bufferViews: bufferViews, buffers: buffers)
                .map { SIMD4<Float>($0, 1.0) }
        }
        return try readVec4(accessorIndex: accessorIndex, accessors: accessors, bufferViews: bufferViews, buffers: buffers)
    }

    private static func readUInt16LE(_ data: Data, offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
