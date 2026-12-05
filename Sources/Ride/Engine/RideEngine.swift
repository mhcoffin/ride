import Foundation
import SwiftUI
import Combine

public enum TrainerMode: String, CaseIterable, Identifiable {
    case simulator = "Simulator"
    case bluetooth = "Wahoo KICKR (BLE)"

    public var id: String { rawValue }
}

@MainActor
public final class RideEngine: ObservableObject {
    // Workout & Course
    @Published public var workouts: [Workout] = Workout.sampleLibrary
    @Published public private(set) var currentWorkout: Workout
    @Published public private(set) var course: Course

    // Settings
    private static let ftpDefaultsKey = "ride.userFTP"
    private static let wildlifeDensityDefaultsKey = "ride.wildlifeDensity"
    private static let includePrehistoricDefaultsKey = "ride.includePrehistoricWildlife"
    private static let sectionMarkerStyleDefaultsKey = "ride.sectionMarkerStyle"
    private static let continueAfterWorkoutDefaultsKey = "ride.continueAfterWorkout"

    @Published public var ftp: Double = 260 {
        didSet {
            UserDefaults.standard.set(ftp, forKey: Self.ftpDefaultsKey)
            simulatedTrainer.ftp = ftp
            updateDerivedState()
            pushERGTarget()
        }
    }
    @Published public var intensityBias: Double = 1.0 { // 0.70 .. 1.30
        didSet { pushERGTarget() }
    }
    @Published public var visualStyle: VisualStyle = .neonHorizon
    @Published public var playbackSpeed: Double = 1.0   // 1x, 4x, 12x for desk preview
    @Published public var showMinimalHUD: Bool = false
    /// 0.0 = off, 1.0 = maximum wildlife & prehistoric encounter density (instant GPU filter).
    @Published public var wildlifeDensity: Double = 0.60 {
        didSet {
            let clamped = max(0.0, min(1.0, wildlifeDensity))
            if clamped != wildlifeDensity { wildlifeDensity = clamped; return }
            UserDefaults.standard.set(clamped, forKey: Self.wildlifeDensityDefaultsKey)
        }
    }
    @Published public var includePrehistoricWildlife: Bool = true {
        didSet {
            UserDefaults.standard.set(includePrehistoricWildlife, forKey: Self.includePrehistoricDefaultsKey)
        }
    }
    @Published public var sectionMarkerStyle: SectionMarkerStyle = .roadSign {
        didSet {
            UserDefaults.standard.set(sectionMarkerStyle.rawValue, forKey: Self.sectionMarkerStyleDefaultsKey)
        }
    }
    /// Permits continued riding past the workout finish line while holding the final ERG target.
    @Published public var continueAfterWorkout: Bool = true {
        didSet {
            UserDefaults.standard.set(continueAfterWorkout, forKey: Self.continueAfterWorkoutDefaultsKey)
            updateDerivedState()
        }
    }

    // Ride state
    @Published public private(set) var isPlaying: Bool = true
    /// True when the workout automatically paused because the rider stopped pedaling on a live trainer.
    @Published public private(set) var isAutoPaused: Bool = false
    /// Effective pause state (either manually paused or auto-paused due to 0 cadence/power).
    public var isEffectivelyPaused: Bool { !isPlaying || isAutoPaused }
    /// True once the structured workout duration has finished and the rider is continuing at the final ERG target.
    public var isExtendedRide: Bool { elapsed >= currentWorkout.totalDuration && currentWorkout.totalDuration > 0 }
    /// Bonus time ridden beyond the structured workout's end.
    public var extendedRideDuration: TimeInterval { max(0, elapsed - currentWorkout.totalDuration) }
    @Published public private(set) var elapsed: TimeInterval = 0
    @Published public private(set) var currentWatts: Double = 140
    @Published public private(set) var targetWatts: Double = 140
    @Published public private(set) var cadenceRPM: Double = 88
    @Published public private(set) var heartRateBPM: Int? = 122
    @Published public private(set) var currentGrade: Double = 0
    @Published public private(set) var currentSpeedKmh: Double = 32
    @Published public private(set) var currentDistanceMeters: Double = 0
    @Published public private(set) var currentElevationMeters: Double = 20
    @Published public private(set) var elevationGainedMeters: Double = 0
    @Published public private(set) var currentZone: PowerZone = .endurance
    @Published public private(set) var currentIntervalName: String = ""
    @Published public private(set) var currentIntervalIndex: Int = 0
    @Published public private(set) var intervalRemaining: TimeInterval = 0
    @Published public private(set) var nextIntervalSummary: String?

