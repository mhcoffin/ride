import Foundation

/// Auto-geared, cadence-calibrated Soft-ERG controller designed for single-speed trainers (e.g., Zwift Cog)
/// as well as geared bikes when the rider doesn't want to shift gears.
///
/// How it works on a Wahoo KICKR / FTMS trainer in Simulation Mode (`OpCode 0x11`):
/// 1. At every interval boundary, it immediately computes a feed-forward simulated grade (`baseGradePercent`)
///    so that pedaling at `preferredCadenceRPM` (default 88 RPM) naturally produces `targetWatts`.
/// 2. Because the trainer runs in Simulation Mode (not hard-clamped ERG `0x05`), spinning up to 96–105 RPM
///    immediately surges power well above target so you climb faster and reach the next marker sooner,
///    while easing cadence drops power smoothly with zero ERG spiral of death.
/// 3. During steady pedaling, it continuously calibrates `drivetrainScale` using cadence-normalized power:
///    - Different front chainrings (34T vs 50T) are learned automatically within ~10 seconds and persisted.
///    - Intentional cadence surges (punching the pedals) cancel out under `(cadence / refCadence)^1.5`,
///      so the controller never fights your attack.
/// 4. A slow 15-second EMA outer guardrail (±5% deadband, bounded -2.5%...+3.0%) provides gentle drift
///    protection without interfering with surges or short breathers.
public struct AutoGearSoftErgController {
    /// Reference cadence used to anchor the drivetrain model.
    public static let referenceCadenceRPM: Double = 88.0
    /// Nominal flat (0% grade) rolling + aero power at 88 RPM on a typical mid-gear Zwift Cog (scale = 1.0).
    public static let baselineFlatWattsAtRef: Double = 95.0
    /// Nominal watts per +1.0% simulated grade at 88 RPM (scale = 1.0).
    public static let wattsPerGradePercentAtRef: Double = 24.0
    /// Road-load cadence exponent in FTMS Simulation Mode (power ~ cadence^1.5 at fixed gear & grade).
    public static let cadenceExponent: Double = 1.5

    /// Rider's preferred steady-state cadence (RPM) where auto-geared resistance hits `targetWatts`.
    public var preferredCadenceRPM: Double = 88.0 {
        didSet { preferredCadenceRPM = max(65.0, min(105.0, preferredCadenceRPM)) }
    }

    /// Online-learned bike/chainring multiplier (1.0 = nominal mid gear; <1.0 = smaller chainring; >1.0 = larger chainring).
    public var drivetrainScale: Double = 1.0 {
        didSet { drivetrainScale = max(0.45, min(2.20, drivetrainScale)) }
    }

    /// Current smoothed grade (%) commanded to the trainer via FTMS `0x11`.
    public private(set) var commandedGradePercent: Double = 2.0

    /// Unfiltered feed-forward base grade (%) for the current target watts & preferred cadence.
    public private(set) var baseGradePercent: Double = 2.0

    /// Slow 15-second EMA outer guardrail offset (%) inside [-2.5, +3.0].
    public private(set) var guardrailOffsetPercent: Double = 0.0

    /// Rolling 15-second EMA of actual watts for the outer guardrail.
    public private(set) var rollingWatts: Double = 140.0

    /// Total seconds spent learning the current drivetrain (for UI calibration indicator).
    public private(set) var calibratedSeconds: Double = 0.0

    private var lastTargetWatts: Double = 140.0
    private var transitionSettleTimer: Double = 0.0

    public init(preferredCadenceRPM: Double = 88.0, drivetrainScale: Double = 1.0) {
        self.preferredCadenceRPM = max(65.0, min(105.0, preferredCadenceRPM))
        self.drivetrainScale = max(0.45, min(2.20, drivetrainScale))
        self.baseGradePercent = Self.solveBaseGradePercent(
            targetWatts: 140.0,
            preferredCadenceRPM: self.preferredCadenceRPM,
            drivetrainScale: self.drivetrainScale
        )
        self.commandedGradePercent = self.baseGradePercent
    }

    /// Predicts steady-state trainer power (W) for a given simulated grade (%) and cadence (RPM).
    public static func predictedWatts(
        gradePercent: Double,
        cadenceRPM: Double,
        drivetrainScale: Double = 1.0
    ) -> Double {
        let cRatio = max(0.35, min(1.85, cadenceRPM / referenceCadenceRPM))
        let gradeLoad = max(25.0, baselineFlatWattsAtRef + wattsPerGradePercentAtRef * gradePercent)
        return drivetrainScale * gradeLoad * pow(cRatio, cadenceExponent)
    }

    /// Solves directly for the FTMS Simulation grade (%) that yields `targetWatts` at `preferredCadenceRPM`.
    public static func solveBaseGradePercent(
        targetWatts: Double,
        preferredCadenceRPM: Double,
        drivetrainScale: Double
    ) -> Double {
        let cRatio = max(0.35, min(1.85, preferredCadenceRPM / referenceCadenceRPM))
        let denom = max(0.15, drivetrainScale * pow(cRatio, cadenceExponent))
        let neededGradeLoad = targetWatts / denom
        let rawGrade = (neededGradeLoad - baselineFlatWattsAtRef) / wattsPerGradePercentAtRef
        return max(-4.0, min(16.0, rawGrade))
    }

