import CoreGraphics
import Foundation
import ImageIO
import Metal

/// Bundled CC0 photographic PBR world surface materials packed into GPU mipmapped 2D texture arrays.
/// Slice indices match the `W_MAT_*` constants in `WorldTextures.metal`.
enum WorldPBRMaterial: Int, CaseIterable, Sendable {
    case asphalt = 0
    case gravel  = 1
    case grass   = 2
    case rock    = 3
    case snow    = 4
    case bark    = 5
    case masonry = 6

    var filePrefix: String {
        switch self {
        case .asphalt: return "asphalt"
        case .gravel:  return "gravel"
        case .grass:   return "grass"
        case .rock:    return "rock"
        case .snow:    return "snow"
        case .bark:    return "bark"
        case .masonry: return "masonry"
        }
    }

    /// Fallback RGBA8 pixel used if a bundled image cannot be decoded.
    var fallbackAlbedoRGBA: (UInt8, UInt8, UInt8, UInt8) {
        switch self {
        case .asphalt: return (92, 94, 98, 255)
        case .gravel:  return (138, 128, 114, 255)
        case .grass:   return (92, 118, 66, 255)
        case .rock:    return (118, 116, 114, 255)
        case .snow:    return (236, 240, 246, 255)
        case .bark:    return (96, 76, 58, 255)
        case .masonry: return (142, 136, 126, 255)
        }
    }

    /// Fallback ARM pixel (R = AO, G = Roughness, B = Metallic, A = 255).
    var fallbackArmRGBA: (UInt8, UInt8, UInt8, UInt8) {
        switch self {
        case .asphalt: return (255, 208, 0, 255)
        case .gravel:  return (255, 232, 0, 255)
        case .grass:   return (255, 224, 0, 255)
        case .rock:    return (255, 218, 0, 255)
        case .snow:    return (255, 168, 0, 255)
        case .bark:    return (255, 234, 0, 255)
        case .masonry: return (255, 226, 0, 255)
        }
    }
}

/// Bundled CC0 botanical alpha-cutout foliage PBR materials packed into GPU mipmapped 2D texture arrays.
/// Slice indices match the `F_MAT_*` constants in `WorldTextures.metal`.
enum FoliagePBRMaterial: Int, CaseIterable, Sendable {
    case conifer   = 0
    case deciduous = 1
    case shrub     = 2

    var filePrefix: String {
        switch self {
        case .conifer:   return "foliage_conifer"
        case .deciduous: return "foliage_deciduous"
        case .shrub:     return "foliage_shrub"
        }
    }

    var fallbackAlbedoRGBA: (UInt8, UInt8, UInt8, UInt8) {
        switch self {
        case .conifer:   return (62, 92, 46, 255)
        case .deciduous: return (78, 118, 48, 255)
        case .shrub:     return (72, 108, 46, 255)
        }
    }

    var fallbackArmRGBA: (UInt8, UInt8, UInt8, UInt8) {
        switch self {
        case .conifer:   return (235, 168, 0, 255)
        case .deciduous: return (235, 145, 0, 255)
        case .shrub:     return (235, 152, 0, 255)
        }
    }
}

/// Holds the mipmapped GPU-private 2D texture arrays powering photographic micro-surface detail across
/// roads, meadows, granite cliffs, snowfields, river boulders, tree bark, stone-arch bridges, AND
/// alpha-cutout botanical tree/shrub foliage (`foliageAlbedoArray`, `foliageNormalArray`, `foliageArmArray`).
final class WorldPBRTextureLibrary {
    static let targetResolution = 1024
    static let sliceCount = WorldPBRMaterial.allCases.count
    static let foliageSliceCount = FoliagePBRMaterial.allCases.count

    let albedoArray: MTLTexture
    let normalArray: MTLTexture
    let armArray: MTLTexture
    let foliageAlbedoArray: MTLTexture
    let foliageNormalArray: MTLTexture
    let foliageArmArray: MTLTexture
    let loadedSliceCount: Int
    let loadedFoliageSliceCount: Int
    let textureResolution: Int

