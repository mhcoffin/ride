import AppKit
import Foundation
import SwiftUI
import Combine
import RideKelpWorld

public enum TrainerMode: String, CaseIterable, Identifiable {
    case simulator = "Simulator"
    case bluetooth = "Bluetooth Trainer"

    public var id: String { rawValue }

    public var storageKey: String {
        switch self {
        case .simulator: return "simulator"
        case .bluetooth: return "bluetooth"
        }
    }

    public init?(storageKey: String) {
        switch storageKey {
        case "simulator", "Simulator":
            self = .simulator
        case "bluetooth", "Bluetooth Trainer", "Wahoo KICKR (BLE)":
            self = .bluetooth
        default:
            return nil
        }
    }
}

@MainActor
public final class RideEngine: ObservableObject {
    // Workout & Course
    @Published public var workouts: [Workout] = Workout.sampleLibrary
    @Published public private(set) var currentWorkout: Workout
    @Published public private(set) var course: Course

    // Settings
    public static let ftpDefaultsKey = "ride.userFTP"
    public static let trainerModeDefaultsKey = "ride.trainerMode"
    public static let riderWeightKgDefaultsKey = "ride.riderWeightKg"
    public static let drivetrainPresetDefaultsKey = "ride.drivetrainPreset"
    public static let unitSystemDefaultsKey = "ride.unitSystem"
    public static let intervalAudioCuesDefaultsKey = "ride.intervalAudioCuesEnabled"
    public static let intervalAudioVolumeDefaultsKey = "ride.intervalAudioVolume"
    public static let skyCurrentsProminenceDefaultsKey = "ride.skyCurrentsProminence"
    package static let kelpFaunaDensitiesDefaultsKey: String = "ride.kelpFaunaDensities.v1"
    public static let softErgPreferredCadenceDefaultsKey = "ride.softErgPreferredCadence"
    public static let standingCadenceThresholdDefaultsKey = "ride.standingCadenceThresholdRPM"
    public nonisolated static let defaultIntervalAudioVolume: Double = IntervalAudioCuePlayer.defaultVolume
    public nonisolated static let minIntervalAudioVolume: Double = IntervalAudioCuePlayer.minVolume
    public nonisolated static let maxIntervalAudioVolume: Double = IntervalAudioCuePlayer.maxVolume
    public nonisolated static let defaultSkyCurrentsProminence: Double = 1.0
    public nonisolated static let minSkyCurrentsProminence: Double = 0.50
    public nonisolated static let maxSkyCurrentsProminence: Double = 2.50
    public nonisolated static let defaultPreferredCadenceRPM: Double = 88.0
    public nonisolated static let minPreferredCadenceRPM: Double = 65.0
    public nonisolated static let maxPreferredCadenceRPM: Double = 105.0
    public nonisolated static let preferredCadenceUIMinRPM: Double = 70.0
    public nonisolated static let preferredCadenceUIMaxRPM: Double = 100.0
    public nonisolated static let defaultStandingCadenceThresholdRPM: Double = 60.0
    public nonisolated static let minStandingCadenceThresholdRPM: Double = 45.0
    public nonisolated static let maxStandingCadenceThresholdRPM: Double = 70.0
    public nonisolated static let minStandingPreferredGapRPM: Double = 10.0
    public nonisolated static let minSimulatedCadenceRPM: Double = 0.0
    public nonisolated static let maxSimulatedCadenceRPM: Double = 130.0
    public nonisolated static let defaultSimulatedCadenceStepRPM: Double = 3.0
    public nonisolated static let coarseSimulatedCadenceStepRPM: Double = 10.0
    public nonisolated static let defaultRiderWeightKg: Double = 75.0
    public nonisolated static let minRiderWeightKg: Double = 35.0
    public nonisolated static let maxRiderWeightKg: Double = 180.0
    public nonisolated static let minIntensityBias: Double = 0.50
    public nonisolated static let maxIntensityBias: Double = 2.00

    /// Maximum allowed standing cadence threshold (RPM) given `preferredCadenceRPM`,
    /// preserving at least a 10 RPM gap so standing climb and seated neutral cadence never collide.
    public nonisolated static func maxStandingCadenceThreshold(forPreferredCadence preferredCadenceRPM: Double) -> Double {
        let safePreferred = preferredCadenceRPM.isFinite ? preferredCadenceRPM : defaultPreferredCadenceRPM
        return min(
            maxStandingCadenceThresholdRPM,
            max(minStandingCadenceThresholdRPM, floor(safePreferred - minStandingPreferredGapRPM))
        )
    }

    /// Clamps and rounds `standingCadenceThresholdRPM` to `45...70` RPM and at least 10 RPM below `preferredCadenceRPM`.
    public nonisolated static func clampedStandingCadenceThreshold(
        _ value: Double,
        preferredCadenceRPM: Double = defaultPreferredCadenceRPM
    ) -> Double {
        let maxAllowed = maxStandingCadenceThreshold(forPreferredCadence: preferredCadenceRPM)
        guard value.isFinite else {
            return min(defaultStandingCadenceThresholdRPM, maxAllowed)
        }
        return max(minStandingCadenceThresholdRPM, min(maxAllowed, value.rounded()))
    }

    /// Clamps and rounds an optional Desk Simulator manual cadence override to `0...130` RPM (`nil` = automatic).
    public nonisolated static func clampedSimulatedCadenceOverride(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return max(minSimulatedCadenceRPM, min(maxSimulatedCadenceRPM, value.rounded()))
    }

    /// Clamps and quantizes Sky Islands air-current visibility/prominence to 5% steps within `0.50...2.50` (`50%`–`250%`).
    public nonisolated static func clampedSkyCurrentsProminence(_ value: Double) -> Double {
        guard value.isFinite else { return defaultSkyCurrentsProminence }
        let clamped = max(minSkyCurrentsProminence, min(maxSkyCurrentsProminence, value))
        let quantized = (clamped * 20.0).rounded() / 20.0
        return max(minSkyCurrentsProminence, min(maxSkyCurrentsProminence, quantized))
    }

    /// Clamps and quantizes a workout intensity multiplier to whole 1% increments within 50%–200% (matching TrainerRoad).
    public nonisolated static func clampedIntensityBias(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        let quantized = (value * 100.0).rounded() / 100.0
        return max(minIntensityBias, min(maxIntensityBias, quantized))
    }
    private static let wildlifeDensitiesDefaultsKey = "ride.wildlifeDensities"
    private static let legacyWildlifeDensityKey = "ride.wildlifeDensity"
    private static let legacyIncludePrehistoricKey = "ride.includePrehistoricWildlife"
    private static let sectionMarkerStyleDefaultsKey = "ride.sectionMarkerStyle"
    private static let continueAfterWorkoutDefaultsKey = "ride.continueAfterWorkout"
    private static let ergControlModeDefaultsKey = "ride.ergControlMode"
    private static let softErgDrivetrainScaleDefaultsKey = "ride.softErgDrivetrainScale"
    private static let customJerseyDefaultsKey = "ride.customJerseySettings"
    private static let riderAppearanceDefaultsKey = "ride.riderAppearanceSettings"
    private static let renderPerformanceDefaultsKey = "ride.renderPerformanceSettings"
    private static let clickButtonMappingDefaultsKey = "ride.zwiftClick.buttonMapping.v1"
    public static let deletedSampleWorkoutIDsDefaultsKey = "ride.deletedSampleWorkoutIDs"

    private struct CoursePhysicsProfile: Equatable {
        let ftp: Double
        let riderWeightKg: Double
        let drivetrain: DrivetrainPreset
    }

    @Published public var ftp: Double = 260 {
        didSet {
            let clamped = max(50.0, min(600.0, ftp.rounded()))
            if clamped != ftp {
                ftp = clamped
                return
            }
            userDefaults.set(clamped, forKey: Self.ftpDefaultsKey)
            simulatedTrainer.ftp = clamped
            updateDerivedState()
            if !suppressCourseRebuild {
                scheduleCourseRebuildIfNeeded(immediate: false)
            }
            pushERGTarget()
        }
    }
    /// Rider body weight in kilograms (used for live W/kg and first-principles cycling physics).
    @Published public var riderWeightKg: Double = 75.0 {
        didSet {
            let clamped = max(Self.minRiderWeightKg, min(Self.maxRiderWeightKg, (riderWeightKg * 10.0).rounded() / 10.0))
            if clamped != riderWeightKg {
                riderWeightKg = clamped
                return
            }
            userDefaults.set(clamped, forKey: Self.riderWeightKgDefaultsKey)
            updateDerivedState()
            if !suppressCourseRebuild {
                scheduleCourseRebuildIfNeeded(immediate: false)
            }
        }
    }
    /// Selected virtual drivetrain preset (Road 50/34 × 11–34 vs Climbing 46/30 × 11–36).
    @Published public var drivetrainPreset: DrivetrainPreset = .road {
        didSet {
            userDefaults.set(drivetrainPreset.rawValue, forKey: Self.drivetrainPresetDefaultsKey)
            simulatedTrainer.drivetrainPreset = drivetrainPreset
            updateDerivedState()
            if !suppressCourseRebuild {
                scheduleCourseRebuildIfNeeded(immediate: true)
            }
        }
    }
    /// Preferred display unit system (metric km/h & kg vs imperial mph & lb).
    @Published public var unitSystem: MeasurementUnitSystem = .metric {
        didSet {
            userDefaults.set(unitSystem.rawValue, forKey: Self.unitSystemDefaultsKey)
        }
    }
    /// Enables 3-2-1 interval countdown ticks and transition chimes during active rides.
    @Published public var intervalAudioCuesEnabled: Bool = true {
        didSet {
            userDefaults.set(intervalAudioCuesEnabled, forKey: Self.intervalAudioCuesDefaultsKey)
            if !intervalAudioCuesEnabled {
                audioCuePlayer.stopAll()
            }
        }
    }
    /// Volume for interval countdown ticks and transition chimes in `0.0...1.0` (1% steps).
    @Published public var intervalAudioVolume: Double = IntervalAudioCuePlayer.defaultVolume {
        didSet {
            let clamped = IntervalAudioCuePlayer.clampedVolume(intervalAudioVolume)
            if clamped != intervalAudioVolume {
                intervalAudioVolume = clamped
                return
            }
            userDefaults.set(clamped, forKey: Self.intervalAudioVolumeDefaultsKey)
            audioCuePlayer.updateActiveVolume(clamped)
        }
    }
    private var suppressTrainerControlPush: Bool = false
    private var suppressCourseRebuild: Bool = false
    internal var onTrainerControlPushForTesting: ((ErgControlMode, Double, Double) -> Void)?
    @Published public var intensityBias: Double = 1.0 { // 0.50 .. 2.00 (1% steps)
        didSet {
            let clamped = Self.clampedIntensityBias(intensityBias)
            if clamped != intensityBias {
                intensityBias = clamped
                return
            }
            if clamped == oldValue || suppressTrainerControlPush {
                return
            }
            updateDerivedState()
            if visualStyle == .skyIslands {
                if isEffectivelyPaused || isFrozen {
                    snapSkyWorkoutCueIfActive()
                } else {
                    refreshSkyWorkoutCueLookaheadIfActive()
                }
            } else if visualStyle == .kelpWorld {
                if isEffectivelyPaused || isFrozen {
                    snapKelpWorkoutCueIfActive()
                } else {
                    refreshKelpWorkoutCueLookaheadIfActive()
                }
            }
            if ergControlMode == .softERG {
                softErgController.retarget(
                    targetWatts: targetWatts,
                    snapCommandedGrade: isEffectivelyPaused || isFrozen
                )
                syncSoftErgPublishedState()
            }
            pushERGTarget()
        }
    }
    @Published public var visualStyle: VisualStyle = .alpineHigh {
        didSet {
            guard oldValue != visualStyle else { return }
            let switchNow = Date()
            if oldValue == .skyIslands || visualStyle == .skyIslands {
                skyBankTrimNotch = 0
                resetSkyBankTimeline()
            }
            if oldValue == .kelpWorld || visualStyle == .kelpWorld {
                kelpBankTrimNotch = 0
                resetKelpBankTimeline()
            }
            updateLookYawFromButtons(at: switchNow, allowSkyRisingEdge: false)
            updateDerivedState()
            if visualStyle != .skyIslands {
                skyWorkoutCueState = .default
            } else if skyFlightState.isInitialized {
                skyFlightResumedAt = switchNow
                skyFlightController.resetBank()
                skyFlightController.refreshCloudSample(field: ensureSkyIslandsField(), worldTime: Float(activeSkyWorldTime))
                skyFlightState = skyFlightController.makeRenderState()
                snapSkyWorkoutCueIfActive()
            } else {
                resetSkyFlightIfActive()
            }
            if visualStyle != .kelpWorld {
                kelpWorkoutCueState = .default
            } else if kelpSwimState.isInitialized {
                kelpSwimResumedAt = switchNow
                kelpSwimController.resetBank()
                kelpSwimState = kelpSwimController.makeRenderState()
                snapKelpWorkoutCueIfActive()
            } else {
                resetKelpSwimIfActive()
            }
        }
    }
    @Published public var playbackSpeed: Double = 1.0 {   // 1x, 4x, 12x for desk preview (locked to 1x in Bluetooth)
        didSet {
            if trainerMode == .bluetooth && playbackSpeed != 1.0 {
                playbackSpeed = 1.0
            }
        }
    }
    /// Effective workout playback speed multiplier (always `1.0` during live Bluetooth trainer rides).
    public var effectivePlaybackSpeed: Double {
        trainerMode == .bluetooth ? 1.0 : playbackSpeed
    }
    /// Live watts per kilogram based on `currentWatts` and `riderWeightKg`.
    public var currentWattsPerKg: Double {
        currentWatts / max(Self.minRiderWeightKg, riderWeightKg)
    }
    /// Target watts per kilogram based on `targetWatts` and `riderWeightKg`.
    public var targetWattsPerKg: Double {
        targetWatts / max(Self.minRiderWeightKg, riderWeightKg)
    }
    @Published public var showMinimalHUD: Bool = false
    /// Per-species wildlife density controls (0.0 = off, 1.0 = maximum density; instant GPU filtering).
    @Published public var wildlifeDensities: WildlifeDensitySettings = .default {
        didSet {
            if let data = try? JSONEncoder().encode(wildlifeDensities) {
                userDefaults.set(data, forKey: Self.wildlifeDensitiesDefaultsKey)
            }
        }
    }
    @Published public var sectionMarkerStyle: SectionMarkerStyle = .roadSign {
        didSet {
            userDefaults.set(sectionMarkerStyle.rawValue, forKey: Self.sectionMarkerStyleDefaultsKey)
        }
    }
    /// User-imported custom cycling jersey photo framing & appearance settings.
    @Published public var customJersey: CustomJerseySettings = .default {
        didSet {
            let clamped = customJersey.clamped()
            if clamped != customJersey {
                customJersey = clamped
                return
            }
            if let data = try? JSONEncoder().encode(clamped) {
                userDefaults.set(data, forKey: Self.customJerseyDefaultsKey)
            }
        }
    }
    /// User-customized rider kit & appearance colors (solid jersey, bibs, socks, shoes, hair, skin).
    @Published public var riderAppearance: RiderAppearanceSettings = .default {
        didSet {
            let clamped = riderAppearance.clamped()
            if clamped != riderAppearance {
                riderAppearance = clamped
                return
            }
            if let data = try? JSONEncoder().encode(clamped) {
                userDefaults.set(data, forKey: Self.riderAppearanceDefaultsKey)
            }
        }
    }
    /// Graphics quality, internal render resolution scale, and FPS cap for thermal/fan throttling.
    @Published public var renderPerformance: RenderPerformanceSettings = .high {
        didSet {
            let clamped = renderPerformance.clamped()
            if clamped != renderPerformance {
                renderPerformance = clamped
                return
            }
            if let data = try? JSONEncoder().encode(clamped) {
                userDefaults.set(data, forKey: Self.renderPerformanceDefaultsKey)
            }
        }
    }
    /// Per-machine Sky Islands air-current visibility multiplier (`0.50...2.50`, default `1.00`) for updrafts, downdrafts, and jet streams.
    @Published public var skyCurrentsProminence: Double = RideEngine.defaultSkyCurrentsProminence {
        didSet {
            let clamped = Self.clampedSkyCurrentsProminence(skyCurrentsProminence)
            if clamped != skyCurrentsProminence {
                skyCurrentsProminence = clamped
                return
            }
            userDefaults.set(clamped, forKey: Self.skyCurrentsProminenceDefaultsKey)
        }
    }
    /// Unique identifier bumped whenever a new custom jersey photo is loaded or cleared.
    @Published public private(set) var customJerseyPhotoID: UUID? = nil
    /// Oriented source photo used by the SwiftUI fit editor.
    @Published public private(set) var customJerseySourceImage: NSImage? = nil
    /// Oriented `CGImage` backing the GPU texture baker.
    public private(set) var customJerseySourceCGImage: CGImage? = nil
    /// Non-nil if the last custom jersey import failed.
    @Published public var customJerseyError: String? = nil
    public var hasCustomJerseyPhoto: Bool { customJerseySourceCGImage != nil }
    /// Permits continued riding past the workout finish line while holding the final ERG target.
    @Published public var continueAfterWorkout: Bool = true {
        didSet {
            userDefaults.set(continueAfterWorkout, forKey: Self.continueAfterWorkoutDefaultsKey)
            updateDerivedState()
        }
    }
    /// Strict ERG (time-based fixed target) vs Soft-ERG (location-based goals with elastic resistance & live effort speed).
    @Published public var ergControlMode: ErgControlMode = .strictERG {
        willSet {
            if newValue != ergControlMode && !suppressCourseRebuild && courseRebuildWorkItem != nil {
                flushPendingCourseRebuildIfNeeded()
            }
        }
        didSet {
            guard oldValue != ergControlMode else { return }
            userDefaults.set(ergControlMode.rawValue, forKey: Self.ergControlModeDefaultsKey)
            simulatedTrainer.isSoftERGMode = (ergControlMode == .softERG)
            softErgCoastStartSpeedMS = nil
            if ergControlMode == .softERG {
                let curSample = course.sampleForRide(atElapsed: elapsed)
                let maxSafeLoopTime = course.maxSafeRideTime
                if elapsed > maxSafeLoopTime && maxSafeLoopTime > 1.0 {
                    let wraps = floor(elapsed / maxSafeLoopTime)
                    let loopDist = course.sample(atTime: maxSafeLoopTime).distance
                    rideDistanceMeters = wraps * loopDist + curSample.distance
                } else {
                    rideDistanceMeters = curSample.distance
                }
                softErgFinishElapsed = (rideDistanceMeters >= course.workoutEndDistance && course.workoutEndDistance > 1.0)
                    ? min(elapsed, currentWorkout.totalDuration)
                    : nil
                liveRoadSpeedMS = curSample.speed * coastFactor
                updateDerivedState()
                softErgController.resetForSegment(targetWatts: targetWatts)
                syncSoftErgPublishedState()
                if trainerMode == .simulator {
                    simulatedTrainer.effortMultiplier = simulatedEffortMultiplier
                }
            } else {
                // Keep timeline seamless when switching back from Soft-ERG to Strict ERG
                if rideDistanceMeters >= course.workoutEndDistance && course.workoutEndDistance > 1.0 {
                    let priorExtended = softErgFinishElapsed.map { max(0.0, elapsed - $0) } ?? 0.0
                    elapsed = currentWorkout.totalDuration + priorExtended
                } else {
                    let mappedTime = course.sample(atDistance: rideDistanceMeters).time
                    if let seg = course.segment(atDistance: rideDistanceMeters) {
                        let upperBound = max(seg.startTime, seg.endTime - 1e-3)
                        elapsed = max(seg.startTime, min(upperBound, mappedTime))
                    } else {
                        elapsed = currentWorkout.totalDuration > 0
                            ? min(max(0.0, currentWorkout.totalDuration - 1e-3), mappedTime)
                            : 0.0
                    }
                }
                softErgFinishElapsed = nil
                updateDerivedState()
            }
            // Rebase recorder altitude baseline so mode switching never logs fictitious FIT ascent.
            activityRecorder.rebaseAltitude(to: currentElevationMeters)
            snapSkyWorkoutCueIfActive()
            snapKelpWorkoutCueIfActive()
            syncAudioCueBaseline()
            pushTrainerControl()
        }
    }
    /// Preferred steady-state cadence (RPM) used as the neutral climb zero-point in Sky Islands
    /// and by Soft-ERG auto-gearing on single-speed / Zwift Cog trainers.
    @Published public var softErgPreferredCadence: Double = RideEngine.defaultPreferredCadenceRPM {
        didSet {
            let clamped = softErgPreferredCadence.isFinite
                ? max(Self.minPreferredCadenceRPM, min(Self.maxPreferredCadenceRPM, softErgPreferredCadence))
                : Self.defaultPreferredCadenceRPM
            if clamped != softErgPreferredCadence {
                softErgPreferredCadence = clamped
                return
            }
            userDefaults.set(clamped, forKey: Self.softErgPreferredCadenceDefaultsKey)
            let clampedStanding = Self.clampedStandingCadenceThreshold(
                standingCadenceThresholdRPM,
                preferredCadenceRPM: clamped
            )
            if clampedStanding != standingCadenceThresholdRPM {
                standingCadenceThresholdRPM = clampedStanding
            }
            softErgController.preferredCadenceRPM = clamped
            if ergControlMode == .softERG {
                softErgController.resetForSegment(targetWatts: targetWatts)
                syncSoftErgPublishedState()
                pushTrainerControl()
            }
        }
    }
    /// Active pedaling cadence threshold (RPM) below which the rider avatar stands out of the saddle
    /// and Sky Islands engages the power-gated standing climb boost.
    @Published public var standingCadenceThresholdRPM: Double = RideEngine.defaultStandingCadenceThresholdRPM {
        didSet {
            let clamped = Self.clampedStandingCadenceThreshold(
                standingCadenceThresholdRPM,
                preferredCadenceRPM: softErgPreferredCadence
            )
            if clamped != standingCadenceThresholdRPM {
                standingCadenceThresholdRPM = clamped
                return
            }
            userDefaults.set(clamped, forKey: Self.standingCadenceThresholdDefaultsKey)
        }
    }
    /// Interactive Desk Simulator rider output multiplier in Soft-ERG mode (0.45 = soft-pedal, 1.0 = on target, 1.75 = punching!).
    @Published public var simulatedEffortMultiplier: Double = 1.0 {
        didSet {
            let clamped = max(0.40, min(1.80, simulatedEffortMultiplier))
            if clamped != simulatedEffortMultiplier { simulatedEffortMultiplier = clamped; return }
            simulatedTrainer.effortMultiplier = clamped
        }
    }
    /// Optional Desk Simulator manual cadence override (`0...130` RPM; `nil` = automatic drivetrain cadence).
    /// Always cleared in Bluetooth Trainer mode so live sensor telemetry is never overridden.
    @Published public var simulatedCadenceOverrideRPM: Double? = nil {
        didSet {
            if trainerMode != .simulator {
                if simulatedCadenceOverrideRPM != nil {
                    simulatedCadenceOverrideRPM = nil
                }
                simulatedTrainer.manualCadenceOverrideRPM = nil
                needsAutoCadenceSnapOnResume = false
                return
            }
            let clamped = Self.clampedSimulatedCadenceOverride(simulatedCadenceOverrideRPM)
            if clamped != simulatedCadenceOverrideRPM {
                simulatedCadenceOverrideRPM = clamped
            }
            simulatedTrainer.manualCadenceOverrideRPM = clamped
            if let overrideRPM = clamped {
                needsAutoCadenceSnapOnResume = false
                if !isEffectivelyPaused && !isFrozen {
                    cadenceRPM = overrideRPM
                    if overrideRPM <= 0.5 {
                        currentWatts = 0.0
                    } else if currentWatts < 1.0 {
                        let mult = ergControlMode == .softERG ? simulatedEffortMultiplier : 1.0
                        currentWatts = max(30.0, (targetWatts * mult).rounded())
                    }
                    updateDerivedState()
                }
            } else if oldValue != nil {
                if !isEffectivelyPaused && !isFrozen {
                    needsAutoCadenceSnapOnResume = false
                    snapSimulatedCadenceToAutoNow()
                    updateDerivedState()
                } else {
                    needsAutoCadenceSnapOnResume = true
                }
            }
        }
    }
    private var needsAutoCadenceSnapOnResume: Bool = false

