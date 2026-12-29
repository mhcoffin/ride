import XCTest
import AppKit
import simd
@testable import Ride
@testable import RideWorld
@testable import RideKelpWorld

@MainActor
final class KelpFloraAndGodRaysTests: XCTestCase {
    func testMultiSeedFloraFootprintGroundingMeshContinuityAndObstacleClearance() {
        XCTAssertLessThan(
            KelpFloraMeshBuilder.maxFloraRenderDistance,
            KelpOceanField.nearLODEnterDist,
            "Flora must be culled strictly before the Near->Far seabed LOD transition"
        )

        // Verify tube-worm stalk-to-plume uv.y continuity so shimmer animation never detaches plumes from stalks!
        let sampleField = KelpOceanField(seed: 0xCAFE_BABE)
        let sampleFlora = KelpFloraMeshBuilder.build(for: sampleField)
        if let twRange = sampleFlora.archetypeRanges[.tubeWorms] {
            var stalkMaxUVY: Float = -1.0
            var plumeMinUVY: Float = 2.0
            for vi in twRange.vertexStart..<(twRange.vertexStart + twRange.vertexCount) {
                let v = sampleFlora.vertices[vi]
                if v.extra.z > 0.5 {
                    plumeMinUVY = min(plumeMinUVY, v.uv.y)
                } else {
                    stalkMaxUVY = max(stalkMaxUVY, v.uv.y)
                }
            }
            XCTAssertEqual(stalkMaxUVY, plumeMinUVY, accuracy: 0.01, "Tube worm stalk top and plume base must share continuous uv.y")
        } else {
            XCTFail("Expected tubeWorms archetype mesh")
        }

        for seed: UInt64 in [0xCAFE_BABE, 0x1111_2222, 0x9876_5432, 0x5150_ABCD, 0x7777_4321] {
            let field = KelpOceanField(seed: seed)
            let flora = KelpFloraMeshBuilder.build(for: field)

            XCTAssertGreaterThan(flora.instances.count, 1100, "Ocean basin must populate rich kelp, coral & vent flora")
            XCTAssertEqual(flora.chunkSlices.count, KelpOceanField.chunkGridCount * KelpOceanField.chunkGridCount)

            var totalSliceInstances = 0
            var leftCorridorKelp = 0
            var rightCorridorKelp = 0

            for slices in flora.chunkSlices {
                for slice in slices {
                    totalSliceInstances += slice.instanceCount
                    let archType = slice.archetype
                    let baseHeight: Float
                    switch archType {
                    case .giantKelpTall: baseHeight = 20.0
                    case .giantKelpMedium: baseHeight = 14.0
                    case .bullKelp: baseHeight = 11.5
                    default: baseHeight = 2.2
                    }

                    for idx in slice.instanceStart..<(slice.instanceStart + slice.instanceCount) {
                        let inst = flora.instances[idx]
                        let xz = SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z)
                        let scale = inst.positionAndScale.w
                        let footR = archType.baseFootprintRadius * scale

                        // Verify slope & full transformed footprint grounding (zero floating tube-worm stalks or coral rims!)
                        let centerNearY = field.renderedNearSeabedHeight(atWorldXZ: xz)
                        XCTAssertLessThanOrEqual(inst.positionAndScale.y, centerNearY - 0.14)
                        if archType == .tubeWorms || archType == .brainCoralAndSponge {
                            XCTAssertGreaterThan(
                                field.seabedSample(atWorldXZ: xz).normalY,
                                0.72,
                                "Wide benthic colonies must sit on gentle seabed ledges (seed \(seed))"
                            )
                            for s in 0..<8 {
                                let ang = Float(s) / 8.0 * (.pi * 2.0)
                                let rim = KelpOceanField.wrapXZ(xz + SIMD2<Float>(cos(ang) * footR, sin(ang) * footR))
                                let rimNearY = field.renderedNearSeabedHeight(atWorldXZ: rim)
                                let rootY = inst.positionAndScale.y - (archType == .tubeWorms ? 0.18 : 0.10) * scale
                                XCTAssertLessThanOrEqual(
                                    rootY,
                                    rimNearY + 0.05,
                                    "Transformed \(archType) footprint root (\(rootY)) floated above Near-LOD seabed (\(rimNearY)) on seed \(seed)"
                                )
                            }
                        }

                        // Tall kelp canopies must stay safely submerged below sea surface waves
                        if archType == .giantKelpTall || archType == .giantKelpMedium || archType == .bullKelp {
                            let yScale = inst.params.w > 0.01 ? inst.params.w : inst.positionAndScale.w
                            let topY = inst.positionAndScale.y + baseHeight * yScale
                            XCTAssertLessThanOrEqual(topY, -1.8, "Kelp crown top (\(topY)) must remain submerged below surface waves")

                            if xz.y < -8.0 && xz.y > -170.0 {
                                if xz.x >= -50.0 && xz.x <= -14.0 { leftCorridorKelp += 1 }
                                if xz.x >= 14.0 && xz.x <= 50.0 { rightCorridorKelp += 1 }
                            }
                        }

                        // No flora inside any freestanding coral arch tunnel corridor!
                        for arch in field.arches {
                            let rel = KelpOceanField.wrapDeltaXZ(from: arch.centerXZ, to: xz)
                            let along = abs(simd_dot(rel, arch.forwardXZ))
                            let across = abs(simd_dot(rel, arch.spanRightXZ))
                            XCTAssertFalse(
                                along <= arch.lintelRadius + 6.0 && across <= arch.clearSpanWidth * 0.5 + 1.5,
                                "Flora placed inside coral arch \(arch.id) tunnel opening on seed \(seed)"
                            )
                        }

                        // No flora penetrating a volcanic chimney shaft!
                        for ch in field.chimneys {
                            let d = simd_length(KelpOceanField.wrapDeltaXZ(from: ch.baseXZ, to: xz))
                            XCTAssertGreaterThanOrEqual(
                                d,
                                ch.baseRadius + 0.75,
                                "Flora placed inside volcanic chimney \(ch.id) shaft on seed \(seed)"
                            )
                        }
                    }
                }
            }

            XCTAssertEqual(totalSliceInstances, flora.instances.count)
            XCTAssertGreaterThanOrEqual(leftCorridorKelp, 16, "Opening vista must be framed by giant kelp on the left")
            XCTAssertGreaterThanOrEqual(rightCorridorKelp, 16, "Opening vista must be framed by giant kelp on the right")
        }
    }

    func testGodRaysPresetsStaleTextureIsolationUpwardQuietClampAndWakeContinuity() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = KelpOceanField.generate(for: course)
        let flora = KelpFloraMeshBuilder.build(for: field)
        let sample = course.sample(atDistance: 40.0)

        // 1. Prime Sky Islands at the EXACT same 384×216 dimensions and 2x MSAA (`balanced` @ renderScale 1.0)
        //    so `skyCloudHalfColorTex` & `skyCloudHalfDepthTex` are NOT recreated when switching to Kelp Quiet!
        let skyPrimePerf = RenderPerformanceSettings(quality: .balanced, renderScale: 1.0, maxFPS: .fps60)
        let kelpQuietPerf = RenderPerformanceSettings(quality: .quiet, renderScale: 1.0, maxFPS: .fps60)
        let kelpBalPerf = RenderPerformanceSettings(quality: .balanced, renderScale: 1.0, maxFPS: .fps60)
        let kelpHighPerf = RenderPerformanceSettings(quality: .high, renderScale: 1.0, maxFPS: .fps60)

        let skySnap = RideRenderSnapshot(
            elapsed: 60.0, distance: sample.distance, physicalElevation: sample.physicalElevation,
            grade: sample.grade, speedMS: 10.0, targetWatts: 220, actualWatts: 220, ftp: 260, cadenceRPM: 88,
            zone: sample.zone, style: .skyIslands, isPaused: false, visualTime: 5.0,
            renderPerformance: skyPrimePerf
        )
        _ = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: skySnap, width: 384, height: 216, enableTAA: false))
        let skyDims = try XCTUnwrap(renderer.currentRenderTargetDimensions)

        func renderKelp(
            perf: RenderPerformanceSettings,
            visualTime: Double,
            startXZ: SIMD2<Float>,
            initialY: Float = -18.0,
            pitchAngle: Float = 0.0,
            enableTAA: Bool
        ) throws -> NSImage {
            var c = KelpSwimController()
            c.reset(field: field, startXZ: startXZ, headingRadians: 0.0, initialY: initialY)
            var state = c.makeRenderState()
            if abs(pitchAngle) > 1e-4 {
                state = KelpSwimRenderState(
                    isInitialized: state.isInitialized, worldPosition: state.worldPosition,
                    headingRadians: state.headingRadians, bankTrimNotch: state.bankTrimNotch,
                    swimDistanceMeters: state.swimDistanceMeters, depthMeters: state.depthMeters,
                    worldY: state.worldY, verticalSpeedMS: state.verticalSpeedMS,
                    currentSpeedMultiplier: state.currentSpeedMultiplier, currentIntensity: state.currentIntensity,
                    activeVerticalCurrent: state.activeVerticalCurrent, bankAngle: state.bankAngle,
                    pitchAngle: pitchAngle, shearIntensity: state.shearIntensity,
                    shearDirection: state.shearDirection, seabedClearanceMeters: state.seabedClearanceMeters
                )
            }
            let snap = RideRenderSnapshot(
                elapsed: 60.0, distance: sample.distance, physicalElevation: sample.physicalElevation,
                grade: sample.grade, speedMS: 9.5, targetWatts: 220, actualWatts: 220, ftp: 260, cadenceRPM: 88,
                zone: sample.zone, style: .kelpWorld, isPaused: false, visualTime: visualTime,
                renderPerformance: perf, kelpSwim: state
            )
            return try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 384, height: 216, enableTAA: enableTAA))
        }

        // 2. Render Quiet immediately on the exact same half-res targets -> verify targets reused, zero stale Sky bleed, and clean masks!
        let quietImg = try renderKelp(perf: kelpQuietPerf, visualTime: 6.0, startXZ: SIMD2<Float>(0, -68.0), enableTAA: false)
        let quietDims = try XCTUnwrap(renderer.currentRenderTargetDimensions)
        XCTAssertEqual(quietDims.width, skyDims.width)
        XCTAssertEqual(quietDims.height, skyDims.height)
        let quietMasks = try XCTUnwrap(renderer.inspectLastCompositeMasks())
        XCTAssertEqual(quietMasks.nanOrInfCount, 0)
        XCTAssertGreaterThan(quietMasks.riderCorePixels, 40, "Manta TAA rider core mask must survive Quiet god-rays + marine snow")
        XCTAssertEqual(quietMasks.waterPixels, 0, "Kelp flora coverage tag (0.20) must stay strictly below waterPixels threshold (0.25)")

        let balancedImg = try renderKelp(perf: kelpBalPerf, visualTime: 6.0, startXZ: SIMD2<Float>(0, -68.0), enableTAA: false)
        let balMasks = try XCTUnwrap(renderer.inspectLastCompositeMasks())
        XCTAssertEqual(balMasks.nanOrInfCount, 0)
        XCTAssertGreaterThan(balMasks.riderCorePixels, 40)
        XCTAssertEqual(balMasks.waterPixels, 0)

        let highImg = try renderKelp(perf: kelpHighPerf, visualTime: 6.0, startXZ: SIMD2<Float>(0, -68.0), enableTAA: true)
        let highMasks = try XCTUnwrap(renderer.inspectLastCompositeMasks())
        XCTAssertEqual(highMasks.nanOrInfCount, 0)
        XCTAssertGreaterThan(highMasks.riderCorePixels, 40)
        XCTAssertEqual(highMasks.waterPixels, 0)

        let qStats = try meanRGB(quietImg)
        let bStats = try meanRGB(balancedImg)
        let hStats = try meanRGB(highImg)
        for (label, s) in [("Quiet", qStats), ("Balanced", bStats), ("High", hStats)] {
            XCTAssertGreaterThan(s.b, s.r * 1.08, "\(label) Kelp World must remain richly blue-teal underwater (got \(s))")
            XCTAssertGreaterThan(s.g, 0.08, "\(label) Kelp World must not collapse black (got \(s))")
            XCTAssertLessThan(s.r, 0.65, "\(label) Kelp World must not bleed bright stale Sky Islands white clouds (got \(s))")
        }
        XCTAssertEqual(qStats.b, bStats.b, accuracy: 0.14)

        // 3. Shallow upward-looking Quiet vs High parity (verifies Quiet clips analytic god-rays at sea surface!)
        let shallowQuiet = try renderKelp(perf: kelpQuietPerf, visualTime: 4.0, startXZ: SIMD2<Float>(0, -68.0), initialY: -4.2, pitchAngle: 0.35, enableTAA: false)
        let shallowHigh = try renderKelp(perf: kelpHighPerf, visualTime: 4.0, startXZ: SIMD2<Float>(0, -68.0), initialY: -4.2, pitchAngle: 0.35, enableTAA: false)
        let sqUpper = try meanRGB(shallowQuiet, upperHalfOnly: true)
        let shUpper = try meanRGB(shallowHigh, upperHalfOnly: true)
        XCTAssertEqual(sqUpper.r, shUpper.r, accuracy: 0.05, "Shallow upward Quiet god-rays must not integrate above sea surface (quiet=\(sqUpper), high=\(shUpper))")
        XCTAssertEqual(sqUpper.b, shUpper.b, accuracy: 0.08)

        // 4. Wake-parting continuity across the 8 cm center zone on a real giant kelp stalk!
        let tallKelpInst = try XCTUnwrap(
            flora.chunkSlices.flatMap { $0 }
                .first(where: { $0.archetype == .giantKelpTall })
                .map { flora.instances[$0.instanceStart] }
        )
        let kelpXZ = SIMD2<Float>(tallKelpInst.positionAndScale.x, tallKelpInst.positionAndScale.z)
        let kelpMidY = min(-8.0, tallKelpInst.positionAndScale.y + 8.0)
        let wakeA = try renderKelp(perf: kelpHighPerf, visualTime: 9.0, startXZ: KelpOceanField.wrapXZ(kelpXZ + SIMD2<Float>(0.06, 0.0)), initialY: kelpMidY, enableTAA: false)
        let wakeB = try renderKelp(perf: kelpHighPerf, visualTime: 9.0, startXZ: KelpOceanField.wrapXZ(kelpXZ + SIMD2<Float>(0.10, 0.0)), initialY: kelpMidY, enableTAA: false)
        let wakeDiff = try XCTUnwrap(meanAbsDiff(wakeA, wakeB))
        XCTAssertLessThan(wakeDiff, 3.5, "Manta-wake kelp parting must stay smooth across the 8 cm center zone (diff=\(wakeDiff))")

        // 5. Toroidal ±1600 m seam continuity for kelp swell, manta-wake parting, marine snow & god-rays!
        let seamA = try renderKelp(perf: kelpHighPerf, visualTime: 12.5, startXZ: SIMD2<Float>(1599.95, -68.0), enableTAA: false)
        let seamB = try renderKelp(perf: kelpHighPerf, visualTime: 12.5, startXZ: SIMD2<Float>(-1599.95, -68.0), enableTAA: false)
        let seamDiff = try XCTUnwrap(meanAbsDiff(seamA, seamB))
        XCTAssertLessThan(seamDiff, 3.0, "Kelp flora, manta-wake parting, marine snow & god-rays must be seamless across x = ±1600 m (diff=\(seamDiff))")
    }

    private func meanRGB(_ image: NSImage, upperHalfOnly: Bool = false) throws -> (r: Double, g: Double, b: Double) {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            throw XCTSkip("Could not decode bitmap")
        }
        let maxY = upperHalfOnly ? (rep.pixelsHigh / 2) : rep.pixelsHigh
        var rSum = 0.0, gSum = 0.0, bSum = 0.0, n = 0.0
        for y in stride(from: 0, to: maxY, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                rSum += Double(c.redComponent)
                gSum += Double(c.greenComponent)
                bSum += Double(c.blueComponent)
                n += 1.0
            }
        }
        return (rSum / max(1, n), gSum / max(1, n), bSum / max(1, n))
    }

    private func meanAbsDiff(_ a: NSImage, _ b: NSImage) -> Double? {
        guard let tA = a.tiffRepresentation, let rA = NSBitmapImageRep(data: tA),
              let tB = b.tiffRepresentation, let rB = NSBitmapImageRep(data: tB),
              rA.pixelsWide == rB.pixelsWide, rA.pixelsHigh == rB.pixelsHigh else { return nil }
        var sum = 0.0, n = 0.0
        for y in stride(from: 0, to: rA.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rA.pixelsWide, by: 2) {
                guard let cA = rA.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      let cB = rB.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                sum += (abs(Double(cA.redComponent - cB.redComponent))
                      + abs(Double(cA.greenComponent - cB.greenComponent))
                      + abs(Double(cA.blueComponent - cB.blueComponent))) * 255.0 / 3.0
                n += 1.0
            }
        }
        return n > 0 ? sum / n : nil
    }
}
