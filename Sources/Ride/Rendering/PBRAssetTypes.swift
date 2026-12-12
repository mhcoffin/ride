import Foundation
import CoreGraphics
import simd

/// Interleaved PBR vertex structure shared with Metal shaders (`PBRAssetVertexIn`).
/// Uses explicit `MTLVertexDescriptor` offsets via `MemoryLayout<PBRAssetVertex>.offset(of:)`.
public struct PBRAssetVertex {
    public var position: SIMD3<Float>
    public var normal: SIMD3<Float>
    public var tangent: SIMD4<Float>   // xyz = unit tangent, w = bitangent handedness (+1 or -1)
    public var color: SIMD4<Float>     // linear vertex color (defaults to 1,1,1,1)
    public var uv: SIMD2<Float>

    public init(
        position: SIMD3<Float>,
        normal: SIMD3<Float>,
        tangent: SIMD4<Float> = SIMD4<Float>(1, 0, 0, 1),
        color: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 1),
        uv: SIMD2<Float> = .zero
    ) {
        self.position = position
        self.normal = normal
        self.tangent = tangent
        self.color = color
        self.uv = uv
    }
}

/// 64-byte 16-byte-aligned PBR material parameter buffer matching MSL `PBRMaterialUniforms`.
public struct PBRMaterialUniforms {
    public var baseColorFactor: SIMD4<Float>   // linear RGBA
    public var emissiveAndAlpha: SIMD4<Float>  // rgb = linear emissive, w = alphaCutoff (< 0 means opaque)
    public var pbrParams: SIMD4<Float>         // x = metallic, y = roughness, z = normalScale, w = occlusionStrength
    public var flags: SIMD4<Float>             // x = hasNormalMap, y = hasMetallicRoughnessMap, z = doubleSided, w = hueVariation

    public init(
        baseColorFactor: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 1),
        emissiveAndAlpha: SIMD4<Float> = SIMD4<Float>(0, 0, 0, -1),
        pbrParams: SIMD4<Float> = SIMD4<Float>(0, 0.7, 1.0, 1.0),
        flags: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 0)
    ) {
        self.baseColorFactor = baseColorFactor
        self.emissiveAndAlpha = emissiveAndAlpha
        self.pbrParams = pbrParams
        self.flags = flags
    }
}

public enum PBRAlphaMode: String, Sendable {
    case opaque
    case mask
    case blend
}

public enum PBRTextureSource {
    case encodedData(Data)
    case cgImage(CGImage)
}

public struct PBRMaterialData {
    public var name: String
    public var baseColorFactor: SIMD4<Float>
    public var metallicFactor: Float
    public var roughnessFactor: Float
    public var normalScale: Float
    public var occlusionStrength: Float
    public var emissiveFactor: SIMD3<Float>
    public var alphaMode: PBRAlphaMode
    public var alphaCutoff: Float
    public var doubleSided: Bool

    public var baseColorTexture: PBRTextureSource?
    public var normalTexture: PBRTextureSource?
    /// Packed glTF 2.0 convention: G = roughness, B = metallic (linear).
    public var metallicRoughnessTexture: PBRTextureSource?
    public var occlusionTexture: PBRTextureSource?
    public var emissiveTexture: PBRTextureSource?

