import Combine
import CoreBluetooth
import Foundation

public enum ClickPod: UInt8, CaseIterable, Sendable, Hashable {
    case left = 0x0b, right = 0x0a

    public var title: String {
        switch self {
        case .left: return "Left Click"
        case .right: return "Right Click"
        }
    }

    init?(manufacturerData: Data) {
        // Bluetooth manufacturer ID 0x094a (Zwift), then the Click V2 model byte.
        guard manufacturerData.starts(with: [0x4a, 0x09]),
              let model = manufacturerData.dropFirst(2).first else { return nil }
        self.init(rawValue: model)
    }
}

public struct ClickButtons: OptionSet, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    // Active-low 0x23 keypad report bitmask.
    // `minus` (0x0100) and `plus` (0x1000) are confirmed by Click V2 hardware capture;
    // the remaining 8 D-pad and face-button bits follow the Zwift Ride/Click V2 convention
    // and can be verified live using the hex readout in Settings.
    public static let dpadLeft  = Self(rawValue: 0x0001)
    public static let dpadUp    = Self(rawValue: 0x0002)
    public static let dpadRight = Self(rawValue: 0x0004)
    public static let dpadDown  = Self(rawValue: 0x0008)
    public static let buttonA   = Self(rawValue: 0x0010)
    public static let buttonB   = Self(rawValue: 0x0020)
    public static let buttonY   = Self(rawValue: 0x0040)
    public static let buttonZ   = Self(rawValue: 0x0080)
    public static let minus     = Self(rawValue: 0x0100)
    public static let plus      = Self(rawValue: 0x1000)

    public static let allKnown: Self = [
        .dpadLeft, .dpadUp, .dpadRight, .dpadDown,
        .buttonA, .buttonB, .buttonY, .buttonZ,
        .minus, .plus
    ]

    public var unknownBits: UInt32 {
        rawValue & ~Self.allKnown.rawValue
    }

    // 0x23 keypad report, protobuf field 1: active-low uint32 varint.
    // Ignore status packets and incomplete/malformed reports, while preserving all pressed bits
    // so both known Click V2 buttons and any unexpected hardware bits can be inspected.
    public static func decode(_ data: Data) -> Self? {
        guard data.starts(with: [0x23, 0x08]) else { return nil }
        var mask: UInt32 = 0
        for (i, byte) in data.dropFirst(2).prefix(5).enumerated() {
            if i == 4 && byte > 0x0f { return nil }
            mask |= UInt32(byte & 0x7f) << (7 * i)
            if byte & 0x80 == 0 {
                return Self(rawValue: ~mask)
            }
        }
        return nil
    }
}

/// Physical buttons on the Left and Right Zwift Click V2 pods.
public enum ClickButton: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case dpadUp
    case dpadDown
    case dpadLeft
    case dpadRight
    case minus
    case buttonY
    case buttonA
    case buttonB
    case buttonZ
    case plus

    public var id: String { rawValue }

    public var pod: ClickPod {
        switch self {
        case .dpadUp, .dpadDown, .dpadLeft, .dpadRight, .minus:
            return .left
        case .buttonY, .buttonA, .buttonB, .buttonZ, .plus:
            return .right
        }
    }

    public var flag: ClickButtons {
        switch self {
        case .dpadLeft:  return .dpadLeft
        case .dpadUp:    return .dpadUp
        case .dpadRight: return .dpadRight
        case .dpadDown:  return .dpadDown
        case .buttonA:   return .buttonA
        case .buttonB:   return .buttonB
        case .buttonY:   return .buttonY
        case .buttonZ:   return .buttonZ
        case .minus:     return .minus
        case .plus:      return .plus
        }
    }

    /// Short cap label rendered directly on the physical button in the Click diagram.
    public var capLabel: String {
        switch self {
        case .dpadUp:    return "↑"
        case .dpadDown:  return "↓"
        case .dpadLeft:  return "←"
        case .dpadRight: return "→"
        case .minus:     return "−"
        case .buttonY:   return "Y"
        case .buttonA:   return "A"
        case .buttonB:   return "B"
        case .buttonZ:   return "Z"
        case .plus:      return "+"
        }
    }

    public var displayName: String {
        switch self {
        case .dpadUp:    return "D-Pad Up"
        case .dpadDown:  return "D-Pad Down"
        case .dpadLeft:  return "D-Pad Left"
        case .dpadRight: return "D-Pad Right"
        case .minus:     return "Minus (−)"
        case .buttonY:   return "Button Y"
        case .buttonA:   return "Button A"
        case .buttonB:   return "Button B"
        case .buttonZ:   return "Button Z"
        case .plus:      return "Plus (+)"
        }
    }
}

