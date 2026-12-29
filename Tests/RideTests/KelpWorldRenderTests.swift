import XCTest
import AppKit
import simd
@testable import Ride
@testable import RideWorld
@testable import RideKelpWorld

@MainActor
final class KelpWorldRenderTests: XCTestCase {
    private func sampleStats(from image: NSImage) -> (meanR: Double, meanG: Double, meanB: Double, topMeanG: Double, botMeanG: Double, nonZeroFrac: Double)? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = cg.width
        let h = cg.height
        guard w > 4, h > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        var sumR = 0.0, sumG = 0.0, sumB = 0.0
        var topG = 0.0, botG = 0.0
        var topN = 0, botN = 0, nonZero = 0
        for y in 0..<h {
            for x in 0..<w {
                let idx = (y * w + x) * 4
                let r = Double(bytes[idx]) / 255.0
                let g = Double(bytes[idx + 1]) / 255.0
                let b = Double(bytes[idx + 2]) / 255.0
                sumR += r; sumG += g; sumB += b
                if r + g + b > 0.02 { nonZero += 1 }
                if y < h / 3 { topG += g; topN += 1 }
                if y > (h * 2) / 3 { botG += g; botN += 1 }
            }
        }
        let total = Double(w * h)
        return (sumR / total, sumG / total, sumB / total, topG / Double(max(1, topN)), botG / Double(max(1, botN)), Double(nonZero) / total)
    }

    func testKelpWorldRendersAllQualityPresetsAndUnderwaterOptics() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = KelpOceanField.generate(for: course)
        var ctrl = KelpSwimController()
        ctrl.reset(field: field)
        let sample = course.sample(atDistance: 40.0)

        for preset in [RenderPerformanceSettings.high, .balanced, .quiet] {
            let snap = RideRenderSnapshot(
                elapsed: sample.time,
                distance: sample.distance,
                physicalElevation: sample.physicalElevation,
                grade: sample.grade,
                speedMS: 9.0,
                targetWatts: 200,
                actualWatts: 200,
                ftp: 260,
                cadenceRPM: 88,
                zone: sample.zone,
                style: .kelpWorld,
                isPaused: false,
                visualTime: 5.0,
                renderPerformance: preset,
                kelpSwim: ctrl.makeRenderState()
            )
            let img = try XCTUnwrap(
                renderer.renderSnapshot(course: course, snapshot: snap, width: 640, height: 360, enableTAA: true),
                "Kelp World must render cleanly at quality preset \(preset.quality.title)"
            )
            let stats = try XCTUnwrap(sampleStats(from: img))
            XCTAssertGreaterThan(stats.nonZeroFrac, 0.90, "Underwater frame must not be blank")
            XCTAssertGreaterThan(stats.meanB, stats.meanR * 1.15, "Underwater Beer-Lambert optics should preserve oceanic blue/teal dominance")
            XCTAssertGreaterThan(stats.meanG, 0.06, "Sunlit underwater water column must be luminous, not pitch black")
        }
    }

    func testKelpWorldTAAToroidalWrapContinuity() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = KelpOceanField.generate(for: course)
        let sample = course.sample(atDistance: 40.0)

        // Position manta right before +1600 m X seam, then step across to -1599 m (a 3200 m coordinate wrap!)
        var ctrl = KelpSwimController()
        ctrl.reset(field: field, startXZ: SIMD2<Float>(1598.5, 0.0), headingRadians: .pi * 0.5, initialY: -22.0)

        let snapBefore = RideRenderSnapshot(
            elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
            grade: sample.grade, speedMS: 9.0, targetWatts: 200, actualWatts: 200, ftp: 260, cadenceRPM: 88,
            zone: sample.zone, style: .kelpWorld, isPaused: false, visualTime: 10.0,
            renderPerformance: .high, kelpSwim: ctrl.makeRenderState()
        )
        _ = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapBefore, width: 320, height: 180, enableTAA: true))
        let resetsAfterFirst = renderer.taaResetCount

        // Advance across the ±1600 m wrap boundary!
        ctrl.step(dt: 0.35, baseForwardSpeedMS: 9.0, isPaused: false, field: field, cadenceRPM: 88.0, powerWatts: 200.0)
        XCTAssertLessThan(ctrl.worldPosition.x, -1590.0, "Manta should have crossed +1600 -> -1600 wrap boundary")

        let snapAfter = RideRenderSnapshot(
            elapsed: sample.time + 0.35, distance: sample.distance + 3.0, physicalElevation: sample.physicalElevation,
            grade: sample.grade, speedMS: 9.0, targetWatts: 200, actualWatts: 200, ftp: 260, cadenceRPM: 88,
            zone: sample.zone, style: .kelpWorld, isPaused: false, visualTime: 10.35,
            renderPerformance: .high, kelpSwim: ctrl.makeRenderState()
        )
        _ = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapAfter, width: 320, height: 180, enableTAA: true))
        XCTAssertEqual(renderer.taaResetCount, resetsAfterFirst, "Crossing ±1600 m toroidal wrap must NOT trigger a TAA cameraCut reset")
    }

    private func meanAbsRGBDiff(_ a: NSImage, _ b: NSImage) -> Double? {
        guard let cgA = a.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let cgB = b.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cgA.width == cgB.width, cgA.height == cgB.height else { return nil }
        let w = cgA.width, h = cgA.height
        let cs = CGColorSpaceCreateDeviceRGB()
        var bufA = [UInt8](repeating: 0, count: w * h * 4)
        var bufB = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctxA = CGContext(data: &bufA, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let ctxB = CGContext(data: &bufB, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctxA.draw(cgA, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctxB.draw(cgB, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0.0
        for i in stride(from: 0, to: w * h * 4, by: 4) {
            sum += abs(Double(bufA[i]) - Double(bufB[i]))
            sum += abs(Double(bufA[i + 1]) - Double(bufB[i + 1]))
            sum += abs(Double(bufA[i + 2]) - Double(bufB[i + 2]))
        }
        return sum / Double(w * h * 3)
    }

    func testKelpAnimationContinuityAcross256sBoundary() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = KelpOceanField.generate(for: course)
        var ctrl = KelpSwimController()
        ctrl.reset(field: field, startXZ: .zero, headingRadians: 0.0, initialY: -18.0)
        let sample = course.sample(atDistance: 40.0)

        func renderAt(_ t: Double) throws -> NSImage {
            let snap = RideRenderSnapshot(
                elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
                grade: sample.grade, speedMS: 0.0, targetWatts: 200, actualWatts: 200, ftp: 260, cadenceRPM: 88,
                zone: sample.zone, style: .kelpWorld, isPaused: true, visualTime: t,
                renderPerformance: .high, kelpSwim: ctrl.makeRenderState()
            )
            return try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180, enableTAA: false))
        }

        let img0 = try renderAt(255.997)
        let img1 = try renderAt(255.999)
        let img2 = try renderAt(256.001)
        let baseStep = try XCTUnwrap(meanAbsRGBDiff(img0, img1))
        let crossStep = try XCTUnwrap(meanAbsRGBDiff(img1, img2))
        XCTAssertLessThan(crossStep, max(0.08, baseStep * 4.0), "Caustics & Snell's window must not snap across t = 256 s (base=\(baseStep), cross=\(crossStep))")
    }

    func testKelpChaseCameraClampingAndWorkoutIDCache() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let courseA = CourseGenerator.generate(from: .arcadeShowcase, ftp: 240, riderWeightKg: 70)
        let courseB = CourseGenerator.generate(from: .arcadeShowcase, ftp: 330, riderWeightKg: 82)
        renderer.kelpRenderer.ensureUploaded(course: courseA)
        let uploadsAfterA = renderer.kelpRenderer.terrainUploadCount
        renderer.kelpRenderer.ensureUploaded(course: courseB)
        XCTAssertEqual(renderer.kelpRenderer.terrainUploadCount, uploadsAfterA, "FTP/weight rebuilds on the same workout.id must reuse cached Kelp seabed buffers")

        let field = try XCTUnwrap(renderer.kelpRenderer.field)
        let fwd = SIMD3<Float>(0, 0, -1)
        let right = SIMD3<Float>(1, 0, 0)

        // 1. Near sea surface: camera must stay strictly below wave crest ceiling (<= -0.85 m)
        let nearSurfaceCam = renderer.kelpRenderer.computeKelpChaseCamera(
            mantaPosition: SIMD3<Float>(0, -3.2, 0),
            mantaForward: fwd, mantaRight: right,
            bankAngle: 0.0, pitchAngle: 0.0,
            field: field, frameDelta: nil
        )
        XCTAssertLessThanOrEqual(nearSurfaceCam.camPos.y, -0.85 + 1e-4)

        // 2. Right above seabed: camera must stay strictly above seabed + margin AND maintain >= 5.2 m rear standoff
        let seabedHere = field.renderedNearSeabedHeight(atWorldXZ: SIMD2<Float>(0, 8.4))
        let lowMantaPos = SIMD3<Float>(0, seabedHere + 1.5, 0)
        let lowCam = renderer.kelpRenderer.computeKelpChaseCamera(
            mantaPosition: lowMantaPos,
            mantaForward: fwd, mantaRight: right,
            bankAngle: 0.0, pitchAngle: 0.0,
            field: field, frameDelta: nil
        )
        let camFloor = max(
            field.renderedNearSeabedHeight(atWorldXZ: SIMD2<Float>(lowCam.camPos.x, lowCam.camPos.z)),
            field.seabedHeight(atWorldXZ: SIMD2<Float>(lowCam.camPos.x, lowCam.camPos.z))
        )
        XCTAssertGreaterThanOrEqual(lowCam.camPos.y, camFloor + KelpOceanField.seabedChordMargin + 1.0)
        let rearStandoff = simd_dot(lowMantaPos - lowCam.camPos, fwd)
        XCTAssertGreaterThanOrEqual(rearStandoff, 5.19, "Chase camera must preserve >= 5.2 m rear standoff to clear whip tail")

        // 3. Beneath an arch lintel & beside a volcanic chimney: camera must stay strictly outside all solid capsules/cones!
        let arch = field.arches[0]
        let underLintelPos = SIMD3<Float>(arch.centerXZ.x, arch.crownUndersideY - 3.5, arch.centerXZ.y)
        let archCam = renderer.kelpRenderer.computeKelpChaseCamera(
            mantaPosition: underLintelPos,
            mantaForward: fwd, mantaRight: right,
            bankAngle: 0.0, pitchAngle: 0.0,
            field: field, frameDelta: nil
        )
        let archObs = field.evaluateSolidObstacleClearance(at: archCam.camPos, queryRadius: 0.80)
        XCTAssertGreaterThanOrEqual(archObs.signedClearance, -0.05, "Chase camera under arch lintel must stay clear of solid arch rock")

        let chimney = field.chimneys[0]
        // Direct head-on behind-chimney test (camera lands dead-center inside chimney shaft!)
        let behindChimneyPos = SIMD3<Float>(chimney.baseXZ.x, chimney.baseY + chimney.height * 0.5, chimney.baseXZ.y - 3.8)
        let chimCam = renderer.kelpRenderer.computeKelpChaseCamera(
            mantaPosition: behindChimneyPos,
            mantaForward: fwd, mantaRight: right,
            bankAngle: 0.0, pitchAngle: 0.0,
            field: field, frameDelta: nil
        )
        let chimObs = field.evaluateSolidObstacleClearance(at: chimCam.camPos, queryRadius: 0.85)
        XCTAssertGreaterThanOrEqual(chimObs.signedClearance, -0.02, "Chase camera directly behind volcanic chimney must exit cleanly (got \(chimObs.signedClearance))")
        let chimRearStandoff = simd_dot(behindChimneyPos - chimCam.camPos, fwd)
        XCTAssertGreaterThanOrEqual(chimRearStandoff, 5.19, "Chimney-deflected chase camera must preserve >= 5.2 m whip-tail standoff")

        // 4. 60 fps arch-exit smoothness: camera eases smoothly out of lintel duck without a single-frame +2 m snap!
        _ = renderer.kelpRenderer.computeKelpChaseCamera(
            mantaPosition: underLintelPos,
            mantaForward: fwd, mantaRight: right,
            bankAngle: 0.0, pitchAngle: 0.0,
            field: field, frameDelta: nil
        )
        var prevCamY = archCam.camPos.y
        for i in 1...40 {
            let p = SIMD3<Float>(arch.centerXZ.x, arch.crownUndersideY - 3.5, arch.centerXZ.y - Float(i) * 0.5)
            let c = renderer.kelpRenderer.computeKelpChaseCamera(
                mantaPosition: p,
                mantaForward: fwd, mantaRight: right,
                bankAngle: 0.0, pitchAngle: 0.0,
                field: field, frameDelta: 1.0 / 60.0
            )
            XCTAssertLessThan(abs(c.camPos.y - prevCamY), 0.45, "60 fps arch-exit chase camera must ease smoothly without vertical pop")
            prevCamY = c.camPos.y
        }
    }

    func testKelpPhase2MantaArchChimneyCurrentsAndDeformingWingTAARender() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = KelpOceanField.generate(for: course)
        let sample = course.sample(atDistance: 40.0)
        let cue = SkyWorkoutCueState.evaluate(
            course: course,
            elapsed: 110.0,
            distance: sample.distance,
            ergControlMode: .strictERG,
            effectiveSpeedMS: 9.0,
            ftp: 260,
            intensityBias: 1.0,
            isExtendedRide: false
        )

        // Frame manta ray gliding toward the opening-vista coral arch with active workout forecast & wingtip trails
        var ctrl = KelpSwimController()
        ctrl.reset(field: field, startXZ: SIMD2<Float>(0, -138.0), headingRadians: 0.0, initialY: -22.0)
        ctrl.setBankTrimNotch(1)

        var lastImg: NSImage?
        for step in 0..<5 {
            ctrl.step(dt: 0.05, baseForwardSpeedMS: 10.5, isPaused: false, field: field, cadenceRPM: 92, powerWatts: 250, ftpWatts: 260)
            let snap = RideRenderSnapshot(
                elapsed: 110.0 + Double(step) * 0.05,
                distance: sample.distance + Double(step) * 0.5,
                physicalElevation: sample.physicalElevation,
                grade: sample.grade,
                speedMS: 10.5,
                targetWatts: 250,
                actualWatts: 250,
                ftp: 260,
                cadenceRPM: 92,
                zone: .vo2Max,
                style: .kelpWorld,
                isPaused: false,
                visualTime: 8.0 + Double(step) * 0.05,
                renderPerformance: .high,
                kelpSwim: ctrl.makeRenderState(),
                kelpWorkoutCue: cue
            )
            lastImg = try XCTUnwrap(
                renderer.renderSnapshot(course: course, snapshot: snap, width: 640, height: 360, enableTAA: true),
                "Phase 2 Kelp World TAA frame \(step) must render cleanly"
            )
        }
        let stats = try XCTUnwrap(sampleStats(from: try XCTUnwrap(lastImg)))
        XCTAssertGreaterThan(stats.nonZeroFrac, 0.92)
        XCTAssertGreaterThan(stats.meanB, stats.meanR * 1.05)

        // Forecast ribbon continuity across `t = 2π / 3.4` (~1.847996 s) with TAA disabled (zero phase-wrap brightness snap!)
        let wrapT = (Double.pi * 2.0) / 3.4
        func renderRibbonAt(_ t: Double) throws -> NSImage {
            let snap = RideRenderSnapshot(
                elapsed: 110.0, distance: sample.distance, physicalElevation: sample.physicalElevation,
                grade: sample.grade, speedMS: 10.5, targetWatts: 250, actualWatts: 250, ftp: 260, cadenceRPM: 92,
                zone: .vo2Max, style: .kelpWorld, isPaused: false, visualTime: t,
                renderPerformance: .high, kelpSwim: ctrl.makeRenderState(), kelpWorkoutCue: cue
            )
            return try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180, enableTAA: false))
        }
        let r0 = try renderRibbonAt(wrapT - 0.003)
        let r1 = try renderRibbonAt(wrapT - 0.001)
        let r2 = try renderRibbonAt(wrapT + 0.001)
        let baseDiff = try XCTUnwrap(meanAbsRGBDiff(r0, r1))
        let crossDiff = try XCTUnwrap(meanAbsRGBDiff(r1, r2))
        XCTAssertLessThan(crossDiff, max(0.08, baseDiff * 3.0), "Forecast ribbon crest phase must stay continuous across t = 2π/3.4 (base=\(baseDiff), cross=\(crossDiff))")
    }
}