    // Trainer state
    @Published public var trainerMode: TrainerMode = .simulator {
        didSet { switchTrainerMode() }
    }
    @Published public private(set) var trainerState: TrainerConnectionState = .simulated
    @Published public private(set) var discoveredDevices: [DiscoveredDevice] = []
    @Published public var importError: String?

    public let simulatedTrainer = SimulatedTrainer()
    public let bluetoothTrainer = BluetoothFTMSTrainer()

    /// Incremented whenever the course changes so the Metal renderer rebuilds course buffers.
    public private(set) var courseVersion: Int = 1

    private var timer: Timer?
    private var lastTickDate: Date = Date()
    private var visualClock: Double = 0
    /// Seconds spent at zero pedaling (cadence < 5 RPM & power < 15 W) while in live Bluetooth mode.
    private var zeroPedalDuration: TimeInterval = 0
    /// Smooth 1.0 -> 0.0 deceleration factor while coasting to a stop (and 0.0 -> 1.0 smooth takeoff on resume).
    private var coastFactor: Double = 1.0
    public static let autoPauseDelaySeconds: TimeInterval = 2.2

    public init(workout: Workout = .arcadeShowcase) {
        self.currentWorkout = workout
        self.course = CourseGenerator.generate(from: workout)
        let savedFTP = UserDefaults.standard.double(forKey: Self.ftpDefaultsKey)
        if savedFTP >= 50 && savedFTP <= 600 {
            self.ftp = savedFTP
        }
        if UserDefaults.standard.object(forKey: Self.wildlifeDensityDefaultsKey) != nil {
            self.wildlifeDensity = max(0.0, min(1.0, UserDefaults.standard.double(forKey: Self.wildlifeDensityDefaultsKey)))
        }
        if UserDefaults.standard.object(forKey: Self.includePrehistoricDefaultsKey) != nil {
            self.includePrehistoricWildlife = UserDefaults.standard.bool(forKey: Self.includePrehistoricDefaultsKey)
        }
        if UserDefaults.standard.object(forKey: Self.sectionMarkerStyleDefaultsKey) != nil,
           let savedMarker = SectionMarkerStyle(rawValue: UserDefaults.standard.integer(forKey: Self.sectionMarkerStyleDefaultsKey)) {
            self.sectionMarkerStyle = savedMarker
        }
        if UserDefaults.standard.object(forKey: Self.continueAfterWorkoutDefaultsKey) != nil {
            self.continueAfterWorkout = UserDefaults.standard.bool(forKey: Self.continueAfterWorkoutDefaultsKey)
        }
        loadSavedWorkouts()
        setupTrainers()
        selectWorkout(workout, startPlaying: true)
        startClock()
    }

    private static var savedWorkoutsURL: URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = appSupport.appendingPathComponent("Ride", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("saved_workouts.json")
    }

    private func loadSavedWorkouts() {
        guard let url = Self.savedWorkoutsURL,
              let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([Workout].self, from: data) else {
            return
        }
        let existingIDs = Set(workouts.map(\.id))
        let fresh = saved.filter { !existingIDs.contains($0.id) }
        if !fresh.isEmpty {
            workouts.insert(contentsOf: fresh, at: 0)
        }
    }

