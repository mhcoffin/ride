import Foundation

public struct TrainerTelemetry: Sendable {
    public var watts: Double
    public var cadenceRPM: Double
    public var heartRateBPM: Int?
    public var timestamp: Date

    public init(watts: Double = 0, cadenceRPM: Double = 0, heartRateBPM: Int? = nil, timestamp: Date = Date()) {
        self.watts = watts
        self.cadenceRPM = cadenceRPM
        self.heartRateBPM = heartRateBPM
        self.timestamp = timestamp
    }
}

public enum TrainerConnectionState: Equatable, Sendable {
    case disconnected
    case scanning
    case connecting(String)
    case connected(String)
    case simulated
    case error(String)

    public var displayTitle: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .scanning: return "Scanning BLE…"
        case .connecting(let name): return "Connecting \(name)…"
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
