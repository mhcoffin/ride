import XCTest
@testable import Ride

final class ZwiftClickTests: XCTestCase {
    func testDiscoveryIsLimitedToClickV2() {
        XCTAssertEqual(ClickPod(manufacturerData: Data([0x4a, 0x09, 0x0b, 1])), .left)
        XCTAssertEqual(ClickPod(manufacturerData: Data([0x4a, 0x09, 0x0a])), .right)
        XCTAssertNil(ClickPod(manufacturerData: Data([0x4a, 0x09, 0x09])))
        XCTAssertNil(ClickPod(manufacturerData: Data([0x4a, 0x09])))
        XCTAssertNil(ClickPod(manufacturerData: Data([0, 0, 0x0b])))
    }

    func testActiveLowKeypadReports() {
        // Studio capture from the two Click V2 pods: +, −, then neutral on release.
        XCTAssertEqual(ClickButtons.decode(Data([0x23, 8, 0xff, 0xdf, 0xff, 0xff, 15])), .plus)
        XCTAssertEqual(ClickButtons.decode(Data([0x23, 8, 0xff, 0xfd, 0xff, 0xff, 15])), .minus)
        XCTAssertEqual(ClickButtons.decode(Data([0x23, 8, 0xff, 0xdd, 0xff, 0xff, 15])), [.plus, .minus])
        XCTAssertEqual(ClickButtons.decode(Data([0x23, 8, 0xff, 0xff, 0xff, 0xff, 15])), [])
        // The direction pad and face buttons do not move the camera.
        XCTAssertEqual(ClickButtons.decode(Data([0x23, 8, 0xee, 0xff, 0xff, 0xff, 15, 0x12, 0])), [])
        XCTAssertNil(ClickButtons.decode(Data([0xff, 3, 0])))
        XCTAssertNil(ClickButtons.decode(Data([0x23, 8, 0xff, 0xdf])))
        XCTAssertNil(ClickButtons.decode(Data([0x23, 8, 0xff, 0xff, 0xff, 0xff, 16])))
    }

    @MainActor
    func testLostReleaseExpires() async throws {
        let click = ZwiftClickController()
        click.updateButtons(.plus, for: .right)
        XCTAssertEqual(click.buttons, .plus)
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(click.buttons, [])
    }

    @MainActor
    func testMirroredReportsAndPodDisconnects() {
        let click = ZwiftClickController()
        click.updateButtons(.plus, for: .right)
        click.updateButtons(.plus, for: .left)
        click.updateButtons([], for: .right)
        XCTAssertEqual(click.buttons, .plus)
        click.updateButtons(.minus, for: .right)
        XCTAssertEqual(click.buttons, [.plus, .minus])
        click.updateButtons(nil, for: .left)
        XCTAssertEqual(click.buttons, .minus)
        click.updateButtons(nil, for: .right)
        XCTAssertEqual(click.buttons, [])
    }

    @MainActor
    func testCameraCombinesKeyboardAndClickWithoutChangingTrainer() {
        let engine = RideEngine()
        let target = engine.targetWatts
        engine.setClickHeld(.plus)
        XCTAssertEqual(engine.makeRenderSnapshot(frameDelta: 1 / 60).lookYaw, RideEngine.maxLookYawRadians)
        engine.setLookRightHeld(true)
        engine.setClickHeld([])
        XCTAssertEqual(engine.lookYawTarget, RideEngine.maxLookYawRadians)
        engine.setClickHeld(.minus)
        XCTAssertEqual(engine.lookYawTarget, 0)
        engine.setLookRightHeld(false)
        XCTAssertEqual(engine.lookYawTarget, -RideEngine.maxLookYawRadians)
        engine.setClickHeld([.plus, .minus])
        XCTAssertEqual(engine.lookYawTarget, 0)
        engine.setClickHeld(.minus)
        engine.setClickHeld([])
        XCTAssertEqual(engine.lookYawTarget, 0)
        engine.setClickHeld(.plus)
        engine.resetLook()
        XCTAssertEqual(engine.lookYawTarget, 0)
        engine.freeze()
        engine.setClickHeld(.minus)
        XCTAssertEqual(engine.lookYawTarget, 0)
        XCTAssertEqual(engine.trainerMode, .simulator)
        XCTAssertEqual(engine.targetWatts, target)
    }
}
