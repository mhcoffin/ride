import Foundation

public struct TrainerTelemetry: Sendable {
    public var watts: Double
    public var cadenceRPM: Double
    public var heartRateBPM: Int?
    public var timestamp: Date
    /// True for synthetic zero-telemetry packets emitted on BLE disconnect/power-off rather than live sensor notifications.
    public var isSyntheticReset: Bool
    /// True when this packet came from the trainer's power/cadence stream (false for HR-strap-only updates).
    public var isTrainerPowerUpdate: Bool

    public init(
        watts: Double = 0,
        cadenceRPM: Double = 0,
        heartRateBPM: Int? = nil,
        timestamp: Date = Date(),
        isSyntheticReset: Bool = false,
        isTrainerPowerUpdate: Bool = true
    ) {
        self.watts = watts
        self.cadenceRPM = cadenceRPM
        self.heartRateBPM = heartRateBPM
        self.timestamp = timestamp
        self.isSyntheticReset = isSyntheticReset
        self.isTrainerPowerUpdate = isTrainerPowerUpdate
    }
}

public enum TrainerConnectionState: Equatable, Sendable {
    case disconnected
    case scanning
    case connecting(String)
    case reconnecting(String)
    case connected(String)
    case simulated
    case error(String)

    public var displayTitle: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .scanning: return "Scanning BLE…"
        case .connecting(let name): return "Connecting \(name)…"
        case .reconnecting(let name): return "Reconnecting \(name)…"
        case .connected(let name): return name
        case .simulated: return "Desk Simulator"
        case .error(let msg): return "BLE: \(msg)"
        }
    }

    public var isReady: Bool {
        switch self {
        case .connected, .simulated: return true
        default: return false
        }
    }

    public var isReconnecting: Bool {
        if case .reconnecting = self { return true }
        return false
    }
}

public struct DiscoveredDevice: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let rssi: Int
    public let kind: Kind

    public enum Kind: String, Sendable {
        case smartTrainer = "Smart Trainer"
        case heartRate = "Heart Rate"
    }
}

/// Snapshot of live Bluetooth trainer and heart-rate sensor connection state for immediate UI feedback.
public struct BluetoothSensorStatus: Equatable, Sendable {
    public enum DeviceRowState: Equatable, Sendable {
        case disconnected
        case connecting
        case connected
    }

    public var connectedTrainerID: UUID?
    public var connectedTrainerName: String?
    public var connectingTrainerID: UUID?
    public var connectingTrainerName: String?
    public var hasTrainerControl: Bool
    public var connectedHeartRateID: UUID?
    public var connectedHeartRateName: String?
    public var connectingHeartRateID: UUID?
    public var connectingHeartRateName: String?
    public var rememberedTrainerName: String?
    public var rememberedHeartRateName: String?

    public static let empty = BluetoothSensorStatus(
        connectedTrainerID: nil,
        connectedTrainerName: nil,
        connectingTrainerID: nil,
        connectingTrainerName: nil,
        hasTrainerControl: false,
        connectedHeartRateID: nil,
        connectedHeartRateName: nil,
        connectingHeartRateID: nil,
        connectingHeartRateName: nil,
        rememberedTrainerName: nil,
        rememberedHeartRateName: nil
    )

    public func rowState(for deviceID: UUID) -> DeviceRowState {
        if deviceID == connectedTrainerID || deviceID == connectedHeartRateID {
            return .connected
        }
        if deviceID == connectingTrainerID || deviceID == connectingHeartRateID {
            return .connecting
        }
        return .disconnected
    }
}

@MainActor
public protocol TrainerController: AnyObject {
    var connectionState: TrainerConnectionState { get }
    var onTelemetry: ((TrainerTelemetry) -> Void)? { get set }
    var onConnectionStateChange: ((TrainerConnectionState) -> Void)? { get set }

    func setTargetERGPower(watts: Double)
    func setSimulationGrade(gradePercent: Double)
    func start()
    func stop()
}
