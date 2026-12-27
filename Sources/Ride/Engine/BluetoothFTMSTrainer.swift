import Foundation
import CoreBluetooth

public enum DesiredFTMSCommand: Equatable, Sendable {
    case targetPower(Int)
    case simulationGrade(Int) // hundredths of a percent

    public var encodedPayload: Data {
        switch self {
        case .targetPower(let watts):
            // FTMS OpCode 0x05 = Set Target Power (SInt16 little-endian, watts)
            let clamped = max(30, min(1500, watts))
            let signed = Int16(clamped)
            let lo = UInt8(truncatingIfNeeded: signed)
            let hi = UInt8(truncatingIfNeeded: signed >> 8)
            return Data([0x05, lo, hi])
        case .simulationGrade(let gradeHundredths):
            // FTMS 0x11 payload:
            // [0] OpCode = 0x11
            // [1..2] Wind speed (SInt16, 0.001 m/s) = 0
            // [3..4] Grade (SInt16, 0.01% resolution, little-endian)
            // [5] Crr rolling resistance (UInt8, 0.0001 resolution) = 40 (0.0040 road tarmac)
            // [6] Cw wind resistance (UInt8, 0.01 kg/m resolution) = 51 (0.51 kg/m)
            let signedGrade = Int16(max(-32767, min(32767, gradeHundredths)))
            let gLo = UInt8(truncatingIfNeeded: signedGrade)
            let gHi = UInt8(truncatingIfNeeded: signedGrade >> 8)
            return Data([0x11, 0x00, 0x00, gLo, gHi, 40, 51])
        }
    }
}

public enum FTMSControlAction: Equatable, Sendable {
    case none
    case controlGrantedSendStart
    case startConfirmedReplayDesired
    case controlLostReRequest
}

@MainActor
public final class BluetoothFTMSTrainer: NSObject, TrainerController {
    // Standard Bluetooth SIG Fitness Machine / Cycling / Heart Rate UUIDs
    private nonisolated static let ftmsServiceUUID = CBUUID(string: "1826")
    private nonisolated static let indoorBikeDataUUID = CBUUID(string: "2AD2")
    private nonisolated static let ftmsControlPointUUID = CBUUID(string: "2AD9")
    private nonisolated static let cyclingPowerServiceUUID = CBUUID(string: "1818")
    private nonisolated static let cyclingPowerMeasurementUUID = CBUUID(string: "2A63")
    private nonisolated static let heartRateServiceUUID = CBUUID(string: "180D")
    private nonisolated static let heartRateMeasurementUUID = CBUUID(string: "2A37")

    private static let savedTrainerIDKey = "ride.ble.lastTrainerID"
    private static let savedTrainerNameKey = "ride.ble.lastTrainerName"
    private static let savedHRIDKey = "ride.ble.lastHRID"
    private static let savedHRNameKey = "ride.ble.lastHRName"

    public private(set) var connectionState: TrainerConnectionState = .disconnected {
        didSet { onConnectionStateChange?(connectionState) }
    }
    public private(set) var discoveredDevices: [DiscoveredDevice] = [] {
        didSet { onDiscoveredDevicesChange?(discoveredDevices) }
    }
    public private(set) var connectedTrainerID: UUID?
    public private(set) var connectedTrainerName: String?
    public private(set) var connectingTrainerID: UUID?
    public private(set) var connectingTrainerName: String?
    public private(set) var connectedHeartRateID: UUID?
    public private(set) var connectedHeartRateName: String?
    public private(set) var connectingHeartRateID: UUID?
    public private(set) var connectingHeartRateName: String?
    public private(set) var hasControl: Bool = false
    public private(set) var rememberedTrainerID: UUID?
    public private(set) var rememberedTrainerName: String?
    public private(set) var rememberedHRID: UUID?
    public private(set) var rememberedHRName: String?

    public var sensorStatus: BluetoothSensorStatus {
        BluetoothSensorStatus(
            connectedTrainerID: connectedTrainerID,
            connectedTrainerName: connectedTrainerName,
            connectingTrainerID: connectingTrainerID,
            connectingTrainerName: connectingTrainerName,
            hasTrainerControl: hasControl,
            connectedHeartRateID: connectedHeartRateID,
            connectedHeartRateName: connectedHeartRateName,
            connectingHeartRateID: connectingHeartRateID,
            connectingHeartRateName: connectingHeartRateName,
            rememberedTrainerName: rememberedTrainerName,
            rememberedHeartRateName: rememberedHRName
        )
    }

    public var onTelemetry: ((TrainerTelemetry) -> Void)?
    public var onConnectionStateChange: ((TrainerConnectionState) -> Void)?
    public var onDiscoveredDevicesChange: (([DiscoveredDevice]) -> Void)?
    public var onSensorStatusChange: ((BluetoothSensorStatus) -> Void)?

    private let userDefaults: UserDefaults
    private let persistRememberedDevices: Bool

    private var centralManager: CBCentralManager?
    private var wantsScan = false
    // A selected device can still be connecting when activation begins. Keep its ID
    // until connected, without replacing the saved device on disk prematurely.
    private var pendingTrainerID: UUID?
    private var pendingHRID: UUID?
    private var reconnectTrainerID: UUID? { pendingTrainerID ?? rememberedTrainerID }
    private var reconnectHRID: UUID? { pendingHRID ?? rememberedHRID }
    private(set) var suspendedForClicks = false
    private var peripheralsById: [UUID: CBPeripheral] = [:]
    private var trainerPeripheral: CBPeripheral?
    private var hrPeripheral: CBPeripheral?
    private var controlPointChar: CBCharacteristic?