    public init(
        name: String = "Default",
        baseColorFactor: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 1),
        metallicFactor: Float = 0.0,
        roughnessFactor: Float = 0.72,
        normalScale: Float = 1.0,
        occlusionStrength: Float = 1.0,
        emissiveFactor: SIMD3<Float> = .zero,
        alphaMode: PBRAlphaMode = .opaque,
        alphaCutoff: Float = 0.5,
        doubleSided: Bool = false,
        baseColorTexture: PBRTextureSource? = nil,
        normalTexture: PBRTextureSource? = nil,
        metallicRoughnessTexture: PBRTextureSource? = nil,
        occlusionTexture: PBRTextureSource? = nil,
        emissiveTexture: PBRTextureSource? = nil
    ) {
        self.name = name
        self.baseColorFactor = baseColorFactor
        self.metallicFactor = metallicFactor
        self.roughnessFactor = roughnessFactor
        self.normalScale = normalScale
        self.occlusionStrength = occlusionStrength
        self.emissiveFactor = emissiveFactor
        self.alphaMode = alphaMode
        self.alphaCutoff = alphaCutoff
        self.doubleSided = doubleSided
        self.baseColorTexture = baseColorTexture
        self.normalTexture = normalTexture
        self.metallicRoughnessTexture = metallicRoughnessTexture
        self.occlusionTexture = occlusionTexture
        self.emissiveTexture = emissiveTexture
    }

    public func makeUniforms(hueVariation: Float = 0.0) -> PBRMaterialUniforms {
        let cutoff: Float = (alphaMode == .mask) ? alphaCutoff : -1.0
        return PBRMaterialUniforms(
            baseColorFactor: baseColorFactor,
            emissiveAndAlpha: SIMD4<Float>(emissiveFactor, cutoff),
            pbrParams: SIMD4<Float>(
                max(0, min(1, metallicFactor)),
                max(0.04, min(1, roughnessFactor)),
                normalScale,
                max(0, min(1, occlusionStrength))
            ),
            flags: SIMD4<Float>(
                normalTexture != nil ? 1.0 : 0.0,
                metallicRoughnessTexture != nil ? 1.0 : 0.0,
                doubleSided ? 1.0 : 0.0,
                hueVariation
            )
        )
    }
}

public struct PBRSubmeshData {
    public var vertices: [PBRAssetVertex]
    public var indices: [UInt32]
    public var material: PBRMaterialData

    public init(vertices: [PBRAssetVertex], indices: [UInt32], material: PBRMaterialData) {
        self.vertices = vertices
        self.indices = indices
        self.material = material
    }
}

public struct PBRModelData {
    public var name: String
    public var submeshes: [PBRSubmeshData]
    public var boundsMin: SIMD3<Float>
    public var boundsMax: SIMD3<Float>

    public init(name: String, submeshes: [PBRSubmeshData]) {
        self.name = name
        self.submeshes = submeshes
        var bMin = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var bMax = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var any = false
        for sub in submeshes {
            for v in sub.vertices {
                bMin = simd_min(bMin, v.position)
                bMax = simd_max(bMax, v.position)
                any = true
            }
        }
        self.boundsMin = any ? bMin : .zero
        self.boundsMax = any ? bMax : .zero
    }

    public var size: SIMD3<Float> { boundsMax - boundsMin }
    public var totalVertexCount: Int { submeshes.reduce(0) { $0 + $1.vertices.count } }
    public var totalTriangleCount: Int { submeshes.reduce(0) { $0 + $1.indices.count / 3 } }

    /// Normalizes the model into Ride's unit-scale convention:
    /// - Optionally centers XZ around 0 and seats `minY == 0` (`groundAlign`)
    /// - Uniformly scales so height (or max dimension if flat) equals `targetHeight`
    /// - Applies yaw rotation (`yawDegrees`) around Y and vertical offset (`yOffset`)
    public func normalized(
        targetHeight: Float?,
        yawDegrees: Float = 0,
        yOffset: Float = 0,
        groundAlign: Bool = true
    ) -> PBRModelData {
        guard !submeshes.isEmpty else { return self }
        let span = boundsMax - boundsMin
        let rawHeight = span.y > 1e-4 ? span.y : max(span.x, span.z, 1e-4)
        let scale: Float
        if let th = targetHeight, th > 0 {
            scale = th / rawHeight
        } else {
            scale = 1.0
        }
        let centerX = (boundsMin.x + boundsMax.x) * 0.5
        let centerZ = (boundsMin.z + boundsMax.z) * 0.5
        let baseY = groundAlign ? boundsMin.y : (boundsMin.y + boundsMax.y) * 0.5

        let rad = yawDegrees * .pi / 180.0
        let c = cos(rad)
        let s = sin(rad)

        let transformed: [PBRSubmeshData] = submeshes.map { sub in
            var verts = sub.vertices
            for i in verts.indices {
                var p = (verts[i].position - SIMD3<Float>(centerX, baseY, centerZ)) * scale
                p = SIMD3<Float>(p.x * c - p.z * s, p.y + yOffset, p.x * s + p.z * c)
                verts[i].position = p

                let n = verts[i].normal
                let rn = SIMD3<Float>(n.x * c - n.z * s, n.y, n.x * s + n.z * c)
                verts[i].normal = simd_length_squared(rn) > 1e-8 ? simd_normalize(rn) : SIMD3<Float>(0, 1, 0)

                let t = verts[i].tangent
                let rt = SIMD3<Float>(t.x * c - t.z * s, t.y, t.x * s + t.z * c)
                let rtNorm = simd_length_squared(rt) > 1e-8 ? simd_normalize(rt) : SIMD3<Float>(1, 0, 0)
                verts[i].tangent = SIMD4<Float>(rtNorm, t.w >= 0 ? 1.0 : -1.0)
            }
            return PBRSubmeshData(vertices: verts, indices: sub.indices, material: sub.material)
        }
        return PBRModelData(name: name, submeshes: transformed)
    }
}

