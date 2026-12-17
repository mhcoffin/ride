import Foundation
import Metal
import AppKit
import CoreGraphics
import simd

/// Builds realistic 3D roadside section marker signs (post, mounting brackets, beveled metal plate,
/// and crisp high-DPI CoreGraphics-rendered sign faces showing next-section wattage, ramp range, and duration).
public enum SectionSignBuilder {
    public static let textureWidth = 512
    public static let textureHeight = 340

    public struct SignGateSpan: Sendable {
        public let distance: Float
        public let vertexStart: Int
        public let vertexCount: Int
    }

    public struct SignMeshData {
        public let vertices: [RideVertex]
        public let gateCount: Int
        public let gateSpans: [SignGateSpan]
    }

    // MARK: - 3D Roadside Sign Geometry

    /// Builds world-space 3D roadside signposts & signboards for every `CourseGate` along the course.
    /// Every triangle is wound outward counter-clockwise (CCW) so backface culling eliminates front/back Z-fighting.
    /// - `extra.x`: texture slice index (`0..<gates.count`)
    /// - `extra.y`: part flag (`0.0` = metallic post/backing/frame, `1.0` = textured front sign face)
    /// - `extra.z`: next-section power fraction
    /// - `extra.w`: course distance (meters)
    public static func buildMesh(gates: [CourseGate]) -> SignMeshData {
        guard !gates.isEmpty else { return SignMeshData(vertices: [], gateCount: 0, gateSpans: []) }
        var out: [RideVertex] = []
        out.reserveCapacity(gates.count * 260)
        var spans: [SignGateSpan] = []
        spans.reserveCapacity(gates.count)

        let up = SIMD3<Float>(0, 1, 0)
        let postCol   = SIMD4<Float>(0.50, 0.53, 0.56, 1.0) // galvanized steel signpost
        let backCol   = SIMD4<Float>(0.34, 0.37, 0.41, 1.0) // dark anodized sign backing & edge trim
        let clampCol  = SIMD4<Float>(0.22, 0.24, 0.27, 1.0) // mounting brackets & collar
        let faceWhite = SIMD4<Float>(1.0, 1.0, 1.0, 1.0)

        for (idx, gate) in gates.enumerated() {
            let gateVertexStart = out.count
            let sliceIdx = Float(idx)
            let pFrac = Float(gate.nextStartPowerFraction)
            let dist = Float(gate.distance)
            let exMetal = SIMD4<Float>(sliceIdx, 0.0, pFrac, dist)
            let exFace  = SIMD4<Float>(sliceIdx, 1.0, pFrac, dist)

            // Position on the right-hand roadside verge (just clear of road edge across all 5 styles)
            let lateralOffset: Float = 5.15
            let base = gate.position + gate.right * lateralOffset

            // Subtle 14-degree inward cant toward approaching cyclist for optimal readability
            let cant: Float = 0.24
            let c = cos(cant), s = sin(cant)
            let fwdHoriz = simd_normalize(SIMD3<Float>(gate.tangent.x, 0, gate.tangent.z))
            let rightHoriz = simd_normalize(SIMD3<Float>(gate.right.x, 0, gate.right.z))
            // Face normal points back toward approaching rider (-fwdHoriz) canted slightly inward (-rightHoriz)
            let signFrontNorm = simd_normalize(-fwdHoriz * c - rightHoriz * s)
            let signRight     = simd_normalize(rightHoriz * c - fwdHoriz * s)

            // 1. Galvanized steel signpost (embedded cleanly into shoulder, rising behind sign board)
            let postBot = base + SIMD3<Float>(0, -0.65, 0)
            let postTop = base + SIMD3<Float>(0, 2.98, 0)
            addCylinder(
                from: postBot, to: postTop,
                radius: 0.052, sides: 8,
                color: postCol, extra: exMetal, into: &out
            )
            // Ground base collar
            addCylinder(
                from: base + SIMD3<Float>(0, -0.25, 0),
                to: base + SIMD3<Float>(0, 0.07, 0),
                radius: 0.095, sides: 8,
                color: clampCol, extra: exMetal, into: &out
            )

            // 2. Twin mounting brackets clamping signboard to post (clean 2.4cm standoff avoids coplanar post/back-plate Z-fighting)
            let boardW: Float = 2.16
            let boardH: Float = 1.44
            let boardThick: Float = 0.072
            let boardCenterY: Float = 2.34
            let boardCenter = base + up * boardCenterY + signFrontNorm * 0.112

            for yOff: Float in [-0.38, 0.38] {
                let bStart = base + up * (boardCenterY + yOff) + signFrontNorm * 0.020
                let bEnd   = boardCenter + up * yOff - signFrontNorm * (boardThick * 0.46)
                addBox(
                    center: 0.5 * (bStart + bEnd),
                    right: signRight, up: up, forward: signFrontNorm,
                    halfSize: SIMD3<Float>(0.10, 0.045, 0.030),
                    color: clampCol, extra: exMetal, into: &out
                )
            }

            // 3. Solid beveled aluminum signboard housing (back + 4 perimeter edges)
            let halfW = boardW * 0.5
            let halfH = boardH * 0.5
            let halfT = boardThick * 0.5

            // Back face (-signFrontNorm)
            let bCenter = boardCenter - signFrontNorm * halfT
            let b0 = bCenter - signRight * halfW - up * halfH
            let b1 = bCenter + signRight * halfW - up * halfH
            let b2 = bCenter + signRight * halfW + up * halfH
            let b3 = bCenter - signRight * halfW + up * halfH
            addQuad(b1, b0, b3, b2, normal: -signFrontNorm, color: backCol,
                    uv0: SIMD2<Float>(0, 1), uv1: SIMD2<Float>(1, 1), uv2: SIMD2<Float>(1, 0), uv3: SIMD2<Float>(0, 0),
                    extra: exMetal, into: &out)

            // Front face (+signFrontNorm) — mapped 0..1 U (left->right) and 0..1 V (top->bottom)!
            let fCenter = boardCenter + signFrontNorm * halfT
            let f0 = fCenter - signRight * halfW - up * halfH // bottom-left
            let f1 = fCenter + signRight * halfW - up * halfH // bottom-right
            let f2 = fCenter + signRight * halfW + up * halfH // top-right
            let f3 = fCenter - signRight * halfW + up * halfH // top-left
            addQuad(f0, f1, f2, f3, normal: signFrontNorm, color: faceWhite,
                    uv0: SIMD2<Float>(0, 1), uv1: SIMD2<Float>(1, 1), uv2: SIMD2<Float>(1, 0), uv3: SIMD2<Float>(0, 0),
                    extra: exFace, into: &out)

            // Perimeter metallic rim (top, bottom, left, right)
            addQuad(f3, f2, b2, b3, normal: up, color: backCol,
                    uv0: .zero, uv1: SIMD2<Float>(1, 0), uv2: SIMD2<Float>(1, 1), uv3: SIMD2<Float>(0, 1),
                    extra: exMetal, into: &out)
            addQuad(b0, b1, f1, f0, normal: -up, color: backCol,
                    uv0: .zero, uv1: SIMD2<Float>(1, 0), uv2: SIMD2<Float>(1, 1), uv3: SIMD2<Float>(0, 1),
                    extra: exMetal, into: &out)
            addQuad(b0, f0, f3, b3, normal: -signRight, color: backCol,
                    uv0: .zero, uv1: SIMD2<Float>(1, 0), uv2: SIMD2<Float>(1, 1), uv3: SIMD2<Float>(0, 1),
                    extra: exMetal, into: &out)
            addQuad(f1, b1, b2, f2, normal: signRight, color: backCol,
                    uv0: .zero, uv1: SIMD2<Float>(1, 0), uv2: SIMD2<Float>(1, 1), uv3: SIMD2<Float>(0, 1),
                    extra: exMetal, into: &out)

            spans.append(SignGateSpan(
                distance: dist,
                vertexStart: gateVertexStart,
                vertexCount: out.count - gateVertexStart
            ))
        }

        return SignMeshData(vertices: out, gateCount: gates.count, gateSpans: spans)
    }