    private func snapSimulatedCadenceToAutoNow() {
        if currentWatts < 1.0 {
            let mult = ergControlMode == .softERG ? simulatedEffortMultiplier : 1.0
            currentWatts = max(30.0, (targetWatts * mult).rounded())
        }
        let effectiveSpeedMS = currentSpeedKmh / 3.6
        let refSpeedMS = effectiveSpeedMS > 0.1
            ? effectiveSpeedMS
            : (ergControlMode == .softERG
                ? course.sampleForRide(atDistance: rideDistanceMeters).speed
                : course.sampleForRide(atElapsed: elapsed).speed)
        let targetAutoCad = Double(currentTargetCadence ?? Int(softErgPreferredCadence.rounded()))
        cadenceRPM = simulatedTrainer.snapAutomaticCadence(
            forSpeedMS: refSpeedMS,
            preferredCadenceRPM: targetAutoCad
        ).rounded()
    }

    public func setSimulatedCadenceOverride(_ rpm: Double?) {
        guard trainerMode == .simulator, !isFrozen else { return }
        simulatedCadenceOverrideRPM = Self.clampedSimulatedCadenceOverride(rpm)
    }

    public func adjustSimulatedCadence(delta: Double) {
        guard trainerMode == .simulator, !isFrozen, delta.isFinite else { return }
        let baseline: Double
        if let existing = simulatedCadenceOverrideRPM {
            baseline = existing
        } else if !isEffectivelyPaused && cadenceRPM > 0.5 {
            baseline = cadenceRPM
        } else {
            baseline = softErgPreferredCadence
        }
        simulatedCadenceOverrideRPM = Self.clampedSimulatedCadenceOverride(baseline + delta)
    }

    public func resetSimulatedCadenceToAuto() {
        guard !isFrozen else { return }
        simulatedCadenceOverrideRPM = nil
    }

    // Ride state
    @Published public private(set) var isPlaying: Bool = true
    /// True when Desk Simulator mode is completely frozen (Metal rendering + simulation timers halted to save power).
    @Published public private(set) var isFrozen: Bool = false
    /// True when 3D Metal rendering is paused while keeping workout HUD, BLE trainer control, and FIT recording active.
    @Published public var isSafeMode2D: Bool = false
    /// True in Bluetooth mode when no trainer power/cadence packet has arrived recently or the trainer is reconnecting.
    @Published public private(set) var isBluetoothTelemetryStale: Bool = false
    /// Freeze mode is available in Desk Simulator mode.
    public var canFreeze: Bool { trainerMode == .simulator }
    /// True while the internal 20 Hz simulation timer is scheduled (exposed for unit tests).
    public var isClockRunning: Bool { timer != nil }
    /// Maximum scenic head-turn & chase-camera glance angle in radians (~53 deg).
    public static let maxLookYawRadians: Float = 0.92
    /// Target rider head & camera glance yaw (- = look left, + = look right, 0 = straight ahead).
    /// Keyboard and Zwift Click holds are independent, so either can be released first.
    @Published public private(set) var lookYawTarget: Float = 0.0
    /// Active tap-to-set bank trim notch in Sky Islands mode (`-3...3`, mapping to `-30°...+30°`).
    @Published public private(set) var skyBankTrimNotch: Int = 0
    /// Live Sky Islands flight telemetry published for the subtle HUD variometer & wind pill.
    @Published public private(set) var skyFlightState: SkyFlightRenderState = .default
    /// Live Sky Islands workout-effort & upcoming-interval forecast telemetry.
    @Published public private(set) var skyWorkoutCueState: SkyWorkoutCueState = .default
    private var skyIslandsFieldCache: (version: Int, field: SkyIslandsField)?
    private var skyFlightController = SkyFlightController()
    /// Only the part of the first tick after switching back belongs to this flight.
    private var skyFlightResumedAt: Date?
    private var skyWorkoutCueController = SkyWorkoutCueController()
    private var skyBankNotchAtTickStart: Int = 0
    private var pendingSkyBankTransitions: [(date: Date, notch: Int)] = []
    private var skyLeftWasHeld: Bool = false
    private var skyRightWasHeld: Bool = false

    /// Per-species marine fauna density settings for Kelp World (decoupled from land `WildlifeDensitySettings`).
    @Published package var kelpFaunaDensities: KelpFaunaDensitySettings = .default {
        didSet {
            guard oldValue != kelpFaunaDensities else { return }
            if let data = try? JSONEncoder().encode(kelpFaunaDensities) {
                userDefaults.set(data, forKey: Self.kelpFaunaDensitiesDefaultsKey)
            }
        }
    }
    /// Active tap-to-set bank trim notch in Kelp World (`-3...3`, mapping to `-30°...+30°`).
    @Published package private(set) var kelpBankTrimNotch: Int = 0
    /// Live Kelp World swim telemetry published for the underwater variometer HUD.
    @Published package private(set) var kelpSwimState: KelpSwimRenderState = .default
    /// Independent Kelp World workout-effort & forecast telemetry (never mutates Sky Islands' saved cue state).
    @Published package private(set) var kelpWorkoutCueState: SkyWorkoutCueState = .default
    private var kelpOceanFieldCache: (workoutID: UUID, field: KelpOceanField)?
    private var kelpSwimController = KelpSwimController()
    private var kelpSwimResumedAt: Date?
    private var kelpWorkoutCueController = SkyWorkoutCueController()
    private var kelpBankNotchAtTickStart: Int = 0
    private var pendingKelpBankTransitions: [(date: Date, notch: Int)] = []
    /// Persistent mapping from Zwift Click V2 buttons to rider operations.
    @Published public var clickButtonMapping: ClickButtonMapping = .default {
        didSet {
            guard oldValue != clickButtonMapping else { return }
            if let data = clickButtonMapping.encodesToJSON() {
                userDefaults.set(data, forKey: Self.clickButtonMappingDefaultsKey)
            }
            updateLookYawFromButtons(allowSkyRisingEdge: false)
        }
    }
    /// Brief HUD confirmation pill shown when a discrete Zwift Click action fires.
    @Published public private(set) var clickActionFeedback: ClickActionFeedback?
    let clickController = ZwiftClickController()
    private(set) lazy var clickActivation: ClickActivation = ClickActivation(
        defaults: userDefaults,
        eligible: { [weak self] in
            guard let self else { return false }
            return !isPlaying && !isFrozen && !activityRecorder.isRecording &&
                activityRecorder.pendingRecoveryCheckpoint == nil
        },
        suspend: { [weak self] suspended in
            self?.clickController.setSuspendedForClicks(suspended)
            self?.bluetoothTrainer.setSuspendedForClicks(suspended)
        }
    )
    private var clickHeld: ClickButtons = []
    private var clickFeedbackClearWorkItem: DispatchWorkItem?
    private var lookLeftHeld: Bool = false
    private var lookRightHeld: Bool = false

    func setClickHeld(_ buttons: ClickButtons, suppressedDiscrete: ClickButtons = [], at now: Date = Date()) {
        guard !isFrozen, clickHeld != buttons else { return }
        let newlyPressed = buttons.subtracting(clickHeld).subtracting(suppressedDiscrete)
        clickHeld = buttons
        updateLookYawFromButtons(
            at: now,
            allowSkyRisingEdge: true,
            newlyPressedClickButtons: newlyPressed
        )
        if !newlyPressed.isEmpty {
            for button in ClickButton.allCases where newlyPressed.contains(button.flag) {
                let action = clickButtonMapping.action(for: button)
                if !action.isHoldAction && action != .none {
                    performClickAction(action)
                }
            }
        }
    }

    /// Updates held Click button baseline without firing rising-edge discrete actions
    /// (used when focus returns or a Settings sheet dismisses while a button is already held).
    func syncClickHeldBaseline(_ buttons: ClickButtons) {
        guard !isFrozen else { return }
        clickHeld = buttons
        updateLookYawFromButtons(allowSkyRisingEdge: false)
    }

    public func resetClickButtonMapping() {
        clickButtonMapping = .default
    }

    public func performClickAction(_ action: ClickAction) {
        guard !isFrozen else { return }
        switch action {
        case .none, .lookLeft, .lookRight:
            return
        case .toggleMinimalHUD:
            showMinimalHUD.toggle()
            showClickActionFeedback(
                iconName: showMinimalHUD ? "eye.slash.fill" : "eye.fill",
                title: "Minimal HUD",
                detail: showMinimalHUD ? "On" : "Off"
            )
        case .togglePlayPause:
            togglePlayPause()
            showClickActionFeedback(
                iconName: isEffectivelyPaused ? "pause.fill" : "play.fill",
                title: isEffectivelyPaused ? "Paused" : "Resumed"
            )
        case .intensityUp1:
            adjustIntensity(delta: 0.01)
            showClickActionFeedback(
                iconName: action.iconName,
                title: "Intensity",
                detail: "\(Int((intensityBias * 100.0).rounded()))%"
            )
        case .intensityDown1:
            adjustIntensity(delta: -0.01)
            showClickActionFeedback(
                iconName: action.iconName,
                title: "Intensity",
                detail: "\(Int((intensityBias * 100.0).rounded()))%"
            )
        case .intensityUp5:
            adjustIntensity(delta: 0.05)
            showClickActionFeedback(
                iconName: action.iconName,
                title: "Intensity",
                detail: "\(Int((intensityBias * 100.0).rounded()))%"
            )
        case .intensityDown5:
            adjustIntensity(delta: -0.05)
            showClickActionFeedback(
                iconName: action.iconName,
                title: "Intensity",
                detail: "\(Int((intensityBias * 100.0).rounded()))%"
            )
        case .resetIntensity:
            resetIntensity()
            showClickActionFeedback(
                iconName: action.iconName,
                title: "Intensity",
                detail: "100%"
            )
        case .previousInterval:
            skipInterval(delta: -1)
            showClickActionFeedback(
                iconName: action.iconName,
                title: "Previous Interval",
                detail: currentIntervalName
            )
        case .nextInterval:
            skipInterval(delta: 1)
            showClickActionFeedback(
                iconName: action.iconName,
                title: "Next Interval",
                detail: currentIntervalName
            )
        case .toggleSoftERG:
            ergControlMode = (ergControlMode == .softERG) ? .strictERG : .softERG
            showClickActionFeedback(
                iconName: ergControlMode.iconName,
                title: ergControlMode.title
            )
        case .nextWorld:
            cycleVisualStyle(delta: 1)
            showClickActionFeedback(
                iconName: visualStyle.iconName,
                title: "World",
                detail: visualStyle.title
            )
        case .previousWorld:
            cycleVisualStyle(delta: -1)
            showClickActionFeedback(
                iconName: visualStyle.iconName,
                title: "World",
                detail: visualStyle.title
            )
        case .worldForestValley:
            visualStyle = .forestValley
            showClickActionFeedback(
                iconName: visualStyle.iconName,
                title: "World",
                detail: visualStyle.title
            )
        case .worldAlpineHigh:
            visualStyle = .alpineHigh
            showClickActionFeedback(
                iconName: visualStyle.iconName,
                title: "World",
                detail: visualStyle.title
            )
        case .worldRiverValley:
            visualStyle = .riverValley
            showClickActionFeedback(
                iconName: visualStyle.iconName,
                title: "World",
                detail: visualStyle.title
            )
        case .worldSkyIslands:
            visualStyle = .skyIslands
            showClickActionFeedback(
                iconName: visualStyle.iconName,
                title: "World",
                detail: visualStyle.title
            )
        case .worldKelpWorld:
            visualStyle = .kelpWorld
            showClickActionFeedback(
                iconName: visualStyle.iconName,
                title: "World",
                detail: visualStyle.title
            )
        case .cycleGraphicsQuality:
            cycleGraphicsQualityPreset()
            showClickActionFeedback(
                iconName: renderPerformance.quality.iconName,
                title: "Graphics",
                detail: renderPerformance.quality.title
            )
        case .toggleSafeMode2D:
            toggleSafeMode2D()
            showClickActionFeedback(
                iconName: action.iconName,
                title: "2D Safe Mode",
                detail: isSafeMode2D ? "On" : "Off"
            )
        }
    }