    /// Resets transient controller state when starting or seeking a workout (keeps learned `drivetrainScale`).
    public mutating func resetForSegment(targetWatts: Double) {
        lastTargetWatts = targetWatts
        rollingWatts = max(50.0, targetWatts)
        guardrailOffsetPercent = 0.0
        transitionSettleTimer = 1.2
        baseGradePercent = Self.solveBaseGradePercent(
            targetWatts: targetWatts,
            preferredCadenceRPM: preferredCadenceRPM,
            drivetrainScale: drivetrainScale
        )
        commandedGradePercent = baseGradePercent
    }

    /// Re-targets the controller after a live workout intensity adjustment while preserving learned
    /// `drivetrainScale`, accumulated `guardrailOffsetPercent`, and `rollingWatts`.
    /// When `snapCommandedGrade` is `false` (active riding), `commandedGradePercent` slews smoothly at
    /// the normal 5%/s rate on subsequent `step(...)` ticks instead of jumping instantaneously.
    public mutating func retarget(targetWatts: Double, snapCommandedGrade: Bool = false) {
        let deltaWatts = abs(targetWatts - lastTargetWatts)
        lastTargetWatts = targetWatts
        if deltaWatts > 2.0 {
            transitionSettleTimer = max(transitionSettleTimer, 1.2)
        }
        baseGradePercent = Self.solveBaseGradePercent(
            targetWatts: targetWatts,
            preferredCadenceRPM: preferredCadenceRPM,
            drivetrainScale: drivetrainScale
        )
        if snapCommandedGrade {
            commandedGradePercent = max(-4.0, min(16.0, baseGradePercent + guardrailOffsetPercent))
        }
    }

    /// Resets the learned chainring/drivetrain scale back to nominal `1.0` (e.g. if swapping bikes/chainrings).
    public mutating func resetDrivetrainCalibration(currentTargetWatts: Double) {
        drivetrainScale = 1.0
        calibratedSeconds = 0.0
        resetForSegment(targetWatts: currentTargetWatts)
    }

    /// Advances the auto-geared Soft-ERG controller by `dt` seconds and returns the FTMS grade (%) to command.
    @discardableResult
    public mutating func step(
        targetWatts: Double,
        actualWatts: Double,
        actualCadenceRPM: Double,
        dt: Double,
        allowDrivetrainLearning: Bool
    ) -> Double {
        guard dt > 0 else { return commandedGradePercent }

        // Detect an interval step change so we pause calibration briefly while the trainer flywheel settles
        if abs(targetWatts - lastTargetWatts) > 8.0 {
            transitionSettleTimer = 1.5
            // Decay guardrail slightly on new intervals so fresh segments start clean
            guardrailOffsetPercent *= 0.5
            lastTargetWatts = targetWatts
        } else if transitionSettleTimer > 0 {
            transitionSettleTimer = max(0.0, transitionSettleTimer - dt)
        }

        // 1. Online cadence-normalized drivetrain calibration (live Bluetooth trainer, steady pedaling only).
        //    Because both actualWatts and unscaledExpected scale with (cadence / 88)^1.5,
        //    intentional cadence surges (punching the climb!) cancel out and DO NOT shift calibration.
        if allowDrivetrainLearning && transitionSettleTimer <= 0.01 &&
            actualCadenceRPM >= 58.0 && actualCadenceRPM <= 118.0 && actualWatts >= 40.0 {
            let unscaledExpected = Self.predictedWatts(
                gradePercent: commandedGradePercent,
                cadenceRPM: actualCadenceRPM,
                drivetrainScale: 1.0
            )
            if unscaledExpected > 30.0 {
                let impliedScale = max(0.45, min(2.20, actualWatts / unscaledExpected))
                // Faster initial lock-in (tau = 4s for first 12s), then calm steady tracking (tau = 14s)
                let tau = calibratedSeconds < 12.0 ? 4.0 : 14.0
                let alpha = 1.0 - exp(-dt / tau)
                drivetrainScale += (impliedScale - drivetrainScale) * alpha
                calibratedSeconds += dt
            }
        }

        // 2. Feed-forward auto-geared base grade for current target watts & preferred cadence
        baseGradePercent = Self.solveBaseGradePercent(
            targetWatts: targetWatts,
            preferredCadenceRPM: preferredCadenceRPM,
            drivetrainScale: drivetrainScale
        )

        // 3. Slow 15-second EMA outer guardrail (±5% deadband, bounded -2.5%...+3.0%)
        let emaAlpha = 1.0 - exp(-dt / 15.0)
        rollingWatts += (actualWatts - rollingWatts) * emaAlpha
        let relErr = (targetWatts - rollingWatts) / max(40.0, targetWatts)
        if abs(relErr) <= 0.05 {
            // Inside the free zone: let guardrail gently relax back to zero
            guardrailOffsetPercent *= exp(-dt / 22.0)
        } else {
            let excess = relErr > 0 ? (relErr - 0.05) : (relErr + 0.05)
            let deltaGrade = max(-0.18, min(0.18, excess * 1.4)) * dt
            guardrailOffsetPercent = max(-2.5, min(3.0, guardrailOffsetPercent + deltaGrade))
        }

        // 4. Smoothly slew commanded grade (up to 5.0%/sec) so interval shifts feel crisp, never jerky
        let desiredGrade = max(-4.0, min(16.0, baseGradePercent + guardrailOffsetPercent))
        let maxStep = 5.0 * dt
        let diff = desiredGrade - commandedGradePercent
        if abs(diff) <= maxStep {
            commandedGradePercent = desiredGrade
        } else {
            commandedGradePercent += (diff > 0 ? maxStep : -maxStep)
        }

        return commandedGradePercent
    }
}