    private var shouldAutoReconnectTrainer = false
    private var shouldAutoReconnectHR = false
    private var autoReconnectSavedOnScan = false
    private var userDisconnectedTrainer = false
    private var userDisconnectedHR = false
    private var hasConnectedTrainerThisSession = false

    public private(set) var desiredCommand: DesiredFTMSCommand?
    private var hasSentDesiredAfterControl = false
    private var lastSentWatts: Int?
    private var lastSentGradeHundredths: Int?
    private var lastCommandTime: Date = .distantPast
    private var lastControlRequestTime: Date = .distantPast

    private var controlRetryTimer: Timer?
    private var controlRetryAttempts: Int = 0
    private var reconnectRetryTimer: Timer?
    private var hrReconnectRetryTimer: Timer?
    private var startFallbackWorkItem: DispatchWorkItem?
    /// Exposed for tests to verify that FTMS control recovery retries are armed.
    public var isControlRetryTimerActive: Bool { controlRetryTimer != nil }

    private var latestWatts: Double = 0
    private var latestCadence: Double = 0
    private var latestHR: Int?
    private var lastHRDate: Date = .distantPast

    public init(
        userDefaults: UserDefaults = .standard,
        persistRememberedDevices: Bool = true
    ) {
        self.userDefaults = userDefaults
        self.persistRememberedDevices = persistRememberedDevices
        super.init()
        if persistRememberedDevices {
            loadRememberedDevices()
        }
    }

    public func start() {
        startScanning()
    }

    public func stop() {
        pendingTrainerID = nil
        pendingHRID = nil
        shouldAutoReconnectTrainer = false
        shouldAutoReconnectHR = false
        autoReconnectSavedOnScan = false
        userDisconnectedTrainer = false
        userDisconnectedHR = false
        hasConnectedTrainerThisSession = false
        wantsScan = false
        releaseConnections()
    }

    /// A central reset invalidates CBPeripheral objects. Release all references
    /// and retrieve by ID on resume, retaining scan intent and manual disconnects.
    func setSuspendedForClicks(_ suspended: Bool) {
        guard suspendedForClicks != suspended else { return }
        suspendedForClicks = suspended
        if suspended {
            releaseConnections()
            peripheralsById = [:]
            discoveredDevices = []
            emitTelemetry(isSyntheticReset: true)
        } else if let centralManager {
            applyCentralState(centralManager.state)
        } else if wantsScan {
            startScanning(autoReconnectRemembered: autoReconnectSavedOnScan)
        }
    }

    private func releaseConnections() {
        cancelControlRetryTimer()
        cancelReconnectRetryTimer()
        cancelHRReconnectRetryTimer()
        startFallbackWorkItem?.cancel()
        startFallbackWorkItem = nil

        centralManager?.stopScan()
        trainerPeripheral?.delegate = nil
        hrPeripheral?.delegate = nil
        if let p = trainerPeripheral {
            centralManager?.cancelPeripheralConnection(p)
        }
        if let p = hrPeripheral {
            centralManager?.cancelPeripheralConnection(p)
        }
        trainerPeripheral = nil
        hrPeripheral = nil
        controlPointChar = nil
        hasControl = false
        hasSentDesiredAfterControl = false
        lastSentWatts = nil
        lastSentGradeHundredths = nil
        connectedTrainerID = nil
        connectedTrainerName = nil
        connectingTrainerID = nil
        connectingTrainerName = nil
        connectedHeartRateID = nil
        connectedHeartRateName = nil
        connectingHeartRateID = nil
        connectingHeartRateName = nil
        latestWatts = 0
        latestCadence = 0
        latestHR = nil
        lastHRDate = .distantPast
        connectionState = .disconnected
        notifySensorStatus()
    }

    public func disconnectTrainer() {
        pendingTrainerID = nil
        shouldAutoReconnectTrainer = false
        userDisconnectedTrainer = true
        hasConnectedTrainerThisSession = false
        cancelControlRetryTimer()
        cancelReconnectRetryTimer()
        startFallbackWorkItem?.cancel()
        startFallbackWorkItem = nil
        if let p = trainerPeripheral {
            centralManager?.cancelPeripheralConnection(p)
        }
        trainerPeripheral = nil
        controlPointChar = nil
        hasControl = false
        hasSentDesiredAfterControl = false
        lastSentWatts = nil
        lastSentGradeHundredths = nil
        connectedTrainerID = nil
        connectedTrainerName = nil
        connectingTrainerID = nil
        connectingTrainerName = nil
        latestWatts = 0
        latestCadence = 0
        connectionState = .disconnected
        emitTelemetry(isSyntheticReset: true)
        notifySensorStatus()
    }

    public func disconnectHeartRate() {
        pendingHRID = nil
        shouldAutoReconnectHR = false
        userDisconnectedHR = true
        cancelHRReconnectRetryTimer()
        if let p = hrPeripheral {
            centralManager?.cancelPeripheralConnection(p)
        }
        hrPeripheral = nil
        connectedHeartRateID = nil
        connectedHeartRateName = nil
        connectingHeartRateID = nil
        connectingHeartRateName = nil
        latestHR = nil
        lastHRDate = .distantPast
        emitTelemetry(isSyntheticReset: false, isTrainerPowerUpdate: false)
        notifySensorStatus()
    }