/// Geometry helper for generating smooth vertex normals and Lengyel orthogonal tangents (with handedness).
public enum PBRTangentGenerator {
    /// Generates area-weighted smooth vertex normals for triangle soup / indexed meshes lacking normals.
    public static func generateNormals(vertices: inout [PBRAssetVertex], indices: [UInt32]) {
        guard !vertices.isEmpty, indices.count >= 3 else { return }
        var accum = [SIMD3<Float>](repeating: .zero, count: vertices.count)
        let triCount = indices.count / 3
        for t in 0..<triCount {
            let i0 = Int(indices[t * 3])
            let i1 = Int(indices[t * 3 + 1])
            let i2 = Int(indices[t * 3 + 2])
            guard i0 < vertices.count, i1 < vertices.count, i2 < vertices.count else { continue }
            let e1 = vertices[i1].position - vertices[i0].position
            let e2 = vertices[i2].position - vertices[i0].position
            let faceN = simd_cross(e1, e2)
            accum[i0] += faceN
            accum[i1] += faceN
            accum[i2] += faceN
        }
        for i in vertices.indices {
            let lenSq = simd_length_squared(accum[i])
            vertices[i].normal = lenSq > 1e-10 ? simd_normalize(accum[i]) : SIMD3<Float>(0, 1, 0)
        }
    }

    /// Generates per-vertex Gram-Schmidt orthonormalized tangent vectors with bitangent handedness in `.w` (+1 / -1).
    public static func generateTangents(vertices: inout [PBRAssetVertex], indices: [UInt32]) {
        guard !vertices.isEmpty, indices.count >= 3 else { return }
        var tan1 = [SIMD3<Float>](repeating: .zero, count: vertices.count)
        var tan2 = [SIMD3<Float>](repeating: .zero, count: vertices.count)
        let triCount = indices.count / 3
        for t in 0..<triCount {
            let i0 = Int(indices[t * 3])
            let i1 = Int(indices[t * 3 + 1])
            let i2 = Int(indices[t * 3 + 2])
            guard i0 < vertices.count, i1 < vertices.count, i2 < vertices.count else { continue }
            let p0 = vertices[i0].position
            let p1 = vertices[i1].position
            let p2 = vertices[i2].position
            let uv0 = vertices[i0].uv
            let uv1 = vertices[i1].uv
            let uv2 = vertices[i2].uv

            let e1 = p1 - p0
            let e2 = p2 - p0
            let dUV1 = uv1 - uv0
            let dUV2 = uv2 - uv0
            let det = dUV1.x * dUV2.y - dUV2.x * dUV1.y
            if abs(det) < 1e-8 { continue }
            let invDet = 1.0 / det
            let sDir = (e1 * dUV2.y - e2 * dUV1.y) * invDet
            let tDir = (e2 * dUV1.x - e1 * dUV2.x) * invDet

            tan1[i0] += sDir; tan1[i1] += sDir; tan1[i2] += sDir
            tan2[i0] += tDir; tan2[i1] += tDir; tan2[i2] += tDir
        }

        for i in vertices.indices {
            let n = simd_length_squared(vertices[i].normal) > 1e-8
                ? simd_normalize(vertices[i].normal)
                : SIMD3<Float>(0, 1, 0)
            let t = tan1[i]
            let ortho = t - n * simd_dot(n, t)
            if simd_length_squared(ortho) > 1e-8 {
                let unitT = simd_normalize(ortho)
                // glTF/OpenGL normal-map convention: +Y green channel points toward top of image (-dP/dv in top-left UV space),
                // so bitangent B = cross(N, T) * w must align with -tan2[i].
                let handedness: Float = simd_dot(simd_cross(n, unitT), -tan2[i]) < 0.0 ? -1.0 : 1.0
                vertices[i].tangent = SIMD4<Float>(unitT, handedness)
            } else {
                // Fallback deterministic tangent orthogonal to normal for UV-less / degenerate vertices
                let ref = abs(n.y) < 0.99 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
                let fallbackT = simd_normalize(simd_cross(ref, n))
                vertices[i].tangent = SIMD4<Float>(fallbackT, 1.0)
            }
        }
    }
}