public enum ClickActionCategory: String, CaseIterable, Identifiable, Sendable {
    case camera = "Camera & HUD"
    case workout = "Workout"
    case world = "World & Graphics"

    public var id: String { rawValue }
}

/// Rider operations that can be mapped to any Zwift Click V2 button.
public enum ClickAction: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case none
    case lookLeft
    case lookRight
    case toggleMinimalHUD
    case togglePlayPause
    case intensityUp1
    case intensityDown1
    case intensityUp5
    case intensityDown5
    case resetIntensity
    case previousInterval
    case nextInterval
    case toggleSoftERG
    case nextWorld
    case previousWorld
    case worldForestValley
    case worldAlpineHigh
    case worldRiverValley
    case worldSkyIslands
    case worldKelpWorld
    case cycleGraphicsQuality
    case toggleSafeMode2D

    public var id: String { rawValue }

    /// Hold actions remain active while the physical button is depressed (and release when let go).
    /// Non-hold actions trigger once on button press (rising edge).
    public var isHoldAction: Bool {
        switch self {
        case .lookLeft, .lookRight:
            return true
        default:
            return false
        }
    }

    public var category: ClickActionCategory? {
        switch self {
        case .none:
            return nil
        case .lookLeft, .lookRight, .toggleMinimalHUD:
            return .camera
        case .togglePlayPause, .intensityUp1, .intensityDown1, .intensityUp5, .intensityDown5,
             .resetIntensity, .previousInterval, .nextInterval, .toggleSoftERG:
            return .workout
        case .nextWorld, .previousWorld, .worldForestValley, .worldAlpineHigh, .worldRiverValley, .worldSkyIslands, .worldKelpWorld,
             .cycleGraphicsQuality, .toggleSafeMode2D:
            return .world
        }
    }

    public static func actions(in category: ClickActionCategory) -> [ClickAction] {
        allCases.filter { $0.category == category }
    }

    public var title: String {
        switch self {
        case .none:                 return "Unassigned"
        case .lookLeft:             return "Look Left (Hold)"
        case .lookRight:            return "Look Right (Hold)"
        case .toggleMinimalHUD:     return "Toggle Minimal HUD"
        case .togglePlayPause:      return "Pause / Resume"
        case .intensityUp1:         return "Intensity +1%"
        case .intensityDown1:       return "Intensity −1%"
        case .intensityUp5:         return "Intensity +5%"
        case .intensityDown5:       return "Intensity −5%"
        case .resetIntensity:       return "Reset Intensity (100%)"
        case .previousInterval:     return "Previous Interval"
        case .nextInterval:         return "Next Interval"
        case .toggleSoftERG:        return "Toggle Soft-ERG"
        case .nextWorld:            return "Next World"
        case .previousWorld:        return "Previous World"
        case .worldForestValley:    return "World: Forest Valley"
        case .worldAlpineHigh:      return "World: Alpine High"
        case .worldRiverValley:     return "World: River Valley"
        case .worldSkyIslands:      return "World: Sky Islands"
        case .worldKelpWorld:       return "World: Kelp World"
        case .cycleGraphicsQuality: return "Switch Graphics Level"
        case .toggleSafeMode2D:     return "Toggle 2D Safe Mode"
        }
    }

    public var shortLabel: String {
        switch self {
        case .none:                 return "None"
        case .lookLeft:             return "Look Left"
        case .lookRight:            return "Look Right"
        case .toggleMinimalHUD:     return "Min HUD"
        case .togglePlayPause:      return "Pause"
        case .intensityUp1:         return "Int +1%"
        case .intensityDown1:       return "Int −1%"
        case .intensityUp5:         return "Int +5%"
        case .intensityDown5:       return "Int −5%"
        case .resetIntensity:       return "Int 100%"
        case .previousInterval:     return "Prev Int"
        case .nextInterval:         return "Next Int"
        case .toggleSoftERG:        return "Soft-ERG"
        case .nextWorld:            return "Next World"
        case .previousWorld:        return "Prev World"
        case .worldForestValley:    return "Forest"
        case .worldAlpineHigh:      return "Alpine"
        case .worldRiverValley:     return "River"
        case .worldSkyIslands:      return "Sky"
        case .worldKelpWorld:       return "Kelp"
        case .cycleGraphicsQuality: return "Graphics"
        case .toggleSafeMode2D:     return "2D Mode"
        }
    }

    public var iconName: String {
        switch self {
        case .none:                 return "minus.circle"
        case .lookLeft:             return "arrow.turn.up.left"
        case .lookRight:            return "arrow.turn.up.right"
        case .toggleMinimalHUD:     return "eye.slash"
        case .togglePlayPause:      return "playpause.fill"
        case .intensityUp1:         return "plus.circle"
        case .intensityDown1:       return "minus.circle"
        case .intensityUp5:         return "plus.circle.fill"
        case .intensityDown5:       return "minus.circle.fill"
        case .resetIntensity:       return "arrow.counterclockwise"
        case .previousInterval:     return "backward.end.fill"
        case .nextInterval:         return "forward.end.fill"
        case .toggleSoftERG:        return "dial.medium.fill"
        case .nextWorld:            return "globe.americas.fill"
        case .previousWorld:        return "globe.americas"
        case .worldForestValley:    return "tree.fill"
        case .worldAlpineHigh:      return "mountain.2.fill"
        case .worldRiverValley:     return "water.waves"
        case .worldSkyIslands:      return "cloud.sun.fill"
        case .worldKelpWorld:       return "bubbles.and.sparkles.fill"
        case .cycleGraphicsQuality: return "fan.fill"
        case .toggleSafeMode2D:     return "shield.checkered"
        }
    }
}

