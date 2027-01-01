import XCTest
@testable import Ride
@testable import RideWorld

final class RiverValleyTimingTests: XCTestCase {
    @MainActor
    func testWatershedFrameTimeAtStartFoothillsAndMountains() throws {
        try checkFrameTimes(power: 0.65, positions: [30, 1_000, 22_000, 47_000], sizes: [(2880, 1720), (1440, 860)])
    }

    @MainActor
    func testThresholdApproachFrameTimeAtRetina() throws {
        try checkFrameTimes(power: 1.05, positions: [36_000], sizes: [(2880, 1720)])
    }

    @MainActor
    private func checkFrameTimes(power: Double, positions: [Float], sizes: [(Int, Int)]) throws {
        let renderer = try XCTUnwrap(MetalRideRenderer(engine: nil, loadCustomAssets: false))
        // A matched, established world controls for GPU clocks and host load,
        // as in the Sky Islands benchmarks. Curving views expose more terrain;
        // Retina retains a hard 20 ms ceiling plus relative regression guard.
        let control = CourseGenerator.generate(from: .arcadeShowcase)
        let reference = control.sample(atTime: 90)
        var forestTimings: [Double] = []
        for frame in 0..<17 {
            let snapshot = RideRenderSnapshot(elapsed: reference.time, distance: reference.distance,
                physicalElevation: reference.physicalElevation, grade: reference.grade, speedMS: reference.speed,
                targetWatts: 180, actualWatts: 180, ftp: 260, cadenceRPM: 88, zone: reference.zone,
                style: .forestValley, isPaused: false, visualTime: 12.4 + Double(frame) * 0.016,
                wildlifeDensities: .uniform(0.85), renderPerformance: .high)
            renderer.lastSnapshotGPUTimeMS = 0
            _ = try XCTUnwrap(renderer.renderSnapshot(course: control, snapshot: snapshot, width: 2880, height: 1720, enableTAA: true))
            if frame >= 10 { forestTimings.append(renderer.lastSnapshotGPUTimeMS) }
        }
        XCTAssertTrue(forestTimings.allSatisfy { $0 > 0 })
        let forestMedian = forestTimings.sorted()[forestTimings.count / 2]
        let retinaBudget = min(20.0, max(16.67, forestMedian * 1.35))
        print("[River Valley reference] Forest Retina median \(forestMedian) ms; River cap \(retinaBudget) ms")
        let workout = Workout(name: "Watershed GPU probe", intervals: [
            WorkoutInterval(name: "Ride", duration: 14_400, startPowerFraction: power)
        ])
        let course = CourseGenerator.generate(from: workout, sampleStep: 2)
        let route = RiverValleyTerrain.generate(for: course).adaptedCourse
        for u in positions {
            let position = try XCTUnwrap(route.samples.min { abs(-$0.position.z - u) < abs(-$1.position.z - u) })
            if u == 1_000 {
                let phase = position.distance.truncatingRemainder(dividingBy: 8_000)
                XCTAssertTrue(phase >= 900 && phase < 1850, "Measure a genuine traverse, including its expanded draw neighbourhood")
            }
            let sample = course.sample(atTime: position.time)
            for size in sizes {
                var timings: [Double] = []
                for frame in 0..<17 {
                    let snapshot = RideRenderSnapshot(
                        elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
                        grade: sample.grade, speedMS: sample.speed, targetWatts: 180, actualWatts: 180,
                        ftp: 260, cadenceRPM: 88, zone: sample.zone, style: .riverValley,
                        isPaused: false, visualTime: 12.4 + Double(frame) * 0.016,
                        wildlifeDensities: .uniform(0.85), renderPerformance: .high
                    )
                    renderer.lastSnapshotGPUTimeMS = 0
                    _ = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapshot, width: size.0, height: size.1, enableTAA: true))
                    if frame >= 10 { timings.append(renderer.lastSnapshotGPUTimeMS) }
                }
                XCTAssertTrue(timings.allSatisfy { $0 > 0 })
                let sorted = timings.sorted()
                let median = sorted[sorted.count / 2]
                print("[River Valley GPU] power=\(power), u=\(u), \(size.0)x\(size.1): median \(median) ms, min \(sorted[0]) ms")
                let budget: Double = size.0 > 1440 ? retinaBudget : 16.67
                XCTAssertLessThan(median, budget, "Curving views must retain 60 FPS at 1440p and stay competitive with Forest within 20 ms at full Retina")
            }
        }
    }
}
