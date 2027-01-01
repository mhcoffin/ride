import XCTest
@testable import Ride
@testable import RideWorld

final class RiverValleyTimingTests: XCTestCase {
    @MainActor
    func testWatershedFrameTimeAtStartFoothillsAndMountains() throws {
        try checkFrameTimes(power: 0.65, positions: [30, 22_000, 47_000], sizes: [(1440, 860), (2880, 1720)])
    }

    @MainActor
    func testThresholdApproachFrameTimeAtRetina() throws {
        try checkFrameTimes(power: 1.05, positions: [36_000], sizes: [(2880, 1720)])
    }

    @MainActor
    private func checkFrameTimes(power: Double, positions: [Float], sizes: [(Int, Int)]) throws {
        let renderer = try XCTUnwrap(MetalRideRenderer(engine: nil, loadCustomAssets: false))
        let workout = Workout(name: "Watershed GPU probe", intervals: [
            WorkoutInterval(name: "Ride", duration: 14_400, startPowerFraction: power)
        ])
        let course = CourseGenerator.generate(from: workout, sampleStep: 2)
        let route = RiverValleyTerrain.generate(for: course).adaptedCourse
        for u in positions {
            let position = try XCTUnwrap(route.samples.min { abs(-$0.position.z - u) < abs(-$1.position.z - u) })
            let sample = course.sample(atTime: position.time)
            for size in sizes {
                var timings: [Double] = []
                for frame in 0..<10 {
                    let snapshot = RideRenderSnapshot(
                        elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
                        grade: sample.grade, speedMS: sample.speed, targetWatts: 180, actualWatts: 180,
                        ftp: 260, cadenceRPM: 88, zone: sample.zone, style: .riverValley,
                        isPaused: false, visualTime: 12.4 + Double(frame) * 0.016,
                        wildlifeDensities: .uniform(0.85), renderPerformance: .high
                    )
                    renderer.lastSnapshotGPUTimeMS = 0
                    _ = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapshot, width: size.0, height: size.1, enableTAA: true))
                    if frame >= 3 { timings.append(renderer.lastSnapshotGPUTimeMS) }
                }
                XCTAssertTrue(timings.allSatisfy { $0 > 0 })
                let sorted = timings.sorted()
                let median = sorted[sorted.count / 2]
                print("[River Valley GPU] power=\(power), u=\(u), \(size.0)x\(size.1): median \(median) ms, min \(sorted[0]) ms")
                XCTAssertLessThan(median, 16.67, "The full watershed must retain a 60 FPS GPU budget near the start and range")
            }
        }
    }
}