    // MARK: - High-DPI CoreGraphics Sign Face Texture Array

    /// Renders every gate's crisp roadside sign face into a mipmapped sRGB `MTLTexture` 2D array (one slice per gate).
    public static func buildTextureArray(
        device: MTLDevice,
        commandQueue: MTLCommandQueue,
        gates: [CourseGate],
        ftp: Double,
        intensityBias: Double,
        ergControlMode: ErgControlMode = .strictERG,
        unitSystem: MeasurementUnitSystem = .metric
    ) -> MTLTexture? {
        guard !gates.isEmpty else { return nil }

        let desc = MTLTextureDescriptor()
        desc.textureType = .type2DArray
        desc.pixelFormat = .rgba8Unorm_srgb
        desc.width = textureWidth
        desc.height = textureHeight
        desc.arrayLength = gates.count
        desc.mipmapLevelCount = Int(floor(log2(Double(max(textureWidth, textureHeight))))) + 1
        desc.usage = [.shaderRead]
        desc.storageMode = .shared

        guard let texture = device.makeTexture(descriptor: desc) else { return nil }

        let bytesPerRow = textureWidth * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * textureHeight)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        for (idx, gate) in gates.enumerated() {
            pixels.withUnsafeMutableBytes { rawBuf in
                guard let basePtr = rawBuf.baseAddress,
                      let ctx = CGContext(
                        data: basePtr,
                        width: textureWidth,
                        height: textureHeight,
                        bitsPerComponent: 8,
                        bytesPerRow: bytesPerRow,
                        space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else { return }
                drawSignFace(
                    into: ctx,
                    gate: gate,
                    ftp: ftp,
                    intensityBias: intensityBias,
                    ergControlMode: ergControlMode,
                    unitSystem: unitSystem
                )
            }

            texture.replace(
                region: MTLRegionMake2D(0, 0, textureWidth, textureHeight),
                mipmapLevel: 0,
                slice: idx,
                withBytes: pixels,
                bytesPerRow: bytesPerRow,
                bytesPerImage: bytesPerRow * textureHeight
            )
        }

        // Generate crisp mipmaps on GPU so distant signs read smoothly without shimmering
        if let cmdBuf = commandQueue.makeCommandBuffer(),
           let blit = cmdBuf.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
        }

