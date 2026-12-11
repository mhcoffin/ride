import Foundation
import CoreBluetooth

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

    public private(set) var connectionState: TrainerConnectionState = .disconnected {
        didSet { onConnectionStateChange?(connectionState) }
    }
    public private(set) var discoveredDevices: [DiscoveredDevice] = [] {
        didSet { onDiscoveredDevicesChange?(discoveredDevices) }
    }
    public private(set) var connectedHeartRateName: String?

    public var onTelemetry: ((TrainerTelemetry) -> Void)?
    public var onConnectionStateChange: ((TrainerConnectionState) -> Void)?
    public var onDiscoveredDevicesChange: (([DiscoveredDevice]) -> Void)?

    private var centralManager: CBCentralManager?
    private var peripheralsById: [UUID: CBPeripheral] = [:]
    private var trainerPeripheral: CBPeripheral?
    private var hrPeripheral: CBPeripheral?
    private var controlPointChar: CBCharacteristic?

    private var hasControl = false
    private var pendingTargetWatts: Double?
    private var lastSentWatts: Int?
    private var lastSentGradeHundredths: Int?
    private var lastCommandTime: Date = .distantPast

    private var latestWatts: Double = 0
    private var latestCadence: Double = 0
    private var latestHR: Int?
    private var lastHRDate: Date = .distantPast

    public override init() {
        super.init()
    }

    public func start() {
        startScanning()
    }

    public func stop() {
        centralManager?.stopScan()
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
        connectedHeartRateName = nil
        latestHR = nil
        lastHRDate = .distantPast
        connectionState = .disconnected
    }

    public func startScanning() {
        discoveredDevices = []
        peripheralsById = [:]
        if centralManager == nil {
            centralManager = CBCentralManager(delegate: self, queue: .main)
        } else if centralManager?.state == .poweredOn {
            beginBLEScan()
        } else {
            connectionState = .scanning
        }
    }

    public func stopScanning() {
        centralManager?.stopScan()
        if case .scanning = connectionState {
            connectionState = .disconnected
        }
    }

    public func connect(deviceID: UUID) {
        guard let peripheral = peripheralsById[deviceID],
              let device = discoveredDevices.first(where: { $0.id == deviceID }) else { return }
        peripheral.delegate = self

        switch device.kind {
        case .smartTrainer:
            trainerPeripheral = peripheral
            hasControl = false
            controlPointChar = nil
            connectionState = .connecting(device.name)
            centralManager?.connect(peripheral, options: nil)
        case .heartRate:
            hrPeripheral = peripheral
            centralManager?.connect(peripheral, options: nil)
        }
    }

    public func setTargetERGPower(watts: Double) {
        let clamped = Int(max(30, min(1500, watts.rounded())))
        pendingTargetWatts = Double(clamped)

        guard hasControl, let peripheral = trainerPeripheral, let cp = controlPointChar else { return }

        let now = Date()
        if lastSentWatts == clamped && now.timeIntervalSince(lastCommandTime) < 2.0 {
            return
        }
        if now.timeIntervalSince(lastCommandTime) < 0.35 {
            return
        }

        // FTMS OpCode 0x05 = Set Target Power (SInt16 little-endian, watts)
        let signed = Int16(clamped)
        let lo = UInt8(truncatingIfNeeded: signed)
        let hi = UInt8(truncatingIfNeeded: signed >> 8)
        let payload = Data([0x05, lo, hi])
        peripheral.writeValue(payload, for: cp, type: .withResponse)
        lastSentWatts = clamped
        lastSentGradeHundredths = nil
        lastCommandTime = now
    }

    /// Sends FTMS OpCode 0x11 (Set Indoor Bike Simulation Parameters) for Soft-ERG mode on Wahoo KICKR / FTMS trainers.
    public func setSimulationGrade(gradePercent: Double) {
        let clampedGrade = max(-10.0, min(20.0, gradePercent))
        let gradeHundredths = Int((clampedGrade * 100.0).rounded())

        guard hasControl, let peripheral = trainerPeripheral, let cp = controlPointChar else { return }

        let now = Date()
        if let prev = lastSentGradeHundredths, abs(prev - gradeHundredths) < 8,
           now.timeIntervalSince(lastCommandTime) < 2.0 {
            return
        }
        if now.timeIntervalSince(lastCommandTime) < 0.35 {
            return
        }

        // FTMS 0x11 payload:
        // [0] OpCode = 0x11
        // [1..2] Wind speed (SInt16, 0.001 m/s) = 0
        // [3..4] Grade (SInt16, 0.01% resolution, little-endian)
        // [5] Crr rolling resistance (UInt8, 0.0001 resolution) = 40 (0.0040 road tarmac)
        // [6] Cw wind resistance (UInt8, 0.01 kg/m resolution) = 51 (0.51 kg/m)
        let signedGrade = Int16(max(-32767, min(32767, gradeHundredths)))
        let gLo = UInt8(truncatingIfNeeded: signedGrade)
        let gHi = UInt8(truncatingIfNeeded: signedGrade >> 8)
        let payload = Data([0x11, 0x00, 0x00, gLo, gHi, 40, 51])
        peripheral.writeValue(payload, for: cp, type: .withResponse)
        lastSentGradeHundredths = gradeHundredths
        lastSentWatts = nil
        lastCommandTime = now
    }

    private func beginBLEScan() {
        guard let cm = centralManager, cm.state == .poweredOn else { return }
        connectionState = .scanning
        cm.scanForPeripherals(
            withServices: [Self.ftmsServiceUUID, Self.cyclingPowerServiceUUID, Self.heartRateServiceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
    }

    private func emitTelemetry() {
        let now = Date()
        if latestHR != nil && now.timeIntervalSince(lastHRDate) > 10.0 {
            latestHR = nil
        }
        onTelemetry?(TrainerTelemetry(
            watts: latestWatts,
            cadenceRPM: latestCadence,
            heartRateBPM: latestHR,
            timestamp: now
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
        emitTelemetry()
    }
}

extension BluetoothFTMSTrainer: CBCentralManagerDelegate {
    public nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch central.state {
            case .poweredOn:
                self.beginBLEScan()
            case .poweredOff:
                self.connectionState = .error("Bluetooth Off")
            case .unauthorized:
                self.connectionState = .error("Permission Denied")
            case .unsupported:
                self.connectionState = .error("Unsupported")
            default:
                break
            }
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
            guard let self else { return }
            self.peripheralsById[peripheral.identifier] = peripheral
            let item = DiscoveredDevice(id: peripheral.identifier, name: name, rssi: rssiVal, kind: kind)
            if let existing = self.discoveredDevices.firstIndex(where: { $0.id == item.id }) {
                self.discoveredDevices[existing] = item
            } else {
                self.discoveredDevices.append(item)
            }
        }
    }

    public nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if peripheral.identifier == self.trainerPeripheral?.identifier {
                self.connectionState = .connected(peripheral.name ?? "Smart Trainer")
                peripheral.discoverServices([Self.ftmsServiceUUID, Self.cyclingPowerServiceUUID])
            } else if peripheral.identifier == self.hrPeripheral?.identifier {
                self.connectedHeartRateName = peripheral.name ?? "HR Monitor"
                peripheral.discoverServices([Self.heartRateServiceUUID])
            }
        }
    }

    public nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if peripheral.identifier == self.trainerPeripheral?.identifier {
                self.hasControl = false
                self.controlPointChar = nil
                self.connectionState = .disconnected
            } else if peripheral.identifier == self.hrPeripheral?.identifier {
                self.connectedHeartRateName = nil
                self.latestHR = nil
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
                    guard let self else { return }
                    self.controlPointChar = char
                    // Request Control (0x00)
                    peripheral.writeValue(Data([0x00]), for: char, type: .withResponse)
                }
            default:
                break
            }
        }
    }

    public nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard let data = characteristic.value else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch characteristic.uuid {
            case Self.indoorBikeDataUUID:
                self.parseIndoorBikeData(data)
            case Self.cyclingPowerMeasurementUUID:
                self.parseCyclingPowerMeasurement(data)
            case Self.heartRateMeasurementUUID:
                self.parseHeartRateMeasurement(data)
            case Self.ftmsControlPointUUID:
                // Response Code (0x80), Request OpCode, Result Code (0x01 = Success)
                let bytes = [UInt8](data)
                if bytes.count >= 3, bytes[0] == 0x80, bytes[1] == 0x00, bytes[2] == 0x01 {
                    self.hasControl = true
                    // Send Start/Resume (0x07)
                    peripheral.writeValue(Data([0x07]), for: characteristic, type: .withResponse)
                    if let target = self.pendingTargetWatts {
                        self.lastSentWatts = nil
                        self.setTargetERGPower(watts: target)
                    }
                }
            default:
                break
            }
        }
    }
}