/// Persistent mapping from each physical Zwift Click V2 button to a `ClickAction`.
public struct ClickButtonMapping: Codable, Equatable, Sendable {
    public var assignments: [ClickButton: ClickAction]

    public init(assignments: [ClickButton: ClickAction]) {
        self.assignments = assignments
    }

    public static let `default` = ClickButtonMapping(assignments: [
        .minus:     .lookLeft,
        .plus:      .lookRight,
        .dpadUp:    .intensityUp1,
        .dpadDown:  .intensityDown1,
        .dpadLeft:  .previousWorld,
        .dpadRight: .nextWorld,
        .buttonY:   .nextWorld,
        .buttonA:   .toggleMinimalHUD,
        .buttonB:   .togglePlayPause,
        .buttonZ:   .cycleGraphicsQuality
    ])

    public func action(for button: ClickButton) -> ClickAction {
        assignments[button] ?? .none
    }

    public mutating func setAction(_ action: ClickAction, for button: ClickButton) {
        assignments[button] = action
    }

    public func buttons(for action: ClickAction) -> [ClickButton] {
        ClickButton.allCases.filter { self.action(for: $0) == action }
    }

    public func encodesToJSON() -> Data? {
        let raw = Dictionary(uniqueKeysWithValues: assignments.map { ($0.key.rawValue, $0.value.rawValue) })
        return try? JSONEncoder().encode(raw)
    }

    public static func decodeFromJSON(_ data: Data) -> ClickButtonMapping? {
        guard let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return nil }
        var map = ClickButtonMapping.default.assignments
        for (k, v) in raw {
            if let btn = ClickButton(rawValue: k), let act = ClickAction(rawValue: v) {
                map[btn] = act
            }
        }
        return ClickButtonMapping(assignments: map)
    }
}

/// Brief HUD confirmation pill shown when a discrete Zwift Click action fires while riding.
public struct ClickActionFeedback: Equatable, Sendable {
    public let id: UUID
    public let iconName: String
    public let title: String
    public let detail: String?

    public init(id: UUID = UUID(), iconName: String, title: String, detail: String? = nil) {
        self.id = id
        self.iconName = iconName
        self.title = title
        self.detail = detail
    }
}

/// A keypad report can arrive over either link, or both. Attribute buttons by
/// their physical layout and keep taps visible even across a same-frame release.
struct ClickPress: Equatable {
    let buttons: ClickButtons
    let count: Int
    let highlightUntil: ContinuousClock.Instant = .now + .milliseconds(350)

    var label: String {
        ClickButton.allCases.filter { buttons.contains($0.flag) }.map(\.capLabel).joined(separator: " + ")
    }
}