    private func persistCustomWorkouts() {
        guard let url = Self.savedWorkoutsURL else { return }
        let sampleNames = Set(Workout.sampleLibrary.map(\.name))
        let custom = workouts.filter { !sampleNames.contains($0.name) }
        if let data = try? JSONEncoder().encode(custom) {
            try? data.write(to: url, options: .atomic)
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
            self.trainerState = state
        }
        bluetoothTrainer.onDiscoveredDevicesChange = { [weak self] devices in
            self?.discoveredDevices = devices
        }

        simulatedTrainer.start()
    }

    private func switchTrainerMode() {
        switch trainerMode {
        case .simulator:
            bluetoothTrainer.stop()
            simulatedTrainer.start()
            trainerState = .simulated
            pushERGTarget()
        case .bluetooth:
            simulatedTrainer.stop()
            trainerState = bluetoothTrainer.connectionState
            bluetoothTrainer.startScanning()
        }
    }

    public func scanBluetoothDevices() {
        if trainerMode != .bluetooth {
            trainerMode = .bluetooth
        } else {
            bluetoothTrainer.startScanning()
        }
    }

    public func connectBluetoothDevice(_ device: DiscoveredDevice) {
        bluetoothTrainer.connect(deviceID: device.id)
    }

    public func addAndSelectWorkout(_ workout: Workout, persist: Bool = true) {
        importError = nil
        workouts.removeAll { $0.name == workout.name && $0.category == workout.category }
        workouts.insert(workout, at: 0)
        if persist {
            persistCustomWorkouts()
        }
        selectWorkout(workout, startPlaying: true)
    }

    public func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "ride" else { return }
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

    public func selectWorkout(_ workout: Workout, startPlaying: Bool = true) {
        currentWorkout = workout
        course = CourseGenerator.generate(from: workout)
        courseVersion += 1
        elapsed = 0
        elevationGainedMeters = 0
        isPlaying = startPlaying
        isAutoPaused = false
        zeroPedalDuration = 0
        coastFactor = startPlaying ? 1.0 : 0.0
        lastTickDate = Date()
        updateDerivedState()
        pushERGTarget()
    }

    public func importWorkout(from url: URL) {
        do {
            let workout = try WorkoutParser.parse(url: url, fallbackFTP: ftp)
            addAndSelectWorkout(workout, persist: true)
        } catch {
            importError = error.localizedDescription
        }
    }

    public func togglePlayPause() {
        if isAutoPaused {
            // Clicking Play while auto-paused clears auto-pause and resumes cleanly
            isAutoPaused = false
            isPlaying = true
            zeroPedalDuration = 0
        } else {
            isPlaying.toggle()
            isAutoPaused = false
            zeroPedalDuration = 0
            if !isPlaying {
                coastFactor = 0.0
                if trainerMode == .simulator {
                    currentWatts = 0
                    cadenceRPM = 0
                }
            } else {
                coastFactor = trainerMode == .simulator ? 1.0 : max(coastFactor, 0.25)
            }
        }
        lastTickDate = Date()
        updateDerivedState()
    }

    public func seek(to time: TimeInterval) {
        let maxSeek = continueAfterWorkout ? max(currentWorkout.totalDuration, time) : currentWorkout.totalDuration
        elapsed = max(0, min(maxSeek, time))
        lastTickDate = Date()
        recomputeElevationGain(upTo: min(elapsed, currentWorkout.totalDuration))
        updateDerivedState()
        pushERGTarget()
    }

    public func skipInterval(delta: Int) {
        let targetIdx = max(0, min(currentWorkout.intervals.count - 1, currentIntervalIndex + delta))
        var t: TimeInterval = 0
        for i in 0..<targetIdx {
            t += currentWorkout.intervals[i].duration
        }
        seek(to: t)
    }

    public func adjustIntensity(delta: Double) {
        intensityBias = max(0.70, min(1.30, ((intensityBias + delta) * 100).rounded() / 100))
    }