    init(device: MTLDevice, commandQueue: MTLCommandQueue, texturesDirectory: URL? = nil) {
        let dir = texturesDirectory ?? Self.locateTexturesDirectory()
        let count = Self.sliceCount
        let fCount = Self.foliageSliceCount
        let res = (dir != nil) ? Self.targetResolution : 1
        let mipCount = max(1, Int(floor(log2(Double(res)))) + 1)

        func makeDescriptor(pixelFormat: MTLPixelFormat, arrayLength: Int, storage: MTLStorageMode, mipmapped: Bool) -> MTLTextureDescriptor {
            let d = MTLTextureDescriptor()
            d.textureType = .type2DArray
            d.pixelFormat = pixelFormat
            d.width = res
            d.height = res
            d.arrayLength = arrayLength
            d.mipmapLevelCount = mipmapped ? mipCount : 1
            d.storageMode = storage
            d.usage = [.shaderRead]
            return d
        }

        // Staging textures (.shared, single mip 0) receive CPU-decoded RGBA8 bytes,
        // then a single GPU blit copies all slices into GPU-private mipmapped arrays and generates hardware mips.
        let stageAlbedo = device.makeTexture(descriptor: makeDescriptor(pixelFormat: .rgba8Unorm_srgb, arrayLength: count, storage: .shared, mipmapped: false))!
        let stageNormal = device.makeTexture(descriptor: makeDescriptor(pixelFormat: .rgba8Unorm, arrayLength: count, storage: .shared, mipmapped: false))!
        let stageArm    = device.makeTexture(descriptor: makeDescriptor(pixelFormat: .rgba8Unorm, arrayLength: count, storage: .shared, mipmapped: false))!

        let gpuAlbedo = device.makeTexture(descriptor: makeDescriptor(pixelFormat: .rgba8Unorm_srgb, arrayLength: count, storage: .private, mipmapped: true))!
        let gpuNormal = device.makeTexture(descriptor: makeDescriptor(pixelFormat: .rgba8Unorm, arrayLength: count, storage: .private, mipmapped: true))!
        let gpuArm    = device.makeTexture(descriptor: makeDescriptor(pixelFormat: .rgba8Unorm, arrayLength: count, storage: .private, mipmapped: true))!
        gpuAlbedo.label = "WorldPBR.AlbedoArray"
        gpuNormal.label = "WorldPBR.NormalArray"
        gpuArm.label = "WorldPBR.ARMArray"

        let stageFolAlbedo = device.makeTexture(descriptor: makeDescriptor(pixelFormat: .rgba8Unorm_srgb, arrayLength: fCount, storage: .shared, mipmapped: false))!
        let stageFolNormal = device.makeTexture(descriptor: makeDescriptor(pixelFormat: .rgba8Unorm, arrayLength: fCount, storage: .shared, mipmapped: false))!
        let stageFolArm    = device.makeTexture(descriptor: makeDescriptor(pixelFormat: .rgba8Unorm, arrayLength: fCount, storage: .shared, mipmapped: false))!

        let gpuFolAlbedo = device.makeTexture(descriptor: makeDescriptor(pixelFormat: .rgba8Unorm_srgb, arrayLength: fCount, storage: .private, mipmapped: true))!
        let gpuFolNormal = device.makeTexture(descriptor: makeDescriptor(pixelFormat: .rgba8Unorm, arrayLength: fCount, storage: .private, mipmapped: true))!
        let gpuFolArm    = device.makeTexture(descriptor: makeDescriptor(pixelFormat: .rgba8Unorm, arrayLength: fCount, storage: .private, mipmapped: true))!
        gpuFolAlbedo.label = "FoliagePBR.AlbedoArray"
        gpuFolNormal.label = "FoliagePBR.NormalArray"
        gpuFolArm.label = "FoliagePBR.ARMArray"

        let bytesPerRow = res * 4
        let byteCount = bytesPerRow * res
        let region = MTLRegionMake2D(0, 0, res, res)
        var loadedSlices = 0
        var loadedFoliageSlices = 0

        for mat in WorldPBRMaterial.allCases {
            let slice = mat.rawValue
            var sliceOK = true

            if let dir, res > 1 {
                let albedoURL = dir.appendingPathComponent("\(mat.filePrefix)_albedo.jpg")
                let normalURL = dir.appendingPathComponent("\(mat.filePrefix)_normal.jpg")
                let armURL    = dir.appendingPathComponent("\(mat.filePrefix)_arm.jpg")

                if let pixels = Self.decodeRGBA8(url: albedoURL, width: res, height: res, isSRGBColor: true) {
                    pixels.withUnsafeBytes { ptr in
                        stageAlbedo.replace(region: region, mipmapLevel: 0, slice: slice, withBytes: ptr.baseAddress!, bytesPerRow: bytesPerRow, bytesPerImage: byteCount)
                    }
                } else {
                    sliceOK = false
                    Self.fillSolid(texture: stageAlbedo, slice: slice, width: res, height: res, rgba: mat.fallbackAlbedoRGBA)
                }

                if let pixels = Self.decodeRGBA8(url: normalURL, width: res, height: res, isSRGBColor: false) {
                    pixels.withUnsafeBytes { ptr in
                        stageNormal.replace(region: region, mipmapLevel: 0, slice: slice, withBytes: ptr.baseAddress!, bytesPerRow: bytesPerRow, bytesPerImage: byteCount)
                    }
                } else {
                    sliceOK = false
                    Self.fillSolid(texture: stageNormal, slice: slice, width: res, height: res, rgba: (128, 128, 255, 255))
                }

                if let pixels = Self.decodeRGBA8(url: armURL, width: res, height: res, isSRGBColor: false) {
                    pixels.withUnsafeBytes { ptr in
                        stageArm.replace(region: region, mipmapLevel: 0, slice: slice, withBytes: ptr.baseAddress!, bytesPerRow: bytesPerRow, bytesPerImage: byteCount)
                    }
                } else {
                    sliceOK = false
                    Self.fillSolid(texture: stageArm, slice: slice, width: res, height: res, rgba: mat.fallbackArmRGBA)
                }
            } else {
                sliceOK = false
                Self.fillSolid(texture: stageAlbedo, slice: slice, width: res, height: res, rgba: mat.fallbackAlbedoRGBA)
                Self.fillSolid(texture: stageNormal, slice: slice, width: res, height: res, rgba: (128, 128, 255, 255))
                Self.fillSolid(texture: stageArm, slice: slice, width: res, height: res, rgba: mat.fallbackArmRGBA)
            }

            if sliceOK {
                loadedSlices += 1
            }
        }

        for fMat in FoliagePBRMaterial.allCases {
            let slice = fMat.rawValue
            var sliceOK = true

            if let dir, res > 1 {
                let albedoURL = dir.appendingPathComponent("\(fMat.filePrefix)_albedo.png")
                let normalURL = dir.appendingPathComponent("\(fMat.filePrefix)_normal.png")
                let armURL    = dir.appendingPathComponent("\(fMat.filePrefix)_arm.png")

                // Preserve straight (non-premultiplied) RGB edge-bleed dilation on transparent cutout pixels!
                if let pixels = Self.decodeRGBA8(url: albedoURL, width: res, height: res, isSRGBColor: true, preserveStraightAlpha: true) {
                    pixels.withUnsafeBytes { ptr in
                        stageFolAlbedo.replace(region: region, mipmapLevel: 0, slice: slice, withBytes: ptr.baseAddress!, bytesPerRow: bytesPerRow, bytesPerImage: byteCount)
                    }
                } else {
                    sliceOK = false
                    Self.fillSolid(texture: stageFolAlbedo, slice: slice, width: res, height: res, rgba: fMat.fallbackAlbedoRGBA)
                }

                if let pixels = Self.decodeRGBA8(url: normalURL, width: res, height: res, isSRGBColor: false) {
                    pixels.withUnsafeBytes { ptr in
                        stageFolNormal.replace(region: region, mipmapLevel: 0, slice: slice, withBytes: ptr.baseAddress!, bytesPerRow: bytesPerRow, bytesPerImage: byteCount)
                    }
                } else {
                    sliceOK = false
                    Self.fillSolid(texture: stageFolNormal, slice: slice, width: res, height: res, rgba: (128, 128, 255, 255))
                }

                if let pixels = Self.decodeRGBA8(url: armURL, width: res, height: res, isSRGBColor: false) {
                    pixels.withUnsafeBytes { ptr in
                        stageFolArm.replace(region: region, mipmapLevel: 0, slice: slice, withBytes: ptr.baseAddress!, bytesPerRow: bytesPerRow, bytesPerImage: byteCount)
                    }
                } else {
                    sliceOK = false
                    Self.fillSolid(texture: stageFolArm, slice: slice, width: res, height: res, rgba: fMat.fallbackArmRGBA)
                }
            } else {
                sliceOK = false
                Self.fillSolid(texture: stageFolAlbedo, slice: slice, width: res, height: res, rgba: fMat.fallbackAlbedoRGBA)
                Self.fillSolid(texture: stageFolNormal, slice: slice, width: res, height: res, rgba: (128, 128, 255, 255))
                Self.fillSolid(texture: stageFolArm, slice: slice, width: res, height: res, rgba: fMat.fallbackArmRGBA)
            }

            if sliceOK {
                loadedFoliageSlices += 1
            }
        }

        if let cmd = commandQueue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() {
            let size = MTLSize(width: res, height: res, depth: 1)
            let zero = MTLOrigin(x: 0, y: 0, z: 0)
            for slice in 0..<count {
                blit.copy(from: stageAlbedo, sourceSlice: slice, sourceLevel: 0, sourceOrigin: zero, sourceSize: size,
                          to: gpuAlbedo, destinationSlice: slice, destinationLevel: 0, destinationOrigin: zero)
                blit.copy(from: stageNormal, sourceSlice: slice, sourceLevel: 0, sourceOrigin: zero, sourceSize: size,
                          to: gpuNormal, destinationSlice: slice, destinationLevel: 0, destinationOrigin: zero)
                blit.copy(from: stageArm, sourceSlice: slice, sourceLevel: 0, sourceOrigin: zero, sourceSize: size,
                          to: gpuArm, destinationSlice: slice, destinationLevel: 0, destinationOrigin: zero)
            }
            for slice in 0..<fCount {
                blit.copy(from: stageFolAlbedo, sourceSlice: slice, sourceLevel: 0, sourceOrigin: zero, sourceSize: size,
                          to: gpuFolAlbedo, destinationSlice: slice, destinationLevel: 0, destinationOrigin: zero)
                blit.copy(from: stageFolNormal, sourceSlice: slice, sourceLevel: 0, sourceOrigin: zero, sourceSize: size,
                          to: gpuFolNormal, destinationSlice: slice, destinationLevel: 0, destinationOrigin: zero)
                blit.copy(from: stageFolArm, sourceSlice: slice, sourceLevel: 0, sourceOrigin: zero, sourceSize: size,
                          to: gpuFolArm, destinationSlice: slice, destinationLevel: 0, destinationOrigin: zero)
            }
            if mipCount > 1 {
                blit.generateMipmaps(for: gpuAlbedo)
                blit.generateMipmaps(for: gpuNormal)
                blit.generateMipmaps(for: gpuArm)
                blit.generateMipmaps(for: gpuFolAlbedo)
                blit.generateMipmaps(for: gpuFolNormal)
                blit.generateMipmaps(for: gpuFolArm)
            }
            blit.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
        }

        self.albedoArray = gpuAlbedo
        self.normalArray = gpuNormal
        self.armArray = gpuArm
        self.foliageAlbedoArray = gpuFolAlbedo
        self.foliageNormalArray = gpuFolNormal
        self.foliageArmArray = gpuFolArm
        self.loadedSliceCount = loadedSlices
        self.loadedFoliageSliceCount = loadedFoliageSlices
        self.textureResolution = res
    }