    private func notifySensorStatus() {
        onSensorStatusChange?(sensorStatus)
    }

    public func startScanning(autoReconnectRemembered: Bool = true) {
        wantsScan = true
        autoReconnectSavedOnScan = autoReconnectRemembered
        guard !suspendedForClicks else { return }
        discoveredDevices = []
        peripheralsById = [:]
        if centralManager == nil {
            centralManager = CBCentralManager(delegate: self, queue: .main)
            if !connectionState.isReady && !connectionState.isReconnecting {
                connectionState = .scanning
            }
        } else if centralManager?.state == .poweredOn {
            if autoReconnectRemembered || shouldAutoReconnectTrainer || shouldAutoReconnectHR {
                attemptReconnectRememberedDevices()
            }
            beginBLEScan()
        } else if !connectionState.isReady && !connectionState.isReconnecting {
            connectionState = .scanning
        }
    }

    public func stopScanning() {
        wantsScan = false
        centralManager?.stopScan()
        if case .scanning = connectionState {
            connectionState = .disconnected
        }
    }

    public func forgetRememberedDevices() {
        rememberedTrainerID = nil
        rememberedTrainerName = nil
        rememberedHRID = nil
        rememberedHRName = nil
        autoReconnectSavedOnScan = false
        pendingTrainerID = nil
        pendingHRID = nil
        shouldAutoReconnectTrainer = false
        shouldAutoReconnectHR = false
        userDisconnectedTrainer = false
        userDisconnectedHR = false
        cancelReconnectRetryTimer()
        cancelHRReconnectRetryTimer()
        if persistRememberedDevices {
            userDefaults.removeObject(forKey: Self.savedTrainerIDKey)
            userDefaults.removeObject(forKey: Self.savedTrainerNameKey)
            userDefaults.removeObject(forKey: Self.savedHRIDKey)
            userDefaults.removeObject(forKey: Self.savedHRNameKey)
        }
        notifySensorStatus()
    }

    public func connect(deviceID: UUID) {
        guard !suspendedForClicks, let peripheral = peripheralsById[deviceID],
              let device = discoveredDevices.first(where: { $0.id == deviceID }) else { return }
        peripheral.delegate = self

        switch device.kind {
        case .smartTrainer:
            if let old = trainerPeripheral, old.identifier != peripheral.identifier {
                centralManager?.cancelPeripheralConnection(old)
            }
            cancelControlRetryTimer()
            cancelReconnectRetryTimer()
            startFallbackWorkItem?.cancel()
            startFallbackWorkItem = nil
            trainerPeripheral = peripheral
            pendingTrainerID = device.id
            shouldAutoReconnectTrainer = true
            userDisconnectedTrainer = false
            hasControl = false
            hasSentDesiredAfterControl = false
            controlPointChar = nil
            lastSentWatts = nil
            lastSentGradeHundredths = nil
            connectedTrainerID = nil
            connectedTrainerName = nil
            connectingTrainerID = device.id
            connectingTrainerName = device.name
            connectionState = .connecting(device.name)
            notifySensorStatus()
            centralManager?.connect(peripheral, options: nil)
        case .heartRate:
            if let old = hrPeripheral, old.identifier != peripheral.identifier {
                centralManager?.cancelPeripheralConnection(old)
            }
            cancelHRReconnectRetryTimer()
            hrPeripheral = peripheral
            pendingHRID = device.id
            shouldAutoReconnectHR = true
            userDisconnectedHR = false
            connectedHeartRateID = nil
            connectedHeartRateName = nil
            connectingHeartRateID = device.id
            connectingHeartRateName = device.name
            notifySensorStatus()
            centralManager?.connect(peripheral, options: nil)
        }
    }

    public func setTargetERGPower(watts: Double) {
        let clamped = Int(max(30, min(1500, watts.rounded())))
        desiredCommand = .targetPower(clamped)

        guard hasControl, let peripheral = trainerPeripheral, let cp = controlPointChar else { return }

        let now = Date()
        if lastSentWatts == clamped && now.timeIntervalSince(lastCommandTime) < 2.0 {
            return
        }
        if now.timeIntervalSince(lastCommandTime) < 0.35 {
            return
        }

        let payload = DesiredFTMSCommand.targetPower(clamped).encodedPayload
        peripheral.writeValue(payload, for: cp, type: .withResponse)
        lastSentWatts = clamped
        lastSentGradeHundredths = nil
        hasSentDesiredAfterControl = true
        lastCommandTime = now
    }

    /// Sends FTMS OpCode 0x11 (Set Indoor Bike Simulation Parameters) for Soft-ERG mode on Wahoo KICKR / FTMS trainers.
    public func setSimulationGrade(gradePercent: Double) {
        let clampedGrade = max(-10.0, min(20.0, gradePercent))
        let gradeHundredths = Int((clampedGrade * 100.0).rounded())
        desiredCommand = .simulationGrade(gradeHundredths)

        guard hasControl, let peripheral = trainerPeripheral, let cp = controlPointChar else { return }

        let now = Date()
        if let prev = lastSentGradeHundredths, abs(prev - gradeHundredths) < 8,
           now.timeIntervalSince(lastCommandTime) < 2.0 {
            return
        }
        if now.timeIntervalSince(lastCommandTime) < 0.35 {
            return
        }

        let payload = DesiredFTMSCommand.simulationGrade(gradeHundredths).encodedPayload
        peripheral.writeValue(payload, for: cp, type: .withResponse)
        lastSentGradeHundredths = gradeHundredths
        lastSentWatts = nil
        hasSentDesiredAfterControl = true
        lastCommandTime = now
    }

