import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Metal
import simd

/// How the rider's raglan jersey sleeves are textured when a custom jersey photo is active.
public enum CustomJerseySleeveMode: Int, CaseIterable, Identifiable, Codable, Sendable {
    case fromShoulders = 0
    case fromPhotoSleeves = 1
    case solidColor = 2

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .fromShoulders: return "Match Shoulders"
        case .fromPhotoSleeves: return "Photo Sleeves"
        case .solidColor: return "Solid Color"
        }
    }

    public var subtitle: String {
        switch self {
        case .fromShoulders: return "Samples the upper shoulder fabric inside the torso frame (no background bleed)"
        case .fromPhotoSleeves: return "Samples the flat-lay sleeves extending outside the upper-left & upper-right of the torso frame"
        case .solidColor: return "Fills both sleeves with a clean solid color"
        }
    }
}

/// Persisted framing and appearance settings for a user-supplied cycling jersey photo.
public struct CustomJerseySettings: Equatable, Codable, Sendable {
    public var isEnabled: Bool
    /// Photo scale multiplier relative to fitting the torso frame (1.0 = fits torso frame height).
    public var zoom: Double
    /// Horizontal pan offset in torso-frame width units (+ moves photo right inside the frame).
    public var offsetX: Double
    /// Vertical pan offset in torso-frame height units (+ moves photo down inside the frame).
    public var offsetY: Double
    /// Clockwise rotation in degrees (supports both 90-degree turns and fine straightening).
    public var rotationDegrees: Double
    public var flipHorizontal: Bool
    public var sleeveMode: CustomJerseySleeveMode
    public var sleeveRed: Double
    public var sleeveGreen: Double
    public var sleeveBlue: Double
    /// Photographic exposure bias (-0.25 ... +0.25 -> ±0.5 EV) to match indoor phone photos to outdoor sunlight.
    public var brightness: Double
    /// Saturation multiplier (0.60 ... 1.50).
    public var saturation: Double

    public static let `default` = CustomJerseySettings()

    public init(
        isEnabled: Bool = false,
        zoom: Double = 1.0,
        offsetX: Double = 0.0,
        offsetY: Double = 0.0,
        rotationDegrees: Double = 0.0,
        flipHorizontal: Bool = false,
        sleeveMode: CustomJerseySleeveMode = .fromShoulders,
        sleeveRed: Double = 0.16,
        sleeveGreen: Double = 0.18,
        sleeveBlue: Double = 0.22,
        brightness: Double = 0.0,
        saturation: Double = 1.0
    ) {
        self.isEnabled = isEnabled
        self.zoom = zoom
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.rotationDegrees = rotationDegrees
        self.flipHorizontal = flipHorizontal
        self.sleeveMode = sleeveMode
        self.sleeveRed = sleeveRed
        self.sleeveGreen = sleeveGreen
        self.sleeveBlue = sleeveBlue
        self.brightness = brightness
        self.saturation = saturation
    }

    /// Returns a copy with all numeric fields clamped to safe ranges.
    public func clamped() -> CustomJerseySettings {
        var copy = self
        copy.zoom = max(0.45, min(4.0, copy.zoom.isFinite ? copy.zoom : 1.0))
        copy.offsetX = max(-1.5, min(1.5, copy.offsetX.isFinite ? copy.offsetX : 0.0))
        copy.offsetY = max(-1.5, min(1.5, copy.offsetY.isFinite ? copy.offsetY : 0.0))
        var rot = copy.rotationDegrees.isFinite ? copy.rotationDegrees : 0.0
        rot = rot.truncatingRemainder(dividingBy: 360.0)
        if rot > 180.0 { rot -= 360.0 }
        if rot < -180.0 { rot += 360.0 }
        copy.rotationDegrees = rot
        copy.sleeveRed = max(0.0, min(1.0, copy.sleeveRed.isFinite ? copy.sleeveRed : 0.16))
        copy.sleeveGreen = max(0.0, min(1.0, copy.sleeveGreen.isFinite ? copy.sleeveGreen : 0.18))
        copy.sleeveBlue = max(0.0, min(1.0, copy.sleeveBlue.isFinite ? copy.sleeveBlue : 0.22))
        copy.brightness = max(-0.30, min(0.30, copy.brightness.isFinite ? copy.brightness : 0.0))
        copy.saturation = max(0.50, min(1.60, copy.saturation.isFinite ? copy.saturation : 1.0))
        return copy
    }
}

