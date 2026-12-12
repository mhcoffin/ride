import Combine
import CoreBluetooth
import Foundation

enum ClickPod: UInt8, CaseIterable {
    case left = 0x0b, right = 0x0a

    init?(manufacturerData: Data) {
        // Bluetooth manufacturer ID 0x094a (Zwift), then the Click V2 model byte.
        guard manufacturerData.starts(with: [0x4a, 0x09]),
              let model = manufacturerData.dropFirst(2).first else { return nil }
        self.init(rawValue: model)
    }
}

struct ClickButtons: OptionSet, Sendable {
    let rawValue: UInt32
    static let minus = Self(rawValue: 0x0100)
    static let plus = Self(rawValue: 0x1000)

    // 0x23 keypad report, protobuf field 1: active-low uint32 varint.
    // Ignore unrelated buttons, status packets and incomplete reports.
    static func decode(_ data: Data) -> Self? {
        guard data.starts(with: [0x23, 0x08]) else { return nil }
        var mask: UInt32 = 0
        for (i, byte) in data.dropFirst(2).prefix(5).enumerated() {
            if i == 4 && byte > 0x0f { return nil }
            mask |= UInt32(byte & 0x7f) << (7 * i)
            if byte & 0x80 == 0 {
                return Self(rawValue: ~mask).intersection([.minus, .plus])
            }
        }
        return nil
    }
}

/// Independent of FTMS so looking around also works in Desk Simulator.
@MainActor
final class ZwiftClickController: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    static let enabledKey = "ride.zwiftClick.enabled"
    private static let service = CBUUID(string: "FC82")
    private static let keypad = CBUUID(string: "00000002-19CA-4651-86E5-FA29DCDD09D1")
    private static let command = CBUUID(string: "00000003-19CA-4651-86E5-FA29DCDD09D1")
    private static let reply = CBUUID(string: "00000004-19CA-4651-86E5-FA29DCDD09D1")

    @Published private(set) var buttons: ClickButtons = []
    @Published private(set) var status: [ClickPod: String] = [:]
    @Published private(set) var bluetoothMessage: String?
    private var central: CBCentralManager?
    private var pods: [ClickPod: CBPeripheral] = [:]
    private var commands: [ClickPod: CBCharacteristic] = [:]
    private var held: [ClickPod: ClickButtons] = [:]
    private var releaseTimeouts: [ClickPod: DispatchWorkItem] = [:]

    func setEnabled(_ enabled: Bool) {
        if enabled {
            if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
        } else if let manager = central {
            manager.stopScan()
            for pod in pods.values { manager.cancelPeripheralConnection(pod) }
            central = nil
            clearPods()
        }
    }

    private func clearPods() {
        for pod in pods.values { pod.delegate = nil }
        for timeout in releaseTimeouts.values { timeout.cancel() }
        releaseTimeouts.removeAll()
        pods.removeAll()
        commands.removeAll()
        status.removeAll()
        held.removeAll()
        buttons = []
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        clearPods()
        switch central.state {
        case .poweredOn:
            bluetoothMessage = nil
            scan()
        case .unauthorized: bluetoothMessage = "Allow Bluetooth for Ride in System Settings."
        case .poweredOff: bluetoothMessage = "Turn on Bluetooth to connect."
        default: bluetoothMessage = "Bluetooth unavailable."
        }
    }

    private func scan() {
        guard let central, central.state == .poweredOn else { return }
        // The Click identifies each side in manufacturer data, not a standard HID service.
        central.scanForPeripherals(withServices: nil)
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central,
              let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              let side = ClickPod(manufacturerData: data), pods[side] == nil else { return }
        pods[side] = peripheral
        status[side] = "Connecting…"
        peripheral.delegate = self
        central.connect(peripheral)
        if pods.count == ClickPod.allCases.count { central.stopScan() }
    }

    private func side(of peripheral: CBPeripheral) -> ClickPod? {
        pods.first { $0.value === peripheral }?.key
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, side(of: peripheral) != nil else { return }
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        disconnected(central, peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        disconnected(central, peripheral)
    }

    private func disconnected(_ central: CBCentralManager, _ peripheral: CBPeripheral) {
        guard central === self.central, let side = side(of: peripheral) else { return }
        peripheral.delegate = nil
        pods[side] = nil
        commands[side] = nil
        status[side] = nil
        updateButtons(nil, for: side)
        scan()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard side(of: peripheral) != nil else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.discoverCharacteristics([Self.keypad, Self.command, Self.reply], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard side(of: peripheral) != nil else { return }
        guard error == nil, let chars = service.characteristics,
              let keypad = chars.first(where: { $0.uuid == Self.keypad }),
              let reply = chars.first(where: { $0.uuid == Self.reply }) else {
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.setNotifyValue(true, for: keypad)
        peripheral.setNotifyValue(true, for: reply)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard let side = side(of: peripheral) else { return }
        guard error == nil, characteristic.isNotifying,
              let chars = characteristic.service?.characteristics,
              let command = chars.first(where: { $0.uuid == Self.command }) else {
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        guard commands[side] == nil, chars.filter({ $0.isNotifying }).count == 2 else { return }
        commands[side] = command
        status[side] = "Press a button"
        write(Data("RideOn".utf8), to: peripheral, command: command)
    }

    private func write(_ data: Data, to peripheral: CBPeripheral, command: CBCharacteristic) {
        let type: CBCharacteristicWriteType = command.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(data, for: command, type: type)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let side = side(of: peripheral), let command = commands[side] else { return }
        guard error == nil, let data = characteristic.value else {
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        if data.starts(with: [0xff, 0x03]) {
            write(Data([0xff, 0x04, 0x00]), to: peripheral, command: command)
        } else if let buttons = ClickButtons.decode(data) {
            if held[side] == nil { status[side] = "Connected" }
            updateButtons(buttons, for: side)
        }
    }

    func updateButtons(_ state: ClickButtons?, for side: ClickPod) {
        // Both V2 pods repeat held keys about 10 times a second. Drop a stale
        // hold even if a radio dropout loses the release before BLE disconnects.
        releaseTimeouts.removeValue(forKey: side)?.cancel()
        if let state, !state.isEmpty {
            let timeout = DispatchWorkItem { [weak self] in self?.updateButtons([], for: side) }
            releaseTimeouts[side] = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: timeout)
        }
        // Paired controllers can mirror a press. A release from one pod must
        // never cancel a different button still held on the other pod.
        held[side] = state
        let next = held.values.reduce(ClickButtons()) { $0.union($1) }
        if buttons != next { buttons = next }
    }
}