/// Independent of FTMS so Click controls also work in Desk Simulator.
@MainActor
final class ZwiftClickController: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    static let enabledKey = "ride.zwiftClick.enabled"
    private static let service = CBUUID(string: "FC82")
    private static let keypad = CBUUID(string: "00000002-19CA-4651-86E5-FA29DCDD09D1")
    private static let command = CBUUID(string: "00000003-19CA-4651-86E5-FA29DCDD09D1")
    private static let reply = CBUUID(string: "00000004-19CA-4651-86E5-FA29DCDD09D1")

    @Published private(set) var buttons: ClickButtons = []
    @Published private(set) var lastPress: [ClickPod: ClickPress] = [:]
    @Published private(set) var podButtons: [ClickPod: ClickButtons] = [:]
    @Published private(set) var status: [ClickPod: String] = [:]
    @Published private(set) var bluetoothMessage: String?
    /// Buttons whose hold timed out after a BLE dropout and must not re-fire discrete
    /// one-shot actions until an explicit hardware release or pod disconnect arrives.
    private(set) var suppressedDiscreteButtons: ClickButtons = []
    private var central: CBCentralManager?
    private var pods: [ClickPod: CBPeripheral] = [:]
    private var commands: [ClickPod: CBCharacteristic] = [:]
    private var held: [ClickPod: ClickButtons] = [:]
    private var timedOut: [ClickPod: ClickButtons] = [:]
    private var releaseTimeouts: [ClickPod: DispatchWorkItem] = [:]

    private var enabled = false
    private var suspended = false

    func setSuspendedForClicks(_ value: Bool) {
        suspended = value
        setEnabled(enabled)
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        if enabled && !suspended {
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
        timedOut.removeAll()
        suppressedDiscreteButtons = []
        podButtons = [:]
        lastPress = [:]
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
        let previousForSide = (held[side] ?? []).union(timedOut[side] ?? [])
        if let state {
            if let priorTimedOut = timedOut[side] {
                let stillHeld = priorTimedOut.intersection(state)
                timedOut[side] = stillHeld.isEmpty ? nil : stillHeld
            }
            if !state.isEmpty {
                let timeout = DispatchWorkItem { [weak self] in
                    self?.expireHold(for: side)
                }
                releaseTimeouts[side] = timeout
                DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: timeout)
            }
        } else {
            timedOut[side] = nil
            lastPress[side] = nil
        }
        // Paired controllers can mirror a press. A release from one pod must
        // never cancel a different button still held on the other pod.
        held[side] = state
        if let state {
            let nextHeld = held.values.reduce(ClickButtons()) { $0.union($1) }
            let confirmedReleased = previousForSide.subtracting(state).subtracting(nextHeld)
            if !confirmedReleased.isEmpty {
                for pod in Array(timedOut.keys) {
                    let remaining = timedOut[pod]?.subtracting(confirmedReleased) ?? []
                    timedOut[pod] = remaining.isEmpty ? nil : remaining
                }
            }
        }
        publishButtonState()
    }

    private func expireHold(for side: ClickPod) {
        releaseTimeouts[side] = nil
        guard let active = held[side], !active.isEmpty else { return }
        timedOut[side] = (timedOut[side] ?? []).union(active)
        held[side] = []
        publishButtonState()
    }

    private func publishButtonState() {
        suppressedDiscreteButtons = timedOut.values.reduce(ClickButtons()) { $0.union($1) }
        let nextPodButtons = held.compactMapValues { $0.isEmpty ? nil : $0 }
        if podButtons != nextPodButtons {
            podButtons = nextPodButtons
        }
        let next = held.values.reduce(ClickButtons()) { $0.union($1) }
        if held.isEmpty { lastPress = [:] }
        guard buttons != next else { return }
        let pressed = next.subtracting(buttons).subtracting(suppressedDiscreteButtons)
        if !pressed.isEmpty {
            var bySide: [ClickPod: ClickButtons] = [:]
            for button in ClickButton.allCases where pressed.contains(button.flag) {
                bySide[button.pod, default: []].insert(button.flag)
            }
            for (pod, mask) in bySide {
                let count = (lastPress[pod]?.count ?? 0) + 1
                lastPress[pod] = ClickPress(buttons: mask, count: count)
            }
        }
        buttons = next
    }
}