    // MARK: - Pure FTMS Response Evaluation (Unit-Testable)

    public nonisolated static func evaluateControlPointResponse(_ bytes: [UInt8]) -> FTMSControlAction {
        guard bytes.count >= 3, bytes[0] == 0x80 else { return .none }
        let requestOpCode = bytes[1]
        let resultCode = bytes[2]
        if resultCode == 0x05 {
            // 0x05 = Control Not Permitted (trainer revoked or reset control)
            return .controlLostReRequest
        }
        if resultCode == 0x01 {
            if requestOpCode == 0x00 {
                return .controlGrantedSendStart
            }
            if requestOpCode == 0x07 {
                return .startConfirmedReplayDesired
            }
        }
        return .none
    }

    /// Exposed for deterministic unit tests to verify disconnect telemetry zeroing & reconnect state transitions.
    public func simulateTrainerDisconnectForTesting(
        trainerName: String = "KICKR",
        shouldAutoReconnect: Bool = true
    ) {
        shouldAutoReconnectTrainer = shouldAutoReconnect
        hasControl = true
        latestWatts = 240
        latestCadence = 92
        handleTrainerDisconnectedState(trainerName: trainerName, peripheral: nil)
    }

    /// Exposed for deterministic unit tests to verify FTMS control state transitions through the exact production handler.
    @discardableResult
    public func applyControlPointResponseForTesting(
        _ bytes: [UInt8],
        now: Date = Date(),
        simulateRecentControlRequestAt: Date? = nil
    ) -> FTMSControlAction {
        if let simulateRecentControlRequestAt {
            lastControlRequestTime = simulateRecentControlRequestAt
        }
        return handleControlPointResponse(bytes, peripheral: nil, characteristic: nil, now: now, allowHardwareless: true)
    }

