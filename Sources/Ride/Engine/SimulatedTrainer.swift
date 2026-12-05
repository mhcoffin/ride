import Foundation

@MainActor
public final class SimulatedTrainer: TrainerController {
    public private(set) var connectionState: TrainerConnectionState = .simulated
    public var onTelemetry: ((TrainerTelemetry) -> Void)?
    public var onConnectionStateChange: ((TrainerConnectionState) -> Void)?

    private var timer: Timer?
    private var targetWatts: Double = 140
    private var currentWatts: Double = 140
    private var currentCadence: Double = 88
    private var currentHR: Double = 118
    private var phase: Double = 0
    public var ftp: Double = 260

    public init() {}

    public func setTargetERGPower(watts: Double) {
        self.targetWatts = max(40, watts)
    }

    public func start() {
        connectionState = .simulated
        onConnectionStateChange?(.simulated)
        stopTimerOnly()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick(dt: 0.25)
            }
        }
    }

    public func stop() {
        stopTimerOnly()
    }

    private func stopTimerOnly() {
        timer?.invalidate()
        timer = nil
    }

    private func tick(dt: Double) {
        phase += dt

        // Smoothly converge toward ERG target power (mimics Wahoo KICKR ERG response)
        let responseRate = 1.0 - exp(-dt * 2.2)
        currentWatts += (targetWatts - currentWatts) * responseRate

        // Subtle natural pedaling oscillation (±2-4 W)
        let pedalNoise = sin(phase * 3.1) * 2.2 + cos(phase * 7.3) * 1.4
        let reportedWatts = max(25, currentWatts + pedalNoise)

        // Cadence adapts realistically to effort
        let relEffort = targetWatts / max(100, ftp)
        let desiredCadence = 82.0 + max(0, min(22, (relEffort - 0.45) * 24.0))
        currentCadence += (desiredCadence - currentCadence) * (1.0 - exp(-dt * 0.9))
        let reportedCadence = max(60, currentCadence + sin(phase * 1.7) * 1.3)

        // Heart rate responds more slowly to power output
        let desiredHR = 102.0 + max(0, min(82, (relEffort - 0.35) * 88.0))
        currentHR += (desiredHR - currentHR) * (1.0 - exp(-dt * 0.14))

        onTelemetry?(TrainerTelemetry(
            watts: reportedWatts.rounded(),
            cadenceRPM: reportedCadence.rounded(),
            heartRateBPM: Int(currentHR.rounded()),
            timestamp: Date()
        ))
    }
}