// MARK: - Drop-In Semantic Asset Slots & Catalog

/// Semantic 3D asset slots that can be overridden by dropping `.usdz`, `.glb`, `.gltf`, `.usda`, `.usdc`, or `.obj`
/// files into `~/Library/Application Support/Ride/Assets/` (or bundled `Ride.app/Contents/Resources/Assets/`).
public enum AssetSlot: String, CaseIterable, Codable, Hashable, Sendable {
    // Instanced nature archetypes (normalized to match Ride's archetype heights before per-instance scale)
    case conifer
    case broadleaf
    case birch
    case shrub
    case fern
    case boulder

    // Animated wildlife & prehistoric species
    case stag
    case ibex
    case bear
    case eagle
    case roostedBird
    case walkingBird
    case brachiosaurus
    case triceratops
    case pterodactyl
    case crow
    case jay
    case bluebird
    case wren
    case vulture
    case heron
    case ibis
    case goose
    case otter
    case beaver
    case muskrat

    /// Default archetype target height (meters) matching Ride's procedural archetype scale before per-instance scaling.
    public var defaultTargetHeight: Float {
        switch self {
        case .conifer: return 10.5
        case .broadleaf: return 9.0
        case .birch: return 9.5
        case .shrub: return 1.5
        case .fern: return 0.95
        case .boulder: return 1.45
        case .stag: return 2.15
        case .ibex: return 1.45
        case .bear: return 1.65
        case .eagle: return 0.90
        case .roostedBird: return 0.42
        case .walkingBird: return 0.48
        case .brachiosaurus: return 11.0
        case .triceratops: return 3.2
        case .pterodactyl: return 1.2
        case .crow: return 0.36
        case .jay: return 0.32
        case .bluebird: return 0.22
        case .wren: return 0.18
        case .vulture: return 0.95
        case .heron: return 1.15
        case .ibis: return 0.64
        case .goose: return 0.68
        case .otter: return 0.34
        case .beaver: return 0.40
        case .muskrat: return 0.24
        }
    }

    /// Whether the asset should sit flush on `y = 0` (false for flying birds/pterodactyls).
    public var groundAlign: Bool {
        switch self {
        case .eagle, .pterodactyl, .vulture: return false
        default: return true
        }
    }

    /// Subtle per-instance hue variation so repeated natural PBR assets don't look cloned.
    public var defaultHueVariation: Float {
        switch self {
        case .conifer, .broadleaf, .birch, .shrub, .fern: return 0.14
        case .boulder: return 0.08
        default: return 0.06
        }
    }

    public init?(wildlifeSpecies: WildlifeSpecies) {
        switch wildlifeSpecies {
        case .stag: self = .stag
        case .ibex: self = .ibex
        case .bear: self = .bear
        case .eagle: self = .eagle
        case .roostedBird: self = .roostedBird
        case .walkingBird: self = .walkingBird
        case .brachiosaurus: self = .brachiosaurus
        case .triceratops: self = .triceratops
        case .pterodactyl: self = .pterodactyl
        case .crow: self = .crow
        case .jay: self = .jay
        case .bluebird: self = .bluebird
        case .wren: self = .wren
        case .vulture: self = .vulture
        case .heron: self = .heron
        case .ibis: self = .ibis
        case .goose: self = .goose
        case .otter: self = .otter
        case .beaver: self = .beaver
        case .muskrat: self = .muskrat
        }
    }
}

