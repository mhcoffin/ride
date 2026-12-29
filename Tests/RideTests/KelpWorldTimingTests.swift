import XCTest
import simd
@testable import Ride
@testable import RideWorld
@testable import RideKelpWorld

/// Isolated timing tests for Kelp World. `scripts/test.sh` runs every `*TimingTests` class alone,
/// after parallel tests, so concurrent CPU/GPU work never skews measurements.
final class KelpWorldTimingTests: XCTestCase {
    func testKelpWorldFirstSwitchBuildTime() {
        for seed: UInt64 in [0x1111_2222, 0xCAFE_BABE, 0x9876_5432] {
            let t0 = CFAbsoluteTimeGetCurrent()
            let field = KelpOceanField(seed: seed)
            let terrain = KelpTerrainMeshBuilder.build(for: field)
            let structures = KelpStructuresMeshBuilder.build(for: field)
            let flora = KelpFloraMeshBuilder.build(for: field)
            let faunaMeshes = KelpFaunaMeshLibrary.build()
            let faunaPop = KelpFaunaSimulator.generatePopulation(for: field)
            let elapsed = CFAbsoluteTimeGetCurrent() - t0

            XCTAssertLessThan(elapsed, 1.8, "Full Kelp World first-switch build must stay < 1.8 s (seed=\(seed), took \(String(format: "%.3f", elapsed)) s)")
            XCTAssertFalse(terrain.nearVertices.isEmpty)
            XCTAssertFalse(structures.structureVertices.isEmpty)
            XCTAssertFalse(flora.instances.isEmpty)
            XCTAssertFalse(faunaMeshes.vertices.isEmpty)
            XCTAssertFalse(faunaPop.whales.isEmpty)
        }
    }

    @MainActor
    private func warmedGPUTime(
        _ renderer: MetalRideRenderer,
        _ course: Course,
        width: Int,
        height: Int,
        frame: (Int) -> RideRenderSnapshot
    ) throws -> (minMS: Double, medianMS: Double) {
        for step in 0..<3 {
            _ = renderer.renderSnapshot(course: course, snapshot: frame(step), width: width, height: height, enableTAA: true)
        }
        var samples: [Double] = []
        for step in 3..<11 {
            renderer.lastSnapshotGPUTimeMS = 0
            _ = try XCTUnwrap(
                renderer.renderSnapshot(course: course, snapshot: frame(step), width: width, height: height, enableTAA: true),
                "Kelp benchmark frame at \(width)x\(height) must render cleanly"
            )
            if renderer.lastSnapshotGPUTimeMS > 0 {
                samples.append(renderer.lastSnapshotGPUTimeMS)
            }
        }
        XCTAssertEqual(samples.count, 8, "GPU timing timestamps must be recorded for all 8 benchmark frames at \(width)x\(height)")
        let sorted = samples.sorted()
        return (try XCTUnwrap(sorted.first), sorted[sorted.count / 2])
    }

