import Foundation

@MainActor
public final class SimulatedTrainer: TrainerController {
    public private(set) var connectionState: TrainerConnectionState = .simulated
    public var onTelemetry: ((TrainerTelemetry) -> Void)?
    public var onConnectionStateChange: ((TrainerConnectionState) -> Void)?

    private var timer: Timer?
    public var isRunning: Bool { timer != nil }
    internal private(set) var targetWatts: Double = 140
    private var simGradePercent: Double = 0.0
    private var currentWatts: Double = 140
    private var currentCadence: Double = 88
    private var currentHR: Double = 118
    private var phase: Double = 0
    public var ftp: Double = 260
    /// Interactive rider effort multiplier used in Soft-ERG Desk Simulator mode (0.45 = soft-pedal, 1.0 = target, 1.75 = punching!).
    public var effortMultiplier: Double = 1.0
    public var isSoftERGMode: Bool = false
    /// Active virtual drivetrain used to derive realistic cadence from road speed & gear selection.
    public var drivetrainPreset: DrivetrainPreset = .road {
        didSet {
            if oldValue != drivetrainPreset {
                selectedGear = drivetrainPreset.selectGear(forSpeedMS: roadSpeedMS, preferredCadenceRPM: preferredCadenceRPM)
            }
        }
    }
    /// Current live road speed (m/s) fed back from `RideEngine` so simulated cadence matches wheel speed & gear ratio.
    public var roadSpeedMS: Double = 8.0
    /// Preferred cadence (RPM) targeted when auto-shifting through the virtual cassette.
    public var preferredCadenceRPM: Double = 88.0
    /// Active virtual gear selected by the simulated rider.
    public private(set) var selectedGear: BicycleGear = DrivetrainPreset.road.selectGear(forSpeedMS: 8.0, preferredCadenceRPM: 88.0)

    private func effectiveTargetCadence(base: Double) -> Double {
        let activeMultiplier = isSoftERGMode ? max(0.35, min(2.0, effortMultiplier)) : 1.0
        let effortCadenceShift = isSoftERGMode ? ((activeMultiplier - 1.0) * 14.0) : 0.0
        return max(55.0, min(110.0, base + effortCadenceShift))
    }

    /// Immediately updates `selectedGear` to match a newly applied road speed or target cadence (e.g. after seek or preset change).
    public func syncGear(forSpeedMS speedMS: Double, preferredCadenceRPM: Double? = nil) {
        let targetCad = effectiveTargetCadence(base: preferredCadenceRPM ?? self.preferredCadenceRPM)
        selectedGear = drivetrainPreset.selectGear(
            forSpeedMS: max(0.0, speedMS),
            preferredCadenceRPM: targetCad,
            currentGear: selectedGear,
            hysteresisRPM: 6.0
        )
    }

    public init() {}

    public func setTargetERGPower(watts: Double) {
        self.targetWatts = max(30, watts)
    }

    public func setSimulationGrade(gradePercent: Double) {
        self.simGradePercent = max(-10.0, min(20.0, gradePercent))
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

        // In Soft-ERG mode, rider effort multiplier directly regulates simulated output watts (punching vs soft-pedaling!)
        let activeMultiplier = isSoftERGMode ? max(0.35, min(2.0, effortMultiplier)) : 1.0
        let desiredWatts = max(25.0, targetWatts * activeMultiplier)

        // Brisk natural leg-torque response in Soft-ERG (~0.45s), classic KICKR ERG settle in Strict ERG
        let rate = isSoftERGMode ? 4.8 : 2.2
        let responseRate = 1.0 - exp(-dt * rate)
        currentWatts += (desiredWatts - currentWatts) * responseRate

        // Subtle natural pedaling oscillation (slightly livelier in Soft-ERG)
        let noiseScale = isSoftERGMode ? 1.45 : 1.0
        let pedalNoise = (sin(phase * 3.1) * 2.2 + cos(phase * 7.3) * 1.4) * noiseScale
        let reportedWatts = max(20, currentWatts + pedalNoise)

        // Select a realistic gear for the current road speed & target cadence, then derive cadence from speed/gear.
        let relEffort = reportedWatts / max(100, ftp)
        let targetCad = effectiveTargetCadence(base: preferredCadenceRPM)
        let safeSpeed = max(0.0, roadSpeedMS)
        selectedGear = drivetrainPreset.selectGear(
            forSpeedMS: safeSpeed,
            preferredCadenceRPM: targetCad,
            currentGear: selectedGear,
            hysteresisRPM: 6.0
        )
        let kinematicCadence = safeSpeed > 0.1
            ? max(30.0, min(130.0, drivetrainPreset.cadenceRPM(speedMS: safeSpeed, gear: selectedGear)))
            : 0.0
        currentCadence += (kinematicCadence - currentCadence) * (1.0 - exp(-dt * 2.8))
        let reportedCadence = safeSpeed > 0.1
            ? max(30.0, currentCadence + sin(phase * 1.7) * 1.0)
            : 0.0

        // Heart rate responds more slowly to actual power output
        let desiredHR = 102.0 + max(0, min(86, (relEffort - 0.35) * 86.0))
        currentHR += (desiredHR - currentHR) * (1.0 - exp(-dt * 0.16))

        onTelemetry?(TrainerTelemetry(
            watts: reportedWatts.rounded(),
            cadenceRPM: reportedCadence.rounded(),
            heartRateBPM: Int(currentHR.rounded()),
            timestamp: Date()
        ))
    }
}