    private func handleControlPointResponse(
        _ bytes: [UInt8],
        peripheral: CBPeripheral?,
        characteristic: CBCharacteristic?,
        now: Date = Date(),
        allowHardwareless: Bool = false
    ) -> FTMSControlAction {
        let action = Self.evaluateControlPointResponse(bytes)
        switch action {
        case .controlGrantedSendStart:
            hasControl = true
            hasSentDesiredAfterControl = false
            lastSentWatts = nil
            lastSentGradeHundredths = nil
            cancelControlRetryTimer()
            notifySensorStatus()
            if let peripheral, let characteristic {
                // Send Start/Resume (0x07), then replay the active ERG watts or Soft-ERG grade.
                peripheral.writeValue(Data([0x07]), for: characteristic, type: .withResponse)
                startFallbackWorkItem?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.replayDesiredCommandIfNeeded()
                    }
                }
                startFallbackWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
            }
        case .startConfirmedReplayDesired:
            startFallbackWorkItem?.cancel()
            startFallbackWorkItem = nil
            if peripheral != nil && characteristic != nil {
                replayDesiredCommandIfNeeded()
            } else if allowHardwareless && hasControl && desiredCommand != nil {
                hasSentDesiredAfterControl = true
            }
        case .controlLostReRequest:
            hasControl = false
            hasSentDesiredAfterControl = false
            lastSentWatts = nil
            lastSentGradeHundredths = nil
            notifySensorStatus()
            requestFTMSControlIfNeeded(force: false, now: now, allowHardwareless: allowHardwareless)
        case .none:
            break
        }
        return action
    }

    // MARK: - Private BLE Helpers

    private func loadRememberedDevices() {
        if let str = userDefaults.string(forKey: Self.savedTrainerIDKey), let id = UUID(uuidString: str) {
            rememberedTrainerID = id
            rememberedTrainerName = userDefaults.string(forKey: Self.savedTrainerNameKey)
        }
        if let str = userDefaults.string(forKey: Self.savedHRIDKey), let id = UUID(uuidString: str) {
            rememberedHRID = id
            rememberedHRName = userDefaults.string(forKey: Self.savedHRNameKey)
        }
    }

    private func rememberTrainer(id: UUID, name: String) {
        pendingTrainerID = nil
        rememberedTrainerID = id
        rememberedTrainerName = name
        if persistRememberedDevices {
            userDefaults.set(id.uuidString, forKey: Self.savedTrainerIDKey)
            userDefaults.set(name, forKey: Self.savedTrainerNameKey)
        }
    }

    private func rememberHR(id: UUID, name: String) {
        pendingHRID = nil
        rememberedHRID = id
        rememberedHRName = name
        if persistRememberedDevices {
            userDefaults.set(id.uuidString, forKey: Self.savedHRIDKey)
            userDefaults.set(name, forKey: Self.savedHRNameKey)
        }
    }

    /// Pure decision helper checked by both `attemptReconnectRememberedDevices` and `didDiscover`.
    /// Respects explicit user disconnects for the current session until the user connects again or restarts BLE mode.
    public func canAutoReconnectRememberedTrainer(discoveredID: UUID? = nil) -> Bool {
        guard !suspendedForClicks, !userDisconnectedTrainer,
              autoReconnectSavedOnScan || shouldAutoReconnectTrainer,
              let trainerID = reconnectTrainerID,
              trainerPeripheral == nil else {
            return false
        }
        if let discoveredID { return discoveredID == trainerID }
        return true
    }

    public func canAutoReconnectRememberedHeartRate(discoveredID: UUID? = nil) -> Bool {
        guard !suspendedForClicks, !userDisconnectedHR,
              autoReconnectSavedOnScan || shouldAutoReconnectHR,
              let hrID = reconnectHRID,
              hrPeripheral == nil else {
            return false
        }
        if let discoveredID { return discoveredID == hrID }
        return true
    }

    private func attemptReconnectRememberedDevices() {
        guard !suspendedForClicks, let cm = centralManager, cm.state == .poweredOn else { return }

        if canAutoReconnectRememberedTrainer(), let trainerID = reconnectTrainerID {
            let retrieved = cm.retrievePeripherals(withIdentifiers: [trainerID])
            if let p = retrieved.first {
                p.delegate = self
                trainerPeripheral = p
                shouldAutoReconnectTrainer = true
                let name = p.name ?? rememberedTrainerName ?? "Smart Trainer"
                connectingTrainerID = p.identifier
                connectingTrainerName = name
                connectionState = hasConnectedTrainerThisSession ? .reconnecting(name) : .connecting(name)
                notifySensorStatus()
                cm.connect(p, options: nil)
            }
        } else if !userDisconnectedTrainer, let p = trainerPeripheral, shouldAutoReconnectTrainer, p.state != .connected && p.state != .connecting {
            let name = p.name ?? rememberedTrainerName ?? "Smart Trainer"
            connectingTrainerID = p.identifier
            connectingTrainerName = name
            connectionState = hasConnectedTrainerThisSession ? .reconnecting(name) : .connecting(name)
            notifySensorStatus()
            cm.connect(p, options: nil)
        }

        if canAutoReconnectRememberedHeartRate(), let hrID = reconnectHRID {
            let retrieved = cm.retrievePeripherals(withIdentifiers: [hrID])
            if let p = retrieved.first {
                p.delegate = self
                hrPeripheral = p
                shouldAutoReconnectHR = true
                connectingHeartRateID = p.identifier
                connectingHeartRateName = p.name ?? rememberedHRName ?? "HR Monitor"
                notifySensorStatus()
                cm.connect(p, options: nil)
            }
        } else if !userDisconnectedHR, let p = hrPeripheral, shouldAutoReconnectHR, p.state != .connected && p.state != .connecting {
            connectingHeartRateID = p.identifier
            connectingHeartRateName = p.name ?? rememberedHRName ?? "HR Monitor"
            notifySensorStatus()
            cm.connect(p, options: nil)
        }
    }

    private func beginBLEScan() {
        guard !suspendedForClicks, let cm = centralManager, cm.state == .poweredOn else { return }
        if !connectionState.isReady && !connectionState.isReconnecting {
            if case .connecting = connectionState {
                // Keep showing Connecting… while scanning for additional sensors like HR straps.
            } else {
                connectionState = .scanning
            }
        }
        cm.scanForPeripherals(
            withServices: [Self.ftmsServiceUUID, Self.cyclingPowerServiceUUID, Self.heartRateServiceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
    }

    private func requestFTMSControlIfNeeded(
        force: Bool,
        now: Date = Date(),
        allowHardwareless: Bool = false
    ) {
        guard !hasControl else { return }
        if !allowHardwareless {
            guard let peripheral = trainerPeripheral,
                  peripheral.state == .connected,
                  controlPointChar != nil else { return }
        }
        if !force && now.timeIntervalSince(lastControlRequestTime) < 1.5 {
            // Even when debounced, always arm the retry timer so control is never permanently stranded.
            armControlRetryTimerIfNeeded()
            return
        }
        lastControlRequestTime = now
        if let peripheral = trainerPeripheral, peripheral.state == .connected, let cp = controlPointChar {
            // FTMS OpCode 0x00 = Request Control
            peripheral.writeValue(Data([0x00]), for: cp, type: .withResponse)
        }
        armControlRetryTimerIfNeeded()
    }

    private func armControlRetryTimerIfNeeded() {
        guard controlRetryTimer == nil else { return }
        controlRetryAttempts = 0
        controlRetryTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard !self.hasControl,
                      let peripheral = self.trainerPeripheral,
                      peripheral.state == .connected,
                      self.controlPointChar != nil else {
                    self.cancelControlRetryTimer()
                    return
                }
                self.controlRetryAttempts += 1
                if self.controlRetryAttempts > 8 {
                    self.cancelControlRetryTimer()
                    return
                }
                self.requestFTMSControlIfNeeded(force: true)
            }
        }
    }

    private func cancelControlRetryTimer() {
        controlRetryTimer?.invalidate()
        controlRetryTimer = nil
        controlRetryAttempts = 0
    }

    private func cancelReconnectRetryTimer() {
        reconnectRetryTimer?.invalidate()
        reconnectRetryTimer = nil
    }

    private func cancelHRReconnectRetryTimer() {
        hrReconnectRetryTimer?.invalidate()
        hrReconnectRetryTimer = nil
    }

    private func scheduleReconnectRetry(for peripheral: CBPeripheral) {
        cancelReconnectRetryTimer()
        let targetID = peripheral.identifier
        reconnectRetryTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.reconnectRetryTimer = nil
                guard !self.suspendedForClicks, self.shouldAutoReconnectTrainer,
                      let p = self.trainerPeripheral,
                      p.identifier == targetID,
                      let cm = self.centralManager,
                      cm.state == .poweredOn,
                      p.state != .connected && p.state != .connecting else { return }
                cm.connect(p, options: nil)
            }
        }
    }

    private func scheduleHRReconnectRetry(for peripheral: CBPeripheral) {
        cancelHRReconnectRetryTimer()
        let targetID = peripheral.identifier
        hrReconnectRetryTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.hrReconnectRetryTimer = nil
                guard !self.suspendedForClicks, self.shouldAutoReconnectHR,
                      let p = self.hrPeripheral,
                      p.identifier == targetID,
                      let cm = self.centralManager,
                      cm.state == .poweredOn,
                      p.state != .connected && p.state != .connecting else { return }
                cm.connect(p, options: nil)
            }
        }
    }

    private func replayDesiredCommandIfNeeded() {
        guard hasControl, !hasSentDesiredAfterControl,
              let cmd = desiredCommand,
              let peripheral = trainerPeripheral,
              let cp = controlPointChar else { return }
        let payload = cmd.encodedPayload
        peripheral.writeValue(payload, for: cp, type: .withResponse)
        switch cmd {
        case .targetPower(let watts):
            lastSentWatts = watts
            lastSentGradeHundredths = nil
        case .simulationGrade(let hundredths):
            lastSentGradeHundredths = hundredths
            lastSentWatts = nil
        }
        hasSentDesiredAfterControl = true
        lastCommandTime = Date()
    }

    private func handleTrainerDisconnectedState(trainerName: String, peripheral: CBPeripheral?) {
        hasControl = false
        hasSentDesiredAfterControl = false
        controlPointChar = nil
        lastSentWatts = nil
        lastSentGradeHundredths = nil
        cancelControlRetryTimer()
        startFallbackWorkItem?.cancel()
        startFallbackWorkItem = nil

        // Zero live power & cadence immediately so RideEngine never records phantom watts or stays awake on disconnect.
        latestWatts = 0
        latestCadence = 0
        connectedTrainerID = nil
        connectedTrainerName = nil
        if shouldAutoReconnectTrainer {
            connectingTrainerID = peripheral?.identifier ?? rememberedTrainerID
            connectingTrainerName = trainerName
            connectionState = .reconnecting(trainerName)
            emitTelemetry(isSyntheticReset: true)
            notifySensorStatus()
            if let peripheral, let cm = centralManager, cm.state == .poweredOn {
                cm.connect(peripheral, options: nil)
                if !cm.isScanning {
                    beginBLEScan()
                }
            }
        } else {
            connectingTrainerID = nil
            connectingTrainerName = nil
            connectionState = .disconnected
            emitTelemetry(isSyntheticReset: true)
            notifySensorStatus()
        }
    }

    private func emitTelemetry(isSyntheticReset: Bool = false, isTrainerPowerUpdate: Bool = true) {
        let now = Date()
        if latestHR != nil && now.timeIntervalSince(lastHRDate) > 10.0 {
            latestHR = nil
        }
        onTelemetry?(TrainerTelemetry(
            watts: latestWatts,
            cadenceRPM: latestCadence,
            heartRateBPM: latestHR,
            timestamp: now,
            isSyntheticReset: isSyntheticReset,
            isTrainerPowerUpdate: isTrainerPowerUpdate
        ))
    }

    private func parseIndoorBikeData(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return }
        let flags = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
        var offset = 2

        // Bit 0 == 0 means Instantaneous Speed IS present (UInt16)
        if (flags & 0x0001) == 0 {
            offset += 2
        }
        // Bit 1: Average Speed (UInt16)
        if (flags & 0x0002) != 0 {
            offset += 2
        }
        // Bit 2: Instantaneous Cadence (UInt16, resolution 0.5 RPM)
        if (flags & 0x0004) != 0, offset + 2 <= bytes.count {
            let raw = UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
            latestCadence = Double(raw) * 0.5
            offset += 2
        }
        // Bit 3: Average Cadence (UInt16)
        if (flags & 0x0008) != 0 {
            offset += 2
        }
        // Bit 4: Total Distance (UInt24)
        if (flags & 0x0010) != 0 {
            offset += 3
        }
        // Bit 5: Resistance Level (SInt16)
        if (flags & 0x0020) != 0 {
            offset += 2
        }
        // Bit 6: Instantaneous Power (SInt16, 1W resolution)
        if (flags & 0x0040) != 0, offset + 2 <= bytes.count {
            let raw = Int16(bitPattern: UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8))
            latestWatts = max(0, Double(raw))
            offset += 2
        }
        // Bit 7: Average Power (SInt16)
        if (flags & 0x0080) != 0 {
            offset += 2
        }
        // Bit 8: Expended Energy (5 bytes)
        if (flags & 0x0100) != 0 {
            offset += 5
        }
        // Bit 9: Heart Rate (UInt8)
        if (flags & 0x0200) != 0, offset + 1 <= bytes.count {
            let hr = Int(bytes[offset])
            if hr > 0 {
                latestHR = hr
                lastHRDate = Date()
            }
        }

        emitTelemetry()
    }

    private func parseCyclingPowerMeasurement(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return }
        let rawPower = Int16(bitPattern: UInt16(bytes[2]) | (UInt16(bytes[3]) << 8))
        latestWatts = max(0, Double(rawPower))
        emitTelemetry()
    }

    private func parseHeartRateMeasurement(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return }
        let is16Bit = (bytes[0] & 0x01) != 0
        let hr: Int
        if is16Bit, bytes.count >= 3 {
            hr = Int(UInt16(bytes[1]) | (UInt16(bytes[2]) << 8))
        } else {
            hr = Int(bytes[1])
        }
        if hr > 0 {
            latestHR = hr
            lastHRDate = Date()
        } else {
            latestHR = nil
        }
        emitTelemetry(isSyntheticReset: false, isTrainerPowerUpdate: false)
    }
}