    private func showClickActionFeedback(iconName: String, title: String, detail: String? = nil) {
        clickFeedbackClearWorkItem?.cancel()
        let feedback = ClickActionFeedback(iconName: iconName, title: title, detail: detail)
        clickActionFeedback = feedback
        let feedbackID = feedback.id
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.clickActionFeedback?.id == feedbackID else { return }
            self.clickActionFeedback = nil
            self.clickFeedbackClearWorkItem = nil
        }
        clickFeedbackClearWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: workItem)
    }

    public func setLookLeftHeld(_ held: Bool, at now: Date = Date()) {
        if held && isFrozen { return }
        guard lookLeftHeld != held else { return }
        lookLeftHeld = held
        updateLookYawFromButtons(at: now, allowSkyRisingEdge: true, keyboardLeftRising: held)
    }

    public func setLookRightHeld(_ held: Bool, at now: Date = Date()) {
        if held && isFrozen { return }
        guard lookRightHeld != held else { return }
        lookRightHeld = held
        updateLookYawFromButtons(at: now, allowSkyRisingEdge: true, keyboardRightRising: held)
    }

    public func resetLook() {
        clickHeld = []
        lookLeftHeld = false
        lookRightHeld = false
        skyLeftWasHeld = false
        skyRightWasHeld = false
        if lookYawTarget != 0.0 {
            lookYawTarget = 0.0
        }
    }

    private func setSkyBankTrimNotch(_ rawNotch: Int, at now: Date, showFeedback: Bool) {
        let nextNotch = SkyFlightController.clampedBankTrimNotch(rawNotch)
        let changed = (skyBankTrimNotch != nextNotch)
        skyBankTrimNotch = nextNotch
        guard visualStyle == .skyIslands else { return }
        if !isEffectivelyPaused && !isFrozen {
            if changed {
                if let last = pendingSkyBankTransitions.last, abs(now.timeIntervalSince(last.date)) < 1e-9 {
                    pendingSkyBankTransitions[pendingSkyBankTransitions.count - 1].notch = nextNotch
                } else {
                    pendingSkyBankTransitions.append((date: now, notch: nextNotch))
                }
            }
            if skyFlightState.isInitialized {
                skyFlightState.bankTrimNotch = nextNotch
            }
        } else {
            skyBankNotchAtTickStart = nextNotch
            pendingSkyBankTransitions.removeAll(keepingCapacity: true)
            skyFlightController.setBankTrimNotch(nextNotch)
            skyFlightState = skyFlightController.makeRenderState()
        }
        if showFeedback {
            let deg = abs(nextNotch) * Int(SkyFlightController.bankDegreesPerNotch)
            if nextNotch < 0 {
                showClickActionFeedback(iconName: "arrow.turn.up.left", title: "Bank L \(deg)°")
            } else if nextNotch > 0 {
                showClickActionFeedback(iconName: "arrow.turn.up.right", title: "Bank R \(deg)°")
            } else {
                showClickActionFeedback(iconName: "airplane", title: "Level Wings")
            }
        }
    }

    private func resetSkyBankTimeline() {
        skyBankNotchAtTickStart = skyBankTrimNotch
        pendingSkyBankTransitions.removeAll(keepingCapacity: true)
    }

    private func setKelpBankTrimNotch(_ rawNotch: Int, at now: Date, showFeedback: Bool) {
        let nextNotch = KelpSwimController.clampedBankTrimNotch(rawNotch)
        let changed = (kelpBankTrimNotch != nextNotch)
        kelpBankTrimNotch = nextNotch
        guard visualStyle == .kelpWorld else { return }
        if !isEffectivelyPaused && !isFrozen {
            if changed {
                if let last = pendingKelpBankTransitions.last, abs(now.timeIntervalSince(last.date)) < 1e-9 {
                    pendingKelpBankTransitions[pendingKelpBankTransitions.count - 1].notch = nextNotch
                } else {
                    pendingKelpBankTransitions.append((date: now, notch: nextNotch))
                }
            }
            if kelpSwimState.isInitialized {
                kelpSwimState.bankTrimNotch = nextNotch
            }
        } else {
            kelpBankNotchAtTickStart = nextNotch
            pendingKelpBankTransitions.removeAll(keepingCapacity: true)
            kelpSwimController.setBankTrimNotch(nextNotch)
            kelpSwimState = kelpSwimController.makeRenderState()
        }
        if showFeedback {
            let deg = abs(nextNotch) * Int(KelpSwimController.bankDegreesPerNotch)
            if nextNotch < 0 {
                showClickActionFeedback(iconName: "arrow.turn.up.left", title: "Bank L \(deg)°")
            } else if nextNotch > 0 {
                showClickActionFeedback(iconName: "arrow.turn.up.right", title: "Bank R \(deg)°")
            } else {
                showClickActionFeedback(iconName: "bubbles.and.sparkles.fill", title: "Level Wings")
            }
        }
    }

    private func resetKelpBankTimeline() {
        kelpBankNotchAtTickStart = kelpBankTrimNotch
        pendingKelpBankTransitions.removeAll(keepingCapacity: true)
    }

    private func stepKelpSwimWithTransitions(
        controller: inout KelpSwimController,
        startDate: Date,
        endDate: Date,
        totalScaledDt: Float,
        baseForwardSpeedMS: Float,
        isPaused: Bool,
        field: KelpOceanField,
        cadenceRPM: Double? = nil,
        powerWatts: Double = 0.0,
        ftpWatts: Double = 260.0,
        preferredCadenceRPM: Double = RideEngine.defaultPreferredCadenceRPM,
        standingThresholdRPM: Double = RideEngine.defaultStandingCadenceThresholdRPM
    ) {
        let totalWall = endDate.timeIntervalSince(startDate)
        guard !isPaused, totalScaledDt > 1e-6, totalWall > 1e-9, !pendingKelpBankTransitions.isEmpty else {
            controller.step(
                dt: totalScaledDt,
                baseForwardSpeedMS: baseForwardSpeedMS,
                bankTrimNotch: kelpBankTrimNotch,
                isPaused: isPaused,
                field: field,
                cadenceRPM: cadenceRPM,
                powerWatts: powerWatts,
                ftpWatts: ftpWatts,
                preferredCadenceRPM: preferredCadenceRPM,
                standingThresholdRPM: standingThresholdRPM
            )
            return
        }

        var cursorDate = startDate
        var activeNotch = kelpBankNotchAtTickStart
        var consumedScaled: Float = 0.0

        for transition in pendingKelpBankTransitions {
            if transition.date <= startDate {
                activeNotch = transition.notch
                continue
            }
            if transition.date >= endDate { break }
            let segWall = transition.date.timeIntervalSince(cursorDate)
            if segWall > 1e-9 {
                let segScaled = min(totalScaledDt - consumedScaled, totalScaledDt * Float(segWall / totalWall))
                if segScaled > 1e-6 {
                    controller.step(
                        dt: segScaled,
                        baseForwardSpeedMS: baseForwardSpeedMS,
                        bankTrimNotch: activeNotch,
                        isPaused: false,
                        field: field,
                        cadenceRPM: cadenceRPM,
                        powerWatts: powerWatts,
                        ftpWatts: ftpWatts,
                        preferredCadenceRPM: preferredCadenceRPM,
                        standingThresholdRPM: standingThresholdRPM
                    )
                    consumedScaled += segScaled
                }
            }
            activeNotch = transition.notch
            cursorDate = transition.date
        }

        let tailScaled = max(0.0, totalScaledDt - consumedScaled)
        if tailScaled > 1e-6 {
            controller.step(
                dt: tailScaled,
                baseForwardSpeedMS: baseForwardSpeedMS,
                bankTrimNotch: activeNotch,
                isPaused: false,
                field: field,
                cadenceRPM: cadenceRPM,
                powerWatts: powerWatts,
                ftpWatts: ftpWatts,
                preferredCadenceRPM: preferredCadenceRPM,
                standingThresholdRPM: standingThresholdRPM
            )
        }
    }

    /// Integrates Sky Islands flight physics across `[startDate, endDate]`, splitting at any mid-tick bank trim
    /// transitions so late-tick taps never retroactively apply across the elapsed tick
    /// (especially under 4x/12x accelerated playback).
    private func stepSkyFlightWithTransitions(
        controller: inout SkyFlightController,
        startDate: Date,
        endDate: Date,
        totalScaledDt: Float,
        baseForwardSpeedMS: Float,
        isPaused: Bool,
        field: SkyIslandsField,
        cadenceRPM: Double? = nil,
        powerWatts: Double = 0.0,
        ftpWatts: Double = 260.0,
        preferredCadenceRPM: Double = RideEngine.defaultPreferredCadenceRPM,
        standingThresholdRPM: Double = RideEngine.defaultStandingCadenceThresholdRPM,
        worldTime: Float = 0.0,
        unscaledCloudDt: Float = 0.0,
        workoutEffort: Float = 0.0,
        transitionSwell: Float = 0.0
    ) {
        let wallSpan = endDate.timeIntervalSince(startDate)
        let safeCloudDt = unscaledCloudDt.isFinite ? max(0.0, unscaledCloudDt) : 0.0
        if isPaused || pendingSkyBankTransitions.isEmpty || totalScaledDt <= 1e-6 || wallSpan <= 1e-9 {
            controller.step(
                dt: totalScaledDt,
                baseForwardSpeedMS: baseForwardSpeedMS,
                bankTrimNotch: skyBankTrimNotch,
                isPaused: isPaused,
                field: field,
                cadenceRPM: cadenceRPM,
                powerWatts: powerWatts,
                ftpWatts: ftpWatts,
                preferredCadenceRPM: preferredCadenceRPM,
                standingThresholdRPM: standingThresholdRPM,
                worldTime: worldTime,
                unscaledCloudDt: safeCloudDt,
                workoutEffort: workoutEffort,
                transitionSwell: transitionSwell
            )
            return
        }

        var cursorDate = startDate
        var activeNotch = skyBankNotchAtTickStart
        var accumScaledDt: Float = 0
        var accumCloudDt: Float = 0

        for transition in pendingSkyBankTransitions {
            if transition.date <= startDate {
                activeNotch = transition.notch
                continue
            }
            if transition.date >= endDate {
                break
            }
            let segWall = max(0.0, transition.date.timeIntervalSince(cursorDate))
            let segFrac = segWall / wallSpan
            let segDt = Float(segFrac * Double(totalScaledDt))
            let segCloudDt = Float(segFrac * Double(safeCloudDt))
            if segDt > 1e-6 {
                controller.step(
                    dt: segDt,
                    baseForwardSpeedMS: baseForwardSpeedMS,
                    bankTrimNotch: activeNotch,
                    isPaused: false,
                    field: field,
                    cadenceRPM: cadenceRPM,
                    powerWatts: powerWatts,
                    ftpWatts: ftpWatts,
                    preferredCadenceRPM: preferredCadenceRPM,
                    standingThresholdRPM: standingThresholdRPM,
                    worldTime: worldTime + accumCloudDt,
                    unscaledCloudDt: segCloudDt,
                    workoutEffort: workoutEffort,
                    transitionSwell: transitionSwell
                )
                accumScaledDt += segDt
                accumCloudDt += segCloudDt
            }
            cursorDate = transition.date
            activeNotch = transition.notch
        }

        let remDt = max(0.0, totalScaledDt - accumScaledDt)
        let remCloudDt = max(0.0, safeCloudDt - accumCloudDt)
        if remDt > 1e-6 {
            controller.step(
                dt: remDt,
                baseForwardSpeedMS: baseForwardSpeedMS,
                bankTrimNotch: activeNotch,
                isPaused: false,
                field: field,
                cadenceRPM: cadenceRPM,
                powerWatts: powerWatts,
                ftpWatts: ftpWatts,
                preferredCadenceRPM: preferredCadenceRPM,
                standingThresholdRPM: standingThresholdRPM,
                worldTime: worldTime + accumCloudDt,
                unscaledCloudDt: remCloudDt,
                workoutEffort: workoutEffort,
                transitionSwell: transitionSwell
            )
        }
        controller.setBankTrimNotch(activeNotch)
    }

    /// Keeps persistent Sky Islands cloud immersion/updraft state & published HUD telemetry synchronized
    /// with live drifting clouds while paused (without mutating frozen frames or publishing redundant diffs).
    private func refreshPausedSkyCloudTelemetry() {
        guard visualStyle == .skyIslands && !isFrozen else { return }
        let field = ensureSkyIslandsField()
        skyFlightController.refreshCloudSample(field: field, worldTime: Float(activeSkyWorldTime))
        let nextState = skyFlightController.makeRenderState()
        if !skyFlightState.isInitialized
            || abs(nextState.cloudDensity - skyFlightState.cloudDensity) > 1e-4
            || abs(nextState.cloudUpdraftMS - skyFlightState.cloudUpdraftMS) > 1e-4
            || nextState.isInsideCloud != skyFlightState.isInsideCloud {
            skyFlightState = nextState
        }
    }

    private func updateLookYawFromButtons(
        at now: Date = Date(),
        allowSkyRisingEdge: Bool = false,
        keyboardLeftRising: Bool = false,
        keyboardRightRising: Bool = false,
        newlyPressedClickButtons: ClickButtons = []
    ) {
        let clickLookLeft = ClickButton.allCases.contains {
            clickHeld.contains($0.flag) && clickButtonMapping.action(for: $0) == .lookLeft
        }
        let clickLookRight = ClickButton.allCases.contains {
            clickHeld.contains($0.flag) && clickButtonMapping.action(for: $0) == .lookRight
        }
        let left = lookLeftHeld || clickLookLeft
        let right = lookRightHeld || clickLookRight

        let prevLeft = skyLeftWasHeld
        let prevRight = skyRightWasHeld
        skyLeftWasHeld = left
        skyRightWasHeld = right

        if visualStyle.usesFree3DNavigation {
            if lookYawTarget != 0.0 {
                lookYawTarget = 0.0
            }
            guard allowSkyRisingEdge, !isFrozen else { return }

            let clickLeftRising = ClickButton.allCases.contains {
                newlyPressedClickButtons.contains($0.flag) && clickButtonMapping.action(for: $0) == .lookLeft
            }
            let clickRightRising = ClickButton.allCases.contains {
                newlyPressedClickButtons.contains($0.flag) && clickButtonMapping.action(for: $0) == .lookRight
            }
            let leftRising = (keyboardLeftRising || clickLeftRising) && !prevLeft
            let rightRising = (keyboardRightRising || clickRightRising) && !prevRight

            if visualStyle == .skyIslands {
                if left && right && (leftRising || rightRising) {
                    setSkyBankTrimNotch(0, at: now, showFeedback: true)
                } else if leftRising && !right {
                    setSkyBankTrimNotch(skyBankTrimNotch - 1, at: now, showFeedback: true)
                } else if rightRising && !left {
                    setSkyBankTrimNotch(skyBankTrimNotch + 1, at: now, showFeedback: true)
                }
            } else if visualStyle == .kelpWorld {
                if left && right && (leftRising || rightRising) {
                    setKelpBankTrimNotch(0, at: now, showFeedback: true)
                } else if leftRising && !right {
                    setKelpBankTrimNotch(kelpBankTrimNotch - 1, at: now, showFeedback: true)
                } else if rightRising && !left {
                    setKelpBankTrimNotch(kelpBankTrimNotch + 1, at: now, showFeedback: true)
                }
            }
        } else {
            let next: Float
            if left == right {
                next = 0.0
            } else {
                next = left ? -Self.maxLookYawRadians : Self.maxLookYawRadians
            }
            if lookYawTarget != next {
                lookYawTarget = next
            }
        }
    }

    /// Lazily returns the deterministic Sky Islands flight field matching the active `courseVersion`.
    @discardableResult
    public func ensureSkyIslandsField() -> SkyIslandsField {
        if let cached = skyIslandsFieldCache, cached.version == courseVersion {
            return cached.field
        }
        let generated = SkyIslandsField.generate(for: course)
        skyIslandsFieldCache = (courseVersion, generated)
        return generated
    }

    private func resetSkyFlightIfActive() {
        skyFlightResumedAt = nil
        skyBankTrimNotch = 0
        resetSkyBankTimeline()
        guard visualStyle == .skyIslands else {
            // Invalidate the previous ride without generating the field until first entry.
            skyFlightState = .default
            skyWorkoutCueState = .default
            return
        }
        skyVisualClockOrigin = visualClock
        let field = ensureSkyIslandsField()
        skyFlightController.reset(field: field, worldTime: 0.0)
        skyFlightState = skyFlightController.makeRenderState()
        snapSkyWorkoutCueIfActive(resetWispPhase: true)
    }

    private func skyWorkoutCueReferenceSpeedMS() -> Double {
        if ergControlMode == .softERG {
            let sampleSpeed = course.sampleForRide(atDistance: rideDistanceMeters).speed
            return max(CyclingPhysics.minimumSpeedMS, liveRoadSpeedMS > 0.5 ? liveRoadSpeedMS : sampleSpeed)
        }
        return max(CyclingPhysics.minimumSpeedMS, currentSpeedKmh / 3.6)
    }

    private func snapSkyWorkoutCueIfActive(resetWispPhase: Bool = false) {
        guard visualStyle == .skyIslands else {
            skyWorkoutCueState = .default
            return
        }
        skyWorkoutCueState = skyWorkoutCueController.snap(
            course: course,
            elapsed: elapsed,
            distance: rideDistanceMeters,
            ergControlMode: ergControlMode,
            effectiveSpeedMS: skyWorkoutCueReferenceSpeedMS(),
            ftp: ftp,
            intensityBias: intensityBias,
            isExtendedRide: isExtendedRide,
            resetWispPhase: resetWispPhase
        )
    }

    private func refreshSkyWorkoutCueLookaheadIfActive() {
        guard visualStyle == .skyIslands else { return }
        skyWorkoutCueState = skyWorkoutCueController.currentStateWithRefreshedLookahead(
            course: course,
            elapsed: elapsed,
            distance: rideDistanceMeters,
            ergControlMode: ergControlMode,
            effectiveSpeedMS: skyWorkoutCueReferenceSpeedMS(),
            ftp: ftp,
            intensityBias: intensityBias,
            isExtendedRide: isExtendedRide
        )
    }

    /// Lazily returns the deterministic Kelp World ocean field keyed by `course.workout.id` (invariant to FTP/weight edits).
    @discardableResult
    package func ensureKelpOceanField() -> KelpOceanField {
        let key = course.workout.id
        if let cached = kelpOceanFieldCache, cached.workoutID == key {
            return cached.field
        }
        let generated = KelpOceanField.generate(for: course)
        kelpOceanFieldCache = (key, generated)
        return generated
    }

    private func resetKelpSwimIfActive() {
        kelpSwimResumedAt = nil
        kelpBankTrimNotch = 0
        resetKelpBankTimeline()
        guard visualStyle == .kelpWorld else {
            kelpSwimState = .default
            kelpWorkoutCueState = .default
            return
        }
        kelpVisualClockOrigin = visualClock
        let field = ensureKelpOceanField()
        kelpSwimController.reset(field: field)
        kelpSwimState = kelpSwimController.makeRenderState()
        snapKelpWorkoutCueIfActive(resetWispPhase: true)
    }

    private func snapKelpWorkoutCueIfActive(resetWispPhase: Bool = false) {
        guard visualStyle == .kelpWorld else {
            kelpWorkoutCueState = .default
            return
        }
        kelpWorkoutCueState = kelpWorkoutCueController.snap(
            course: course,
            elapsed: elapsed,
            distance: rideDistanceMeters,
            ergControlMode: ergControlMode,
            effectiveSpeedMS: skyWorkoutCueReferenceSpeedMS(),
            ftp: ftp,
            intensityBias: intensityBias,
            isExtendedRide: isExtendedRide,
            resetWispPhase: resetWispPhase
        )
    }

    private func refreshKelpWorkoutCueLookaheadIfActive() {
        guard visualStyle == .kelpWorld else { return }
        kelpWorkoutCueState = kelpWorkoutCueController.currentStateWithRefreshedLookahead(
            course: course,
            elapsed: elapsed,
            distance: rideDistanceMeters,
            ergControlMode: ergControlMode,
            effectiveSpeedMS: skyWorkoutCueReferenceSpeedMS(),
            ftp: ftp,
            intensityBias: intensityBias,
            isExtendedRide: isExtendedRide
        )
    }
    /// True when a newly loaded workout is paused at the start line waiting for the rider to pedal (or press Space).
    @Published public private(set) var isWaitingToStart: Bool = false
    /// True when the workout automatically paused because the rider stopped pedaling on a live trainer.
    @Published public private(set) var isAutoPaused: Bool = false
    /// Effective pause state (either manually paused, waiting to start, or auto-paused due to 0 cadence/power).
    public var isEffectivelyPaused: Bool { !isPlaying || isAutoPaused || isWaitingToStart }
    /// True once the structured workout has finished (by time in Strict ERG, or by physical finish location in Soft-ERG).
    public var isExtendedRide: Bool {
        if ergControlMode == .softERG {
            return rideDistanceMeters >= course.workoutEndDistance && course.workoutEndDistance > 1.0
        }
        return elapsed >= currentWorkout.totalDuration && currentWorkout.totalDuration > 0
    }
    /// Bonus time ridden beyond the structured workout's end.
    public var extendedRideDuration: TimeInterval {
        if ergControlMode == .softERG {
            guard let finishElapsed = softErgFinishElapsed else { return 0 }
            return max(0, elapsed - finishElapsed)
        }
        return max(0, elapsed - currentWorkout.totalDuration)
    }
    @Published public private(set) var elapsed: TimeInterval = 0
    /// Equivalent workout timeline position (`0 ... workout.totalDuration`) used by the bottom profile scrubber.
    @Published public private(set) var timelineProgressTime: TimeInterval = 0
    /// Remaining physical distance to the next section marker / summit (meters) in Soft-ERG mode.
    @Published public private(set) var segmentRemainingMeters: Double = 0
    /// Slow outer-loop Soft-ERG guardrail nudge (%) applied on top of the auto-geared baseline grade.
    @Published public private(set) var softErgGradeOffsetPercent: Double = 0
    /// Auto-geared FTMS Simulation grade (%) currently commanded to the smart trainer in Soft-ERG mode.
    @Published public private(set) var softErgCommandedGradePercent: Double = 2.0
    /// Online-learned bike/chainring multiplier (1.0 = nominal mid gear; auto-learns any Zwift Cog chainring).
    @Published public private(set) var softErgDrivetrainScale: Double = 1.0
    @Published public private(set) var currentWatts: Double = 140
    @Published public private(set) var targetWatts: Double = 140
    @Published public private(set) var cadenceRPM: Double = 88
    @Published public private(set) var heartRateBPM: Int? = 122
    @Published public private(set) var currentGrade: Double = 0
    @Published public private(set) var currentSpeedKmh: Double = 32
    @Published public private(set) var currentGear: BicycleGear = DrivetrainPreset.road.lowestGear
    @Published public private(set) var currentDistanceMeters: Double = 0
    @Published public private(set) var currentElevationMeters: Double = 20
    @Published public private(set) var elevationGainedMeters: Double = 0
    @Published public private(set) var currentZone: PowerZone = .endurance
    @Published public private(set) var currentIntervalName: String = ""
    @Published public private(set) var currentIntervalIndex: Int = 0
    @Published public private(set) var currentTargetCadence: Int? = nil
    @Published public private(set) var intervalRemaining: TimeInterval = 0
    @Published public private(set) var nextIntervalSummary: String?

    // Trainer state
    @Published public var trainerMode: TrainerMode = .simulator {
        didSet { switchTrainerMode() }
    }
    @Published public private(set) var trainerState: TrainerConnectionState = .simulated
    @Published public private(set) var discoveredDevices: [DiscoveredDevice] = []
    @Published public private(set) var bluetoothSensorStatus: BluetoothSensorStatus = .empty
    private var trainerControlMonitor = TrainerControlMonitor()
    var shouldWarnAboutTrainerControl: Bool {
        trainerControlMonitor.shouldWarn(
            mode: trainerMode, connection: trainerState, status: bluetoothSensorStatus,
            rideInProgress: isPlaying || activityRecorder.isRecording, isStale: isBluetoothTelemetryStale,
            lastPowerDate: lastBluetoothPowerDate
        )
    }
    @Published public var importError: String?

    public let simulatedTrainer = SimulatedTrainer()
    public let bluetoothTrainer: BluetoothFTMSTrainer
    public let activityRecorder: ActivityRecorder

    /// Incremented whenever the course changes so the Metal renderer rebuilds course buffers.
    public private(set) var courseVersion: Int = 1

    private var timer: Timer?
    private var willTerminateObserver: NSObjectProtocol?
    private var displaySleepActivityToken: NSObjectProtocol?
    /// True while Ride holds a macOS display-sleep / App Nap wake assertion during active riding.
    public var isPreventingDisplaySleep: Bool { displaySleepActivityToken != nil }
    private var lastTickDate: Date = Date()
    private var visualClock: Double = 0
    /// Cloud-time baseline anchored to `visualClock` whenever a new Sky Islands flight begins so opening vistas
    /// always spawn in clear sunny air and controller/renderer/shadows share one identical cloud clock.
    private var skyVisualClockOrigin: Double = 0
    private var activeSkyWorldTime: Double { max(0.0, visualClock - skyVisualClockOrigin) }
    private var kelpVisualClockOrigin: Double = 0
    private var activeKelpWorldTime: Double { max(0.0, visualClock - kelpVisualClockOrigin) }
    /// Seconds spent at zero pedaling (cadence < 5 RPM & power < 15 W) while in live Bluetooth mode.
    private var zeroPedalDuration: TimeInterval = 0
    /// Smooth 1.0 -> 0.0 deceleration factor while coasting to a stop (and 0.0 -> 1.0 smooth takeoff on resume).
    private var coastFactor: Double = 1.0
    /// Physical distance ridden along the course (authoritative in Soft-ERG location-based mode).
    public private(set) var rideDistanceMeters: Double = 0
    /// Smoothed live road speed (m/s) with realistic bicycle+rider momentum inertia in Soft-ERG mode.
    private var liveRoadSpeedMS: Double = 10.0
    /// Speed captured when Bluetooth zero-pedal coasting begins in Soft-ERG so the bike coasts smoothly to 0 m/s by auto-pause.
    private var softErgCoastStartSpeedMS: Double? = nil
    /// Debounce delay before rebuilding course & 3D terrain after slider/text edits to FTP or rider weight.
    public var courseRebuildDebounceSeconds: TimeInterval = 0.35
    private var courseRebuildWorkItem: DispatchWorkItem?
    private var lastBuiltCourseProfile: CoursePhysicsProfile = CoursePhysicsProfile(
        ftp: 260.0,
        riderWeightKg: RideEngine.defaultRiderWeightKg,
        drivetrain: .road
    )
    /// Auto-geared, cadence-calibrated Soft-ERG controller (zero shifting required on Zwift Cog!).
    public private(set) var softErgController = AutoGearSoftErgController()
    private var lastPersistedDrivetrainScale: Double = 1.0
    /// Elapsed wall-clock time when the rider physically crossed the Finish line in Soft-ERG mode.
    private var softErgFinishElapsed: TimeInterval? = nil
    public static let autoPauseDelaySeconds: TimeInterval = 2.2
    /// Seconds without a live BLE power/cadence packet before zeroing power and engaging auto-pause.
    public static let bluetoothTelemetryStaleSeconds: TimeInterval = 4.5
    private var lastBluetoothPowerDate: Date? = nil
    private var checkpointAccumulatedSeconds: TimeInterval = 0
    private let userDefaults: UserDefaults
    private let customAppSupportDirectory: URL?
    private let persistTrainerMode: Bool
    internal let audioCuePlayer = IntervalAudioCuePlayer()
    private let audioCueHandler: ((IntervalAudioCue) -> Void)?
    private var lastAudioIntervalIndex: Int = 0
    private var lastAudioCountdownSecond: Int? = nil
    private var didPlayWorkoutCompleteCue: Bool = false
    private var deletedSampleWorkoutIDs: Set<UUID> = []

    public init(
        workout: Workout = .arcadeShowcase,
        loadPersistedCustomJersey: Bool = true,
        activityRecorder: ActivityRecorder? = nil,
        bluetoothTrainer: BluetoothFTMSTrainer? = nil,
        startPlaying: Bool = true,
        persistTrainerMode: Bool = false,
        userDefaults: UserDefaults = .standard,
        appSupportDirectory: URL? = nil,
        audioCueHandler: ((IntervalAudioCue) -> Void)? = nil
    ) {
        self.userDefaults = userDefaults
        self.customAppSupportDirectory = appSupportDirectory
        self.persistTrainerMode = persistTrainerMode
        self.audioCueHandler = audioCueHandler
        self.activityRecorder = activityRecorder ?? ActivityRecorder()
        let resolvedBluetoothTrainer = bluetoothTrainer ?? BluetoothFTMSTrainer(userDefaults: userDefaults)
        self.bluetoothTrainer = resolvedBluetoothTrainer
        let savedFTP = userDefaults.double(forKey: Self.ftpDefaultsKey)
        let resolvedFTP = (savedFTP >= 50 && savedFTP <= 600) ? savedFTP.rounded() : 260.0
        self._ftp = Published(initialValue: resolvedFTP)
        self.simulatedTrainer.ftp = resolvedFTP

        let savedWeight = userDefaults.double(forKey: Self.riderWeightKgDefaultsKey)
        let resolvedWeight = (savedWeight >= Self.minRiderWeightKg && savedWeight <= Self.maxRiderWeightKg)
            ? (savedWeight * 10.0).rounded() / 10.0
            : Self.defaultRiderWeightKg
        self._riderWeightKg = Published(initialValue: resolvedWeight)

        let resolvedDrivetrain: DrivetrainPreset
        if let rawDrivetrain = userDefaults.string(forKey: Self.drivetrainPresetDefaultsKey),
           let savedDrivetrain = DrivetrainPreset(rawValue: rawDrivetrain) {
            resolvedDrivetrain = savedDrivetrain
        } else {
            resolvedDrivetrain = .road
        }
        self._drivetrainPreset = Published(initialValue: resolvedDrivetrain)
        self.simulatedTrainer.drivetrainPreset = resolvedDrivetrain

        self.currentWorkout = workout
        self.lastBuiltCourseProfile = CoursePhysicsProfile(
            ftp: resolvedFTP,
            riderWeightKg: resolvedWeight,
            drivetrain: resolvedDrivetrain
        )
        self.course = CourseGenerator.generate(
            from: workout,
            ftp: resolvedFTP,
            riderWeightKg: resolvedWeight,
            drivetrain: resolvedDrivetrain
        )
        if let rawUnits = userDefaults.string(forKey: Self.unitSystemDefaultsKey),
           let savedUnits = MeasurementUnitSystem(rawValue: rawUnits) {
            self._unitSystem = Published(initialValue: savedUnits)
        }
        if userDefaults.object(forKey: Self.intervalAudioCuesDefaultsKey) != nil {
            self._intervalAudioCuesEnabled = Published(initialValue: userDefaults.bool(forKey: Self.intervalAudioCuesDefaultsKey))
        }
        if let savedVolume = userDefaults.object(forKey: Self.intervalAudioVolumeDefaultsKey) as? NSNumber,
           CFGetTypeID(savedVolume) != CFBooleanGetTypeID() {
            self._intervalAudioVolume = Published(
                initialValue: IntervalAudioCuePlayer.clampedVolume(savedVolume.doubleValue)
            )
        }
        if let savedProminence = userDefaults.object(forKey: Self.skyCurrentsProminenceDefaultsKey) as? NSNumber,
           CFGetTypeID(savedProminence) != CFBooleanGetTypeID() {
            self._skyCurrentsProminence = Published(
                initialValue: Self.clampedSkyCurrentsProminence(savedProminence.doubleValue)
            )
        }
        if persistTrainerMode {
            if let savedModeRaw = userDefaults.string(forKey: Self.trainerModeDefaultsKey),
               let savedMode = TrainerMode(storageKey: savedModeRaw) {
                self._trainerMode = Published(initialValue: savedMode)
                if savedModeRaw != savedMode.storageKey {
                    userDefaults.set(savedMode.storageKey, forKey: Self.trainerModeDefaultsKey)
                }
            } else if resolvedBluetoothTrainer.rememberedTrainerID != nil {
                self._trainerMode = Published(initialValue: .bluetooth)
            }
        }
        if let data = userDefaults.data(forKey: Self.wildlifeDensitiesDefaultsKey),
           let decoded = try? JSONDecoder().decode(WildlifeDensitySettings.self, from: data) {
            self.wildlifeDensities = decoded
        } else if userDefaults.object(forKey: Self.legacyWildlifeDensityKey) != nil {
            let legacyDensity = userDefaults.double(forKey: Self.legacyWildlifeDensityKey)
            let legacyPre = userDefaults.object(forKey: Self.legacyIncludePrehistoricKey) != nil
                ? userDefaults.bool(forKey: Self.legacyIncludePrehistoricKey)
                : true
            self.wildlifeDensities = .uniform(legacyDensity, includePrehistoric: legacyPre)
        }
        if let data = userDefaults.data(forKey: Self.kelpFaunaDensitiesDefaultsKey),
           let decoded = try? JSONDecoder().decode(KelpFaunaDensitySettings.self, from: data) {
            self.kelpFaunaDensities = decoded
        }
        if userDefaults.object(forKey: Self.sectionMarkerStyleDefaultsKey) != nil,
           let savedMarker = SectionMarkerStyle(rawValue: userDefaults.integer(forKey: Self.sectionMarkerStyleDefaultsKey)) {
            self.sectionMarkerStyle = savedMarker
        }
        if userDefaults.object(forKey: Self.continueAfterWorkoutDefaultsKey) != nil {
            self.continueAfterWorkout = userDefaults.bool(forKey: Self.continueAfterWorkoutDefaultsKey)
        }
        if userDefaults.object(forKey: Self.ergControlModeDefaultsKey) != nil,
           let savedErgMode = ErgControlMode(rawValue: userDefaults.integer(forKey: Self.ergControlModeDefaultsKey)) {
            self.ergControlMode = savedErgMode
            self.simulatedTrainer.isSoftERGMode = (savedErgMode == .softERG)
        }
        if let savedCad = userDefaults.object(forKey: Self.softErgPreferredCadenceDefaultsKey) as? NSNumber,
           CFGetTypeID(savedCad) != CFBooleanGetTypeID() {
            let val = savedCad.doubleValue
            if val.isFinite && val >= Self.minPreferredCadenceRPM && val <= Self.maxPreferredCadenceRPM {
                self._softErgPreferredCadence = Published(initialValue: val)
            }
        }
        if let savedStanding = userDefaults.object(forKey: Self.standingCadenceThresholdDefaultsKey) as? NSNumber,
           CFGetTypeID(savedStanding) != CFBooleanGetTypeID() {
            self._standingCadenceThresholdRPM = Published(
                initialValue: Self.clampedStandingCadenceThreshold(
                    savedStanding.doubleValue,
                    preferredCadenceRPM: self.softErgPreferredCadence
                )
            )
        } else {
            self._standingCadenceThresholdRPM = Published(
                initialValue: Self.clampedStandingCadenceThreshold(
                    Self.defaultStandingCadenceThresholdRPM,
                    preferredCadenceRPM: self.softErgPreferredCadence
                )
            )
        }
        let savedScale = userDefaults.double(forKey: Self.softErgDrivetrainScaleDefaultsKey)
        if savedScale >= 0.45 && savedScale <= 2.20 {
            self.softErgController.drivetrainScale = savedScale
            self.softErgDrivetrainScale = savedScale
            self.lastPersistedDrivetrainScale = savedScale
        }
        self.softErgController.preferredCadenceRPM = self.softErgPreferredCadence
        if let data = userDefaults.data(forKey: Self.renderPerformanceDefaultsKey),
           let decoded = try? JSONDecoder().decode(RenderPerformanceSettings.self, from: data) {
            self.renderPerformance = decoded.clamped()
        }
        if let data = userDefaults.data(forKey: Self.riderAppearanceDefaultsKey),
           let decoded = try? JSONDecoder().decode(RiderAppearanceSettings.self, from: data) {
            self.riderAppearance = decoded.clamped()
        }
        if let data = userDefaults.data(forKey: Self.clickButtonMappingDefaultsKey),
           let decoded = ClickButtonMapping.decodeFromJSON(data) {
            self._clickButtonMapping = Published(initialValue: decoded)
        }
        if loadPersistedCustomJersey {
            loadSavedCustomJersey()
        }
        loadSavedWorkouts()
        setupTrainers()
        let effectiveStartPlaying = (trainerMode == .bluetooth) ? false : startPlaying
        let initialWorkout: Workout
        if deletedSampleWorkoutIDs.contains(workout.id), let fallback = workouts.first {
            initialWorkout = fallback
        } else {
            initialWorkout = workouts.first(where: { $0.id == workout.id }) ?? workout
        }
        selectWorkout(initialWorkout, startPlaying: effectiveStartPlaying)
        startClock()
        willTerminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.clickActivation.shutdown()
                self?.autoSaveActiveRealRideIfNeeded()
            }
        }
    }

    deinit {
        clickFeedbackClearWorkItem?.cancel()
        courseRebuildWorkItem?.cancel()
        if let obs = willTerminateObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let token = displaySleepActivityToken {
            ProcessInfo.processInfo.endActivity(token)
        }
    }

    private func syncDisplaySleepPrevention() {
        let shouldKeepAwake = !isFrozen && !isEffectivelyPaused
        if shouldKeepAwake {
            if displaySleepActivityToken == nil {
                displaySleepActivityToken = ProcessInfo.processInfo.beginActivity(
                    options: [.idleDisplaySleepDisabled, .userInitiated],
                    reason: "Active Ride indoor cycling workout"
                )
            }
        } else if let token = displaySleepActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            displaySleepActivityToken = nil
        }
    }

    private var appSupportDirectoryURL: URL? {
        let dir: URL
        if let customAppSupportDirectory {
            dir = customAppSupportDirectory
        } else {
            guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                return nil
            }
            dir = appSupport.appendingPathComponent("Ride", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var savedWorkoutsURL: URL? {
        appSupportDirectoryURL?.appendingPathComponent("saved_workouts.json")
    }

    private var savedCustomJerseyImageURL: URL? {
        appSupportDirectoryURL?.appendingPathComponent("custom_jersey_source.png")
    }

    private var legacyCustomJerseyJPEGURL: URL? {
        appSupportDirectoryURL?.appendingPathComponent("custom_jersey_source.jpg")
    }

    private func loadSavedCustomJersey() {
        var loadedSettings: CustomJerseySettings = .default
        if let data = userDefaults.data(forKey: Self.customJerseyDefaultsKey),
           let decoded = try? JSONDecoder().decode(CustomJerseySettings.self, from: data) {
            loadedSettings = decoded.clamped()
        }
        let candidateURLs = [savedCustomJerseyImageURL, legacyCustomJerseyJPEGURL].compactMap { $0 }
        if let imgURL = candidateURLs.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
           let cgImg = try? CustomJerseyTextureBuilder.loadOrientedImage(from: imgURL, maxDimension: 1536) {
            customJerseySourceCGImage = cgImg
            customJerseySourceImage = NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
            customJerseyPhotoID = UUID()
        } else if loadedSettings.isEnabled {
            loadedSettings.isEnabled = false
        }
        customJersey = loadedSettings
    }

    /// Imports a user cycling jersey photo (JPEG/PNG/HEIC/etc.), persists a lossless PNG copy (preserving transparency),
    /// and enables custom jersey rendering.
    @discardableResult
    public func importCustomJerseyPhoto(from url: URL, persist: Bool = true) -> Bool {
        customJerseyError = nil
        do {
            let cgImg = try CustomJerseyTextureBuilder.loadOrientedImage(from: url, maxDimension: 1536)
            if persist, let destURL = savedCustomJerseyImageURL {
                try CustomJerseyTextureBuilder.savePNG(cgImg, to: destURL)
                if let legacy = legacyCustomJerseyJPEGURL {
                    try? FileManager.default.removeItem(at: legacy)
                }
            }
            let sampleCol = CustomJerseyTextureBuilder.sampleRepresentativeColor(from: cgImg)
            customJerseySourceCGImage = cgImg
            customJerseySourceImage = NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
            customJerseyPhotoID = UUID()
            customJersey = CustomJerseySettings(
                isEnabled: true,
                zoom: 1.0,
                offsetX: 0.0,
                offsetY: 0.0,
                rotationDegrees: 0.0,
                flipHorizontal: false,
                sleeveMode: .fromShoulders,
                sleeveRed: sampleCol.r,
                sleeveGreen: sampleCol.g,
                sleeveBlue: sampleCol.b,
                brightness: 0.0,
                saturation: 1.0
            )
            return true
        } catch {
            customJerseyError = error.localizedDescription
            return false
        }
    }

    /// Resets framing and lighting adjustments while keeping the loaded photo and sleeve mode.
    public func resetCustomJerseyFit() {
        var next = customJersey
        next.zoom = 1.0
        next.offsetX = 0.0
        next.offsetY = 0.0
        next.rotationDegrees = 0.0
        next.flipHorizontal = false
        next.brightness = 0.0
        next.saturation = 1.0
        customJersey = next
    }

    /// Removes the imported jersey photo and returns to the active solid jersey color or dynamic zone-colored kit.
    public func clearCustomJerseyPhoto(removePersistedFile: Bool = true) {
        customJerseyError = nil
        customJerseySourceCGImage = nil
        customJerseySourceImage = nil
        customJerseyPhotoID = nil
        if removePersistedFile {
            if let imgURL = savedCustomJerseyImageURL {
                try? FileManager.default.removeItem(at: imgURL)
            }
            if let legacy = legacyCustomJerseyJPEGURL {
                try? FileManager.default.removeItem(at: legacy)
            }
        }
        customJersey = .default
    }

    private func loadSavedWorkouts() {
        if let savedDeleted = userDefaults.stringArray(forKey: Self.deletedSampleWorkoutIDsDefaultsKey) {
            deletedSampleWorkoutIDs = Set(savedDeleted.compactMap(UUID.init(uuidString:)))
        } else {
            deletedSampleWorkoutIDs = []
        }

        var loadedCustom: [Workout] = []
        if let url = savedWorkoutsURL,
           let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([Workout].self, from: data) {
            var seenIDs = Set<UUID>()
            for workout in saved where !workout.isBuiltInSample && seenIDs.insert(workout.id).inserted {
                loadedCustom.append(workout)
            }
        }

        let remainingSamples = Workout.sampleLibrary.filter { !deletedSampleWorkoutIDs.contains($0.id) }
        let combined = loadedCustom + remainingSamples
        if combined.isEmpty {
            // Never allow an empty library (e.g., if saved_workouts.json was deleted externally while all samples were hidden).
            deletedSampleWorkoutIDs.removeAll()
            persistDeletedSampleWorkoutIDs()
            workouts = Workout.sampleLibrary
        } else {
            workouts = combined
        }
    }

    private func writeCustomWorkouts(_ custom: [Workout]) throws {
        guard let url = savedWorkoutsURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        let data = try JSONEncoder().encode(custom)
        try data.write(to: url, options: .atomic)
    }

    private func persistCustomWorkouts() {
        let custom = workouts.filter { !$0.isBuiltInSample }
        try? writeCustomWorkouts(custom)
    }

    private func persistDeletedSampleWorkoutIDs() {
        if deletedSampleWorkoutIDs.isEmpty {
            userDefaults.removeObject(forKey: Self.deletedSampleWorkoutIDsDefaultsKey)
        } else {
            let encoded = deletedSampleWorkoutIDs.map(\.uuidString).sorted()
            userDefaults.set(encoded, forKey: Self.deletedSampleWorkoutIDsDefaultsKey)
        }
    }

    private func setupTrainers() {
        simulatedTrainer.ftp = ftp
        simulatedTrainer.onTelemetry = { [weak self] t in
            guard let self, self.trainerMode == .simulator else { return }
            self.applyTelemetry(t)
        }
        simulatedTrainer.onConnectionStateChange = { [weak self] state in
            guard let self, self.trainerMode == .simulator else { return }
            self.trainerState = state
        }

        bluetoothTrainer.onTelemetry = { [weak self] t in
            guard let self, self.trainerMode == .bluetooth else { return }
            self.applyTelemetry(t)
        }
        bluetoothTrainer.onConnectionStateChange = { [weak self] state in
            guard let self, self.trainerMode == .bluetooth else { return }
            self.trainerControlMonitor = TrainerControlMonitor()
            self.trainerState = state
            if state.isReady {
                self.pushTrainerControl()
            } else if state.isReconnecting {
                self.isBluetoothTelemetryStale = true
            } else if state == .disconnected {
                self.lastBluetoothPowerDate = nil
                self.isBluetoothTelemetryStale = false
            }
        }
        bluetoothTrainer.onDiscoveredDevicesChange = { [weak self] devices in
            self?.discoveredDevices = devices
        }
        bluetoothTrainer.onSensorStatusChange = { [weak self] status in
            self?.trainerControlMonitor.observeStatus(status)
            self?.bluetoothSensorStatus = status
        }
        bluetoothSensorStatus = bluetoothTrainer.sensorStatus

        if trainerMode == .bluetooth {
            playbackSpeed = 1.0
            currentWatts = 0
            cadenceRPM = 0
            heartRateBPM = nil
            trainerState = bluetoothTrainer.connectionState
            bluetoothTrainer.startScanning(autoReconnectRemembered: true)
        } else {
            simulatedTrainer.start()
        }
    }

    private func autoSaveActiveRealRideIfNeededThrowing() throws {
        guard activityRecorder.canFinishRide, !activityRecorder.isCurrentSessionSimulated else { return }
        if let snapshot = activityRecorder.makeSnapshot(workoutName: currentWorkout.name, ftp: ftp) {
            _ = try activityRecorder.saveActivity(snapshot, title: currentWorkout.name)
        }
    }

    private func autoSaveActiveRealRideIfNeeded() {
        try? autoSaveActiveRealRideIfNeededThrowing()
    }

    private func switchTrainerMode() {
        if persistTrainerMode {
            userDefaults.set(trainerMode.storageKey, forKey: Self.trainerModeDefaultsKey)
        }
        autoSaveActiveRealRideIfNeeded()
        activityRecorder.discardCurrentRecording()
        checkpointAccumulatedSeconds = 0
        trainerControlMonitor = TrainerControlMonitor()
        lastBluetoothPowerDate = nil
        isBluetoothTelemetryStale = false
        if isFrozen && trainerMode != .simulator {
            isFrozen = false
            lastTickDate = Date()
            startClock()
        }
        switch trainerMode {
        case .simulator:
            bluetoothTrainer.stop()
            if !isFrozen {
                simulatedTrainer.start()
            }
            trainerState = .simulated
            pushERGTarget()
        case .bluetooth:
            simulatedTrainer.stop()
            simulatedTrainer.manualCadenceOverrideRPM = nil
            simulatedCadenceOverrideRPM = nil
            playbackSpeed = 1.0
            // Clear simulated telemetry so rides without live sensors never carry fake watts/cadence/HR.
            currentWatts = 0
            cadenceRPM = 0
            heartRateBPM = nil
            trainerState = bluetoothTrainer.connectionState
            if ergControlMode == .softERG {
                // Reset transient guardrail/rolling-power state from simulated riding (e.g. Desk Simulator Coast)
                // while preserving learned drivetrainScale so Bluetooth trainers never inherit inflated grade.
                softErgController.resetForSegment(targetWatts: targetWatts)
                syncSoftErgPublishedState()
            }
            bluetoothTrainer.startScanning(autoReconnectRemembered: true)
            pushTrainerControl()
        }
    }

    public func scanBluetoothDevices() {
        if trainerMode != .bluetooth {
            trainerMode = .bluetooth
        } else {
            bluetoothTrainer.startScanning(autoReconnectRemembered: true)
        }
    }

    public func forgetRememberedBluetoothDevices() {
        bluetoothTrainer.forgetRememberedDevices()
    }

    public func connectBluetoothDevice(_ device: DiscoveredDevice) {
        bluetoothTrainer.connect(deviceID: device.id)
    }

    public func disconnectBluetoothTrainer() {
        bluetoothTrainer.disconnectTrainer()
    }

    public func disconnectBluetoothHeartRate() {
        bluetoothTrainer.disconnectHeartRate()
    }

    public func addAndSelectWorkout(_ workout: Workout, persist: Bool = true) {
        importError = nil
        workouts.removeAll {
            $0.id == workout.id || (!$0.isBuiltInSample && !workout.isBuiltInSample && $0.name == workout.name && $0.category == workout.category)
        }
        workouts.insert(workout, at: 0)
        if workout.isBuiltInSample {
            deletedSampleWorkoutIDs.remove(workout.id)
            if persist {
                persistDeletedSampleWorkoutIDs()
            }
        } else if persist {
            persistCustomWorkouts()
        }
        selectWorkout(workout, startPlaying: false)
    }

    /// True if one or more built-in sample workouts have been deleted from the Library.
    public var hasDeletedSampleWorkouts: Bool {
        Workout.sampleLibrary.contains { sample in
            !workouts.contains(where: { $0.id == sample.id })
        }
    }

    /// Returns whether the given workout can be deleted from the Library.
    /// At least one workout must always remain in the Library.
    public func canDeleteWorkout(_ workout: Workout) -> Bool {
        canDeleteWorkout(id: workout.id)
    }

    /// Returns whether the workout with the given ID can be deleted from the Library.
    public func canDeleteWorkout(id: UUID) -> Bool {
        workouts.count > 1 && workouts.contains(where: { $0.id == id })
    }

    /// Returns the adjacent workout that will become active if `workout` is deleted while currently loaded.
    public func fallbackWorkoutIfDeleted(_ workout: Workout) -> Workout? {
        guard workouts.count > 1,
              let index = workouts.firstIndex(where: { $0.id == workout.id }) else {
            return nil
        }
        let nextIndex = (index + 1 < workouts.count) ? (index + 1) : (index - 1)
        return workouts[nextIndex]
    }

    /// Deletes a workout from the Library and persists the change.
    /// If the deleted workout is currently loaded, switches to an adjacent workout in the Library.
    @discardableResult
    public func deleteWorkout(_ workout: Workout, persist: Bool = true) -> Bool {
        deleteWorkout(id: workout.id, persist: persist)
    }

    /// Deletes the workout with the given ID from the Library and persists the change.
    @discardableResult
    public func deleteWorkout(id: UUID, persist: Bool = true) -> Bool {
        guard workouts.count > 1,
              let index = workouts.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let candidate = workouts[index]
        let isDeletingActive = (currentWorkout.id == candidate.id)
        let previousCustom = (!candidate.isBuiltInSample && persist)
            ? workouts.filter { !$0.isBuiltInSample }
            : nil

        if let previousCustom {
            let proposedCustom = previousCustom.filter { $0.id != candidate.id }
            do {
                try writeCustomWorkouts(proposedCustom)
            } catch {
                importError = "Could not delete “\(candidate.name)”: \(error.localizedDescription)"
                return false
            }
        }

        if isDeletingActive && activityRecorder.canFinishRide && !activityRecorder.isCurrentSessionSimulated {
            do {
                try autoSaveActiveRealRideIfNeededThrowing()
            } catch {
                if let previousCustom {
                    try? writeCustomWorkouts(previousCustom)
                }
                importError = "Could not save your active ride before deleting “\(candidate.name)”: \(error.localizedDescription)"
                return false
            }
            activityRecorder.discardCurrentRecording()
        }

        importError = nil
        let removed = workouts.remove(at: index)
        if removed.isBuiltInSample {
            deletedSampleWorkoutIDs.insert(removed.id)
            if persist {
                persistDeletedSampleWorkoutIDs()
            }
        }
        if isDeletingActive {
            let fallback = workouts[min(index, workouts.count - 1)]
            selectWorkout(fallback, startPlaying: false)
        }
        return true
    }

    /// Restores any deleted built-in sample workouts to the Library while keeping custom workouts at the top.
    public func restoreBuiltInWorkouts(persist: Bool = true) {
        deletedSampleWorkoutIDs.removeAll()
        if persist {
            persistDeletedSampleWorkoutIDs()
        }
        let customWorkouts = workouts.filter { !$0.isBuiltInSample }
        let existingBuiltInsByID = Dictionary(
            workouts.filter(\.isBuiltInSample).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let restoredBuiltIns = Workout.sampleLibrary.map { existingBuiltInsByID[$0.id] ?? $0 }
        workouts = customWorkouts + restoredBuiltIns
    }

    public func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "ride" else { return }
        if url.host?.lowercased() == "strava-callback" { return }
        do {
            let result = try WorkoutShorthandParser.parseRideImportCapture(url)
            if let memberFTP = result.memberFTP {
                ftp = memberFTP
            }
            addAndSelectWorkout(result.workout, persist: true)
        } catch {
            importError = error.localizedDescription
        }
    }

    public func selectWorkout(_ workout: Workout, startPlaying: Bool = false) {
        autoSaveActiveRealRideIfNeeded()
        activityRecorder.discardCurrentRecording()
        checkpointAccumulatedSeconds = 0
        if isFrozen {
            unfreeze()
        }
        courseRebuildWorkItem?.cancel()
        courseRebuildWorkItem = nil
        currentWorkout = workout
        lastBuiltCourseProfile = CoursePhysicsProfile(ftp: ftp, riderWeightKg: riderWeightKg, drivetrain: drivetrainPreset)
        course = CourseGenerator.generate(
            from: workout,
            ftp: ftp,
            riderWeightKg: riderWeightKg,
            drivetrain: drivetrainPreset
        )
        courseVersion += 1
        elapsed = 0
        rideDistanceMeters = 0
        liveRoadSpeedMS = startPlaying ? (course.samples.first?.speed ?? 10.0) : 0.0
        softErgCoastStartSpeedMS = nil
        softErgFinishElapsed = nil
        elevationGainedMeters = 0
        isPlaying = startPlaying
        isWaitingToStart = !startPlaying
        isAutoPaused = false
        zeroPedalDuration = 0
        coastFactor = startPlaying ? 1.0 : 0.0
        if !startPlaying {
            currentWatts = 0
            cadenceRPM = 0
        }
        suppressTrainerControlPush = true
        if intensityBias != 1.0 {
            intensityBias = 1.0
        }
        lastTickDate = Date()
        updateDerivedState()
        resetSkyFlightIfActive()
        resetKelpSwimIfActive()
        syncAudioCueBaseline()
        softErgController.resetForSegment(targetWatts: targetWatts)
        syncSoftErgPublishedState()
        suppressTrainerControlPush = false
        pushTrainerControl()
    }

    public func importWorkout(from url: URL) {
        do {
            let workout = try WorkoutParser.parse(url: url, fallbackFTP: ftp)
            addAndSelectWorkout(workout, persist: true)
        } catch {
            importError = error.localizedDescription
        }
    }

    /// Completely suspends Metal rendering and simulation timers in Desk Simulator mode to minimize power draw.
    public func freeze() {
        guard trainerMode == .simulator, !isFrozen else { return }
        recordActivityTick(dt: 0.001, isActive: false)
        isFrozen = true
        syncDisplaySleepPrevention()
        stopClock()
        simulatedTrainer.stop()
        clickFeedbackClearWorkItem?.cancel()
        clickFeedbackClearWorkItem = nil
        clickActionFeedback = nil
        resetLook()
    }

    /// Resumes Metal rendering and simulation timers from a frozen state without a time-delta jump.
    public func unfreeze() {
        guard isFrozen else { return }
        isFrozen = false
        syncDisplaySleepPrevention()
        lastTickDate = Date()
        if trainerMode == .simulator {
            simulatedTrainer.start()
        }
        startClock()
    }

    public func toggleFreeze() {
        if isFrozen {
            unfreeze()
        } else {
            freeze()
        }
    }

    /// Toggles HUD-only 2D Safe Mode (pauses 3D Metal rendering while keeping BLE trainer ERG control and FIT recording live).
    public func toggleSafeMode2D() {
        isSafeMode2D.toggle()
    }

    /// Writes a crash-recovery checkpoint of the current in-progress ride to disk (async by default).
    public func flushRecoveryCheckpoint(now: Date = Date(), sync: Bool = false, allowSimulated: Bool = false) {
        if courseRebuildWorkItem != nil {
            flushPendingCourseRebuildIfNeeded()
        }
        guard let checkpoint = activityRecorder.makeRecoveryCheckpoint(
            workout: currentWorkout,
            ftp: ftp,
            intensityBias: intensityBias,
            ergControlModeRaw: ergControlMode.rawValue,
            workoutElapsedSeconds: elapsed,
            rideDistanceMeters: rideDistanceMeters,
            elevationGainedMeters: elevationGainedMeters,
            riderWeightKg: riderWeightKg,
            drivetrainPresetRaw: drivetrainPreset.rawValue,
            now: now,
            allowSimulated: allowSimulated
        ) else {
            return
        }
        checkpointAccumulatedSeconds = 0
        activityRecorder.writeRecoveryCheckpoint(checkpoint, sync: sync)
    }

    /// Restores an interrupted ride from the pending on-disk recovery checkpoint so the rider can pedal to resume
    /// into one continuous `.fit` activity (and automatically reconnects remembered BLE devices for real rides).
    @discardableResult
    public func resumeRecoveredRide() -> Bool {
        guard let cp = activityRecorder.pendingRecoveryCheckpoint else { return false }
        // Preserve any newly-started live real ride before replacing recording buffers with the checkpoint.
        autoSaveActiveRealRideIfNeeded()
        if isFrozen {
            unfreeze()
        }

        suppressTrainerControlPush = true
        suppressCourseRebuild = true
        defer {
            suppressTrainerControlPush = false
            suppressCourseRebuild = false
        }

        let targetMode: TrainerMode = cp.isSimulated ? .simulator : .bluetooth
        if trainerMode != targetMode {
            trainerMode = targetMode
        }

        ftp = cp.ftp
        if let savedWeight = cp.riderWeightKg {
            riderWeightKg = savedWeight
        }
        if let rawDrivetrain = cp.drivetrainPresetRaw,
           let savedDrivetrain = DrivetrainPreset(rawValue: rawDrivetrain) {
            drivetrainPreset = savedDrivetrain
        }
        intensityBias = cp.intensityBias
        if let savedErg = ErgControlMode(rawValue: cp.ergControlModeRaw), ergControlMode != savedErg {
            ergControlMode = savedErg
        }

        courseRebuildWorkItem?.cancel()
        courseRebuildWorkItem = nil
        currentWorkout = cp.workout
        lastBuiltCourseProfile = CoursePhysicsProfile(ftp: ftp, riderWeightKg: riderWeightKg, drivetrain: drivetrainPreset)
        course = CourseGenerator.generate(
            from: cp.workout,
            ftp: ftp,
            riderWeightKg: riderWeightKg,
            drivetrain: drivetrainPreset
        )
        courseVersion += 1

        let isLegacyPrePhysicsCheckpoint = (cp.riderWeightKg == nil && cp.drivetrainPresetRaw == nil)
        elapsed = cp.workoutElapsedSeconds
        if ergControlMode == .softERG && isLegacyPrePhysicsCheckpoint {
            // Legacy pre-physics checkpoints stored arcade-speed meters. Prefer the recorded structured
            // workout timeline (`powerTrace.last?.workoutTime`) when available so slower Soft-ERG rides
            // whose wall-clock elapsed exceeds workout duration still resume at their unfinished segment.
            let legacyTimeline = cp.powerTrace?.last?.workoutTime ?? cp.workoutElapsedSeconds
            if legacyTimeline < cp.workout.totalDuration,
               let info = cp.workout.interval(at: legacyTimeline),
               info.index < course.segments.count {
                let seg = course.segments[info.index]
                let frac = max(0.0, min(1.0, info.offset / max(1.0, info.interval.duration)))
                rideDistanceMeters = seg.startDistance + frac * seg.length
            } else {
                rideDistanceMeters = course.sampleForRide(atElapsed: legacyTimeline).distance
            }
        } else {
            rideDistanceMeters = cp.rideDistanceMeters
        }
        elevationGainedMeters = cp.elevationGainedMeters
        softErgFinishElapsed = (rideDistanceMeters >= course.workoutEndDistance)
            ? min(cp.workoutElapsedSeconds, cp.workout.totalDuration)
            : nil
        liveRoadSpeedMS = 0.0
        softErgCoastStartSpeedMS = nil
        isPlaying = false
        isWaitingToStart = true
        isAutoPaused = false
        zeroPedalDuration = 0
        coastFactor = 0.0
        currentWatts = 0
        cadenceRPM = 0
        checkpointAccumulatedSeconds = 0
        lastTickDate = Date()

        activityRecorder.restoreFromCheckpoint(cp)
        // Re-persist immediately in case auto-saving a live ride above cleared the checkpoint file on disk.
        activityRecorder.writeRecoveryCheckpoint(cp, sync: true)
        updateDerivedState()
        resetSkyFlightIfActive()
        resetKelpSwimIfActive()
        if isLegacyPrePhysicsCheckpoint {
            activityRecorder.rebaseAltitude(to: currentElevationMeters)
        }
        syncAudioCueBaseline()
        softErgController.resetForSegment(targetWatts: targetWatts)
        syncSoftErgPublishedState()
        suppressTrainerControlPush = false
        pushTrainerControl()
        return true
    }

    /// Saves the pending crash-recovery checkpoint directly to a `.fit` file and dismisses the recovery banner.
    @discardableResult
    public func saveRecoveredRide() -> SavedActivityRecord? {
        guard let cp = activityRecorder.pendingRecoveryCheckpoint,
              let activity = cp.asRecordedActivity() else { return nil }
        return try? activityRecorder.saveActivity(activity, title: cp.workout.name)
    }

    /// Discards the pending crash-recovery checkpoint from disk.
    public func discardRecoveredRide() {
        activityRecorder.discardPendingRecoveryCheckpoint()
    }

    /// Explicitly pauses playback regardless of whether the engine is currently playing, waiting to start, or auto-paused.
    public func pause() {
        guard !isFrozen else { return }
        let wasActive = isPlaying || isAutoPaused
        isPlaying = false
        isWaitingToStart = false
        isAutoPaused = false
        zeroPedalDuration = 0
        coastFactor = 0.0
        liveRoadSpeedMS = 0.0
        softErgCoastStartSpeedMS = nil
        if trainerMode == .simulator {
            currentWatts = 0
            cadenceRPM = 0
        }
        if wasActive {
            let now = Date()
            recordActivityTick(now: now, dt: 0.001, isActive: false)
            flushRecoveryCheckpoint(now: now, sync: false)
        }
        lastTickDate = Date()
        resetSkyBankTimeline()
        resetKelpBankTimeline()
        skyFlightController.resetCadenceSmoothing()
        kelpSwimController.resetCadenceSmoothing()
        updateDerivedState()
    }

    public func togglePlayPause() {
        guard !isFrozen, !clickActivation.running else { return }
        if isWaitingToStart || isAutoPaused {
            // Clicking Play / pressing Space while waiting to start or auto-paused starts cleanly
            isWaitingToStart = false
            isAutoPaused = false
            isPlaying = true
            zeroPedalDuration = 0
            coastFactor = trainerMode == .simulator ? 1.0 : max(coastFactor, 0.25)
            applySimulatedCadenceOverrideOnResumeIfNeeded()
            pushTrainerControl()
        } else {
            isPlaying.toggle()
            isAutoPaused = false
            zeroPedalDuration = 0
            if !isPlaying {
                coastFactor = 0.0
                liveRoadSpeedMS = 0.0
                softErgCoastStartSpeedMS = nil
                if trainerMode == .simulator {
                    currentWatts = 0
                    cadenceRPM = 0
                }
                skyFlightController.resetCadenceSmoothing()
                kelpSwimController.resetCadenceSmoothing()
                let now = Date()
                recordActivityTick(now: now, dt: 0.001, isActive: false)
                flushRecoveryCheckpoint(now: now, sync: false)
            } else {
                coastFactor = trainerMode == .simulator ? 1.0 : max(coastFactor, 0.25)
                applySimulatedCadenceOverrideOnResumeIfNeeded()
            }
        }
        lastTickDate = Date()
        resetSkyBankTimeline()
        resetKelpBankTimeline()
        updateDerivedState()
    }

    private func applySimulatedCadenceOverrideOnResumeIfNeeded() {
        guard trainerMode == .simulator else { return }
        if let overrideRPM = simulatedCadenceOverrideRPM {
            needsAutoCadenceSnapOnResume = false
            cadenceRPM = overrideRPM
            if overrideRPM <= 0.5 {
                currentWatts = 0.0
            } else if currentWatts < 1.0 {
                let mult = ergControlMode == .softERG ? simulatedEffortMultiplier : 1.0
                currentWatts = max(30.0, (targetWatts * mult).rounded())
            }
        } else if needsAutoCadenceSnapOnResume {
            needsAutoCadenceSnapOnResume = false
            snapSimulatedCadenceToAutoNow()
        }
    }

    public func seek(to time: TimeInterval) {
        guard !isFrozen else { return }
        let maxSeek = continueAfterWorkout ? max(currentWorkout.totalDuration, time) : currentWorkout.totalDuration
        elapsed = max(0, min(maxSeek, time))
        let s = course.sampleForRide(atElapsed: elapsed)
        rideDistanceMeters = s.distance
        liveRoadSpeedMS = s.speed * coastFactor
        softErgFinishElapsed = (rideDistanceMeters >= course.workoutEndDistance) ? min(elapsed, currentWorkout.totalDuration) : nil
        lastTickDate = Date()
        recomputeElevationGain(upTo: min(elapsed, currentWorkout.totalDuration))
        updateDerivedState()
        snapSkyWorkoutCueIfActive()
        snapKelpWorkoutCueIfActive()
        syncAudioCueBaseline()
        softErgController.resetForSegment(targetWatts: targetWatts)
        syncSoftErgPublishedState()
        pushTrainerControl()
    }

    /// Resets the auto-learned bike/chainring calibration (useful if swapping bikes or front chainrings).
    public func resetSoftErgCalibration() {
        softErgController.resetDrivetrainCalibration(currentTargetWatts: targetWatts)
        userDefaults.set(1.0, forKey: Self.softErgDrivetrainScaleDefaultsKey)
        lastPersistedDrivetrainScale = 1.0
        syncSoftErgPublishedState()
        pushTrainerControl()
    }

    public func skipInterval(delta: Int) {
        let targetIdx = max(0, min(currentWorkout.intervals.count - 1, currentIntervalIndex + delta))
        var t: TimeInterval = 0
        for i in 0..<targetIdx {
            t += currentWorkout.intervals[i].duration
        }
        seek(to: t)
    }

    public func setIntensityBias(_ value: Double) {
        let clamped = Self.clampedIntensityBias(value)
        guard clamped != intensityBias else { return }
        intensityBias = clamped
    }

    public func adjustIntensity(delta: Double) {
        setIntensityBias(intensityBias + delta)
    }

    public func resetIntensity() {
        setIntensityBias(1.0)
    }

    public func cycleVisualStyle(delta: Int = 1) {
        let styles = VisualStyle.allCases
        guard !styles.isEmpty, let idx = styles.firstIndex(of: visualStyle) else { return }
        let next = ((idx + delta) % styles.count + styles.count) % styles.count
        visualStyle = styles[next]
    }

    public func cycleGraphicsQualityPreset() {
        let presets = GraphicsQualityPreset.allCases
        guard !presets.isEmpty else { return }
        let current = renderPerformance.matchingQuickPreset ?? renderPerformance.quality
        let idx = presets.firstIndex(of: current) ?? 0
        let next = presets[(idx + 1) % presets.count]
        switch next {
        case .high: renderPerformance = .high
        case .balanced: renderPerformance = .balanced
        case .quiet: renderPerformance = .quiet
        }
    }

    public func cyclePlaybackSpeed() {
        guard trainerMode != .bluetooth else {
            playbackSpeed = 1.0
            return
        }
        switch playbackSpeed {
        case ..<2: playbackSpeed = 4.0
        case ..<8: playbackSpeed = 12.0
        default: playbackSpeed = 1.0
        }
    }

    private func scheduleCourseRebuildIfNeeded(immediate: Bool) {
        let targetProfile = CoursePhysicsProfile(ftp: ftp, riderWeightKg: riderWeightKg, drivetrain: drivetrainPreset)
        if targetProfile == lastBuiltCourseProfile {
            courseRebuildWorkItem?.cancel()
            courseRebuildWorkItem = nil
            return
        }
        courseRebuildWorkItem?.cancel()
        courseRebuildWorkItem = nil
        if immediate || courseRebuildDebounceSeconds <= 0 {
            rebuildCoursePreservingProgress()
            return
        }
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.courseRebuildWorkItem = nil
                self.rebuildCoursePreservingProgress()
            }
        }
        courseRebuildWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + courseRebuildDebounceSeconds, execute: workItem)
    }

    /// Immediately executes any pending debounced course rebuild (used by tests or before exporting/switching).
    public func flushPendingCourseRebuildIfNeeded() {
        courseRebuildWorkItem?.cancel()
        courseRebuildWorkItem = nil
        rebuildCoursePreservingProgress()
    }

    private func rebuildCoursePreservingProgress() {
        let targetProfile = CoursePhysicsProfile(ftp: ftp, riderWeightKg: riderWeightKg, drivetrain: drivetrainPreset)
        guard targetProfile != lastBuiltCourseProfile else { return }
        lastBuiltCourseProfile = targetProfile

        let oldCourse = course
        let previousFinishElapsed = softErgFinishElapsed
        let oldSegmentProgress: (id: Int, fraction: Double)? = {
            guard ergControlMode == .softERG,
                  rideDistanceMeters < oldCourse.workoutEndDistance,
                  let seg = oldCourse.segment(atDistance: rideDistanceMeters) else {
                return nil
            }
            let frac = max(0.0, min(1.0, (rideDistanceMeters - seg.startDistance) / seg.length))
            return (seg.id, frac)
        }()
        let oldExtendedOvershoot: Double? = (ergControlMode == .softERG && oldCourse.workoutEndDistance > 1.0 && rideDistanceMeters >= oldCourse.workoutEndDistance)
            ? max(0.0, rideDistanceMeters - oldCourse.workoutEndDistance)
            : nil

        course = CourseGenerator.generate(
            from: currentWorkout,
            ftp: ftp,
            riderWeightKg: riderWeightKg,
            drivetrain: drivetrainPreset
        )
        courseVersion += 1

        if ergControlMode == .softERG {
            if let overshoot = oldExtendedOvershoot {
                rideDistanceMeters = course.workoutEndDistance + overshoot
                softErgFinishElapsed = previousFinishElapsed ?? min(elapsed, currentWorkout.totalDuration)
            } else if let segProgress = oldSegmentProgress, segProgress.id < course.segments.count {
                let newSeg = course.segments[segProgress.id]
                rideDistanceMeters = newSeg.startDistance + segProgress.fraction * newSeg.length
                softErgFinishElapsed = nil
            } else {
                let mapped = course.sampleForRide(atElapsed: timelineProgressTime)
                rideDistanceMeters = mapped.distance
                softErgFinishElapsed = (rideDistanceMeters >= course.workoutEndDistance)
                    ? (previousFinishElapsed ?? min(elapsed, currentWorkout.totalDuration))
                    : nil
            }
            if isEffectivelyPaused {
                liveRoadSpeedMS = 0.0
            }
        } else {
            let mapped = course.sampleForRide(atElapsed: elapsed)
            rideDistanceMeters = mapped.distance
            liveRoadSpeedMS = isEffectivelyPaused ? 0.0 : mapped.speed * coastFactor
        }

        updateDerivedState()
        refreshSkyWorkoutCueLookaheadIfActive()
        refreshKelpWorkoutCueLookaheadIfActive()
        // Rebase recorder altitude baseline so rebuilding geometry mid-ride never logs fictitious FIT ascent.
        // Open-3D Sky Islands is keyed solely by workout ID, so physics-profile edits preserve live flight position & bank.
        activityRecorder.rebaseAltitude(to: currentElevationMeters)
    }

    public func snapSimulatedTelemetryToTarget(cadenceOverride: Double? = nil, wattsOverride: Double? = nil) {
        let resolvedManualCadence: Double? = (cadenceOverride == nil) ? simulatedCadenceOverrideRPM : nil
        let isCoastingManual = resolvedManualCadence.map { $0 <= 0.5 } ?? false
        let watts: Double
        if let wattsOverride {
            watts = wattsOverride
        } else if isCoastingManual {
            watts = 0.0
        } else if ergControlMode == .softERG {
            watts = (targetWatts * simulatedEffortMultiplier).rounded()
        } else {
            watts = (targetWatts + 2).rounded()
        }
        let rel = watts / max(1, ftp)
        currentWatts = watts
        heartRateBPM = Int((102.0 + max(0, min(86, (rel - 0.35) * 86.0))).rounded())

        let sample = ergControlMode == .softERG
            ? course.sampleForRide(atDistance: rideDistanceMeters)
            : course.sampleForRide(atElapsed: elapsed)
        let speedMS: Double
        if ergControlMode == .softERG {
            speedMS = Self.computeSoftErgSpeedMS(
                nominalSpeed: sample.speed,
                grade: sample.grade,
                actualWatts: currentWatts,
                targetWatts: targetWatts,
                riderWeightKg: riderWeightKg
            )
            liveRoadSpeedMS = speedMS
        } else {
            speedMS = sample.speed
        }

        if let cadenceOverride {
            cadenceRPM = cadenceOverride.rounded()
        } else if let manualCadence = resolvedManualCadence {
            cadenceRPM = manualCadence.rounded()
        } else {
            let preferredCadence = Double(currentTargetCadence ?? Int(softErgPreferredCadence.rounded()))
            let gear = drivetrainPreset.selectGear(forSpeedMS: speedMS, preferredCadenceRPM: preferredCadence)
            cadenceRPM = max(30.0, min(130.0, drivetrainPreset.cadenceRPM(speedMS: speedMS, gear: gear))).rounded()
        }
        updateDerivedState()
    }

    /// Computes steady-state bicycle speed (m/s) from real cycling physics (rider + bike mass, power, grade, still-air
    /// aerodynamic drag, and tire rolling resistance). Active pedaling stays at or above the 3.0 mph floor.
    public static func computeSoftErgSpeedMS(
        nominalSpeed: Double = 0.0,
        grade: Double,
        actualWatts: Double,
        targetWatts: Double = 0.0,
        riderWeightKg: Double = defaultRiderWeightKg
    ) -> Double {
        _ = nominalSpeed
        _ = targetWatts
        let steady = CyclingPhysics.steadyStateSpeedMS(
            watts: actualWatts,
            grade: grade,
            riderWeightKg: riderWeightKg
        )
        if actualWatts > 0 {
            return max(CyclingPhysics.minimumSpeedMS, steady)
        }
        return steady
    }

    public func makeRenderSnapshot(frameDelta: Double, now: Date = Date()) -> RideRenderSnapshot {
        // World clock advances even when paused (so streams, wind & wildlife stay alive),
        // but halts completely when frozen to preserve the exact frame.
        if !isFrozen {
            visualClock += frameDelta
        }
        let effectivelyPaused = isEffectivelyPaused || isFrozen
        let dtSinceTick = effectivelyPaused ? 0.0 : max(0, min(0.15, now.timeIntervalSince(lastTickDate)))
        let speedMultiplier = effectivePlaybackSpeed

        let liveElapsed: TimeInterval
        let liveDistance: Double
        let s: CourseSample
        let effectiveSpeedMS: Double

        if ergControlMode == .softERG {
            liveElapsed = elapsed + dtSinceTick * speedMultiplier * coastFactor
            let rawDist = rideDistanceMeters + dtSinceTick * liveRoadSpeedMS * speedMultiplier
            liveDistance = continueAfterWorkout ? rawDist : min(course.workoutEndDistance, rawDist)
            s = course.sampleForRide(atDistance: liveDistance)
            effectiveSpeedMS = effectivelyPaused ? 0.0 : liveRoadSpeedMS
        } else {
            if !effectivelyPaused {
                let rawNext = elapsed + dtSinceTick * speedMultiplier * coastFactor
                liveElapsed = continueAfterWorkout ? rawNext : min(currentWorkout.totalDuration, rawNext)
            } else {
                liveElapsed = elapsed
            }
            s = course.sampleForRide(atElapsed: liveElapsed)
            liveDistance = s.distance
            effectiveSpeedMS = effectivelyPaused ? 0.0 : (s.speed * coastFactor)
        }

        let effectiveCadence = effectivelyPaused ? 0.0 : cadenceRPM
        let skyWorldTime = activeSkyWorldTime
        let kelpWorldTime = activeKelpWorldTime
        let snapshotSkyFlight: SkyFlightRenderState
        let snapshotSkyWorkoutCue: SkyWorkoutCueState
        let snapshotKelpSwim: KelpSwimRenderState
        let snapshotKelpWorkoutCue: SkyWorkoutCueState
        if visualStyle == .skyIslands {
            let field = ensureSkyIslandsField()
            let skyStart = max(lastTickDate, skyFlightResumedAt ?? lastTickDate)
            let skyDtSinceTick = effectivelyPaused ? 0.0 : max(0, min(0.25, now.timeIntervalSince(skyStart)))
            if effectivelyPaused && !isFrozen {
                refreshPausedSkyCloudTelemetry()
            }
            let liveExtended: Bool = (ergControlMode == .softERG)
                ? (liveDistance >= course.workoutEndDistance && course.workoutEndDistance > 1.0)
                : (liveElapsed >= currentWorkout.totalDuration && currentWorkout.totalDuration > 0)
            let cueRefSpeed: Double = (ergControlMode == .softERG)
                ? max(CyclingPhysics.minimumSpeedMS, liveRoadSpeedMS > 0.5 ? liveRoadSpeedMS : s.speed)
                : max(CyclingPhysics.minimumSpeedMS, effectiveSpeedMS > 0.5 ? effectiveSpeedMS : s.speed)
            var cuePreview = skyWorkoutCueController
            snapshotSkyWorkoutCue = cuePreview.step(
                dt: Float(skyDtSinceTick * speedMultiplier),
                isPaused: effectivelyPaused,
                course: course,
                elapsed: liveElapsed,
                distance: liveDistance,
                ergControlMode: ergControlMode,
                effectiveSpeedMS: cueRefSpeed,
                ftp: ftp,
                intensityBias: intensityBias,
                isExtendedRide: liveExtended
            )
            let previewSkyAirspeed = SkyFlightController.skyAirspeedMS(
                roadSpeedMS: Float(effectiveSpeedMS),
                workoutEffort: snapshotSkyWorkoutCue.workoutEffort,
                transitionSwell: snapshotSkyWorkoutCue.transitionSwell
            )
            var preview = skyFlightController
            if !effectivelyPaused && skyDtSinceTick > 0 {
                let previewCloudStart = max(0.0, skyWorldTime - skyDtSinceTick)
                let previewCloudSpan = skyWorldTime - previewCloudStart
                stepSkyFlightWithTransitions(
                    controller: &preview,
                    startDate: skyStart,
                    endDate: skyStart.addingTimeInterval(skyDtSinceTick),
                    totalScaledDt: Float(skyDtSinceTick * speedMultiplier),
                    baseForwardSpeedMS: previewSkyAirspeed,
                    isPaused: false,
                    field: field,
                    cadenceRPM: effectiveCadence,
                    powerWatts: currentWatts,
                    ftpWatts: ftp,
                    preferredCadenceRPM: softErgPreferredCadence,
                    standingThresholdRPM: standingCadenceThresholdRPM,
                    worldTime: Float(previewCloudStart),
                    unscaledCloudDt: Float(previewCloudSpan),
                    workoutEffort: snapshotSkyWorkoutCue.workoutEffort,
                    transitionSwell: snapshotSkyWorkoutCue.transitionSwell
                )
            } else {
                preview.refreshCloudSample(field: field, worldTime: Float(skyWorldTime))
            }
            var activeAtPreview = skyBankNotchAtTickStart
            if pendingSkyBankTransitions.isEmpty {
                activeAtPreview = skyBankTrimNotch
            } else {
                for transition in pendingSkyBankTransitions where transition.date <= now {
                    activeAtPreview = transition.notch
                }
            }
            preview.setBankTrimNotch(activeAtPreview)
            snapshotSkyFlight = preview.makeRenderState()
            snapshotKelpSwim = .default
            snapshotKelpWorkoutCue = .default
        } else if visualStyle == .kelpWorld {
            let field = ensureKelpOceanField()
            let kelpStart = max(lastTickDate, kelpSwimResumedAt ?? lastTickDate)
            let kelpDtSinceTick = effectivelyPaused ? 0.0 : max(0, min(0.25, now.timeIntervalSince(kelpStart)))
            let liveExtended: Bool = (ergControlMode == .softERG)
                ? (liveDistance >= course.workoutEndDistance && course.workoutEndDistance > 1.0)
                : (liveElapsed >= currentWorkout.totalDuration && currentWorkout.totalDuration > 0)
            let cueRefSpeed: Double = (ergControlMode == .softERG)
                ? max(CyclingPhysics.minimumSpeedMS, liveRoadSpeedMS > 0.5 ? liveRoadSpeedMS : s.speed)
                : max(CyclingPhysics.minimumSpeedMS, effectiveSpeedMS > 0.5 ? effectiveSpeedMS : s.speed)
            var cuePreview = kelpWorkoutCueController
            snapshotKelpWorkoutCue = cuePreview.step(
                dt: Float(kelpDtSinceTick * speedMultiplier),
                isPaused: effectivelyPaused,
                course: course,
                elapsed: liveElapsed,
                distance: liveDistance,
                ergControlMode: ergControlMode,
                effectiveSpeedMS: cueRefSpeed,
                ftp: ftp,
                intensityBias: intensityBias,
                isExtendedRide: liveExtended
            )
            let previewSwimSpeed = KelpSwimController.kelpSwimSpeedMS(
                roadSpeedMS: Float(effectiveSpeedMS),
                workoutEffort: snapshotKelpWorkoutCue.workoutEffort,
                transitionSwell: snapshotKelpWorkoutCue.transitionSwell
            )
            var preview = kelpSwimController
            if !effectivelyPaused && kelpDtSinceTick > 0 {
                stepKelpSwimWithTransitions(
                    controller: &preview,
                    startDate: kelpStart,
                    endDate: kelpStart.addingTimeInterval(kelpDtSinceTick),
                    totalScaledDt: Float(kelpDtSinceTick * speedMultiplier),
                    baseForwardSpeedMS: previewSwimSpeed,
                    isPaused: false,
                    field: field,
                    cadenceRPM: effectiveCadence,
                    powerWatts: currentWatts,
                    ftpWatts: ftp,
                    preferredCadenceRPM: softErgPreferredCadence,
                    standingThresholdRPM: standingCadenceThresholdRPM
                )
            }
            var activeAtPreview = kelpBankNotchAtTickStart
            if pendingKelpBankTransitions.isEmpty {
                activeAtPreview = kelpBankTrimNotch
            } else {
                for transition in pendingKelpBankTransitions where transition.date <= now {
                    activeAtPreview = transition.notch
                }
            }
            preview.setBankTrimNotch(activeAtPreview)
            snapshotKelpSwim = preview.makeRenderState()
            snapshotSkyFlight = .default
            snapshotSkyWorkoutCue = .default
        } else {
            snapshotSkyFlight = .default
            snapshotSkyWorkoutCue = .default
            snapshotKelpSwim = .default
            snapshotKelpWorkoutCue = .default
        }
        let snapshotVisualTime: Double
        switch visualStyle {
        case .skyIslands: snapshotVisualTime = skyWorldTime
        case .kelpWorld: snapshotVisualTime = kelpWorldTime
        case .forestValley, .alpineHigh, .riverValley: snapshotVisualTime = visualClock
        }
        return RideRenderSnapshot(
            elapsed: liveElapsed,
            distance: liveDistance,
            physicalElevation: s.physicalElevation,
            grade: s.grade,
            speedMS: effectiveSpeedMS,
            targetWatts: targetWatts,
            actualWatts: currentWatts,
            ftp: ftp,
            cadenceRPM: effectiveCadence,
            zone: currentZone,
            style: visualStyle,
            isPaused: effectivelyPaused,
            visualTime: snapshotVisualTime,
            wildlifeDensities: wildlifeDensities,
            sectionMarkerStyle: sectionMarkerStyle,
            ergControlMode: ergControlMode,
            intensityBias: intensityBias,
            lookYaw: lookYawTarget,
            customJerseyEnabled: customJersey.isEnabled && customJerseySourceCGImage != nil,
            riderAppearance: riderAppearance,
            renderPerformance: renderPerformance,
            unitSystem: unitSystem,
            skyFlight: snapshotSkyFlight,
            skyWorkoutCue: snapshotSkyWorkoutCue,
            kelpSwim: snapshotKelpSwim,
            kelpWorkoutCue: snapshotKelpWorkoutCue,
            kelpFaunaDensities: kelpFaunaDensities,
            skyCurrentsProminence: skyCurrentsProminence,
            standingCadenceThresholdRPM: standingCadenceThresholdRPM
        )
    }

    private func startClock() {
        stopClock()
        lastTickDate = Date()
        resetSkyBankTimeline()
        resetKelpBankTimeline()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clockTick()
            }
        }
    }

    private func stopClock() {
        timer?.invalidate()
        timer = nil
    }

    private func clockTick() {
        guard !isFrozen else { return }
        let now = Date()
        let dt = min(0.25, max(0, now.timeIntervalSince(lastTickDate)))
        advanceClock(dt: dt, now: now)
    }

    /// Advances workout timeline & auto-pause / coast-to-stop kinematics by `dt` seconds (exposed for unit tests).
    public func advanceClock(dt: TimeInterval, now: Date = Date()) {
        guard !isFrozen else { return }
        let skyStartDate: Date
        let skyDt: TimeInterval
        if let resumedAt = skyFlightResumedAt {
            skyDt = max(0, min(dt, now.timeIntervalSince(max(lastTickDate, resumedAt))))
            skyStartDate = now.addingTimeInterval(-skyDt)
            skyFlightResumedAt = nil
        } else {
            skyDt = dt
            skyStartDate = (now.timeIntervalSince(lastTickDate) >= dt - 1e-6)
                ? lastTickDate
                : now.addingTimeInterval(-dt)
        }
        let skyEndDate = skyStartDate.addingTimeInterval(skyDt)
        let kelpStartDate: Date
        let kelpDt: TimeInterval
        if let resumedAt = kelpSwimResumedAt {
            kelpDt = max(0, min(dt, now.timeIntervalSince(max(lastTickDate, resumedAt))))
            kelpStartDate = now.addingTimeInterval(-kelpDt)
            kelpSwimResumedAt = nil
        } else {
            kelpDt = dt
            kelpStartDate = (now.timeIntervalSince(lastTickDate) >= dt - 1e-6)
                ? lastTickDate
                : now.addingTimeInterval(-dt)
        }
        let kelpEndDate = kelpStartDate.addingTimeInterval(kelpDt)
        lastTickDate = now

        // Stale BLE telemetry watchdog: if the trainer stops sending power/cadence packets for >= 4.5 s,
        // zero live watts/cadence so we never record phantom power or stay awake on a silent RF dropout.
        if trainerMode == .bluetooth,
           let lastPower = lastBluetoothPowerDate,
           now.timeIntervalSince(lastPower) >= Self.bluetoothTelemetryStaleSeconds {
            if currentWatts > 0 || cadenceRPM > 0 || !isBluetoothTelemetryStale {
                currentWatts = 0
                cadenceRPM = 0
                isBluetoothTelemetryStale = true
            }
        }

        if isWaitingToStart {
            if trainerMode == .bluetooth && (cadenceRPM >= 5.0 || currentWatts >= 15.0) {
                isWaitingToStart = false
                isPlaying = true
                isAutoPaused = false
                zeroPedalDuration = 0
                coastFactor = max(coastFactor, 0.25)
            } else {
                coastFactor = 0.0
                skyFlightController.resetCadenceSmoothing()
                kelpSwimController.resetCadenceSmoothing()
                refreshPausedSkyCloudTelemetry()
                recordActivityTick(now: now, dt: dt, isActive: false)
                return
            }
        }
        guard isPlaying else {
            coastFactor = 0.0
            skyFlightController.resetCadenceSmoothing()
            kelpSwimController.resetCadenceSmoothing()
            refreshPausedSkyCloudTelemetry()
            recordActivityTick(now: now, dt: dt, isActive: false)
            return
        }

        // Auto-pause on live Bluetooth trainer when pedaling stops, with realistic coast-to-stop deceleration
        // and instant auto-resume the moment the rider starts pedaling again!
        if trainerMode == .bluetooth {
            let isPedaling = (cadenceRPM >= 5.0 || currentWatts >= 15.0)
            if isPedaling {
                zeroPedalDuration = 0
                softErgCoastStartSpeedMS = nil
                if isAutoPaused {
                    isAutoPaused = false
                }
                coastFactor = min(1.0, coastFactor + dt * 2.4)
            } else {
                if softErgCoastStartSpeedMS == nil {
                    softErgCoastStartSpeedMS = liveRoadSpeedMS
                }
                zeroPedalDuration += dt
                coastFactor = max(0.0, 1.0 - (zeroPedalDuration / Self.autoPauseDelaySeconds))
                if zeroPedalDuration >= Self.autoPauseDelaySeconds {
                    let enteredAutoPause = !isAutoPaused
                    isAutoPaused = true
                    coastFactor = 0.0
                    liveRoadSpeedMS = 0.0
                    softErgCoastStartSpeedMS = nil
                    skyFlightController.resetCadenceSmoothing()
                    kelpSwimController.resetCadenceSmoothing()
                    refreshPausedSkyCloudTelemetry()
                    updateDerivedState()
                    recordActivityTick(now: now, dt: dt, isActive: false)
                    if enteredAutoPause {
                        flushRecoveryCheckpoint(now: now, sync: false)
                    }
                    return
                }
            }
        } else {
            zeroPedalDuration = 0
            softErgCoastStartSpeedMS = nil
            isAutoPaused = false
            coastFactor = min(1.0, coastFactor + dt * 3.0)
        }

        let wasExtended = isExtendedRide
        let prevDistanceMeters = currentDistanceMeters
        let speedMultiplier = effectivePlaybackSpeed

        if ergControlMode == .softERG {
            let prevSample = course.sampleForRide(atDistance: rideDistanceMeters)
            elapsed += dt * speedMultiplier * coastFactor

            // Integrate live bicycle speed with real physics (power, weight, grade, aero drag, Crr & inertia)
            let isActivelyPedaling = (trainerMode == .simulator)
                ? (isPlaying && !isAutoPaused && coastFactor > 0.05 && (simulatedCadenceOverrideRPM.map { $0 > 0.5 } ?? true))
                : (cadenceRPM >= 5.0 || currentWatts >= 15.0)
            let effectiveWatts = isActivelyPedaling ? currentWatts : 0.0
            let prevSpeed = liveRoadSpeedMS
            var nextSpeed = CyclingPhysics.stepSpeedMS(
                currentSpeedMS: prevSpeed,
                watts: effectiveWatts,
                grade: prevSample.grade,
                riderWeightKg: riderWeightKg,
                dt: dt * speedMultiplier,
                maintainActiveSpeedFloor: isActivelyPedaling
            )
            // When coasting to auto-pause on Bluetooth, smoothly brake toward 0 so speed never snaps to zero.
            if !isActivelyPedaling, let coastStart = softErgCoastStartSpeedMS {
                nextSpeed = min(nextSpeed, coastStart * coastFactor)
            }
            liveRoadSpeedMS = nextSpeed

            rideDistanceMeters += 0.5 * (prevSpeed + liveRoadSpeedMS) * speedMultiplier * dt
            if rideDistanceMeters >= course.workoutEndDistance {
                if softErgFinishElapsed == nil {
                    softErgFinishElapsed = elapsed
                }
                if !continueAfterWorkout {
                    rideDistanceMeters = course.workoutEndDistance
                    isPlaying = false
                    coastFactor = 0.0
                    liveRoadSpeedMS = 0.0
                }
            }

            // Auto-geared, cadence-calibrated Soft-ERG controller (FTMS Simulation Mode 0x11):
            // - Auto-shifts baseline grade at interval boundaries for single-speed / Zwift Cog riders.
            // - Learns bike chainring ratio automatically during steady BLE riding without fighting surges.
            // - Slow 15s EMA guardrail (±5% deadband) keeps sustained drift in check.
            softErgController.step(
                targetWatts: targetWatts,
                actualWatts: currentWatts,
                actualCadenceRPM: cadenceRPM,
                dt: dt,
                allowDrivetrainLearning: trainerMode == .bluetooth
            )
            syncSoftErgPublishedState()
            if abs(softErgController.drivetrainScale - lastPersistedDrivetrainScale) >= 0.015 {
                lastPersistedDrivetrainScale = softErgController.drivetrainScale
                userDefaults.set(lastPersistedDrivetrainScale, forKey: Self.softErgDrivetrainScaleDefaultsKey)
            }

            let nextSample = course.sampleForRide(atDistance: rideDistanceMeters)
            let dy = nextSample.physicalElevation - prevSample.physicalElevation
            if dy > 0 && dy < 20.0 {
                elevationGainedMeters += dy
            }
        } else {
            let prevSample = course.sampleForRide(atElapsed: elapsed)
            elapsed += dt * speedMultiplier * coastFactor
            if !continueAfterWorkout && elapsed >= currentWorkout.totalDuration {
                elapsed = currentWorkout.totalDuration
                isPlaying = false
                coastFactor = 0.0
            }
            let nextSample = course.sampleForRide(atElapsed: elapsed)
            rideDistanceMeters = nextSample.distance
            liveRoadSpeedMS = nextSample.speed * coastFactor
            let dy = nextSample.physicalElevation - prevSample.physicalElevation
            // Ignore single-frame vertical discontinuity if an extended ride wraps past maxSafeLoopTime
            if dy > 0 && dy < 20.0 {
                elevationGainedMeters += dy
            }
        }

        updateDerivedState()
        if visualStyle == .skyIslands {
            let field = ensureSkyIslandsField()
            let scaledDt = Float(dt * speedMultiplier)
            let flightDt = Float(skyDt * speedMultiplier)
            let distDelta = max(0.0, currentDistanceMeters - prevDistanceMeters)
            let didAdvanceThisTick = distDelta > 1e-4
            let baseRoadSpeedMS: Float
            if !isEffectivelyPaused {
                baseRoadSpeedMS = Float(currentSpeedKmh / 3.6)
            } else if didAdvanceThisTick && scaledDt > 1e-5 {
                // Final workout tick when `!continueAfterWorkout` paused playback right at the finish line
                baseRoadSpeedMS = Float(distDelta / Double(scaledDt))
            } else {
                baseRoadSpeedMS = 0.0
            }
            let skyIsPaused = isEffectivelyPaused && !didAdvanceThisTick
            let cueState = skyWorkoutCueController.step(
                dt: flightDt,
                isPaused: skyIsPaused,
                course: course,
                elapsed: elapsed,
                distance: rideDistanceMeters,
                ergControlMode: ergControlMode,
                effectiveSpeedMS: skyWorkoutCueReferenceSpeedMS(),
                ftp: ftp,
                intensityBias: intensityBias,
                isExtendedRide: isExtendedRide
            )
            skyWorkoutCueState = cueState
            let baseFlightSpeedMS = SkyFlightController.skyAirspeedMS(
                roadSpeedMS: baseRoadSpeedMS,
                workoutEffort: cueState.workoutEffort,
                transitionSwell: cueState.transitionSwell
            )
            stepSkyFlightWithTransitions(
                controller: &skyFlightController,
                startDate: skyStartDate,
                endDate: skyEndDate,
                totalScaledDt: flightDt,
                baseForwardSpeedMS: baseFlightSpeedMS,
                isPaused: skyIsPaused,
                field: field,
                cadenceRPM: skyIsPaused ? 0.0 : cadenceRPM,
                powerWatts: currentWatts,
                ftpWatts: ftp,
                preferredCadenceRPM: softErgPreferredCadence,
                standingThresholdRPM: standingCadenceThresholdRPM,
                worldTime: Float(activeSkyWorldTime),
                unscaledCloudDt: 0.0,
                workoutEffort: cueState.workoutEffort,
                transitionSwell: cueState.transitionSwell
            )
        } else if visualStyle == .kelpWorld {
            let field = ensureKelpOceanField()
            let scaledDt = Float(dt * speedMultiplier)
            let swimDt = Float(kelpDt * speedMultiplier)
            let distDelta = max(0.0, currentDistanceMeters - prevDistanceMeters)
            let didAdvanceThisTick = distDelta > 1e-4
            let baseRoadSpeedMS: Float
            if !isEffectivelyPaused {
                baseRoadSpeedMS = Float(currentSpeedKmh / 3.6)
            } else if didAdvanceThisTick && scaledDt > 1e-5 {
                baseRoadSpeedMS = Float(distDelta / Double(scaledDt))
            } else {
                baseRoadSpeedMS = 0.0
            }
            let kelpIsPaused = isEffectivelyPaused && !didAdvanceThisTick
            let cueState = kelpWorkoutCueController.step(
                dt: swimDt,
                isPaused: kelpIsPaused,
                course: course,
                elapsed: elapsed,
                distance: rideDistanceMeters,
                ergControlMode: ergControlMode,
                effectiveSpeedMS: skyWorkoutCueReferenceSpeedMS(),
                ftp: ftp,
                intensityBias: intensityBias,
                isExtendedRide: isExtendedRide
            )
            kelpWorkoutCueState = cueState
            let baseSwimSpeedMS = KelpSwimController.kelpSwimSpeedMS(
                roadSpeedMS: baseRoadSpeedMS,
                workoutEffort: cueState.workoutEffort,
                transitionSwell: cueState.transitionSwell
            )
            stepKelpSwimWithTransitions(
                controller: &kelpSwimController,
                startDate: kelpStartDate,
                endDate: kelpEndDate,
                totalScaledDt: swimDt,
                baseForwardSpeedMS: baseSwimSpeedMS,
                isPaused: kelpIsPaused,
                field: field,
                cadenceRPM: kelpIsPaused ? 0.0 : cadenceRPM,
                powerWatts: currentWatts,
                ftpWatts: ftp,
                preferredCadenceRPM: softErgPreferredCadence,
                standingThresholdRPM: standingCadenceThresholdRPM
            )
        }
        if !pendingSkyBankTransitions.isEmpty {
            var activeAtNow = skyBankNotchAtTickStart
            for transition in pendingSkyBankTransitions where transition.date <= now {
                activeAtNow = transition.notch
            }
            pendingSkyBankTransitions.removeAll { $0.date <= now }
            skyBankNotchAtTickStart = pendingSkyBankTransitions.isEmpty ? skyBankTrimNotch : activeAtNow
        } else {
            skyBankNotchAtTickStart = skyBankTrimNotch
        }
        if !pendingKelpBankTransitions.isEmpty {
            var activeAtNow = kelpBankNotchAtTickStart
            for transition in pendingKelpBankTransitions where transition.date <= now {
                activeAtNow = transition.notch
            }
            pendingKelpBankTransitions.removeAll { $0.date <= now }
            kelpBankNotchAtTickStart = pendingKelpBankTransitions.isEmpty ? kelpBankTrimNotch : activeAtNow
        } else {
            kelpBankNotchAtTickStart = kelpBankTrimNotch
        }
        if visualStyle == .skyIslands {
            skyFlightController.setBankTrimNotch(skyBankNotchAtTickStart)
            skyFlightState = skyFlightController.makeRenderState()
        } else if visualStyle == .kelpWorld {
            kelpSwimController.setBankTrimNotch(kelpBankNotchAtTickStart)
            kelpSwimState = kelpSwimController.makeRenderState()
        }
        evaluateIntervalAudioCues(wasExtended: wasExtended, dt: dt, speedMultiplier: speedMultiplier)
        let isActivelyRecording: Bool
        if trainerMode == .bluetooth {
            isActivelyRecording = isPlaying && !isAutoPaused && (cadenceRPM >= 5.0 || currentWatts >= 15.0)
        } else {
            isActivelyRecording = isPlaying && !isAutoPaused
        }
        recordActivityTick(now: now, dt: dt, isActive: isActivelyRecording)
        if isActivelyRecording && trainerMode == .bluetooth {
            checkpointAccumulatedSeconds += dt
            if checkpointAccumulatedSeconds >= ActivityRecorder.checkpointIntervalSeconds {
                flushRecoveryCheckpoint(now: now, sync: false)
            }
        }
        pushTrainerControl()
    }

    private func recordActivityTick(now: Date = Date(), dt: TimeInterval, isActive: Bool) {
        activityRecorder.ingestTick(
            now: now,
            dt: dt,
            isActive: isActive,
            isSimulated: trainerMode == .simulator,
            workoutName: currentWorkout.name,
            intervalIndex: currentIntervalIndex,
            intervalName: currentIntervalName,
            watts: currentWatts,
            cadenceRPM: cadenceRPM,
            heartRateBPM: heartRateBPM,
            speedMS: currentSpeedKmh / 3.6,
            altitudeMeters: currentElevationMeters,
            grade: currentGrade,
            workoutTime: timelineProgressTime
        )
    }

    public func injectTelemetryForTesting(_ t: TrainerTelemetry) {
        applyTelemetry(t)
    }

    private func applyTelemetry(_ t: TrainerTelemetry) {
        guard !isFrozen else { return }
        if trainerMode == .simulator && !isPlaying {
            currentWatts = 0
            cadenceRPM = 0
            return
        }
        if trainerMode == .bluetooth {
            // HR-strap-only updates must never overwrite trainer watts/cadence or refresh the trainer staleness watchdog.
            if !t.isTrainerPowerUpdate {
                heartRateBPM = t.heartRateBPM
                return
            }
            if t.isSyntheticReset {
                trainerControlMonitor = TrainerControlMonitor()
                lastBluetoothPowerDate = nil
                currentWatts = 0
                cadenceRPM = 0
                heartRateBPM = t.heartRateBPM
                switch trainerState {
                case .reconnecting, .error:
                    isBluetoothTelemetryStale = true
                default:
                    isBluetoothTelemetryStale = false
                }
                return
            }
            trainerControlMonitor.observePower(at: t.timestamp)
            lastBluetoothPowerDate = t.timestamp
            if isBluetoothTelemetryStale {
                isBluetoothTelemetryStale = false
            }
            currentWatts = t.watts
            cadenceRPM = t.cadenceRPM
            heartRateBPM = t.heartRateBPM
            if isWaitingToStart && (t.cadenceRPM >= 5.0 || t.watts >= 15.0) {
                isWaitingToStart = false
                isPlaying = true
                isAutoPaused = false
                zeroPedalDuration = 0
                coastFactor = max(coastFactor, 0.25)
                lastTickDate = Date()
                resetSkyBankTimeline()
                updateDerivedState()
                pushTrainerControl()
            }
        } else {
            currentWatts = t.watts
            cadenceRPM = t.cadenceRPM
            if let hr = t.heartRateBPM {
                heartRateBPM = hr
            }
        }
    }

    private func pushERGTarget() {
        pushTrainerControl()
    }

    private func syncSoftErgPublishedState() {
        softErgGradeOffsetPercent = softErgController.guardrailOffsetPercent
        softErgCommandedGradePercent = softErgController.commandedGradePercent
        softErgDrivetrainScale = softErgController.drivetrainScale
    }

    private func pushTrainerControl() {
        guard !suppressTrainerControlPush else { return }
        let watts = computeCurrentTargetWatts()
        targetWatts = watts
        onTrainerControlPushForTesting?(ergControlMode, watts, softErgController.commandedGradePercent)
        switch trainerMode {
        case .simulator:
            simulatedTrainer.isSoftERGMode = (ergControlMode == .softERG)
            simulatedTrainer.setTargetERGPower(watts: watts)
            if ergControlMode == .softERG {
                simulatedTrainer.setSimulationGrade(gradePercent: softErgController.commandedGradePercent)
            }
        case .bluetooth:
            if ergControlMode == .softERG {
                bluetoothTrainer.setSimulationGrade(gradePercent: softErgController.commandedGradePercent)
            } else {
                bluetoothTrainer.setTargetERGPower(watts: watts)
            }
        }
    }

    private func computeCurrentTargetWatts() -> Double {
        if ergControlMode == .softERG {
            let frac: Double
            if let seg = course.segment(atDistance: rideDistanceMeters) {
                frac = seg.targetPowerFraction(atDistance: rideDistanceMeters)
            } else {
                frac = currentWorkout.intervals.last?.endPowerFraction ?? 0.5
            }
            return max(30, (frac * ftp * intensityBias).rounded())
        } else {
            let clampedTime = min(elapsed, currentWorkout.totalDuration)
            return currentWorkout.targetWatts(at: clampedTime, ftp: ftp, intensityBias: intensityBias)
        }
    }

    private func recomputeElevationGain(upTo time: TimeInterval) {
        var gain = 0.0
        var prevElev = course.samples.first?.physicalElevation ?? 0
        for s in course.samples {
            if s.time > time { break }
            if s.physicalElevation > prevElev {
                gain += (s.physicalElevation - prevElev)
            }
            prevElev = s.physicalElevation
        }
        elevationGainedMeters = gain
    }

    private func syncAudioCueBaseline() {
        lastAudioIntervalIndex = currentIntervalIndex
        didPlayWorkoutCompleteCue = isExtendedRide
        if !isExtendedRide && intervalRemaining > 0.01 && intervalRemaining <= 3.0 {
            lastAudioCountdownSecond = min(3, max(1, Int(ceil(intervalRemaining))))
        } else {
            lastAudioCountdownSecond = nil
        }
    }

    /// Plays a sample interval chime at the current volume so the rider can audition changes in Settings.
    public func previewIntervalAudioCue() {
        emitAudioCue(.intervalStart(isHarder: true), replaceActive: true)
    }

    private func emitAudioCue(_ cue: IntervalAudioCue, replaceActive: Bool = false) {
        guard intervalAudioCuesEnabled, intervalAudioVolume > 0 else { return }
        if let handler = audioCueHandler {
            handler(cue)
        } else {
            audioCuePlayer.play(cue, volume: intervalAudioVolume, replaceActive: replaceActive)
        }
    }

    private func evaluateIntervalAudioCues(wasExtended: Bool, dt: TimeInterval, speedMultiplier: Double) {
        guard dt > 0, speedMultiplier <= 1.5 else {
            syncAudioCueBaseline()
            return
        }

        let reachedFinish = (!wasExtended && isExtendedRide)
            || (!continueAfterWorkout && !isPlaying && (
                ergControlMode == .softERG
                    ? (course.workoutEndDistance > 1.0 && rideDistanceMeters >= course.workoutEndDistance)
                    : (currentWorkout.totalDuration > 0 && elapsed >= currentWorkout.totalDuration)
            ))

        if reachedFinish {
            if !didPlayWorkoutCompleteCue {
                didPlayWorkoutCompleteCue = true
                lastAudioCountdownSecond = nil
                lastAudioIntervalIndex = currentIntervalIndex
                emitAudioCue(.workoutComplete)
            }
            return
        }

        guard !isExtendedRide, isPlaying, !isAutoPaused else { return }

        if currentIntervalIndex != lastAudioIntervalIndex {
            let prevFrac: Double
            if lastAudioIntervalIndex >= 0 && lastAudioIntervalIndex < currentWorkout.intervals.count {
                prevFrac = currentWorkout.intervals[lastAudioIntervalIndex].endPowerFraction
            } else {
                prevFrac = 0.5
            }
            let nextFrac: Double
            if currentIntervalIndex >= 0 && currentIntervalIndex < currentWorkout.intervals.count {
                nextFrac = currentWorkout.intervals[currentIntervalIndex].startPowerFraction
            } else {
                nextFrac = prevFrac
            }
            lastAudioIntervalIndex = currentIntervalIndex
            lastAudioCountdownSecond = nil
            emitAudioCue(.intervalStart(isHarder: nextFrac >= prevFrac))
            return
        }

        if intervalRemaining > 0.01 && intervalRemaining <= 3.0 {
            let sec = min(3, max(1, Int(ceil(intervalRemaining))))
            if sec < (lastAudioCountdownSecond ?? 4) {
                lastAudioCountdownSecond = sec
                emitAudioCue(.countdown(secondsRemaining: sec))
            }
        }
    }

    private func updateDerivedState() {
        syncDisplaySleepPrevention()
        let sample: CourseSample
        if ergControlMode == .softERG {
            sample = course.sampleForRide(atDistance: rideDistanceMeters)
            currentSpeedKmh = isEffectivelyPaused ? 0.0 : (liveRoadSpeedMS * 3.6)
            currentDistanceMeters = rideDistanceMeters
        } else {
            sample = course.sampleForRide(atElapsed: elapsed)
            currentSpeedKmh = isEffectivelyPaused ? 0.0 : (sample.speed * coastFactor * 3.6)
            let maxSafeLoopTime = course.maxSafeRideTime
            if elapsed > maxSafeLoopTime && maxSafeLoopTime > 1.0 {
                let wraps = floor(elapsed / maxSafeLoopTime)
                let loopDist = course.sample(atTime: maxSafeLoopTime).distance
                currentDistanceMeters = wraps * loopDist + sample.distance
            } else {
                currentDistanceMeters = sample.distance
            }
        }

        let effectiveSpeedMS = isEffectivelyPaused ? 0.0 : (currentSpeedKmh / 3.6)
        currentGrade = sample.grade
        currentElevationMeters = sample.physicalElevation
        targetWatts = computeCurrentTargetWatts()

        let floorFrac = 30.0 / max(1.0, ftp)
        if isExtendedRide {
            let finalFrac = currentWorkout.intervals.last?.endPowerFraction ?? 0.5
            currentZone = PowerZone.from(ftpFraction: max(floorFrac, finalFrac * intensityBias))
            currentIntervalIndex = max(0, currentWorkout.intervals.count - 1)
            currentIntervalName = "Extended Ride"
            currentTargetCadence = currentWorkout.intervals.last?.targetCadence
            intervalRemaining = extendedRideDuration
            segmentRemainingMeters = 0
            timelineProgressTime = currentWorkout.totalDuration
            nextIntervalSummary = "Workout complete · Holding final ERG target (\(Int(targetWatts.rounded()))W)"
        } else if ergControlMode == .softERG, let seg = course.segment(atDistance: rideDistanceMeters) {
            let frac = seg.targetPowerFraction(atDistance: rideDistanceMeters)
            currentZone = PowerZone.from(ftpFraction: max(floorFrac, frac * intensityBias))
            currentIntervalIndex = seg.id
            currentIntervalName = seg.interval.name
            currentTargetCadence = seg.interval.targetCadence
            let remMeters = max(0.0, seg.endDistance - rideDistanceMeters)
            segmentRemainingMeters = remMeters
            let speedForETA = max(CyclingPhysics.minimumSpeedMS, liveRoadSpeedMS > 0.5 ? liveRoadSpeedMS : sample.speed)
            intervalRemaining = remMeters / speedForETA
            timelineProgressTime = seg.equivalentTimelineTime(atDistance: rideDistanceMeters)

            if seg.id + 1 < currentWorkout.intervals.count {
                let next = currentWorkout.intervals[seg.id + 1]
                let nextW = max(30, Int((next.startPowerFraction * ftp * intensityBias).rounded()))
                if visualStyle.usesFree3DNavigation {
                    let nextZone = PowerZone.from(ftpFraction: max(floorFrac, next.startPowerFraction * intensityBias))
                    nextIntervalSummary = "\(next.name) · \(nextW)W · \(nextZone.label)"
                } else {
                    let nextGrade = CourseGenerator.constrainedGrade(
                        forFTPFraction: next.startPowerFraction,
                        ftp: ftp,
                        riderWeightKg: riderWeightKg,
                        drivetrain: drivetrainPreset
                    ) * 100
                    let sign = nextGrade >= 0 ? "+" : ""
                    nextIntervalSummary = "\(next.name) · \(nextW)W · \(sign)\(String(format: "%.1f", nextGrade))%"
                }
            } else {
                nextIntervalSummary = continueAfterWorkout ? "Finish · Continue at Final ERG" : "Finish Line"
            }
        } else if let info = currentWorkout.interval(at: elapsed) {
            let frac = currentWorkout.targetPowerFraction(at: min(elapsed, currentWorkout.totalDuration))
            currentZone = PowerZone.from(ftpFraction: max(floorFrac, frac * intensityBias))
            currentIntervalIndex = info.index
            currentIntervalName = info.interval.name
            currentTargetCadence = info.interval.targetCadence
            intervalRemaining = info.remaining
            timelineProgressTime = min(currentWorkout.totalDuration, elapsed)
            if info.index < course.segments.count {
                segmentRemainingMeters = max(0, course.segments[info.index].endDistance - sample.distance)
            } else {
                segmentRemainingMeters = 0
            }

            if info.index + 1 < currentWorkout.intervals.count {
                let next = currentWorkout.intervals[info.index + 1]
                let nextW = max(30, Int((next.startPowerFraction * ftp * intensityBias).rounded()))
                if visualStyle.usesFree3DNavigation {
                    let nextZone = PowerZone.from(ftpFraction: max(floorFrac, next.startPowerFraction * intensityBias))
                    nextIntervalSummary = "\(next.name) · \(nextW)W · \(nextZone.label)"
                } else {
                    let nextGrade = CourseGenerator.constrainedGrade(
                        forFTPFraction: next.startPowerFraction,
                        ftp: ftp,
                        riderWeightKg: riderWeightKg,
                        drivetrain: drivetrainPreset
                    ) * 100
                    let sign = nextGrade >= 0 ? "+" : ""
                    nextIntervalSummary = "\(next.name) · \(nextW)W · \(sign)\(String(format: "%.1f", nextGrade))%"
                }
            } else {
                nextIntervalSummary = continueAfterWorkout ? "Finish · Continue at Final ERG" : "Finish Line"
            }
        }

        let preferredCad = Double(currentTargetCadence ?? Int(softErgPreferredCadence.rounded()))
        simulatedTrainer.drivetrainPreset = drivetrainPreset
        simulatedTrainer.roadSpeedMS = effectiveSpeedMS
        simulatedTrainer.preferredCadenceRPM = preferredCad
        let gearReferenceSpeed = effectiveSpeedMS > 0.1 ? effectiveSpeedMS : sample.speed
        if trainerMode == .simulator {
            if let overrideRPM = simulatedCadenceOverrideRPM, !isEffectivelyPaused, effectiveSpeedMS > 0.1, overrideRPM >= 5.0 {
                currentGear = drivetrainPreset.matchingGear(
                    forSpeedMS: effectiveSpeedMS,
                    actualCadenceRPM: overrideRPM,
                    currentGear: currentGear,
                    hysteresisRatioFraction: 0.03
                )
            } else {
                // Publish the simulator's selected gear directly (avoiding ±1 RPM wobble re-inference flicker).
                simulatedTrainer.syncGear(forSpeedMS: gearReferenceSpeed, preferredCadenceRPM: preferredCad)
                currentGear = simulatedTrainer.selectedGear
            }
        } else if !isEffectivelyPaused && effectiveSpeedMS > 0.1 && cadenceRPM >= 5.0 {
            currentGear = drivetrainPreset.matchingGear(
                forSpeedMS: effectiveSpeedMS,
                actualCadenceRPM: cadenceRPM,
                currentGear: currentGear,
                hysteresisRatioFraction: 0.03
            )
        } else {
            currentGear = drivetrainPreset.selectGear(
                forSpeedMS: gearReferenceSpeed,
                preferredCadenceRPM: preferredCad,
                currentGear: currentGear,
                hysteresisRPM: 6.0
            )
        }
    }
}