/// Shared UV atlas geometry for the baked 1024x1024 custom jersey texture.
/// Both `RiderMeshBuilder` (UV assignment) and `CustomJerseyTextureBuilder` (CPU baking) reference
/// these exact pixel rects so logos, stripes, and sleeves stay aspect-accurate with zero mipmap bleed.
public enum CustomJerseyAtlas {
    public static let atlasSize: Int = 1024

    // Torso panel: 640 x 744 px (aspect ratio 0.860, matching physical cyclist back width/height!)
    // Surrounded by a 32 px extruded border on all sides so mipmaps never bleed across regions.
    public static let torsoOriginX: Int = 32
    public static let torsoOriginY: Int = 32
    public static let torsoWidth: Int = 640
    public static let torsoHeight: Int = 744
    public static let torsoBleed: Int = 32

    /// Physical aspect ratio (width / height) of the jersey back torso guide & baked panel.
    public static let torsoAspectRatio: CGFloat = CGFloat(torsoWidth) / CGFloat(torsoHeight)

    // Left & right raglan sleeve panels on the right side of the atlas (each 256 x 432 px with 24 px bleed)
    public static let sleeveOriginX: Int = 736
    public static let sleeveWidth: Int = 256
    public static let sleeveHeight: Int = 432
    public static let sleeveBleed: Int = 24
    public static let leftSleeveOriginY: Int = 32
    public static let rightSleeveOriginY: Int = 528

    /// Maps normalized torso coordinates (`uNorm` 0 = left seam .. 0.5 = center back .. 1 = right seam,
    /// `vNorm` 0 = collar .. 1 = elastic hem) into Metal atlas UVs (`v = 0` at top of texture).
    public static func torsoUV(uNorm: Float, vNorm: Float) -> SIMD2<Float> {
        let s = Float(atlasSize)
        let u = (Float(torsoOriginX) + max(0.0, min(1.0, uNorm)) * Float(torsoWidth)) / s
        let v = (Float(torsoOriginY) + max(0.0, min(1.0, vNorm)) * Float(torsoHeight)) / s
        return SIMD2<Float>(u, v)
    }

    /// Maps normalized raglan sleeve coordinates (`side < 0` = left sleeve, `side > 0` = right sleeve;
    /// `uNorm` 0..1 around sleeve, `vNorm` 0 = shoulder .. 1 = cuff) into Metal atlas UVs.
    public static func sleeveUV(side: Float, uNorm: Float, vNorm: Float) -> SIMD2<Float> {
        let s = Float(atlasSize)
        let originY = (side < 0) ? leftSleeveOriginY : rightSleeveOriginY
        let u = (Float(sleeveOriginX) + max(0.0, min(1.0, uNorm)) * Float(sleeveWidth)) / s
        let v = (Float(originY) + max(0.0, min(1.0, vNorm)) * Float(sleeveHeight)) / s
        return SIMD2<Float>(u, v)
    }
}

/// Decodes user jersey photos (including EXIF-oriented iPhone HEIC/JPEG and transparent PNG cutouts),
/// bakes the aligned 1024x1024 torso + sleeve atlas, and uploads mipmapped sRGB Metal textures.
public enum CustomJerseyTextureBuilder {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    public enum ImportError: LocalizedError {
        case unreadableImage
        case encodeFailed

        public var errorDescription: String? {
            switch self {
            case .unreadableImage:
                return "Could not decode that image. Try a JPEG, PNG, or HEIC photo of your jersey."
            case .encodeFailed:
                return "Could not save the processed jersey image."
            }
        }
    }