extension BluetoothFTMSTrainer: CBCentralManagerDelegate {
    public nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor [weak self] in
            self?.applyCentralState(state)
        }
    }

    func applyCentralState(_ state: CBManagerState) {
        guard !suspendedForClicks else { return }
        switch state {
        case .poweredOn:
            if autoReconnectSavedOnScan || shouldAutoReconnectTrainer || shouldAutoReconnectHR {
                attemptReconnectRememberedDevices()
            }
            if wantsScan { beginBLEScan() }
        case .poweredOff, .resetting:
            hasControl = false
            hasSentDesiredAfterControl = false
            controlPointChar = nil
            lastSentWatts = nil
            lastSentGradeHundredths = nil
            connectedTrainerID = nil
            connectedTrainerName = nil
            connectingTrainerID = nil
            connectingTrainerName = nil
            connectedHeartRateID = nil
            connectedHeartRateName = nil
            connectingHeartRateID = nil
            connectingHeartRateName = nil
            trainerPeripheral = nil
            hrPeripheral = nil
            cancelControlRetryTimer()
            cancelReconnectRetryTimer()
            cancelHRReconnectRetryTimer()
            startFallbackWorkItem?.cancel()
            startFallbackWorkItem = nil
            latestWatts = 0
            latestCadence = 0
            latestHR = nil
            lastHRDate = .distantPast
            connectionState = (state == .resetting) ? .error("Bluetooth Resetting") : .error("Bluetooth Off")
            emitTelemetry(isSyntheticReset: true)
            notifySensorStatus()
        case .unauthorized:
            connectionState = .error("Permission Denied")
        case .unsupported:
            connectionState = .error("Unsupported")
        default:
            break
        }
    }

    public nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "BLE Sensor"
        let serviceUUIDs = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let isHR = serviceUUIDs.contains(Self.heartRateServiceUUID) &&
                   !serviceUUIDs.contains(Self.ftmsServiceUUID) &&
                   !serviceUUIDs.contains(Self.cyclingPowerServiceUUID)
        let kind: DiscoveredDevice.Kind = isHR ? .heartRate : .smartTrainer
        let rssiVal = RSSI.intValue

        Task { @MainActor [weak self] in
            guard let self, !self.suspendedForClicks else { return }
            self.peripheralsById[peripheral.identifier] = peripheral
            let item = DiscoveredDevice(id: peripheral.identifier, name: name, rssi: rssiVal, kind: kind)
            if let existing = self.discoveredDevices.firstIndex(where: { $0.id == item.id }) {
                self.discoveredDevices[existing] = item
            } else {
                self.discoveredDevices.append(item)
            }

            // If a remembered trainer or HR strap appears during scan and wasn't manually disconnected, reconnect automatically.
            if kind == .smartTrainer,
               self.canAutoReconnectRememberedTrainer(discoveredID: peripheral.identifier) {
                self.connect(deviceID: peripheral.identifier)
            } else if kind == .heartRate,
                      self.canAutoReconnectRememberedHeartRate(discoveredID: peripheral.identifier) {
                self.connect(deviceID: peripheral.identifier)
            }
        }
    }

    public nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor [weak self] in
            guard let self, !self.suspendedForClicks else { return }
            if peripheral.identifier == self.trainerPeripheral?.identifier {
                self.cancelReconnectRetryTimer()
                self.cancelControlRetryTimer()
                self.startFallbackWorkItem?.cancel()
                self.startFallbackWorkItem = nil
                // Reset FTMS control state so a missed disconnect / BLE reset never strands stale hasControl = true.
                self.hasControl = false
                self.hasSentDesiredAfterControl = false
                self.controlPointChar = nil
                self.lastSentWatts = nil
                self.lastSentGradeHundredths = nil
                self.hasConnectedTrainerThisSession = true
                let name = peripheral.name ?? self.rememberedTrainerName ?? "Smart Trainer"
                self.rememberTrainer(id: peripheral.identifier, name: name)
                self.connectedTrainerID = peripheral.identifier
                self.connectedTrainerName = name
                self.connectingTrainerID = nil
                self.connectingTrainerName = nil
                self.connectionState = .connected(name)
                self.notifySensorStatus()
                peripheral.discoverServices([Self.ftmsServiceUUID, Self.cyclingPowerServiceUUID])
            } else if peripheral.identifier == self.hrPeripheral?.identifier {
                self.cancelHRReconnectRetryTimer()
                let name = peripheral.name ?? self.rememberedHRName ?? "HR Monitor"
                self.rememberHR(id: peripheral.identifier, name: name)
                self.connectedHeartRateID = peripheral.identifier
                self.connectedHeartRateName = name
                self.connectingHeartRateID = nil
                self.connectingHeartRateName = nil
                self.notifySensorStatus()
                peripheral.discoverServices([Self.heartRateServiceUUID])
            }
        }
    }

    public nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        let errorDesc = error?.localizedDescription ?? "Connection failed"
        Task { @MainActor [weak self] in
            guard let self, !self.suspendedForClicks else { return }
            if peripheral.identifier == self.trainerPeripheral?.identifier {
                self.connectedTrainerID = nil
                self.connectedTrainerName = nil
                if self.shouldAutoReconnectTrainer {
                    let name = peripheral.name ?? self.rememberedTrainerName ?? "Smart Trainer"
                    self.connectingTrainerID = peripheral.identifier
                    self.connectingTrainerName = name
                    self.connectionState = self.hasConnectedTrainerThisSession ? .reconnecting(name) : .connecting(name)
                    self.notifySensorStatus()
                    self.scheduleReconnectRetry(for: peripheral)
                } else {
                    self.connectingTrainerID = nil
                    self.connectingTrainerName = nil
                    self.connectionState = .error(errorDesc)
                    self.notifySensorStatus()
                }
            } else if peripheral.identifier == self.hrPeripheral?.identifier {
                self.connectedHeartRateID = nil
                self.connectedHeartRateName = nil
                if self.shouldAutoReconnectHR {
                    self.connectingHeartRateID = peripheral.identifier
                    self.connectingHeartRateName = peripheral.name ?? self.rememberedHRName ?? "HR Monitor"
                    self.notifySensorStatus()
                    self.scheduleHRReconnectRetry(for: peripheral)
                } else {
                    self.connectingHeartRateID = nil
                    self.connectingHeartRateName = nil
                    self.notifySensorStatus()
                }
            }
        }
    }

    public nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            guard let self, !self.suspendedForClicks else { return }
            if peripheral.identifier == self.trainerPeripheral?.identifier {
                let name = peripheral.name ?? self.rememberedTrainerName ?? "Smart Trainer"
                self.handleTrainerDisconnectedState(trainerName: name, peripheral: peripheral)
            } else if peripheral.identifier == self.hrPeripheral?.identifier {
                self.connectedHeartRateID = nil
                self.connectedHeartRateName = nil
                self.latestHR = nil
                self.lastHRDate = .distantPast
                self.emitTelemetry(isSyntheticReset: false, isTrainerPowerUpdate: false)
                if self.shouldAutoReconnectHR, let cm = self.centralManager, cm.state == .poweredOn {
                    self.connectingHeartRateID = peripheral.identifier
                    self.connectingHeartRateName = peripheral.name ?? self.rememberedHRName ?? "HR Monitor"
                    self.notifySensorStatus()
                    cm.connect(peripheral, options: nil)
                } else {
                    self.connectingHeartRateID = nil
                    self.connectingHeartRateName = nil
                    self.notifySensorStatus()
                }
            }
        }
    }
}