    /// Safely resolves the bundled `Textures/` directory across `Ride.app`, `.build/release/Ride`,
    /// and `swift test` without ever trapping via SwiftPM's `Bundle.module` `fatalError`.
    static func locateTexturesDirectory() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        func appendBundleSearchPaths(for bundle: Bundle) {
            if let resURL = bundle.resourceURL {
                candidates.append(resURL.appendingPathComponent("Textures", isDirectory: true))
                if let nested = Bundle(url: resURL.appendingPathComponent("Ride_Ride.bundle", isDirectory: true))?.resourceURL {
                    candidates.append(nested.appendingPathComponent("Textures", isDirectory: true))
                }
            }
            if let sibling = Bundle(url: bundle.bundleURL.appendingPathComponent("Ride_Ride.bundle", isDirectory: true))?.resourceURL {
                candidates.append(sibling.appendingPathComponent("Textures", isDirectory: true))
            }
            let parentDir = bundle.bundleURL.deletingLastPathComponent()
            if let parentBundle = Bundle(url: parentDir.appendingPathComponent("Ride_Ride.bundle", isDirectory: true))?.resourceURL {
                candidates.append(parentBundle.appendingPathComponent("Textures", isDirectory: true))
            }
            candidates.append(parentDir.appendingPathComponent("Textures", isDirectory: true))
        }