/// Optional per-slot configuration in `assets.json` inside the Assets directory.
public struct AssetSlotConfig: Codable, Sendable {
    public var file: String?
    public var targetHeight: Float?
    public var yawDegrees: Float?
    public var yOffset: Float?
    public var hueVariation: Float?

    public init(
        file: String? = nil,
        targetHeight: Float? = nil,
        yawDegrees: Float? = nil,
        yOffset: Float? = nil,
        hueVariation: Float? = nil
    ) {
        self.file = file
        self.targetHeight = targetHeight
        self.yawDegrees = yawDegrees
        self.yOffset = yOffset
        self.hueVariation = hueVariation
    }
}

public struct ResolvedAssetEntry: Sendable {
    public let slot: AssetSlot
    public let url: URL
    public let targetHeight: Float
    public let yawDegrees: Float
    public let yOffset: Float
    public let hueVariation: Float
}

/// Discovers drop-in USDZ / glTF / GLB / OBJ assets across user and bundled directories.
public enum AssetCatalog {
    public static let supportedExtensions: [String] = ["usdz", "glb", "gltf", "usda", "usdc", "usd", "obj"]

    public static var userAssetsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("Ride/Assets", isDirectory: true)
    }

    public static var bundledAssetsDirectory: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Assets", isDirectory: true)
    }

    /// Resolves all available asset overrides from the given search directories (earlier directories win).
    public static func discoverAssets(searchDirectories: [URL]? = nil) -> [AssetSlot: ResolvedAssetEntry] {
        let dirs: [URL]
        if let custom = searchDirectories {
            dirs = custom
        } else {
            var defaults = [userAssetsDirectory]
            if let bundled = bundledAssetsDirectory {
                defaults.append(bundled)
            }
            dirs = defaults
        }

        var resolved: [AssetSlot: ResolvedAssetEntry] = [:]
        let fm = FileManager.default

        for dir in dirs {
            guard fm.fileExists(atPath: dir.path) else { continue }
            let manifest = loadManifest(in: dir)

            for slot in AssetSlot.allCases where resolved[slot] == nil {
                let cfg = manifest[slot.rawValue]
                if let customFile = cfg?.file {
                    let candidate = dir.appendingPathComponent(customFile).standardizedFileURL
                    // Prevent path traversal outside the assets directory
                    if candidate.path.hasPrefix(dir.standardizedFileURL.path + "/"),
                       fm.fileExists(atPath: candidate.path) {
                        resolved[slot] = makeEntry(slot: slot, url: candidate, cfg: cfg)
                        continue
                    }
                }
                for ext in supportedExtensions {
                    let candidate = dir.appendingPathComponent("\(slot.rawValue).\(ext)")
                    if fm.fileExists(atPath: candidate.path) {
                        resolved[slot] = makeEntry(slot: slot, url: candidate, cfg: cfg)
                        break
                    }
                }
            }
        }
        return resolved
    }

    private static func makeEntry(slot: AssetSlot, url: URL, cfg: AssetSlotConfig?) -> ResolvedAssetEntry {
        ResolvedAssetEntry(
            slot: slot,
            url: url,
            targetHeight: cfg?.targetHeight ?? slot.defaultTargetHeight,
            yawDegrees: cfg?.yawDegrees ?? 0.0,
            yOffset: cfg?.yOffset ?? 0.0,
            hueVariation: cfg?.hueVariation ?? slot.defaultHueVariation
        )
    }

    private static func loadManifest(in directory: URL) -> [String: AssetSlotConfig] {
        let url = directory.appendingPathComponent("assets.json")
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: AssetSlotConfig].self, from: data) else {
            return [:]
        }
        return decoded
    }
}