extension BluetoothFTMSTrainer: CBPeripheralDelegate {
    public nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for service in services {
            if service.uuid == Self.ftmsServiceUUID {
                peripheral.discoverCharacteristics([Self.indoorBikeDataUUID, Self.ftmsControlPointUUID], for: service)
            } else if service.uuid == Self.cyclingPowerServiceUUID {
                peripheral.discoverCharacteristics([Self.cyclingPowerMeasurementUUID], for: service)
            } else if service.uuid == Self.heartRateServiceUUID {
                peripheral.discoverCharacteristics([Self.heartRateMeasurementUUID], for: service)
            }
        }
    }

    public nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard let chars = service.characteristics else { return }
        for char in chars {
            switch char.uuid {
            case Self.indoorBikeDataUUID, Self.cyclingPowerMeasurementUUID, Self.heartRateMeasurementUUID:
                peripheral.setNotifyValue(true, for: char)
            case Self.ftmsControlPointUUID:
                peripheral.setNotifyValue(true, for: char)
                Task { @MainActor [weak self] in
                    guard let self, !self.suspendedForClicks else { return }
                    self.controlPointChar = char
                    if char.isNotifying {
                        self.requestFTMSControlIfNeeded(force: true)
                    } else {
                        // Arm the retry timer so even if didUpdateNotificationStateFor is delayed, control is requested.
                        self.armControlRetryTimerIfNeeded()
                    }
                }
            default:
                break
            }
        }
    }

    public nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard error == nil,
              characteristic.uuid == Self.ftmsControlPointUUID,
              characteristic.isNotifying else { return }
        Task { @MainActor [weak self] in
            guard let self, !self.suspendedForClicks else { return }
            if self.controlPointChar == nil {
                self.controlPointChar = characteristic
            }
            self.requestFTMSControlIfNeeded(force: true)
        }
    }

    public nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard let data = characteristic.value else { return }
        Task { @MainActor [weak self] in
            guard let self, !self.suspendedForClicks else { return }
            switch characteristic.uuid {
            case Self.indoorBikeDataUUID:
                self.parseIndoorBikeData(data)
            case Self.cyclingPowerMeasurementUUID:
                self.parseCyclingPowerMeasurement(data)
            case Self.heartRateMeasurementUUID:
                self.parseHeartRateMeasurement(data)
            case Self.ftmsControlPointUUID:
                _ = self.handleControlPointResponse([UInt8](data), peripheral: peripheral, characteristic: characteristic)
            default:
                break
            }
        }
    }
}