    public func cyclePlaybackSpeed() {
        switch playbackSpeed {
        case ..<2: playbackSpeed = 4.0
        case ..<8: playbackSpeed = 12.0
        default: playbackSpeed = 1.0
        }
    }

    public func snapSimulatedTelemetryToTarget(cadenceOverride: Double? = nil) {
        let rel = targetWatts / max(1, ftp)
        currentWatts = (targetWatts + 2).rounded()
        cadenceRPM = (cadenceOverride ?? (82.0 + max(0, min(22, (rel - 0.45) * 24.0)))).rounded()
        heartRateBPM = Int((102.0 + max(0, min(80, (rel - 0.35) * 86.0))).rounded())
    }

    public func makeRenderSnapshot(frameDelta: Double) -> RideRenderSnapshot {
        // World clock ALWAYS advances so streams, wind, lupines, wildlife & soaring birds stay alive when paused!
        visualClock += frameDelta
        let effectivelyPaused = isEffectivelyPaused
        // Smooth sub-tick time interpolation so 60/120fps motion is butter-smooth
        let liveElapsed: TimeInterval
        if !effectivelyPaused {
            let dtSinceTick = max(0, min(0.15, Date().timeIntervalSince(lastTickDate)))
            let rawNext = elapsed + dtSinceTick * playbackSpeed * coastFactor
            liveElapsed = continueAfterWorkout ? rawNext : min(currentWorkout.totalDuration, rawNext)
        } else {
            liveElapsed = elapsed
        }
        let s = course.sampleForRide(atElapsed: liveElapsed)
        let effectiveSpeedMS = effectivelyPaused ? 0.0 : (s.speed * coastFactor)
        let effectiveCadence = effectivelyPaused ? 0.0 : cadenceRPM
        return RideRenderSnapshot(
            elapsed: liveElapsed,
            distance: s.distance,
            physicalElevation: s.physicalElevation,
            grade: s.grade,
            speedMS: effectiveSpeedMS,
            targetWatts: targetWatts,
            actualWatts: currentWatts,
            ftp: ftp,
            cadenceRPM: effectiveCadence,
            zone: s.zone,
            style: visualStyle,
            isPaused: effectivelyPaused,
            visualTime: visualClock,
            wildlifeDensity: wildlifeDensity,
            includePrehistoricWildlife: includePrehistoricWildlife,
            sectionMarkerStyle: sectionMarkerStyle,
            intensityBias: intensityBias
        )
    }

