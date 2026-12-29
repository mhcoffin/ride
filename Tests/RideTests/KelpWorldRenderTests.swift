import XCTest
import AppKit
import SwiftUI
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

    func testKelpWorldMultiBiomeVisualTourRenderScaleAndCompactTopBarLayout() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = KelpOceanField.generate(for: course)
        let sample = course.sample(atDistance: 40.0)
        let cue = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 110.0, distance: sample.distance,
            ergControlMode: .strictERG, effectiveSpeedMS: 9.5, ftp: 260,
            intensityBias: 1.0, isExtendedRide: false
        )

        // 1. Multi-biome deterministic visual tour across all 5 signature Kelp World vistas + renderScale/quality verification
        let heroArch = field.arches[0]
        let heroChimney = field.chimneys[0]
        // Evaluate hero whale's exact position at t = 9.0 so PelagicWhaleEncounter aims directly at the whale!
        let faunaPop = KelpFaunaSimulator.generatePopulation(for: field)
        var whaleProbe: [KelpFaunaInstance] = []
        let heroWhaleSeed = faunaPop.whales[0]
        _ = KelpFaunaSimulator.evaluate(
            field: field,
            population: KelpFaunaPopulation(whales: [heroWhaleSeed], sharks: [], fishSchools: [], octopuses: [], squidShoals: []),
            densities: .uniform(1.0),
            visualTime: 9.0,
            camPos: SIMD3<Float>(heroWhaleSeed.centerXZ.x, heroWhaleSeed.baseY, heroWhaleSeed.centerXZ.y),
            mantaPos: SIMD3<Float>(1200, -24, 1200),
            into: &whaleProbe
        )
        let whaleInst = try XCTUnwrap(whaleProbe.first)
        let whalePos = SIMD3<Float>(whaleInst.extraAndCanonXZ.z, whaleInst.posAndScale.y, whaleInst.extraAndCanonXZ.w)
        let whaleViewXZ = KelpOceanField.wrapXZ(SIMD2<Float>(whalePos.x, whalePos.z + 36.0))

        let vistas: [(name: String, xz: SIMD2<Float>, y: Float, heading: Float, perf: RenderPerformanceSettings)] = [
            ("KelpCathedralHigh", SIMD2<Float>(0.0, -56.0), -20.0, 0.0, .high),
            ("CoralArchBalanced70", SIMD2<Float>(heroArch.centerXZ.x, heroArch.centerXZ.y + 34.0), heroArch.channelFloorY + 9.0, 0.0, .balanced),
            ("VolcanicTrenchQuiet55", SIMD2<Float>(heroChimney.baseXZ.x, heroChimney.baseXZ.y + 38.0), heroChimney.topY + 4.0, 0.0, .quiet),
            ("ShallowSnellsWindow", SIMD2<Float>(0.0, -90.0), -6.5, 0.0, .high),
            ("PelagicWhaleEncounter", whaleViewXZ, whalePos.y - 1.5, 0.0, .high)
        ]

        for vista in vistas {
            var ctrl = KelpSwimController()
            ctrl.reset(field: field, startXZ: vista.xz, headingRadians: vista.heading, initialY: vista.y)
            let snap = RideRenderSnapshot(
                elapsed: 110.0, distance: sample.distance, physicalElevation: sample.physicalElevation,
                grade: sample.grade, speedMS: 9.5, targetWatts: 230, actualWatts: 230, ftp: 260, cadenceRPM: 90,
                zone: .threshold, style: .kelpWorld, isPaused: false, visualTime: 9.0,
                renderPerformance: vista.perf, kelpSwim: ctrl.makeRenderState(),
                kelpWorkoutCue: cue, kelpFaunaDensities: .uniform(0.80)
            )
            let img = try XCTUnwrap(
                renderer.renderSnapshot(course: course, snapshot: snap, width: 640, height: 360, enableTAA: true),
                "Multi-biome vista \(vista.name) must render cleanly"
            )
            let expectedDims = vista.perf.scaledDimensions(forDrawableWidth: 640, height: 360)
            let actualDims = try XCTUnwrap(renderer.currentRenderTargetDimensions)
            XCTAssertEqual(actualDims.width, expectedDims.width, "\(vista.name) must apply renderScale width")
            XCTAssertEqual(actualDims.height, expectedDims.height, "\(vista.name) must apply renderScale height")
            let qState = try XCTUnwrap(renderer.currentRenderQualityState)
            XCTAssertEqual(qState.usedScreenSpaceLighting, vista.perf.quality.enableScreenSpaceLighting, "\(vista.name) SS lighting state mismatch")

            let stats = try XCTUnwrap(sampleStats(from: img))
            XCTAssertGreaterThan(stats.nonZeroFrac, 0.90, "\(vista.name) must render non-degenerate scene")
            XCTAssertGreaterThan(stats.meanB, stats.meanR * 1.02, "\(vista.name) must maintain underwater blue-teal dominance")
            let masks = try XCTUnwrap(renderer.inspectLastCompositeMasks())
            XCTAssertEqual(masks.nanOrInfCount, 0, "\(vista.name) must have zero NaN/Inf pixels")
            XCTAssertGreaterThan(masks.riderCorePixels, 40, "\(vista.name) must preserve manta TAA core mask")
            XCTAssertEqual(masks.waterPixels, 0, "\(vista.name) must keep land water SSR mask inactive in Kelp World")

            if vista.name == "PelagicWhaleEncounter" {
                var noWhalesSnap = snap
                noWhalesSnap.kelpFaunaDensities = .uniform(0.0)
                let noWhaleImg = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: noWhalesSnap, width: 640, height: 360, enableTAA: false))
                let withWhaleImg = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 640, height: 360, enableTAA: false))
                let whaleDiff = try XCTUnwrap(meanAbsRGBDiff(noWhaleImg, withWhaleImg))
                XCTAssertGreaterThan(whaleDiff, 0.08, "PelagicWhaleEncounter must actually frame the hero whale in view (diff=\(whaleDiff))")
            }
        }

        // 2. Verify TopControlBar fits inside 928 pt inner width (960 px minimum window minus 2x16 px padding)
        //    in BOTH initial state AND active ride with Finish visible + longest built-in workout!
        let suiteName = "com.ride.tests.kelpLayout.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-layout-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        let engine = RideEngine(
            loadPersistedCustomJersey: false,
            userDefaults: defaults,
            appSupportDirectory: tempDir,
            audioCueHandler: { _ in }
        )
        defer { engine.freeze() }
        engine.visualStyle = .kelpWorld

        let compactBar = NSHostingView(rootView: TopControlBar(engine: engine, showSetupSheet: .constant(false), compactWorldPills: true))
        let compactFit = compactBar.fittingSize
        XCTAssertLessThanOrEqual(compactFit.width, 928.0, "Compact TopControlBar must fit inside 928 pt inner width (got \(compactFit.width))")
        XCTAssertLessThanOrEqual(compactFit.height, 40.0, "Compact TopControlBar must remain single-line")

        // Simulate active ride with Finish visible & longest workout name ("Palisade Ridge — Over-Unders")
        engine.selectWorkout(.thresholdOverUnders)
        engine.visualStyle = .forestValley
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        for sec in 0..<8 {
            engine.activityRecorder.ingestTick(
                now: baseDate.addingTimeInterval(Double(sec)),
                dt: 1.0,
                isActive: true,
                isSimulated: true,
                workoutName: engine.currentWorkout.name,
                intervalIndex: 0,
                intervalName: "Warmup",
                watts: 220,
                cadenceRPM: 88,
                heartRateBPM: 145,
                speedMS: 9.0,
                altitudeMeters: 100.0,
                grade: 0.0
            )
        }
        XCTAssertTrue(engine.activityRecorder.canFinishRide)
        let activeCompactBar = NSHostingView(rootView: TopControlBar(engine: engine, showSetupSheet: .constant(false), compactWorldPills: true))
        let activeFit = activeCompactBar.fittingSize
        XCTAssertLessThanOrEqual(activeFit.width, 928.0, "Active-ride compact TopControlBar with Finish & longest workout must fit inside 928 pt (got \(activeFit.width))")
        XCTAssertLessThanOrEqual(activeFit.height, 40.0, "Active-ride compact TopControlBar must remain single-line without wrapping")

        let hudView = NSHostingView(rootView: KelpSwimVariometerHUD(engine: engine))
        XCTAssertGreaterThan(hudView.fittingSize.width, 100.0)
        XCTAssertLessThan(hudView.fittingSize.width, 520.0)
    }
}