    /// Loads an image from disk while respecting EXIF orientation and downscaling huge camera photos to `maxDimension`.
    public static func loadOrientedImage(from url: URL, maxDimension: Int = 1536) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ImportError.unreadableImage
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension
        ]
        if let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
            return thumb
        }
        guard let full = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw ImportError.unreadableImage
        }
        return full
    }

    /// Persists an oriented CGImage as PNG so transparent cutout product photos retain their alpha across launches.
    public static func savePNG(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw ImportError.encodeFailed
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw ImportError.encodeFailed
        }
    }

    /// Samples an average opaque color from the upper torso/shoulder area to seed the solid sleeve color.
    /// Ignores transparent pixels and un-premultiplies alpha so transparent PNGs aren't darkened.
    public static func sampleRepresentativeColor(from image: CGImage) -> (r: Double, g: Double, b: Double) {
        let w = 64
        let h = 64
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return (0.18, 0.22, 0.28)
        }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        var rSum = 0.0, gSum = 0.0, bSum = 0.0, count = 0.0
        for y in 14..<30 {
            for x in 18..<46 {
                let idx = (y * w + x) * 4
                let a = Double(rgba[idx + 3]) / 255.0
                guard a > 0.5 else { continue }
                rSum += min(1.0, (Double(rgba[idx]) / 255.0) / a)
                gSum += min(1.0, (Double(rgba[idx + 1]) / 255.0) / a)
                bSum += min(1.0, (Double(rgba[idx + 2]) / 255.0) / a)
                count += 1.0
            }
        }
        guard count > 0 else { return (0.18, 0.22, 0.28) }
        return (rSum / count, gSum / count, bSum / count)
    }

    /// Renders a cropped panel from `source` using the exact framing transform shared with the SwiftUI fit editor.
    /// - Parameters:
    ///   - source: Pre-color-adjusted (or raw) source `CGImage`.
    ///   - settings: Framing and appearance settings.
    ///   - regionInTorsoFrame: Rectangle in torso-frame normalized coordinates where `(0,0)` is top-left
    ///     of the jersey torso guide and `(1,1)` is bottom-right.
    ///   - outputQuarterTurns: Optional post-rotation of the output panel in 90° clockwise steps
    ///     (`-1` rotates left-sleeve `maxX` shoulder to top and `minX` cuff to bottom; `+1` rotates right-sleeve
    ///     `minX` shoulder to top and `maxX` cuff to bottom).
    ///   - applyColorAdjustment: Set false when `source` has already been color-adjusted once for the whole atlas.
    public static func renderFramedRegion(
        source: CGImage,
        settings rawSettings: CustomJerseySettings,
        regionInTorsoFrame: CGRect,
        outputWidth: Int,
        outputHeight: Int,
        outputQuarterTurns: Int = 0,
        applyColorAdjustment: Bool = true
    ) -> [UInt8]? {
        let settings = rawSettings.clamped()
        guard outputWidth > 0, outputHeight > 0 else { return nil }

        let workingSource = applyColorAdjustment
            ? applyColorAdjustments(to: source, brightness: settings.brightness, saturation: settings.saturation)
            : source

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: outputWidth * outputHeight * 4)

        guard let ctx = CGContext(
            data: &pixels,
            width: outputWidth,
            height: outputHeight,
            bitsPerComponent: 8,
            bytesPerRow: outputWidth * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        // Fill neutral base in exact sRGB color space (matches `solidPixels` and fills transparent cutouts cleanly)
        if let fillCG = CGColor(
            colorSpace: colorSpace,
            components: [CGFloat(settings.sleeveRed), CGFloat(settings.sleeveGreen), CGFloat(settings.sleeveBlue), 1.0]
        ) {
            ctx.setFillColor(fillCG)
            ctx.fill(CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight))
        }
        ctx.interpolationQuality = .high

        // Work in top-left origin coordinates matching SwiftUI & Metal texture space
        ctx.translateBy(x: 0, y: CGFloat(outputHeight))
        ctx.scaleBy(x: 1, y: -1)

        // Optional quarter-turn rotation of the output panel (used for horizontal flat-lay sleeves -> shoulder-to-cuff V axis!)
        let qTurns = ((outputQuarterTurns % 4) + 4) % 4
        if qTurns != 0 {
            ctx.translateBy(x: CGFloat(outputWidth) * 0.5, y: CGFloat(outputHeight) * 0.5)
            ctx.rotate(by: CGFloat(qTurns) * (.pi * 0.5))
            if qTurns == 1 || qTurns == 3 {
                ctx.translateBy(x: -CGFloat(outputHeight) * 0.5, y: -CGFloat(outputWidth) * 0.5)
            } else {
                ctx.translateBy(x: -CGFloat(outputWidth) * 0.5, y: -CGFloat(outputHeight) * 0.5)
            }
        }
        let logicalW = (qTurns == 1 || qTurns == 3) ? CGFloat(outputHeight) : CGFloat(outputWidth)
        let logicalH = (qTurns == 1 || qTurns == 3) ? CGFloat(outputWidth) : CGFloat(outputHeight)

        // Map `regionInTorsoFrame` (top-left origin, 0..1 = torso guide) onto `(0,0)...(logicalW, logicalH)`
        let scaleToOutX = logicalW / max(1e-4, regionInTorsoFrame.width)
        let scaleToOutY = logicalH / max(1e-4, regionInTorsoFrame.height)
        ctx.scaleBy(x: scaleToOutX, y: scaleToOutY)
        ctx.translateBy(x: -regionInTorsoFrame.minX, y: -regionInTorsoFrame.minY)

        // Apply user pan, rotation, flip, and zoom in exact lockstep with CustomJerseyEditorView
        let torsoAspect = CustomJerseyAtlas.torsoAspectRatio
        ctx.translateBy(x: 0.5 + CGFloat(settings.offsetX), y: 0.5 + CGFloat(settings.offsetY))
        ctx.scaleBy(x: 1.0 / torsoAspect, y: 1.0)
        ctx.rotate(by: CGFloat(settings.rotationDegrees * .pi / 180.0))
        if settings.flipHorizontal {
            ctx.scaleBy(x: -1.0, y: 1.0)
        }

        let srcW = max(1.0, CGFloat(workingSource.width))
        let srcH = max(1.0, CGFloat(workingSource.height))
        let drawH = CGFloat(settings.zoom)
        let drawW = drawH * (srcW / srcH)

        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.draw(workingSource, in: CGRect(x: -drawW * 0.5, y: -drawH * 0.5, width: drawW, height: drawH))

        return pixels
    }

    /// Bakes the full 1024x1024 RGBA8 sRGB jersey atlas (torso + left/right sleeves + edge-clamped bleed borders).
    public static func bakeAtlasRGBA(source: CGImage, settings rawSettings: CustomJerseySettings) -> [UInt8]? {
        let settings = rawSettings.clamped()
        let size = CustomJerseyAtlas.atlasSize
        var atlas = [UInt8](repeating: 255, count: size * size * 4)

        // Run optional CoreImage exposure/saturation pass ONCE per bake (and skip completely when neutral!)
        let adjustedSource = applyColorAdjustments(to: source, brightness: settings.brightness, saturation: settings.saturation)

        // 1. Torso panel (0..1 x 0..1 in torso frame)
        guard let torsoPixels = renderFramedRegion(
            source: adjustedSource,
            settings: settings,
            regionInTorsoFrame: CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0),
            outputWidth: CustomJerseyAtlas.torsoWidth,
            outputHeight: CustomJerseyAtlas.torsoHeight,
            outputQuarterTurns: 0,
            applyColorAdjustment: false
        ) else {
            return nil
        }
        blitWithExtrudedBleed(
            src: torsoPixels,
            srcW: CustomJerseyAtlas.torsoWidth,
            srcH: CustomJerseyAtlas.torsoHeight,
            into: &atlas,
            dstSize: size,
            dstX: CustomJerseyAtlas.torsoOriginX,
            dstY: CustomJerseyAtlas.torsoOriginY,
            bleed: CustomJerseyAtlas.torsoBleed
        )

        // 2. Left & Right raglan sleeve panels
        let sw = CustomJerseyAtlas.sleeveWidth
        let sh = CustomJerseyAtlas.sleeveHeight
        let leftPixels: [UInt8]
        let rightPixels: [UInt8]

        switch settings.sleeveMode {
        case .fromShoulders:
            // Sample upper-left and upper-right shoulder fabric strictly INSIDE the framed torso (zero background bleed!)
            leftPixels = renderFramedRegion(
                source: adjustedSource,
                settings: settings,
                regionInTorsoFrame: CGRect(x: 0.03, y: 0.08, width: 0.24, height: 0.36),
                outputWidth: sw,
                outputHeight: sh,
                outputQuarterTurns: 0,
                applyColorAdjustment: false
            ) ?? solidPixels(width: sw, height: sh, r: settings.sleeveRed, g: settings.sleeveGreen, b: settings.sleeveBlue)
            rightPixels = renderFramedRegion(
                source: adjustedSource,
                settings: settings,
                regionInTorsoFrame: CGRect(x: 0.73, y: 0.08, width: 0.24, height: 0.36),
                outputWidth: sw,
                outputHeight: sh,
                outputQuarterTurns: 0,
                applyColorAdjustment: false
            ) ?? solidPixels(width: sw, height: sh, r: settings.sleeveRed, g: settings.sleeveGreen, b: settings.sleeveBlue)

        case .fromPhotoSleeves:
            // Flat-lay sleeves extend horizontally away from the torso shoulders!
            // Rotate left sleeve -90 deg (shoulder at maxX -> top v=0; cuff at minX -> bottom v=1)
            // and right sleeve +90 deg (shoulder at minX -> top v=0; cuff at maxX -> bottom v=1)
            // so sleeve stripes & cuff bands wrap cleanly around the cyclist's biceps!
            leftPixels = renderFramedRegion(
                source: adjustedSource,
                settings: settings,
                regionInTorsoFrame: CGRect(x: -0.34, y: 0.06, width: 0.32, height: 0.34),
                outputWidth: sw,
                outputHeight: sh,
                outputQuarterTurns: -1,
                applyColorAdjustment: false
            ) ?? solidPixels(width: sw, height: sh, r: settings.sleeveRed, g: settings.sleeveGreen, b: settings.sleeveBlue)
            rightPixels = renderFramedRegion(
                source: adjustedSource,
                settings: settings,
                regionInTorsoFrame: CGRect(x: 1.02, y: 0.06, width: 0.32, height: 0.34),
                outputWidth: sw,
                outputHeight: sh,
                outputQuarterTurns: 1,
                applyColorAdjustment: false
            ) ?? solidPixels(width: sw, height: sh, r: settings.sleeveRed, g: settings.sleeveGreen, b: settings.sleeveBlue)

        case .solidColor:
            let solid = solidPixels(width: sw, height: sh, r: settings.sleeveRed, g: settings.sleeveGreen, b: settings.sleeveBlue)
            leftPixels = solid
            rightPixels = solid
        }

        blitWithExtrudedBleed(
            src: leftPixels,
            srcW: sw,
            srcH: sh,
            into: &atlas,
            dstSize: size,
            dstX: CustomJerseyAtlas.sleeveOriginX,
            dstY: CustomJerseyAtlas.leftSleeveOriginY,
            bleed: CustomJerseyAtlas.sleeveBleed
        )
        blitWithExtrudedBleed(
            src: rightPixels,
            srcW: sw,
            srcH: sh,
            into: &atlas,
            dstSize: size,
            dstX: CustomJerseyAtlas.sleeveOriginX,
            dstY: CustomJerseyAtlas.rightSleeveOriginY,
            bleed: CustomJerseyAtlas.sleeveBleed
        )

        return atlas
    }

    /// Builds a mipmapped sRGB `MTLTexture` ready for binding at fragment slot 7.
    /// Submits the GPU copy + mipmap blit asynchronously on `commandQueue` (same queue orders it ahead of subsequent renders).
    public static func buildTexture(
        device: MTLDevice,
        commandQueue: MTLCommandQueue,
        source: CGImage,
        settings: CustomJerseySettings
    ) -> MTLTexture? {
        guard let rgba = bakeAtlasRGBA(source: source, settings: settings) else { return nil }
        return uploadAtlasRGBA(rgba, device: device, commandQueue: commandQueue)
    }

    /// Uploads pre-baked 1024x1024 RGBA8 atlas bytes to a private mipmapped sRGB `MTLTexture`.
    public static func uploadAtlasRGBA(
        _ rgba: [UInt8],
        device: MTLDevice,
        commandQueue: MTLCommandQueue
    ) -> MTLTexture? {
        let size = CustomJerseyAtlas.atlasSize
        guard rgba.count == size * size * 4 else { return nil }
        let mipCount = max(1, Int(floor(log2(Double(size)))) + 1)

        let stageDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb,
            width: size,
            height: size,
            mipmapped: false
        )
        stageDesc.storageMode = .shared
        stageDesc.usage = [.shaderRead]
        guard let stageTex = device.makeTexture(descriptor: stageDesc) else { return nil }
        rgba.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            stageTex.replace(
                region: MTLRegionMake2D(0, 0, size, size),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: size * 4
            )
        }

        let gpuDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb,
            width: size,
            height: size,
            mipmapped: true
        )
        gpuDesc.mipmapLevelCount = mipCount
        gpuDesc.storageMode = .private
        gpuDesc.usage = [.shaderRead]
        guard let gpuTex = device.makeTexture(descriptor: gpuDesc),
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let blit = cmdBuf.makeBlitCommandEncoder() else {
            return stageTex
        }
        blit.copy(
            from: stageTex,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: size, height: size, depth: 1),
            to: gpuTex,
            destinationSlice: 0,
            destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        blit.generateMipmaps(for: gpuTex)
        blit.endEncoding()
        cmdBuf.commit()
        return gpuTex
    }

    /// Creates a 1x1 opaque white sRGB fallback texture so Metal texture slot 7 is always validly bound.
    public static func makeFallbackTexture(device: MTLDevice) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb,
            width: 1,
            height: 1,
            mipmapped: false
        )
        desc.storageMode = .shared
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        var px: [UInt8] = [255, 255, 255, 255]
        tex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 4)
        return tex
    }

    /// Renders a small preview `NSImage` of the baked jersey back torso for the Settings card.
    public static func makeTorsoPreviewImage(source: CGImage, settings: CustomJerseySettings, width: Int = 180, height: Int = 210) -> NSImage? {
        guard let pixels = renderFramedRegion(
            source: source,
            settings: settings,
            regionInTorsoFrame: CGRect(x: 0, y: 0, width: 1, height: 1),
            outputWidth: width,
            outputHeight: height
        ) else {
            return nil
        }
        let data = Data(pixels)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: data as CFData),
              let cgImg = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return nil
        }
        return NSImage(cgImage: cgImg, size: NSSize(width: width, height: height))
    }

    /// Samples representative left and right sleeve sRGB colors matching `settings.sleeveMode` for UI previews.
    public static func samplePreviewSleeveColors(
        source: CGImage,
        settings rawSettings: CustomJerseySettings
    ) -> (left: RiderColor, right: RiderColor) {
        let settings = rawSettings.clamped()
        let solid = RiderColor(red: settings.sleeveRed, green: settings.sleeveGreen, blue: settings.sleeveBlue)

        let leftRect: CGRect
        let rightRect: CGRect
        switch settings.sleeveMode {
        case .solidColor:
            return (solid, solid)
        case .fromShoulders:
            leftRect = CGRect(x: 0.03, y: 0.08, width: 0.24, height: 0.36)
            rightRect = CGRect(x: 0.73, y: 0.08, width: 0.24, height: 0.36)
        case .fromPhotoSleeves:
            leftRect = CGRect(x: -0.34, y: 0.06, width: 0.32, height: 0.34)
            rightRect = CGRect(x: 1.02, y: 0.06, width: 0.32, height: 0.34)
        }

        let adjusted = applyColorAdjustments(to: source, brightness: settings.brightness, saturation: settings.saturation)
        func avgColor(in rect: CGRect) -> RiderColor {
            guard let pixels = renderFramedRegion(
                source: adjusted,
                settings: settings,
                regionInTorsoFrame: rect,
                outputWidth: 16,
                outputHeight: 16,
                outputQuarterTurns: 0,
                applyColorAdjustment: false
            ), !pixels.isEmpty else {
                return solid
            }
            var rSum = 0.0, gSum = 0.0, bSum = 0.0
            let count = Double(pixels.count / 4)
            for i in stride(from: 0, to: pixels.count, by: 4) {
                rSum += Double(pixels[i]) / 255.0
                gSum += Double(pixels[i + 1]) / 255.0
                bSum += Double(pixels[i + 2]) / 255.0
            }
            return RiderColor(red: rSum / count, green: gSum / count, blue: bSum / count).clamped()
        }

        return (avgColor(in: leftRect), avgColor(in: rightRect))
    }

    // MARK: - Helpers

    private static func applyColorAdjustments(to source: CGImage, brightness: Double, saturation: Double) -> CGImage {
        let needsExposure = abs(brightness) >= 0.005
        let needsSaturation = abs(saturation - 1.0) >= 0.005
        guard needsExposure || needsSaturation else { return source }

        var ciImg = CIImage(cgImage: source)
        let extent = ciImg.extent

        // Photographic exposure stops (±0.6 EV) keep blacks deep instead of washing them gray in linear CI space
        if needsExposure, let expFilter = CIFilter(name: "CIExposureAdjust") {
            expFilter.setValue(ciImg, forKey: kCIInputImageKey)
            expFilter.setValue(brightness * 2.4, forKey: kCIInputEVKey)
            if let out = expFilter.outputImage {
                ciImg = out
            }
        }
        if needsSaturation, let satFilter = CIFilter(name: "CIColorControls") {
            satFilter.setValue(ciImg, forKey: kCIInputImageKey)
            satFilter.setValue(0.0, forKey: kCIInputBrightnessKey)
            satFilter.setValue(saturation, forKey: kCIInputSaturationKey)
            satFilter.setValue(1.0, forKey: kCIInputContrastKey)
            if let out = satFilter.outputImage {
                ciImg = out
            }
        }
        return ciContext.createCGImage(ciImg, from: extent) ?? source
    }

    private static func solidPixels(width: Int, height: Int, r: Double, g: Double, b: Double) -> [UInt8] {
        let rb = UInt8(max(0, min(255, Int((r * 255.0).rounded()))))
        let gb = UInt8(max(0, min(255, Int((g * 255.0).rounded()))))
        let bb = UInt8(max(0, min(255, Int((b * 255.0).rounded()))))
        var out = [UInt8](repeating: 255, count: width * height * 4)
        for i in stride(from: 0, to: out.count, by: 4) {
            out[i] = rb
            out[i + 1] = gb
            out[i + 2] = bb
            out[i + 3] = 255
        }
        return out
    }

    /// Fast row-`memcpy` blit with edge-clamped bleed borders around all 4 sides to prevent mipmap cross-panel leaking.
    private static func blitWithExtrudedBleed(
        src: [UInt8],
        srcW: Int,
        srcH: Int,
        into dst: inout [UInt8],
        dstSize: Int,
        dstX: Int,
        dstY: Int,
        bleed: Int
    ) {
        let minY = max(0, dstY - bleed)
        let maxY = min(dstSize - 1, dstY + srcH - 1 + bleed)
        let minX = max(0, dstX - bleed)
        let maxX = min(dstSize - 1, dstX + srcW - 1 + bleed)
        let interiorMinX = max(minX, dstX)
        let interiorMaxX = min(maxX, dstX + srcW - 1)
        let interiorCopyBytes = max(0, (interiorMaxX - interiorMinX + 1) * 4)

        src.withUnsafeBytes { srcRaw in
            dst.withUnsafeMutableBytes { dstRaw in
                guard let srcBase = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let dstBase = dstRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }

                for y in minY...maxY {
                    let sy = max(0, min(srcH - 1, y - dstY))
                    let srcRow = srcBase + sy * srcW * 4
                    let dstRow = dstBase + y * dstSize * 4

                    // Bulk-copy interior span in one memcpy
                    if interiorCopyBytes > 0 {
                        let srcOff = (interiorMinX - dstX) * 4
                        memcpy(dstRow + interiorMinX * 4, srcRow + srcOff, interiorCopyBytes)
                    }
                    // Left bleed strip
                    if minX < interiorMinX {
                        let r = srcRow[0], g = srcRow[1], b = srcRow[2]
                        for x in minX..<interiorMinX {
                            let d = dstRow + x * 4
                            d[0] = r; d[1] = g; d[2] = b; d[3] = 255
                        }
                    }
                    // Right bleed strip
                    if interiorMaxX < maxX {
                        let lastPx = srcRow + (srcW - 1) * 4
                        let r = lastPx[0], g = lastPx[1], b = lastPx[2]
                        for x in (interiorMaxX + 1)...maxX {
                            let d = dstRow + x * 4
                            d[0] = r; d[1] = g; d[2] = b; d[3] = 255
                        }
                    }
                }
            }
        }
    }
}