    private func startClock() {
        timer?.invalidate()
        lastTickDate = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clockTick()
            }
        }
    }

    private func clockTick() {
        let now = Date()
        let dt = min(0.25, max(0, now.timeIntervalSince(lastTickDate)))
        lastTickDate = now
        advanceClock(dt: dt)
    }

    /// Advances workout timeline & auto-pause / coast-to-stop kinematics by `dt` seconds (exposed for unit tests).
    public func advanceClock(dt: TimeInterval) {
        guard isPlaying else {
            coastFactor = 0.0
            return
        }

        // Auto-pause on live Bluetooth trainer when pedaling stops, with realistic coast-to-stop deceleration
        // and instant auto-resume the moment the rider starts pedaling again!
        if trainerMode == .bluetooth {
            let isPedaling = (cadenceRPM >= 5.0 || currentWatts >= 15.0)
            if isPedaling {
                zeroPedalDuration = 0
                if isAutoPaused {
                    isAutoPaused = false
                }
                coastFactor = min(1.0, coastFactor + dt * 2.4)
            } else {
                zeroPedalDuration += dt
                coastFactor = max(0.0, 1.0 - (zeroPedalDuration / Self.autoPauseDelaySeconds))
                if zeroPedalDuration >= Self.autoPauseDelaySeconds {
                    isAutoPaused = true
                    coastFactor = 0.0
                    updateDerivedState()
                    return
                }
            }
        } else {
            zeroPedalDuration = 0
            isAutoPaused = false
            coastFactor = min(1.0, coastFactor + dt * 3.0)
        }

        let prevSample = course.sampleForRide(atElapsed: elapsed)
        elapsed += dt * playbackSpeed * coastFactor
        if !continueAfterWorkout && elapsed >= currentWorkout.totalDuration {
            elapsed = currentWorkout.totalDuration
            isPlaying = false
            coastFactor = 0.0
        }
        let nextSample = course.sampleForRide(atElapsed: elapsed)
        let dy = nextSample.physicalElevation - prevSample.physicalElevation
        // Ignore single-frame vertical discontinuity if an extended ride wraps past maxSafeLoopTime
        if dy > 0 && dy < 20.0 {
            elevationGainedMeters += dy
        }

        updateDerivedState()
        pushERGTarget()
    }

    public func injectTelemetryForTesting(_ t: TrainerTelemetry) {
        applyTelemetry(t)
    }

    private func applyTelemetry(_ t: TrainerTelemetry) {
        if trainerMode == .simulator && !isPlaying {
            currentWatts = 0
            cadenceRPM = 0
            return
        }
        currentWatts = t.watts
        cadenceRPM = t.cadenceRPM
        if let hr = t.heartRateBPM {
            heartRateBPM = hr
        }
    }

    private func pushERGTarget() {
        let clampedTime = min(elapsed, currentWorkout.totalDuration)
        let watts = currentWorkout.targetWatts(at: clampedTime, ftp: ftp, intensityBias: intensityBias)
        targetWatts = watts
        switch trainerMode {
        case .simulator:
            simulatedTrainer.setTargetERGPower(watts: watts)
        case .bluetooth:
            bluetoothTrainer.setTargetERGPower(watts: watts)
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

    private func updateDerivedState() {
        let sample = course.sampleForRide(atElapsed: elapsed)
        currentGrade = sample.grade
        currentSpeedKmh = isEffectivelyPaused ? 0.0 : (sample.speed * coastFactor * 3.6)

        let maxSafeLoopTime = course.maxSafeRideTime
        if elapsed > maxSafeLoopTime && maxSafeLoopTime > 1.0 {
            let wraps = floor(elapsed / maxSafeLoopTime)
            let loopDist = course.sample(atTime: maxSafeLoopTime).distance
            currentDistanceMeters = wraps * loopDist + sample.distance
        } else {
            currentDistanceMeters = sample.distance
        }

        currentElevationMeters = sample.physicalElevation
        let clampedTime = min(elapsed, currentWorkout.totalDuration)
        targetWatts = currentWorkout.targetWatts(at: clampedTime, ftp: ftp, intensityBias: intensityBias)

        if isExtendedRide {
            let finalFrac = currentWorkout.intervals.last?.endPowerFraction ?? 0.5
            currentZone = PowerZone.from(ftpFraction: finalFrac)
            currentIntervalIndex = max(0, currentWorkout.intervals.count - 1)
            currentIntervalName = "Extended Ride"
            intervalRemaining = extendedRideDuration
            nextIntervalSummary = "Workout complete · Holding final ERG target (\(Int(targetWatts.rounded()))W)"
        } else if let info = currentWorkout.interval(at: elapsed) {
            currentZone = sample.zone
            currentIntervalIndex = info.index
            currentIntervalName = info.interval.name
            intervalRemaining = info.remaining

            if info.index + 1 < currentWorkout.intervals.count {
                let next = currentWorkout.intervals[info.index + 1]
                let nextW = Int((next.startPowerFraction * ftp * intensityBias).rounded())
                let nextGrade = CourseGenerator.grade(forFTPFraction: next.startPowerFraction) * 100
                let sign = nextGrade >= 0 ? "+" : ""
                nextIntervalSummary = "\(next.name) · \(nextW)W · \(sign)\(String(format: "%.1f", nextGrade))%"
            } else {
                nextIntervalSummary = continueAfterWorkout ? "Finish · Continue at Final ERG" : "Finish Line"
            }
        }
    }
}
