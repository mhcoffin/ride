import SwiftUI
import XCTest
@testable import Ride

final class TrainerControlWarningTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_765_500_000)

    @MainActor
    private func withRide(_ check: (RideEngine, BluetoothFTMSTrainer, BluetoothSensorStatus) -> Void) throws {
        let suite = "ride.tests.control.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // No saved devices or pairing. Deliver all events synchronously on the main actor.
        let trainer = BluetoothFTMSTrainer(userDefaults: defaults, persistRememberedDevices: false)
        defer { trainer.stop() }
        let engine = RideEngine(
            loadPersistedCustomJersey: false,
            activityRecorder: ActivityRecorder(activitiesDirectory: root, iCloudMirrorDirectory: nil),
            bluetoothTrainer: trainer, startPlaying: false, userDefaults: defaults,
            appSupportDirectory: root, audioCueHandler: { _ in }
        )
        engine.trainerMode = .bluetooth
        var status = BluetoothSensorStatus.empty
        status.connectedTrainerID = UUID()
        trainer.onConnectionStateChange?(.connected("Test trainer"))
        trainer.onSensorStatusChange?(status)
        check(engine, trainer, status)
    }

    private func sample(_ seconds: Double) -> TrainerTelemetry {
        TrainerTelemetry(watts: 210, cadenceRPM: 90, timestamp: start.addingTimeInterval(seconds))
    }

    @MainActor
    func testAcquisitionRequiresSustainedTrainerDataAcrossModesAndWorlds() throws {
        try withRide { engine, trainer, status in
            engine.visualStyle = .skyIslands
            engine.ergControlMode = .strictERG
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
            trainer.onTelemetry?(sample(0))
            XCTAssertTrue(engine.isPlaying)
            trainer.onTelemetry?(sample(2.9))
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
            trainer.onSensorStatusChange?(status) // A repeated denial must not restart grace.
            trainer.onTelemetry?(sample(3))
            XCTAssertTrue(engine.shouldWarnAboutTrainerControl)

            engine.ergControlMode = .softERG
            engine.showMinimalHUD = true
            engine.visualStyle = .alpineHigh
            XCTAssertTrue(engine.shouldWarnAboutTrainerControl)

            var granted = status
            granted.hasTrainerControl = true
            trainer.onSensorStatusChange?(granted)
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
            engine.trainerMode = .simulator
            trainer.onSensorStatusChange?(status)
            trainer.onTelemetry?(sample(7))
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
        }
    }

    @MainActor
    func testWarningStaysAvailableWhenRiderPausesToTroubleshoot() throws {
        try withRide { engine, trainer, status in
            trainer.onTelemetry?(TrainerTelemetry(timestamp: start))
            trainer.onTelemetry?(TrainerTelemetry(timestamp: start.addingTimeInterval(3)))
            XCTAssertTrue(engine.isWaitingToStart)
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)

            trainer.onTelemetry?(sample(4))
            engine.advanceClock(dt: 0.1, now: start.addingTimeInterval(4.1))
            XCTAssertTrue(engine.shouldWarnAboutTrainerControl)
            engine.togglePlayPause()
            XCTAssertTrue(engine.activityRecorder.isRecording)
            XCTAssertTrue(engine.shouldWarnAboutTrainerControl)
            engine.togglePlayPause()

            // Fresh zero-watt packets while the rider reaches for the settings button.
            for step in 1...10 {
                let now = start.addingTimeInterval(4.1 + Double(step) * 0.25)
                trainer.onTelemetry?(TrainerTelemetry(timestamp: now))
                engine.advanceClock(dt: 0.25, now: now)
            }
            XCTAssertTrue(engine.isAutoPaused)
            XCTAssertTrue(engine.shouldWarnAboutTrainerControl)
            var granted = status
            granted.hasTrainerControl = true
            trainer.onSensorStatusChange?(granted)
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
        }
    }

    @MainActor
    func testRevocationWarnsImmediatelyAndReconnectGetsNewGrace() throws {
        try withRide { engine, trainer, status in
            var granted = status
            granted.hasTrainerControl = true
            trainer.onSensorStatusChange?(granted)
            trainer.onTelemetry?(sample(0))
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
            trainer.onSensorStatusChange?(status)
            XCTAssertTrue(engine.shouldWarnAboutTrainerControl)
            trainer.onSensorStatusChange?(granted)
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
            trainer.onSensorStatusChange?(status)
            XCTAssertTrue(engine.shouldWarnAboutTrainerControl)

            trainer.onConnectionStateChange?(.reconnecting("Test trainer"))
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
            trainer.onConnectionStateChange?(.connected("Test trainer"))
            trainer.onSensorStatusChange?(status)
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
            trainer.onTelemetry?(sample(5))
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
            trainer.onTelemetry?(sample(8))
            XCTAssertTrue(engine.shouldWarnAboutTrainerControl)
            trainer.onConnectionStateChange?(.disconnected)
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
        }
    }

    @MainActor
    func testHeartRateCannotStartOrSustainWarningAndResetClearsIt() throws {
        try withRide { engine, trainer, _ in
            engine.togglePlayPause()
            var heartRate = sample(-5)
            heartRate.isTrainerPowerUpdate = false
            trainer.onTelemetry?(heartRate)
            trainer.onTelemetry?(sample(0))
            heartRate.timestamp = start.addingTimeInterval(3)
            trainer.onTelemetry?(heartRate)
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
            trainer.onTelemetry?(sample(3))
            XCTAssertTrue(engine.shouldWarnAboutTrainerControl)
            heartRate.timestamp = start.addingTimeInterval(8)
            trainer.onTelemetry?(heartRate)
            engine.advanceClock(dt: 0.1, now: heartRate.timestamp)
            XCTAssertTrue(engine.isBluetoothTelemetryStale)
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
            trainer.onTelemetry?(sample(9))
            XCTAssertTrue(engine.shouldWarnAboutTrainerControl)
            trainer.onTelemetry?(TrainerTelemetry(timestamp: start.addingTimeInterval(10), isSyntheticReset: true))
            XCTAssertFalse(engine.shouldWarnAboutTrainerControl)
        }
    }

    @MainActor
    func testWarningFitsOneCompactRowAtMinimumWindowWidth() {
        let host = NSHostingView(rootView: TrainerControlWarning {})
        host.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(host.fittingSize.width, 960 - 32)
        XCTAssertLessThanOrEqual(host.fittingSize.height, 40)
    }
}