    @MainActor
    func testKelpWorldRetinaAnd1440pGPUTiming() throws {
        guard let renderer = MetalRideRenderer(engine: nil, loadCustomAssets: false) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let field = KelpOceanField.generate(for: course)
        let sample = course.sample(atDistance: 40.0)

        // Baseline: Forest Valley at Retina 2880x1720 TAA-on High (relative ceiling prevents warm-Mac CI flakes)
        let forestRetina = try warmedGPUTime(renderer, course, width: 2880, height: 1720) { step in
            RideRenderSnapshot(
                elapsed: 60.0 + Double(step) * 0.05,
                distance: sample.distance + Double(step) * 0.5,
                physicalElevation: sample.physicalElevation,
                grade: sample.grade,
                speedMS: 9.5,
                targetWatts: 220,
                actualWatts: 220,
                ftp: 260,
                cadenceRPM: 88,
                zone: sample.zone,
                style: .forestValley,
                isPaused: false,
                visualTime: 5.0 + Double(step) * 0.05,
                renderPerformance: .high
            )
        }

        let cue = SkyWorkoutCueState.evaluate(
            course: course, elapsed: 110.0, distance: sample.distance,
            ergControlMode: .strictERG, effectiveSpeedMS: 9.5, ftp: 260,
            intensityBias: 1.0, isExtendedRide: false
        )

        let heroArch = field.arches[0]
        let heroChimney = field.chimneys[0]
        let poses: [(name: String, xz: SIMD2<Float>, y: Float, densities: KelpFaunaDensitySettings)] = [
            ("KelpCathedral", SIMD2<Float>(0.0, -56.0), -20.0, .uniform(0.60)),
            ("CoralArchSwimThrough", SIMD2<Float>(heroArch.centerXZ.x, heroArch.centerXZ.y + 34.0), heroArch.channelFloorY + 9.0, .uniform(0.60)),
            ("VolcanicTrench", SIMD2<Float>(heroChimney.baseXZ.x, heroChimney.baseXZ.y + 38.0), heroChimney.topY + 4.0, .uniform(0.60)),
            ("DenseFauna", SIMD2<Float>(0.0, -82.0), -21.0, .uniform(1.00))
        ]

        let retinaLimitMS = max(16.0, forestRetina.minMS * 1.35)
        let midResLimitMS = max(10.0, forestRetina.minMS * 0.85)

        for pose in poses {
            var ctrl = KelpSwimController()
            ctrl.reset(field: field, startXZ: pose.xz, headingRadians: 0.0, initialY: pose.y)
            let swimState = ctrl.makeRenderState()

            let t1440 = try warmedGPUTime(renderer, course, width: 1440, height: 860) { step in
                RideRenderSnapshot(
                    elapsed: 110.0 + Double(step) * 0.05,
                    distance: sample.distance + Double(step) * 0.5,
                    physicalElevation: sample.physicalElevation,
                    grade: sample.grade,
                    speedMS: 9.5,
                    targetWatts: 230,
                    actualWatts: 230,
                    ftp: 260,
                    cadenceRPM: 90,
                    zone: .threshold,
                    style: .kelpWorld,
                    isPaused: false,
                    visualTime: 6.0 + Double(step) * 0.05,
                    renderPerformance: .high,
                    kelpSwim: swimState,
                    kelpWorkoutCue: cue,
                    kelpFaunaDensities: pose.densities
                )
            }
            XCTAssertGreaterThan(t1440.minMS, 0.0, "1440x860 GPU timing sample must be positive")
            XCTAssertLessThan(
                t1440.minMS,
                midResLimitMS,
                "Kelp World \(pose.name) 1440x860 GPU min \(String(format: "%.2f", t1440.minMS)) ms exceeded limit \(String(format: "%.2f", midResLimitMS)) ms"
            )

            let tRetina = try warmedGPUTime(renderer, course, width: 2880, height: 1720) { step in
                RideRenderSnapshot(
                    elapsed: 110.0 + Double(step) * 0.05,
                    distance: sample.distance + Double(step) * 0.5,
                    physicalElevation: sample.physicalElevation,
                    grade: sample.grade,
                    speedMS: 9.5,
                    targetWatts: 230,
                    actualWatts: 230,
                    ftp: 260,
                    cadenceRPM: 90,
                    zone: .threshold,
                    style: .kelpWorld,
                    isPaused: false,
                    visualTime: 6.0 + Double(step) * 0.05,
                    renderPerformance: .high,
                    kelpSwim: swimState,
                    kelpWorkoutCue: cue,
                    kelpFaunaDensities: pose.densities
                )
            }
            XCTAssertGreaterThan(tRetina.minMS, 0.0, "Retina 2880x1720 GPU timing sample must be positive")
            XCTAssertLessThan(
                tRetina.minMS,
                retinaLimitMS,
                "Kelp World \(pose.name) Retina 2880x1720 GPU min \(String(format: "%.2f", tRetina.minMS)) ms exceeded limit \(String(format: "%.2f", retinaLimitMS)) ms (forest=\(String(format: "%.2f", forestRetina.minMS)) ms)"
            )
        }
    }
}