        appendBundleSearchPaths(for: Bundle.main)
        appendBundleSearchPaths(for: Bundle(for: WorldPBRTextureLibrary.self))

        if let exeDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            if let exeBundle = Bundle(url: exeDir.appendingPathComponent("Ride_Ride.bundle", isDirectory: true))?.resourceURL {
                candidates.append(exeBundle.appendingPathComponent("Textures", isDirectory: true))
            }
            candidates.append(exeDir.appendingPathComponent("Textures", isDirectory: true))
        }

        for bundle in Bundle.allBundles {
            appendBundleSearchPaths(for: bundle)
        }

        for url in candidates {
            if fm.fileExists(atPath: url.appendingPathComponent("asphalt_albedo.jpg").path) {
                return url
            }
        }

        return nil
    }

    /// Decodes a JPEG/PNG file into tightly packed RGBA8 bytes (`width * height * 4`).
    /// - For linear data maps (`normal`, `arm`), preserves raw encoded channel values by matching
    ///   the source image's own RGB color space (avoiding accidental gamma conversion).
    /// - When `preserveStraightAlpha` is true, copies non-premultiplied RGBA8 PNG bytes verbatim
    ///   so transparent-border RGB edge-bleed dilation survives hardware mipmap generation without dark halos.
    private static func decodeRGBA8(
        url: URL,
        width: Int,
        height: Int,
        isSRGBColor: Bool,
        preserveStraightAlpha: Bool = false
    ) -> [UInt8]? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }

        let bytesPerRow = width * 4
        let byteOrder = cgImage.bitmapInfo.intersection(.byteOrderMask)
        let isRGBAOrder = (byteOrder == [] || byteOrder == .byteOrder32Big)
        let isMatchingSRGB = (!isSRGBColor || cgImage.colorSpace?.name == CGColorSpace.sRGB)
        if preserveStraightAlpha,
           isRGBAOrder,
           isMatchingSRGB,
           cgImage.width == width,
           cgImage.height == height,
           cgImage.bitsPerComponent == 8,
           cgImage.bitsPerPixel == 32,
           cgImage.alphaInfo == .last,
           let cfData = cgImage.dataProvider?.data,
           let rawPtr = CFDataGetBytePtr(cfData) {
            let srcRowBytes = cgImage.bytesPerRow
            if CFDataGetLength(cfData) >= srcRowBytes * height && srcRowBytes >= bytesPerRow {
                var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
                pixels.withUnsafeMutableBytes { dstBuf in
                    guard let dstBase = dstBuf.baseAddress else { return }
                    for y in 0..<height {
                        memcpy(dstBase.advanced(by: y * bytesPerRow), rawPtr.advanced(by: y * srcRowBytes), bytesPerRow)
                    }
                }
                return pixels
            }
        }

        let colorSpace: CGColorSpace
        if isSRGBColor {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        } else if let imgCS = cgImage.colorSpace, imgCS.model == .rgb {
            // Matching the source RGB color space produces an identity transfer so linear
            // normal-map and ARM bytes are never gamma-altered during rasterization.
            colorSpace = imgCS
        } else {
            colorSpace = CGColorSpaceCreateDeviceRGB()
        }

        var pixels = [UInt8](repeating: preserveStraightAlpha ? 0 : 255, count: width * height * 4)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let ok = pixels.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let ctx = CGContext(
                data: rawBuf.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                return false
            }
            ctx.interpolationQuality = .high
            ctx.setBlendMode(.copy)
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }

        if preserveStraightAlpha {
            for i in stride(from: 0, to: pixels.count, by: 4) {
                let a = Int(pixels[i + 3])
                if a > 0 && a < 255 {
                    pixels[i]     = UInt8(min(255, Int(pixels[i])     * 255 / a))
                    pixels[i + 1] = UInt8(min(255, Int(pixels[i + 1]) * 255 / a))
                    pixels[i + 2] = UInt8(min(255, Int(pixels[i + 2]) * 255 / a))
                }
            }
        }
        return pixels
    }

    private static func fillSolid(
        texture: MTLTexture,
        slice: Int,
        width: Int,
        height: Int,
        rgba: (UInt8, UInt8, UInt8, UInt8)
    ) {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            pixels[i]     = rgba.0
            pixels[i + 1] = rgba.1
            pixels[i + 2] = rgba.2
            pixels[i + 3] = rgba.3
        }
        let region = MTLRegionMake2D(0, 0, width, height)
        pixels.withUnsafeBytes { ptr in
            texture.replace(
                region: region,
                mipmapLevel: 0,
                slice: slice,
                withBytes: ptr.baseAddress!,
                bytesPerRow: width * 4,
                bytesPerImage: pixels.count
            )
        }
    }
}
