import XCTest
@testable import Ride
@testable import RideWorld

private extension ZwiftConnectionLog {
    static func read(at url: URL, launched: Date, now: Date, zone: TimeZone) -> Self? {
        if case .waiting(let sample) = inspect(at: url, launched: launched, now: now, zone: zone) {
            return sample
        }
        return nil
    }
}

@MainActor
private final class FakeZwift: ZwiftSession {
    var problem: String?
    var progress: ZwiftProgress = .opening
    var hasClosed = false
    var gameExited = false
    var actions: [String] = []
    func preflight() -> String? { problem }
    func launch() { actions.append("launch") }
    func poll() -> ZwiftProgress { progress }
    func requestQuit() { actions.append("quit") }
}

final class ClickActivationTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    private let now: ContinuousClock.Instant = .now

    private func isolatedDefaults() -> UserDefaults {
        let name = "ride.test.activation.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testFreshLogRequiresCompleteDistinctConnectionRecordsAndFreshSession() throws {
        let file = try directory().appending(path: "Log.txt")
        let launch = ISO8601DateFormatter().date(from: "2026-12-03T23:59:55Z")!
        func read(_ text: String) throws -> ZwiftConnectionLog? {
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: launch.addingTimeInterval(11)], ofItemAtPath: file.path)
            return ZwiftConnectionLog.read(at: file, launched: launch, now: launch.addingTimeInterval(12),
                                           zone: TimeZone(secondsFromGMT: 0)!)
        }
        let header = "[23:59:56] Log Time: 23:59:56 2026-12-03\r\n"
        let first = "[23:59:58] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click 12ab.\r\n"
        let second = "[00:00:01] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click CD34."
        let state = "[23:59:57] INFO LEVEL: [GameState] ZSF_LOAD -> ZSF_PAIRING_SCREEN\r\n"
        let other = """
        [23:59:57] INFO LEVEL: [ZwiftProtocol] Searching for Zwift Click 9876.
        [23:59:58] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click 12AB.
        [23:59:58] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click 12345.
        [23:59:58] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click 1234. Failed
        [23:59:54] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click 1111.
        [00:00:10] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click 2222.

        """
        let body = "\(state)\(first)\(other)\(second)"
        let partial = try XCTUnwrap(read("\(header)\(body)"))
        XCTAssertEqual(partial.clicks, ["12AB"])
        XCTAssertEqual(try read("\u{FEFF}\(header)\(body)"), partial)
        XCTAssertTrue(partial.isPairingOrHome)
        let complete = try XCTUnwrap(read("\(header)\(body)\n[00:00:03] [GameState] ZSF_PAIRING_SCREEN -> ZSF_RIDING\n"))
        XCTAssertEqual(complete.clicks, ["12AB", "CD34"])
        XCTAssertFalse(complete.isPairingOrHome)
        try FileManager.default.setAttributes([.modificationDate: launch.addingTimeInterval(-20)], ofItemAtPath: file.path)
        XCTAssertNil(ZwiftConnectionLog.read(at: file, launched: launch, now: launch.addingTimeInterval(12),
                                              zone: TimeZone(secondsFromGMT: 0)!))
        XCTAssertNil(try read("\(body)\n"))
        for bad in ["[23:59:55] Log Time: 23:59:55 2026-12-03", "[23:59:56] Log Time: 23:59:56 2026-12-02",
                    "[23:59:56] Log Time: 23:59:56 2026-12-04", "[23:59:56] Log Time: 23:59:57 2026-12-03"] {
            XCTAssertNil(try read("\(bad)\n\(body)\n"))
        }
        XCTAssertEqual(try read("\(header)\(second)\n")?.clicks, ["CD34"])
    }

    func testLogDiagnosticsAndPaddedDesktopFormats() throws {
        let file = try directory().appending(path: "Log.txt")
        let launch = ISO8601DateFormatter().date(from: "2026-12-03T09:00:00Z")!
        let now = launch.addingTimeInterval(12)
        func inspect(_ text: String? = nil) throws -> ZwiftProgress {
            if let text {
                try text.write(to: file, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
            }
            return ZwiftConnectionLog.inspect(at: file, launched: launch, now: now, zone: TimeZone(secondsFromGMT: 0)!)
        }
        guard case .logUnavailable(let missing) = try inspect() else { return XCTFail("Missing log") }
        XCTAssertTrue(missing.contains("Log.txt"))
        guard case .logUnavailable(let malformed) = try inspect("unknown header\n") else {
            return XCTFail("Unknown format")
        }
        XCTAssertTrue(malformed.contains("header"))
        let discovered = """
        [09:00:01] Log Time: 09:00:01 2026-12-03
        [09:00:02] "Zwift Click ABCD" adding component type: 23 (BLE)
        [09:00:02]              Non-Selected: Zwift Click ABCD (0x01234567) [BLE]
        [09:00:03] [BLE] Unpair "Zwift Click ABCD", address = 00000000-0000-0000-0000-000000000000 (unpaired)

        """
        guard case .waiting(let discovery?) = try inspect(discovered) else { return XCTFail("Mac discovery") }
        XCTAssertTrue(discovery.sawUnselectedClick)
        XCTAssertTrue(discovery.clicks.isEmpty)
        XCTAssertFalse(discovery.hasActivationTarget)
        let log = """
        Zwift startup
        [09:00:01] Log Time: 09:00:01 2026-12-03
        [09:00:02] [ZwiftProtocol] Comms established with Zwift Click DEAF.
        [ 9:00:03] INFO LEVEL: Log Time: 09:00:03 2026-12-03
        [ 9:00:04]  INFO LEVEL:  [ZwiftProtocol]   Comms established with Zwift Click ABCD.
        [ 9:00:05] Comms established with Zwift Click 1234
        [ 9:00:06] ERROR LEVEL: Comms established with Zwift Click 7890.
        [ 9:00:07] [BLE] Selected Zwift Click 5678.
        [ 9:00:08] [GameState] ZSF_LOAD -> ZSF_PAIRING_SCREEN

        """
        guard case .waiting(let sample?) = try inspect(log) else { return XCTFail("Current log") }
        XCTAssertEqual(sample.clicks, ["ABCD", "1234"])
        XCTAssertTrue(sample.hasActivationTarget)
        XCTAssertTrue(sample.isPairingOrHome)
    }

    func testMacSingleLeftClickIdentificationAuthHandshakeAndDisconnectHandling() throws {
        let file = try directory().appending(path: "Log.txt")
        let launch = ISO8601DateFormatter().date(from: "2026-12-30T19:43:50Z")!
        let now = launch.addingTimeInterval(120)
        let zone = TimeZone(secondsFromGMT: 0)!
        func parse(_ text: String) throws -> ZwiftConnectionLog {
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
            return try XCTUnwrap(ZwiftConnectionLog.read(at: file, launched: launch, now: now, zone: zone))
        }

        // Mirrors a real macOS Zwift 1.127.0 session: only the Left Click connects for
        // ZP User Input (0B serial / Device ID 11), the Right Click stays Non-Selected,
        // and the auth challenge/response write occurs ~18s after Comms established.
        let macSession = """
        [19:44:01] Log Time: 19:44:01 2026-12-30\r
        [19:44:15] INFO LEVEL: [GameState] ZSF_POST_LOGIN_INIT -> ZSF_PAIRING_SCREEN\r
        [19:44:15] INFO LEVEL: [GameState] ZSF_PAIRING_SCREEN -> ZSF_DROPIN_SCREEN\r
        [19:44:18] [BLE] Sending DEVICE - BLE CONNECTED [ UUID: 11111111-2222-3333-4444-555555555555 ] Zwift Click 2E28\r
        [19:44:19]              Non-Selected: Zwift Click F8AA (0x1414CB73) [BLE]\r
        [19:44:19] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click 2E28.\r
        [19:44:19] BLEMW::Info [ZwiftBLEMiddleware.cpp:293 (writeCharacteristic)]: Performing characteristic write [UUID = 00000003-19CA-4651-86E5-FA29DCDD09D1] of peripheral [Addr = 11111111-2222-3333-4444-555555555555]\r
        [19:44:19] [ZwiftProtocol] Device name: Zwift Click\r
        [19:44:19] [ZwiftProtocol] Device serial number: 0B-000000002E28\r
        [19:44:19] [ZwiftProtocol] Manufacturer ID: 1\r
        [19:44:19] [ZwiftProtocol] Device ID: 11\r
        [19:44:19] [ZwiftProtocol] Device UID: 000000002E28\r
        [19:44:25] INFO LEVEL: [ZwiftProtocol] Comms established with Wahoo KICKR 52E3.\r
        [19:44:25] [ZwiftProtocol] Device name: Wahoo KICKR\r
        [19:44:25] [ZwiftProtocol] Device serial number: 01222100219\r
        [19:44:25] [ZwiftProtocol] Device ID: 1\r
        [19:44:25] [ZwiftProtocol] Device UID: 0000000052E3\r

        """
        let beforeAuth = try parse(macSession)
        XCTAssertEqual(beforeAuth.clicks, ["2E28"])
        XCTAssertEqual(beforeAuth.leftClicks, ["2E28"])
        XCTAssertTrue(beforeAuth.rightClicks.isEmpty)
        XCTAssertTrue(beforeAuth.authenticatedClicks.isEmpty)
        XCTAssertTrue(beforeAuth.hasActivationTarget)
        XCTAssertFalse(beforeAuth.hasAuthenticatedTarget)
        XCTAssertTrue(beforeAuth.sawUnselectedClick)
        XCTAssertTrue(beforeAuth.isPairingOrHome)

        // An auth write to an unrelated peripheral (e.g. a trainer) must not authenticate the Click.
        let trainerAuth = macSession + """
        [19:44:30] DEBUG LEVEL: [ZwiftProtocol] Received auth challenge (size = 101)\r
        [19:44:30] DEBUG LEVEL: [ZwiftProtocol] Received auth response (size = 23)\r
        [19:44:30] BLEMW::Info [ZwiftBLEMiddleware.cpp:293 (writeCharacteristic)]: Performing characteristic write [UUID = 00000003-19CA-4651-86E5-FA29DCDD09D1] of peripheral [Addr = AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE]\r

        """
        XCTAssertFalse(try parse(trainerAuth).hasAuthenticatedTarget)

        // Auth challenge/response written to the Left Click's BLE UUID authenticates it,
        // and clean shutdown disconnect afterwards preserves the authenticated session.
        let afterAuthAndQuit = trainerAuth + """
        [19:44:37] DEBUG LEVEL: [ZwiftProtocol] Received auth challenge (size = 101)\r
        [19:44:37] DEBUG LEVEL: [ZwiftProtocol] Received auth response (size = 23)\r
        [19:44:37] BLEMW::Info [ZwiftBLEMiddleware.cpp:293 (writeCharacteristic)]: Performing characteristic write [UUID = 00000003-19CA-4651-86E5-FA29DCDD09D1] of peripheral [Addr = 11111111-2222-3333-4444-555555555555]\r
        [19:45:15] INFO LEVEL: [GameState] EndGameSession. bOptimizationForRPCTimeout Variation is disabled\r
        [19:45:15] [BLE] UnpairAllPairedDevices\r
        [19:45:15] INFO LEVEL: [Connectivity] Device: "Zwift Click 2E28" has new connection status: disconnected\r

        """
        let authed = try parse(afterAuthAndQuit)
        XCTAssertEqual(authed.leftClicks, ["2E28"])
        XCTAssertEqual(authed.authenticatedClicks, ["2E28"])
        XCTAssertTrue(authed.hasAuthenticatedTarget)

        // Mid-session disconnect before auth removes the unauthenticated Click.
        let droppedMidSession = macSession + """
        [19:44:27] INFO LEVEL: [Connectivity] Device: "Zwift Click 2E28" has new connection status: disconnected\r

        """
        let dropped = try parse(droppedMidSession)
        XCTAssertTrue(dropped.clicks.isEmpty)
        XCTAssertFalse(dropped.hasActivationTarget)

        // Manual UnpairAllPairedDevices without EndGameSession still clears an unauthenticated Click.
        let manualUnpairAll = macSession + """
        [19:44:27] [BLE] UnpairAllPairedDevices\r
        [19:44:27] INFO LEVEL: [Connectivity] Device: "Zwift Click 2E28" has new connection status: disconnected\r

        """
        let unpaired = try parse(manualUnpairAll)
        XCTAssertTrue(unpaired.clicks.isEmpty)
        XCTAssertFalse(unpaired.hasActivationTarget)

        // Disconnect + reconnect increments the connection generation, restores the known Left side,
        // and allows auth on the new connection.
        let reconnectedLog = droppedMidSession + """
        [19:44:28] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click 2E28.\r
        [19:44:46] DEBUG LEVEL: [ZwiftProtocol] Received auth challenge (size = 101)\r
        [19:44:46] DEBUG LEVEL: [ZwiftProtocol] Received auth response (size = 23)\r
        [19:44:46] BLEMW::Info [ZwiftBLEMiddleware.cpp:293 (writeCharacteristic)]: Performing characteristic write [UUID = 00000003-19CA-4651-86E5-FA29DCDD09D1] of peripheral [Addr = 11111111-2222-3333-4444-555555555555]\r

        """
        let reconnected = try parse(reconnectedLog)
        XCTAssertEqual(reconnected.leftClicks, ["2E28"])
        XCTAssertEqual(reconnected.clickConnections["2E28"], 2)
        XCTAssertTrue(reconnected.hasAuthenticatedTarget)

        // Stale pre-connection auth exchange (without a 00000003 write) must not authenticate
        // a newly connected Click's initial command write, and ERROR LEVEL auth lines are ignored.
        let staleAndErrorAuth = """
        [19:44:01] Log Time: 19:44:01 2026-12-30\r
        [19:44:16] DEBUG LEVEL: [ZwiftProtocol] Received auth challenge (size = 101)\r
        [19:44:16] DEBUG LEVEL: [ZwiftProtocol] Received auth response (size = 23)\r
        [19:44:18] [BLE] Sending DEVICE - BLE CONNECTED [ UUID: 11111111-2222-3333-4444-555555555555 ] Zwift Click 2E28\r
        [19:44:18] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click 2E28.\r
        [19:44:18] [ZwiftProtocol] Device name: Zwift Click\r
        [19:44:18] [ZwiftProtocol] Device serial number: 0B-000000002E28\r
        [19:44:18] BLEMW::Info [ZwiftBLEMiddleware.cpp:293 (writeCharacteristic)]: Performing characteristic write [UUID = 00000003-19CA-4651-86E5-FA29DCDD09D1] of peripheral [Addr = 11111111-2222-3333-4444-555555555555]\r
        [19:44:37] ERROR LEVEL: [ZwiftProtocol] Received auth challenge (size = 101)\r
        [19:44:37] ERROR LEVEL: [ZwiftProtocol] Received auth response (size = 23)\r
        [19:44:37] BLEMW::Info [ZwiftBLEMiddleware.cpp:293 (writeCharacteristic)]: Performing characteristic write [UUID = 00000003-19CA-4651-86E5-FA29DCDD09D1] of peripheral [Addr = 11111111-2222-3333-4444-555555555555]\r

        """
        let staleParsed = try parse(staleAndErrorAuth)
        XCTAssertEqual(staleParsed.leftClicks, ["2E28"])
        XCTAssertFalse(staleParsed.hasAuthenticatedTarget)

        // Right Click alone (0A serial / Device ID 10) never satisfies activation even with auth.
        let rightOnly = """
        [19:44:01] Log Time: 19:44:01 2026-12-30\r
        [19:44:18] [BLE] Sending DEVICE - BLE CONNECTED [ UUID: 99999999-2222-3333-4444-555555555555 ] Zwift Click F8AA\r
        [19:44:19] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click F8AA.\r
        [19:44:19] [ZwiftProtocol] Device name: Zwift Click\r
        [19:44:19] [ZwiftProtocol] Device serial number: 0A-00000000F8AA\r
        [19:44:19] [ZwiftProtocol] Device ID: 10\r
        [19:44:19] [ZwiftProtocol] Device UID: 00000000F8AA\r
        [19:44:37] DEBUG LEVEL: [ZwiftProtocol] Received auth challenge (size = 101)\r
        [19:44:37] DEBUG LEVEL: [ZwiftProtocol] Received auth response (size = 23)\r
        [19:44:37] BLEMW::Info [ZwiftBLEMiddleware.cpp:293 (writeCharacteristic)]: Performing characteristic write [UUID = 00000003-19CA-4651-86E5-FA29DCDD09D1] of peripheral [Addr = 99999999-2222-3333-4444-555555555555]\r

        """
        let rightParsed = try parse(rightOnly)
        XCTAssertEqual(rightParsed.rightClicks, ["F8AA"])
        XCTAssertTrue(rightParsed.leftClicks.isEmpty)
        XCTAssertFalse(rightParsed.hasActivationTarget)
        XCTAssertFalse(rightParsed.hasAuthenticatedTarget)

        // Device ID + UID identifies Left Click even if Device serial number lacks a 0B- prefix.
        let deviceIDFallback = """
        [19:44:01] Log Time: 19:44:01 2026-12-30\r
        [19:44:19] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click 2E28.\r
        [19:44:19] [ZwiftProtocol] Device name: Zwift Click\r
        [19:44:19] [ZwiftProtocol] Device serial number: CUSTOM-2E28\r
        [19:44:19] [ZwiftProtocol] Device ID: 11\r
        [19:44:19] [ZwiftProtocol] Device UID: 000000002E28\r

        """
        XCTAssertEqual(try parse(deviceIDFallback).leftClicks, ["2E28"])
    }

    func testLogReadsLocalWallTimeAfterBothDaylightSavingChanges() throws {
        let file = try directory().appending(path: "Log.txt")
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for (day, offset) in [("2026-03-08", "-07:00"), ("2026-11-01", "-08:00")] {
            let launch = try XCTUnwrap(ISO8601DateFormatter().date(from: "\(day)T10:00:00\(offset)"))
            let text = "\u{FEFF}[10:00:02] Log Time: 10:00:02 \(day)\r\n[10:00:05] INFO LEVEL: [ZwiftProtocol] Comms established with Zwift Click ABCD.\r\n"
            try text.write(to: file, atomically: true, encoding: .utf8)
            let now = launch.addingTimeInterval(10)
            try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
            XCTAssertEqual(ZwiftConnectionLog.read(at: file, launched: launch, now: now, zone: zone)?.clicks, ["ABCD"])
        }
    }

    @MainActor
    func testOwnershipRequiresLauncherParentAndZwiftDirectory() {
        let path = URL.applicationSupportDirectory.appending(path: "Zwift/ZwiftAppSilicon")
        XCTAssertTrue(MacZwiftSession.ownsChild(path: path, parent: 31, launcher: 31))
        XCTAssertFalse(MacZwiftSession.ownsChild(path: path, parent: 1, launcher: 31))
        XCTAssertFalse(MacZwiftSession.ownsChild(path: URL(fileURLWithPath: "/tmp/ZwiftAppSilicon"),
                                                 parent: 31, launcher: 31))
    }

    @MainActor
    func testSuspensionPreservesRememberedDevicesAndManualDisconnect() {
        let defaults = isolatedDefaults()
        let trainer = UUID()
        let strap = UUID()
        defaults.set(trainer.uuidString, forKey: "ride.ble.lastTrainerID")
        defaults.set(strap.uuidString, forKey: "ride.ble.lastHRID")
        let ble = BluetoothFTMSTrainer(userDefaults: defaults)
        ble.disconnectTrainer()
        ble.setSuspendedForClicks(true)
        ble.startScanning()
        ble.applyCentralState(.resetting)
        ble.applyCentralState(.poweredOn)
        XCTAssertEqual(ble.connectionState, .disconnected)
        XCTAssertFalse(ble.canAutoReconnectRememberedHeartRate())
        ble.stopScanning() // No real central manager is created in this test.
        ble.setSuspendedForClicks(false)
        XCTAssertTrue(ble.canAutoReconnectRememberedHeartRate(discoveredID: strap))
        XCTAssertFalse(ble.canAutoReconnectRememberedTrainer(discoveredID: trainer))
        XCTAssertEqual(ble.rememberedTrainerID, trainer)
        XCTAssertEqual(ble.rememberedHRID, strap)
        ble.applyCentralState(.poweredOff)
        XCTAssertEqual(ble.connectionState, .error("Bluetooth Off"))
        ble.applyCentralState(.unauthorized)
        XCTAssertEqual(ble.connectionState, .error("Permission Denied"))
    }

    func testLauncherRequiresExactLabel() {
        XCTAssertTrue(ZwiftLauncherButton.matches(" LET’S GO\n"))
        XCTAssertTrue(ZwiftLauncherButton.matches("Let's Go"))
        for text in ["Go", "Lets Go", "Let’s Go now", "Update", "Sign in", "Cancel"] {
            XCTAssertFalse(ZwiftLauncherButton.matches(text))
        }
    }

    @MainActor
    func testPairMustSettleInSingleLaunchBeforeRecordingAndClosing() {
        let defaults = isolatedDefaults()
        var pauses: [Bool] = []
        let helper = ClickActivation(defaults: defaults, eligible: { true }, suspend: { pauses.append($0) })
        let zwift = FakeZwift()
        helper.begin(zwift, at: now)
        helper.begin(zwift, at: now)
        XCTAssertEqual(zwift.actions, ["launch"])
        func tick(_ seconds: Int, _ log: ZwiftConnectionLog?) {
            zwift.progress = .waiting(log)
            helper.advance(at: now + .seconds(seconds), date: date)
        }
        let pair = ZwiftConnectionLog(started: date, clicks: ["1111", "2222"])
        tick(1, pair)
        tick(5, nil)
        tick(10, ZwiftConnectionLog(started: date, clicks: ["2222"]))
        tick(15, ZwiftConnectionLog(started: date, clicks: ["2222"], rightClicks: ["2222"]))
        XCTAssertTrue(helper.message.contains("Right Click"))
        tick(20, ZwiftConnectionLog(started: date, clicks: ["1111", "2222", "3333"]))
        tick(30, ZwiftConnectionLog(started: date.addingTimeInterval(-1), clicks: pair.clicks))
        tick(37, pair)
        // Without debug auth lines, the fallback waits 25 seconds so an ~18s auth handshake can run.
        tick(42, pair)
        tick(61, pair)
        XCTAssertTrue(helper.due(at: date))
        XCTAssertFalse(helper.closing)
        tick(62, pair)
        XCTAssertTrue(helper.closing)
        XCTAssertEqual(zwift.actions, ["launch", "quit"])
        XCTAssertEqual(pauses, [true])
        zwift.hasClosed = true
        tick(65, nil)
        XCTAssertEqual(pauses, [true, false])
        XCTAssertFalse(helper.running)
        XCTAssertFalse(helper.due(at: date.addingTimeInterval(71999)))
        XCTAssertTrue(helper.due(at: date.addingTimeInterval(72000)))
        XCTAssertTrue(helper.due(at: date.addingTimeInterval(-1)))
        let next = ClickActivation(defaults: defaults, eligible: { true }, suspend: { _ in })
        XCTAssertFalse(next.due(at: date))
    }

    @MainActor
    func testLeftClickAuthHandshakeFinishesQuicklyWithoutNeedingSecondClick() {
        let defaults = isolatedDefaults()
        var pauses: [Bool] = []
        let helper = ClickActivation(defaults: defaults, eligible: { true }, suspend: { pauses.append($0) })
        let zwift = FakeZwift()
        helper.begin(zwift, at: now)
        let connected = ZwiftConnectionLog(started: date, clicks: ["2E28"], leftClicks: ["2E28"],
                                           screen: "ZSF_DROPIN_SCREEN", sawUnselectedClick: true)
        zwift.progress = .waiting(connected)
        helper.advance(at: now + .seconds(19), date: date)
        XCTAssertFalse(helper.closing)
        // Still waiting at +10s so Zwift has time to run its ~18s auth challenge/response.
        helper.advance(at: now + .seconds(29), date: date)
        XCTAssertFalse(helper.closing)
        XCTAssertTrue(helper.due(at: date))

        let authenticated = ZwiftConnectionLog(started: date, clicks: ["2E28"], leftClicks: ["2E28"],
                                               authenticatedClicks: ["2E28"], screen: "ZSF_DROPIN_SCREEN",
                                               sawUnselectedClick: true)
        zwift.progress = .waiting(authenticated)
        helper.advance(at: now + .seconds(37), date: date)
        XCTAssertFalse(helper.closing)
        helper.advance(at: now + .seconds(39), date: date)
        XCTAssertFalse(helper.closing)
        helper.advance(at: now + .seconds(40), date: date)
        XCTAssertTrue(helper.closing)
        XCTAssertEqual(zwift.actions, ["launch", "quit"])
        zwift.hasClosed = true
        helper.advance(at: now + .seconds(41), date: date)
        XCTAssertFalse(helper.running)
        XCTAssertFalse(helper.due(at: date))
        XCTAssertTrue(helper.showInputCheck)
        XCTAssertEqual(pauses, [true, false])
    }

    @MainActor
    func testEarlyQuitBeforeAuthDoesNotConfirmUsingPostExitTime() {
        let helper = ClickActivation(defaults: isolatedDefaults(), eligible: { true }, suspend: { _ in })
        let zwift = FakeZwift()
        helper.begin(zwift, at: now)
        let connected = ZwiftConnectionLog(started: date, clicks: ["2E28"], leftClicks: ["2E28"])
        zwift.progress = .waiting(connected)
        helper.advance(at: now + .seconds(1), date: date)
        // User quits Zwift 23 seconds later (before the 25s unauthenticated fallback).
        zwift.gameExited = true
        zwift.hasClosed = true
        helper.advance(at: now + .seconds(24), date: date)
        helper.advance(at: now + .seconds(27), date: date)
        XCTAssertFalse(helper.running)
        XCTAssertTrue(helper.due(at: date))
        XCTAssertTrue(helper.showInputCheck)
    }

    @MainActor
    func testReconnectingSameClickBetweenPollsResetsSettleTimer() {
        let helper = ClickActivation(defaults: isolatedDefaults(), eligible: { true }, suspend: { _ in })
        let zwift = FakeZwift()
        helper.begin(zwift, at: now)
        zwift.progress = .waiting(ZwiftConnectionLog(started: date, clicks: ["2E28"], leftClicks: ["2E28"],
                                                     clickConnections: ["2E28": 1]))
        helper.advance(at: now + .seconds(3), date: date)
        // Disconnect + reconnect happens between polls: same ID, generation advances to 2.
        zwift.progress = .waiting(ZwiftConnectionLog(started: date, clicks: ["2E28"], leftClicks: ["2E28"],
                                                     clickConnections: ["2E28": 2]))
        helper.advance(at: now + .seconds(22), date: date)
        // +28s is 25s after the first connection, but only 6s after reconnect: must not close yet.
        helper.advance(at: now + .seconds(28), date: date)
        XCTAssertFalse(helper.closing)
        XCTAssertTrue(helper.due(at: date))
        helper.advance(at: now + .seconds(46), date: date)
        XCTAssertFalse(helper.closing)
        helper.advance(at: now + .seconds(47), date: date)
        XCTAssertTrue(helper.closing)
    }

    @MainActor
    func testTwoClickFallbackRequiresBothAuthenticatedForFastPath() {
        let helper = ClickActivation(defaults: isolatedDefaults(), eligible: { true }, suspend: { _ in })
        let zwift = FakeZwift()
        helper.begin(zwift, at: now)
        // Only one of two unidentified Clicks authenticated (could be Right, not Left).
        zwift.progress = .waiting(ZwiftConnectionLog(started: date, clicks: ["1111", "2222"],
                                                     authenticatedClicks: ["1111"]))
        helper.advance(at: now + .seconds(1), date: date)
        helper.advance(at: now + .seconds(10), date: date)
        XCTAssertFalse(helper.closing)
        XCTAssertTrue(helper.due(at: date))
        // Once both authenticate, the 3s fast path applies.
        zwift.progress = .waiting(ZwiftConnectionLog(started: date, clicks: ["1111", "2222"],
                                                     authenticatedClicks: ["1111", "2222"]))
        helper.advance(at: now + .seconds(11), date: date)
        helper.advance(at: now + .seconds(13), date: date)
        XCTAssertFalse(helper.closing)
        helper.advance(at: now + .seconds(14), date: date)
        XCTAssertTrue(helper.closing)
    }

    @MainActor
    func testQuitWithoutPairRestoresBluetoothAndOffersInputTest() {
        for progress in [ZwiftProgress.opening, .logUnavailable("Log access denied"), .waiting(nil),
                         .waiting(ZwiftConnectionLog(started: date, clicks: ["AAAA"]))] {
            var pauses: [Bool] = []
            let helper = ClickActivation(defaults: isolatedDefaults(), eligible: { true }, suspend: { pauses.append($0) })
            let zwift = FakeZwift()
            zwift.progress = progress
            helper.begin(zwift, at: now)
            helper.advance(at: now + .seconds(30), date: date)
            XCTAssertEqual(pauses, [true])
            zwift.gameExited = true
            zwift.hasClosed = true
            helper.advance(at: now + .seconds(31), date: date)
            helper.advance(at: now + .seconds(34), date: date)
            XCTAssertEqual(pauses, [true, false])
            XCTAssertTrue(helper.showInputCheck)
            XCTAssertTrue(helper.due(at: date))
            XCTAssertFalse(helper.running)
            if case .logUnavailable(let reason) = progress { XCTAssertTrue(helper.result?.contains(reason) == true) }
        }
    }

    @MainActor
    func testLauncherHandoffResetsExitGraceAndQuitAfterManualFinishClosesLauncherOnce() {
        let helper = ClickActivation(defaults: isolatedDefaults(), eligible: { true }, suspend: { _ in })
        let zwift = FakeZwift()
        helper.begin(zwift, at: now)
        zwift.gameExited = true
        helper.advance(at: now, date: date)
        zwift.gameExited = false
        zwift.progress = .waiting(ZwiftConnectionLog(started: date))
        helper.advance(at: now + .seconds(2), date: date)
        helper.advance(at: now + .seconds(6), date: date)
        XCTAssertFalse(helper.closing)
        XCTAssertTrue(helper.message.contains("No Click connections"))
        helper.finishManually(at: now + .seconds(7))
        XCTAssertEqual(zwift.actions, ["launch", "quit"])
        zwift.gameExited = true
        helper.advance(at: now + .seconds(8), date: date)
        helper.advance(at: now + .seconds(9), date: date)
        XCTAssertEqual(zwift.actions, ["launch", "quit", "quit"])
        zwift.hasClosed = true
        helper.advance(at: now + .seconds(10), date: date)
        XCTAssertFalse(helper.running)
        XCTAssertTrue(helper.due(at: date))
    }

    @MainActor
    func testFinalLogFlushAfterQuitCanStillConfirmAuthenticatedLeftClick() {
        let helper = ClickActivation(defaults: isolatedDefaults(), eligible: { true }, suspend: { _ in })
        let zwift = FakeZwift()
        helper.begin(zwift, at: now)
        zwift.gameExited = true
        zwift.progress = .waiting(nil)
        helper.advance(at: now, date: date)
        zwift.progress = .waiting(ZwiftConnectionLog(started: date, clicks: ["2E28"], leftClicks: ["2E28"],
                                                     authenticatedClicks: ["2E28"]))
        helper.advance(at: now + .seconds(2), date: date)
        helper.advance(at: now + .seconds(4), date: date)
        XCTAssertTrue(helper.running)
        XCTAssertTrue(helper.due(at: date))
        zwift.hasClosed = true
        helper.advance(at: now + .seconds(5), date: date)
        XCTAssertFalse(helper.running)
        XCTAssertFalse(helper.due(at: date))
        XCTAssertTrue(helper.showInputCheck)
    }

    @MainActor
    func testUnverifiedOutcomesRestoreOnceEvenIfZwiftDoesNotQuit() {
        let defaults = isolatedDefaults()
        var pauses: [Bool] = []
        let helper = ClickActivation(defaults: defaults, eligible: { true }, suspend: { pauses.append($0) })
        for scenario in ["early cancellation", "manual", "error", "timeout", "settling", "shutdown"] {
            let zwift = FakeZwift()
            pauses.removeAll()
            helper.begin(zwift, at: now)
            switch scenario {
            case "manual": helper.finishManually(at: now)
            case "error":
                zwift.progress = .failed("Launch failed")
                zwift.hasClosed = true
                helper.advance(at: now, date: date)
            case "timeout": helper.advance(at: now + .seconds(240), date: date)
            case "shutdown": helper.shutdown()
            case "settling":
                zwift.progress = .waiting(ZwiftConnectionLog(started: date, clicks: ["aaaa", "bbbb"]))
                helper.advance(at: now, date: date)
                helper.cancel(at: now + .seconds(3))
            default: helper.cancel(at: now)
            }
            helper.cancel(at: now)
            helper.advance(at: now + .seconds(261), date: date)
            XCTAssertEqual(zwift.actions, ["launch", "quit"], scenario)
            XCTAssertEqual(pauses, [true, false], scenario)
            XCTAssertFalse(helper.running)
            XCTAssertTrue(helper.due(at: date))
            XCTAssertNotNil(helper.result)
            if !zwift.hasClosed { XCTAssertTrue(helper.result!.contains("Quit Zwift")) }
        }
    }

    @MainActor
    func testAutomaticIsOptInOncePerLaunchAndPreflightLeavesBluetoothAlone() {
        let defaults = isolatedDefaults()
        func make(_ eligible: Bool = true) -> ClickActivation {
            ClickActivation(defaults: defaults, eligible: { eligible }, suspend: { _ in XCTFail("Unexpected BLE change") })
        }
        let helper = make()
        XCTAssertFalse(helper.shouldStartOnLaunch(clicksEnabled: true))
        helper.automatic = true
        XCTAssertFalse(make().shouldStartOnLaunch(clicksEnabled: false))
        let busy = make(false)
        XCTAssertFalse(busy.shouldStartOnLaunch(clicksEnabled: true))
        let next = make()
        XCTAssertTrue(next.shouldStartOnLaunch(clicksEnabled: true))
        XCTAssertFalse(next.shouldStartOnLaunch(clicksEnabled: true))
        let session = FakeZwift()
        busy.begin(session, at: now)
        session.problem = "Already open"
        next.begin(session, at: now)
        XCTAssertEqual(next.result, session.problem)
        XCTAssertTrue(next.isPresented)
        next.dismissResult()
        XCTAssertFalse(next.isPresented)
        XCTAssertTrue(session.actions.isEmpty)
    }

    @MainActor
    func testRideGateAndDeskModeRecoveryWithoutBluetooth() throws {
        let root = try directory()
        let recorder = ActivityRecorder(activitiesDirectory: root, iCloudMirrorDirectory: nil)
        let engine = RideEngine(loadPersistedCustomJersey: false, activityRecorder: recorder, startPlaying: false,
                                userDefaults: isolatedDefaults(), appSupportDirectory: root)
        let session = FakeZwift()
        session.hasClosed = true
        let helper = engine.clickActivation
        helper.begin(session, at: now)
        XCTAssertTrue(engine.bluetoothTrainer.suspendedForClicks)
        engine.togglePlayPause()
        XCTAssertFalse(engine.isPlaying)
        helper.cancel()
        XCTAssertFalse(engine.bluetoothTrainer.suspendedForClicks)
        XCTAssertEqual(engine.trainerMode, .simulator)
        XCTAssertEqual(engine.bluetoothTrainer.connectionState, .disconnected)
        engine.togglePlayPause()
        XCTAssertFalse(helper.canStart)
        engine.advanceClock(dt: 1, now: date)
        engine.togglePlayPause()
        XCTAssertTrue(recorder.isRecording)
        XCTAssertFalse(helper.canStart)
        helper.begin(session, at: now)
        XCTAssertEqual(session.actions, ["launch", "quit"])
    }
}