        return texture
    }

    /// Renders a single high-contrast alpine/highway cycling section sign into a `CGContext`.
    /// Note: CGContext origin is bottom-left; `texture.replace` writes row 0 at top (`v = 0`),
    /// so we flip the coordinate system once at the top so Y=0 is the top edge of the sign!
    public static func drawSignFace(
        into ctx: CGContext,
        gate: CourseGate,
        ftp: Double,
        intensityBias: Double,
        ergControlMode: ErgControlMode = .strictERG,
        unitSystem: MeasurementUnitSystem = .metric
    ) {
        let w = CGFloat(textureWidth)
        let h = CGFloat(textureHeight)

        ctx.saveGState()
        // Flip vertically so row 0 of the pixel buffer corresponds to top of the sign (UV v=0)
        ctx.translateBy(x: 0, y: h)
        ctx.scaleBy(x: 1, y: -1)

        // 1. Dark metallic outer rim background
        ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.14, blue: 0.17, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        // 2. Crisp reflective off-white enamel sign plate with rounded corners
        let plateRect = CGRect(x: 10, y: 10, width: w - 20, height: h - 20)
        let platePath = CGPath(roundedRect: plateRect, cornerWidth: 24, cornerHeight: 24, transform: nil)
        ctx.saveGState()
        ctx.addPath(platePath)
        ctx.clip()

        ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.97, blue: 0.95, alpha: 1.0))
        ctx.fill(plateRect)

        // 3. Top Zone Header Banner
        let headerH: CGFloat = 86
        let headerRect = CGRect(x: plateRect.minX, y: plateRect.minY, width: plateRect.width, height: headerH)
        let effectiveZone = gate.effectiveNextZone(ftp: ftp, intensityBias: intensityBias)
        let zRGB = effectiveZone.rgb
        // Slightly deepen bright yellow/cyan zones so white header text stays super legible
        let headerR = CGFloat(zRGB.x) * 0.82
        let headerG = CGFloat(zRGB.y) * 0.82
        let headerB = CGFloat(zRGB.z) * 0.82

        if gate.isFinish {
            ctx.setFillColor(CGColor(srgbRed: 0.11, green: 0.13, blue: 0.16, alpha: 1.0))
            ctx.fill(headerRect)
            // Classic cycling checkered strip along the bottom of the Finish header
            let sq: CGFloat = 18
            let cols = Int(ceil(headerRect.width / sq))
            for c in 0..<cols {
                for r in 0..<2 {
                    if (c + r) % 2 == 0 {
                        ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.97, blue: 0.95, alpha: 1.0))
                        ctx.fill(CGRect(x: headerRect.minX + CGFloat(c) * sq, y: headerRect.maxY - CGFloat(2 - r) * sq, width: sq, height: sq))
                    }
                }
            }
        } else {
            ctx.setFillColor(CGColor(srgbRed: headerR, green: headerG, blue: headerB, alpha: 1.0))
            ctx.fill(headerRect)
            // Subtle bottom accent rule under header
            ctx.setFillColor(CGColor(srgbRed: 0.10, green: 0.12, blue: 0.16, alpha: 0.25))
            ctx.fill(CGRect(x: plateRect.minX, y: headerRect.maxY - 3, width: plateRect.width, height: 3))
        }

        // Draw NSGraphicsContext text cleanly in flipped coordinates
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx

        let centerPara = NSMutableParagraphStyle()
        centerPara.alignment = .center
        centerPara.lineBreakMode = .byTruncatingTail

        if gate.isFinish {
            drawCenteredText(
                "COURSE FINISH",
                in: CGRect(x: plateRect.minX + 16, y: plateRect.minY + 10, width: plateRect.width - 32, height: 42),
                font: .systemFont(ofSize: 30, weight: .black),
                color: NSColor(srgbRed: 0.98, green: 0.84, blue: 0.24, alpha: 1.0),
                paragraph: centerPara
            )
            drawCenteredText(
                "FINISH",
                in: CGRect(x: plateRect.minX + 16, y: 126, width: plateRect.width - 32, height: 112),
                font: .systemFont(ofSize: 88, weight: .black),
                color: NSColor(srgbRed: 0.10, green: 0.13, blue: 0.17, alpha: 1.0),
                paragraph: centerPara
            )
            drawCenteredText(
                "GREAT RIDE!",
                in: CGRect(x: plateRect.minX + 16, y: 242, width: plateRect.width - 32, height: 54),
                font: .systemFont(ofSize: 34, weight: .bold),
                color: NSColor(srgbRed: 0.28, green: 0.34, blue: 0.42, alpha: 1.0),
                paragraph: centerPara
            )
        } else {
            // Header text: e.g., "NEXT · Z4 THRESHOLD" or "NEXT · RAMP UP ↗"
            let (startW, endW) = gate.nextPowerWatts(ftp: ftp, intensityBias: intensityBias)
            let isRamp = gate.isRamp && startW != endW
            let headerTitle: String
            if isRamp {
                let arrow = endW > startW ? "↗" : "↘"
                headerTitle = "\(effectiveZone.shortCode) · RAMP \(arrow)"
            } else {
                headerTitle = "\(effectiveZone.shortCode) · \(effectiveZone.label.uppercased())"
            }

            // Pick dark ink on very light zone banners (like bright yellow Z3/Z4) for max contrast
            let bannerLum = 0.299 * headerR + 0.587 * headerG + 0.114 * headerB
            let headerInk: NSColor = bannerLum > 0.62
                ? NSColor(srgbRed: 0.08, green: 0.10, blue: 0.14, alpha: 1.0)
                : NSColor.white

            drawCenteredText(
                headerTitle,
                in: CGRect(x: plateRect.minX + 16, y: plateRect.minY + 22, width: plateRect.width - 32, height: 48),
                font: .systemFont(ofSize: 34, weight: .heavy),
                color: headerInk,
                paragraph: centerPara
            )

            // Center Hero Wattage (steady: "260 W", ramp: "130→220W")
            let powerText = isRamp ? "\(startW)→\(endW)W" : "\(startW) W"
            let maxPowerWidth = plateRect.width - 28
            let powerFontSize = Self.heroPowerFontSize(for: powerText, isRamp: isRamp, maxWidth: maxPowerWidth)
            let powerY: CGFloat = isRamp
                ? (120 + max(0, (76 - powerFontSize) * 0.45))
                : (106 + max(0, (104 - powerFontSize) * 0.45))
            drawCenteredText(
                powerText,
                in: CGRect(x: plateRect.minX + 14, y: powerY, width: maxPowerWidth, height: 118),
                font: .monospacedDigitSystemFont(ofSize: powerFontSize, weight: .black),
                color: NSColor(srgbRed: 0.09, green: 0.11, blue: 0.15, alpha: 1.0),
                paragraph: centerPara
            )

            // Crisp subtle divider rule between Wattage and Duration
            ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.15, blue: 0.20, alpha: 0.16))
            ctx.fill(CGRect(x: plateRect.minX + 42, y: 226, width: plateRect.width - 84, height: 3))

            // Bottom Goal Row: Duration (Strict ERG) or Physical Segment Distance (Soft-ERG) + optional ramp wedge!
            let isLocationMode = (ergControlMode == .softERG)
            let goalStr = isLocationMode ? gate.formattedSignDistance(unitSystem: unitSystem) : gate.formattedSignDuration
            let timeFont = NSFont.monospacedDigitSystemFont(ofSize: isLocationMode ? 54 : 60, weight: .heavy)
            let timeAttrs: [NSAttributedString.Key: Any] = [
                .font: timeFont,
                .foregroundColor: NSColor(srgbRed: 0.16, green: 0.21, blue: 0.28, alpha: 1.0)
            ]
            let timeSize = (goalStr as NSString).size(withAttributes: timeAttrs)
            let iconSize: CGFloat = 40
            let iconGap: CGFloat = 14
            let rampIconW: CGFloat = isRamp ? 54 : 0
            let rampGap: CGFloat = isRamp ? 18 : 0
            let totalRowW = iconSize + iconGap + timeSize.width + rampGap + rampIconW
            let rowStartX = plateRect.midX - totalRowW * 0.5
            let rowCenterY: CGFloat = 276

            let iconCenter = CGPoint(x: rowStartX + iconSize * 0.5, y: rowCenterY)
            ctx.setStrokeColor(CGColor(srgbRed: 0.18, green: 0.23, blue: 0.30, alpha: 1.0))
            ctx.setFillColor(CGColor(srgbRed: 0.18, green: 0.23, blue: 0.30, alpha: 1.0))
            if isLocationMode {
                // Crisp minimal route-flag / location marker icon for Soft-ERG distance goal
                ctx.setLineWidth(5.5)
                ctx.setLineCap(.round)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: iconCenter.x - 10, y: iconCenter.y + 17))
                ctx.addLine(to: CGPoint(x: iconCenter.x - 10, y: iconCenter.y - 17))
                ctx.strokePath()
                ctx.beginPath()
                ctx.move(to: CGPoint(x: iconCenter.x - 10, y: iconCenter.y - 16))
                ctx.addLine(to: CGPoint(x: iconCenter.x + 15, y: iconCenter.y - 8))
                ctx.addLine(to: CGPoint(x: iconCenter.x - 10, y: iconCenter.y + 2))
                ctx.closePath()
                ctx.fillPath()
            } else {
                // Minimal crisp vector clock icon
                ctx.setLineWidth(5.5)
                ctx.strokeEllipse(in: CGRect(x: iconCenter.x - 17, y: iconCenter.y - 17, width: 34, height: 34))
                ctx.setLineCap(.round)
                ctx.beginPath()
                ctx.move(to: iconCenter)
                ctx.addLine(to: CGPoint(x: iconCenter.x, y: iconCenter.y - 10))
                ctx.move(to: iconCenter)
                ctx.addLine(to: CGPoint(x: iconCenter.x + 8, y: iconCenter.y + 4))
                ctx.strokePath()
            }

            // Duration or distance digits
            let textOrigin = CGPoint(x: rowStartX + iconSize + iconGap, y: rowCenterY - timeSize.height * 0.52)
            (goalStr as NSString).draw(at: textOrigin, withAttributes: timeAttrs)

            // Optional mini graphical power ramp wedge beside the duration so ramps read instantaneously!
            if isRamp {
                let rx = textOrigin.x + timeSize.width + rampGap
                let ry = rowCenterY - 17
                let rw: CGFloat = rampIconW
                let rh: CGFloat = 34
                ctx.setFillColor(CGColor(srgbRed: headerR, green: headerG, blue: headerB, alpha: 0.92))
                ctx.beginPath()
                if endW > startW {
                    ctx.move(to: CGPoint(x: rx, y: ry + rh))
                    ctx.addLine(to: CGPoint(x: rx + rw, y: ry + rh))
                    ctx.addLine(to: CGPoint(x: rx + rw, y: ry))
                    ctx.addLine(to: CGPoint(x: rx, y: ry + rh * 0.62))
                } else {
                    ctx.move(to: CGPoint(x: rx, y: ry + rh))
                    ctx.addLine(to: CGPoint(x: rx + rw, y: ry + rh))
                    ctx.addLine(to: CGPoint(x: rx + rw, y: ry + rh * 0.62))
                    ctx.addLine(to: CGPoint(x: rx, y: ry))
                }
                ctx.closePath()
                ctx.fillPath()
            }
        }

        NSGraphicsContext.restoreGraphicsState()

        // 4. Crisp highway-sign inner keyline border
        ctx.restoreGState()
        let borderRect = plateRect.insetBy(dx: 5, dy: 5)
        let borderPath = CGPath(roundedRect: borderRect, cornerWidth: 20, cornerHeight: 20, transform: nil)
        ctx.addPath(borderPath)
        ctx.setStrokeColor(CGColor(red: 0.13, green: 0.16, blue: 0.21, alpha: 0.85))
        ctx.setLineWidth(5.5)
        ctx.strokePath()

        ctx.restoreGState()
    }

    private static func drawCenteredText(
        _ text: String,
        in rect: CGRect,
        font: NSFont,
        color: NSColor,
        paragraph: NSParagraphStyle
    ) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
        (text as NSString).draw(in: rect, withAttributes: attrs)
    }

    // MARK: - Local Geometry Helpers

    private static func addQuad(
        _ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>,
        normal: SIMD3<Float>,
        color: SIMD4<Float>,
        uv0: SIMD2<Float>, uv1: SIMD2<Float>, uv2: SIMD2<Float>, uv3: SIMD2<Float>,
        extra: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let v0 = RideVertex(position: p0, normal: normal, color: color, uv: uv0, extra: extra)
        let v1 = RideVertex(position: p1, normal: normal, color: color, uv: uv1, extra: extra)
        let v2 = RideVertex(position: p2, normal: normal, color: color, uv: uv2, extra: extra)
        let v3 = RideVertex(position: p3, normal: normal, color: color, uv: uv3, extra: extra)
        out.append(v0); out.append(v1); out.append(v2)
        out.append(v0); out.append(v2); out.append(v3)
    }

    private static func addBox(
        center: SIMD3<Float>,
        right: SIMD3<Float>,
        up: SIMD3<Float>,
        forward: SIMD3<Float>,
        halfSize: SIMD3<Float>,
        color: SIMD4<Float>,
        extra: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let rx = right * halfSize.x
        let uy = up * halfSize.y
        let fz = forward * halfSize.z
        let f0 = center - rx - uy + fz, f1 = center + rx - uy + fz, f2 = center + rx + uy + fz, f3 = center - rx + uy + fz
        let b0 = center - rx - uy - fz, b1 = center + rx - uy - fz, b2 = center + rx + uy - fz, b3 = center - rx + uy - fz
        let z = SIMD2<Float>.zero
        addQuad(f0, f1, f2, f3, normal: forward, color: color, uv0: z, uv1: z, uv2: z, uv3: z, extra: extra, into: &out)
        addQuad(b1, b0, b3, b2, normal: -forward, color: color, uv0: z, uv1: z, uv2: z, uv3: z, extra: extra, into: &out)
        addQuad(f3, f2, b2, b3, normal: up, color: color, uv0: z, uv1: z, uv2: z, uv3: z, extra: extra, into: &out)
        addQuad(b0, b1, f1, f0, normal: -up, color: color, uv0: z, uv1: z, uv2: z, uv3: z, extra: extra, into: &out)
        addQuad(b0, f0, f3, b3, normal: -right, color: color, uv0: z, uv1: z, uv2: z, uv3: z, extra: extra, into: &out)
        addQuad(f1, b1, b2, f2, normal: right, color: color, uv0: z, uv1: z, uv2: z, uv3: z, extra: extra, into: &out)
    }

    private static func addCylinder(
        from a: SIMD3<Float>,
        to b: SIMD3<Float>,
        radius: Float,
        sides: Int,
        color: SIMD4<Float>,
        extra: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let axis = b - a
        let len = simd_length(axis)
        guard len > 1e-5 else { return }
        let dir = axis / len
        let ref: SIMD3<Float> = abs(dir.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let uAxis = simd_normalize(simd_cross(dir, ref))
        let vAxis = simd_cross(dir, uAxis)
        let z = SIMD2<Float>.zero
        for s in 0..<sides {
            let ang0 = Float(s) / Float(sides) * (.pi * 2.0)
            let ang1 = Float(s + 1) / Float(sides) * (.pi * 2.0)
            let n0 = uAxis * cos(ang0) + vAxis * sin(ang0)
            let n1 = uAxis * cos(ang1) + vAxis * sin(ang1)
            let p00 = a + n0 * radius
            let p01 = a + n1 * radius
            let p10 = b + n0 * radius
            let p11 = b + n1 * radius
            let v00 = RideVertex(position: p00, normal: n0, color: color, uv: z, extra: extra)
            let v01 = RideVertex(position: p01, normal: n1, color: color, uv: z, extra: extra)
            let v10 = RideVertex(position: p10, normal: n0, color: color, uv: z, extra: extra)
            let v11 = RideVertex(position: p11, normal: n1, color: color, uv: z, extra: extra)
            out.append(v00); out.append(v01); out.append(v11)
            out.append(v00); out.append(v11); out.append(v10)
        }
        // Top cap
        let vCenter = RideVertex(position: b, normal: dir, color: color, uv: z, extra: extra)
        for s in 0..<sides {
            let ang0 = Float(s) / Float(sides) * (.pi * 2.0)
            let ang1 = Float(s + 1) / Float(sides) * (.pi * 2.0)
            let n0 = uAxis * cos(ang0) + vAxis * sin(ang0)
            let n1 = uAxis * cos(ang1) + vAxis * sin(ang1)
            out.append(vCenter)
            out.append(RideVertex(position: b + n0 * radius, normal: dir, color: color, uv: z, extra: extra))
            out.append(RideVertex(position: b + n1 * radius, normal: dir, color: color, uv: z, extra: extra))
        }
    }

    /// Picks the largest monospaced hero wattage font size that fits cleanly inside `maxWidth`
    /// without tail-truncating 4-digit ramps (e.g., `1000→1200W` at high FTP + 200% intensity).
    internal static func heroPowerFontSize(for text: String, isRamp: Bool, maxWidth: CGFloat) -> CGFloat {
        var fontSize: CGFloat = isRamp ? (text.count >= 9 ? 68 : 76) : 104
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .black)
        let measured = (text as NSString).size(withAttributes: [.font: font]).width
        if measured > maxWidth, measured > 1 {
            fontSize = max(40, floor(fontSize * (maxWidth / measured)))
        }
        while fontSize > 40 {
            let candidate = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .black)
            if (text as NSString).size(withAttributes: [.font: candidate]).width <= maxWidth {
                break
            }
            fontSize -= 1
        }
        return fontSize
    }
}
