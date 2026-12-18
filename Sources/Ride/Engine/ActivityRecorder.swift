import Foundation

// MARK: - Persisted Saved Activity Metadata

public struct SavedActivityRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public let workoutName: String
    public let startedAt: Date
    public let endedAt: Date
    public let timerSeconds: TimeInterval
    public let distanceMeters: Double
    public let ascentMeters: Double
    public let avgWatts: Double?
    public let normalizedPower: Double?
    public let tss: Double?
    public let avgHeartRateBPM: Double?
    public let isSimulated: Bool
    public let fitFileName: String
    public var stravaActivityID: Int64?
    public var stravaUploadedAt: Date?

    public var stravaURL: URL? {
        guard let stravaActivityID else { return nil }
        return URL(string: "https://www.strava.com/activities/\(stravaActivityID)")
    }
}

/// 1 Hz live power trace point plotted over `WorkoutProfileView` at the exact workout timeline position.
public struct PowerTracePoint: Codable, Equatable, Sendable {
    public let workoutTime: TimeInterval
    public let watts: Double

    public init(workoutTime: TimeInterval, watts: Double) {
        self.workoutTime = workoutTime
        self.watts = watts
    }
}

// MARK: - Crash-Recovery Checkpoint

/// Periodic on-disk snapshot of an in-progress ride so a crash, GPU hang, or force-quit
/// never loses recorded power or workout progress.
public struct ActivityRecoveryCheckpoint: Codable, Equatable, Sendable {
    public let version: Int
    public let savedAt: Date
    public let recordingID: UUID
    public let workout: Workout
    public let ftp: Double
    public let intensityBias: Double
    public let ergControlModeRaw: Int
    public let workoutElapsedSeconds: TimeInterval
    public let rideDistanceMeters: Double
    public let elevationGainedMeters: Double
    public let isSimulated: Bool
    public let startTime: Date
    public let lastSampleTimestamp: Date?
    public let lastAltitudeMeters: Double?
    public let liveTimerSeconds: TimeInterval
    public let liveDistanceMeters: Double
    public let liveAscentMeters: Double
    public let samples: [RecordedSample]
    public let completedLaps: [RecordedLap]
    public let timerEvents: [RecordedTimerEvent]
    public let currentLapIndex: Int?
    public let currentLapName: String
    public let currentLapStartTime: Date?
    public let currentLapStartSampleIndex: Int
    public let currentLapStartDistanceMeters: Double
    public let currentLapStartAscentMeters: Double
    public let currentLapTimerSeconds: TimeInterval
    public let powerTrace: [PowerTracePoint]?
    public let riderWeightKg: Double?
    public let drivetrainPresetRaw: String?

    public init(
        version: Int,
        savedAt: Date,
        recordingID: UUID,
        workout: Workout,
        ftp: Double,
        intensityBias: Double,
        ergControlModeRaw: Int,
        workoutElapsedSeconds: TimeInterval,
        rideDistanceMeters: Double,
        elevationGainedMeters: Double,
        isSimulated: Bool,
        startTime: Date,
        lastSampleTimestamp: Date?,
        lastAltitudeMeters: Double?,
        liveTimerSeconds: TimeInterval,
        liveDistanceMeters: Double,
        liveAscentMeters: Double,
        samples: [RecordedSample],
        completedLaps: [RecordedLap],
        timerEvents: [RecordedTimerEvent],
        currentLapIndex: Int?,
        currentLapName: String,
        currentLapStartTime: Date?,
        currentLapStartSampleIndex: Int,
        currentLapStartDistanceMeters: Double,
        currentLapStartAscentMeters: Double,
        currentLapTimerSeconds: TimeInterval,
        powerTrace: [PowerTracePoint]? = nil,
        riderWeightKg: Double? = nil,
        drivetrainPresetRaw: String? = nil
    ) {
        self.version = version
        self.savedAt = savedAt
        self.recordingID = recordingID
        self.workout = workout
        self.ftp = ftp
        self.intensityBias = intensityBias
        self.ergControlModeRaw = ergControlModeRaw
        self.workoutElapsedSeconds = workoutElapsedSeconds
        self.rideDistanceMeters = rideDistanceMeters
        self.elevationGainedMeters = elevationGainedMeters
        self.isSimulated = isSimulated
        self.startTime = startTime
        self.lastSampleTimestamp = lastSampleTimestamp
        self.lastAltitudeMeters = lastAltitudeMeters
        self.liveTimerSeconds = liveTimerSeconds
        self.liveDistanceMeters = liveDistanceMeters
        self.liveAscentMeters = liveAscentMeters
        self.samples = samples
        self.completedLaps = completedLaps
        self.timerEvents = timerEvents
        self.currentLapIndex = currentLapIndex
        self.currentLapName = currentLapName
        self.currentLapStartTime = currentLapStartTime
        self.currentLapStartSampleIndex = currentLapStartSampleIndex
        self.currentLapStartDistanceMeters = currentLapStartDistanceMeters
        self.currentLapStartAscentMeters = currentLapStartAscentMeters
        self.currentLapTimerSeconds = currentLapTimerSeconds
        self.powerTrace = powerTrace
        self.riderWeightKg = riderWeightKg
        self.drivetrainPresetRaw = drivetrainPresetRaw
    }

    public var summary: RecordedActivitySummary {
        let effectiveEnd = max(savedAt, samples.last?.timestamp ?? startTime)
        return RecordedActivity.summarize(
            samples: samples,
            startTime: startTime,
            endTime: effectiveEnd,
            timerSeconds: liveTimerSeconds,
            ftp: ftp,
            totalDistanceOverride: liveDistanceMeters,
            totalAscentOverride: liveAscentMeters
        )
    }

    public func asRecordedActivity() -> RecordedActivity? {
        guard !samples.isEmpty else { return nil }
        let effectiveEnd = max(savedAt, samples.last?.timestamp ?? startTime)
        var allLaps = completedLaps
        if let lapStart = currentLapStartTime, currentLapTimerSeconds > 0 {
            let slice = currentLapStartSampleIndex < samples.count
                ? Array(samples[currentLapStartSampleIndex..<samples.count])
                : []
            let lapDistance = max(0.0, liveDistanceMeters - currentLapStartDistanceMeters)
            let lapAscent = max(0.0, liveAscentMeters - currentLapStartAscentMeters)
            let lapEnd = max(effectiveEnd, slice.last?.timestamp ?? effectiveEnd)
            let lapSummary = RecordedActivity.summarize(
                samples: slice,
                startTime: lapStart,
                endTime: lapEnd,
                timerSeconds: currentLapTimerSeconds,
                ftp: ftp,
                totalDistanceOverride: lapDistance,
                totalAscentOverride: lapAscent
            )
            allLaps.append(RecordedLap(
                name: currentLapName.isEmpty ? "Lap \(completedLaps.count + 1)" : currentLapName,
                startTime: lapStart,
                endTime: lapEnd,
                timerSeconds: currentLapTimerSeconds,
                distanceMeters: lapDistance,
                ascentMeters: lapAscent,
                avgWatts: lapSummary.avgWatts,
                maxWatts: lapSummary.maxWatts,
                avgCadenceRPM: lapSummary.avgCadenceRPM,
                maxCadenceRPM: lapSummary.maxCadenceRPM,
                avgHeartRateBPM: lapSummary.avgHeartRateBPM,
                maxHeartRateBPM: lapSummary.maxHeartRateBPM,
                avgSpeedMS: lapSummary.avgSpeedMS,
                maxSpeedMS: lapSummary.maxSpeedMS
            ))
        }

        var events = timerEvents
        if events.last?.kind != .stop {
            events.append(RecordedTimerEvent(timestamp: effectiveEnd, kind: .stop))
        }

        return RecordedActivity(
            id: recordingID,
            workoutName: workout.name,
            ftp: ftp,
            isSimulated: isSimulated,
            startTime: startTime,
            endTime: effectiveEnd,
            samples: samples,
            laps: allLaps,
            timerEvents: events,
            summary: summary
        )
    }
}

private final class CheckpointFileStore: @unchecked Sendable {
    let fileURL: URL
    private let queue = DispatchQueue(label: "com.ride.activity.checkpoint", qos: .utility)
    private let lock = NSLock()
    private var generation: UInt64 = 0

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    private func nextGeneration() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        generation &+= 1
        return generation
    }

    private func isCurrent(_ gen: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generation == gen
    }

    func scheduleWrite(_ checkpoint: ActivityRecoveryCheckpoint) {
        let gen = nextGeneration()
        let url = fileURL
        queue.async { [weak self] in
            guard let self, self.isCurrent(gen) else { return }
            let encoder = JSONEncoder()
            guard let data = try? encoder.encode(checkpoint) else { return }
            guard self.isCurrent(gen) else { return }
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    func writeSync(_ checkpoint: ActivityRecoveryCheckpoint) {
        let gen = nextGeneration()
        let url = fileURL
        queue.sync {
            guard self.isCurrent(gen) else { return }
            let encoder = JSONEncoder()
            guard let data = try? encoder.encode(checkpoint) else { return }
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    func clear(sync: Bool) {
        _ = nextGeneration()
        let url = fileURL
        let work = {
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        if sync {
            queue.sync(execute: work)
        } else {
            queue.async(execute: work)
        }
    }
}

// MARK: - Live 1 Hz Ride Activity Recorder & Local/.fit History Store

@MainActor
public final class ActivityRecorder: ObservableObject {
    @Published public private(set) var isRecording: Bool = false
    @Published public private(set) var isTimerPaused: Bool = false
    @Published public private(set) var recordedSeconds: TimeInterval = 0
    @Published public private(set) var recordedSampleCount: Int = 0
    @Published public private(set) var recordedDistanceMeters: Double = 0
    @Published public private(set) var recordedAscentMeters: Double = 0
    @Published public private(set) var savedActivities: [SavedActivityRecord] = []
    /// Live 1 Hz actual-power trace aligned to the workout timeline for `WorkoutProfileView` overlay.
    @Published public private(set) var livePowerTrace: [PowerTracePoint] = []
    /// Non-nil on launch if a previous ride left an unsaved on-disk recovery checkpoint.
    @Published public private(set) var pendingRecoveryCheckpoint: ActivityRecoveryCheckpoint? = nil

    /// Minimum active recording duration before offering the top-bar "Finish" button.
    public static let minimumFinishableSeconds: TimeInterval = 5.0
    /// Periodic interval (seconds of active riding) between background crash-recovery checkpoints.
    public static let checkpointIntervalSeconds: TimeInterval = 20.0

    public var canFinishRide: Bool {
        isRecording && liveTimerSeconds >= Self.minimumFinishableSeconds && !samples.isEmpty
    }

    public var isCurrentSessionSimulated: Bool {
        isSimulatedSession
    }

    public let activitiesDirectory: URL
    public let recoveryCheckpointURL: URL
    private let iCloudMirrorDirectory: URL?
    private let indexFileURL: URL
    private let checkpointStore: CheckpointFileStore

    // Live in-progress recording buffers (updated at 20 Hz internally, published to UI at 1 Hz)
    private var recordingID: UUID = UUID()
    private var workoutName: String = ""
    private var isSimulatedSession: Bool = false
    private var startTime: Date?
    private var lastSampleTimestamp: Date?
    private var lastAltitudeMeters: Double?
    private var sampleAccumulatedTime: TimeInterval = 0
    private var liveTimerSeconds: TimeInterval = 0
    private var liveDistanceMeters: Double = 0
    private var liveAscentMeters: Double = 0
    private var samples: [RecordedSample] = []
    private var completedLaps: [RecordedLap] = []
    private var timerEvents: [RecordedTimerEvent] = []

    // Current open lap tracking (with exact distance/ascent baselines so lap totals match session totals)
    private var currentLapIndex: Int?
    private var currentLapName: String = ""
    private var currentLapStartTime: Date?
    private var currentLapStartSampleIndex: Int = 0
    private var currentLapStartDistanceMeters: Double = 0
    private var currentLapStartAscentMeters: Double = 0
    private var currentLapTimerSeconds: TimeInterval = 0

    public init(
        activitiesDirectory: URL? = nil,
        iCloudMirrorDirectory: URL? = ActivityRecorder.defaultICloudActivitiesDirectory()
    ) {
        if let activitiesDirectory {
            self.activitiesDirectory = activitiesDirectory
        } else {
            self.activitiesDirectory = Self.defaultActivitiesDirectory()
        }
        self.iCloudMirrorDirectory = iCloudMirrorDirectory
        self.indexFileURL = self.activitiesDirectory.appendingPathComponent("activities_index.json", isDirectory: false)
        self.recoveryCheckpointURL = self.activitiesDirectory.appendingPathComponent("in_progress_recovery.json", isDirectory: false)
        self.checkpointStore = CheckpointFileStore(fileURL: self.recoveryCheckpointURL)
        // Only load if an index or recovery checkpoint already exists; avoid creating Application Support dirs lazily in tests.
        loadIndex()
        loadPendingRecoveryCheckpoint()
    }

    nonisolated public static func defaultActivitiesDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Ride", isDirectory: true)
            .appendingPathComponent("Activities", isDirectory: true)
    }

    nonisolated public static func defaultICloudActivitiesDirectory(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Mobile Documents", isDirectory: true)
            .appendingPathComponent("com~apple~CloudDocs", isDirectory: true)
            .appendingPathComponent("RideActivities", isDirectory: true)
    }

    public func fitFileURL(for record: SavedActivityRecord) -> URL {
        activitiesDirectory.appendingPathComponent(record.fitFileName, isDirectory: false)
    }

    /// Feeds live telemetry from `RideEngine` at 20 Hz (or test steps).
    /// Accumulates distance/time internally at full rate and emits 1 Hz FIT samples & UI updates.
    public func ingestTick(
        now: Date = Date(),
        dt: TimeInterval,
        isActive: Bool,
        isSimulated: Bool,
        workoutName: String,
        intervalIndex: Int,
        intervalName: String,
        watts: Double,
        cadenceRPM: Double,
        heartRateBPM: Int?,
        speedMS: Double,
        altitudeMeters: Double,
        grade: Double,
        workoutTime: TimeInterval? = nil
    ) {
        guard dt > 0 else { return }

        if !isActive {
            if isRecording && !isTimerPaused {
                isTimerPaused = true
                // Ensure stop event is never timestamped earlier than the last emitted sample.
                let stopTS = max(now, lastSampleTimestamp ?? now)
                timerEvents.append(RecordedTimerEvent(timestamp: stopTS, kind: .stop))
                syncPublishedCounters()
            }
            return
        }

        // First active tick begins the recording session.
        if !isRecording {
            recordingID = UUID()
            self.workoutName = workoutName
            self.isSimulatedSession = isSimulated
            self.startTime = now
            self.lastSampleTimestamp = nil
            self.lastAltitudeMeters = altitudeMeters
            self.sampleAccumulatedTime = 1.0 // emit sample immediately on first active tick
            self.liveTimerSeconds = 0
            self.liveDistanceMeters = 0
            self.liveAscentMeters = 0
            self.samples = []
            self.livePowerTrace = []
            self.completedLaps = []
            self.timerEvents = [RecordedTimerEvent(timestamp: now, kind: .start)]
            self.currentLapIndex = intervalIndex
            self.currentLapName = intervalName
            self.currentLapStartTime = now
            self.currentLapStartSampleIndex = 0
            self.currentLapStartDistanceMeters = 0
            self.currentLapStartAscentMeters = 0
            self.currentLapTimerSeconds = 0
            self.isRecording = true
            self.isTimerPaused = false
            syncPublishedCounters()
        } else if isTimerPaused {
            isTimerPaused = false
            let resumeTS = max(now, timerEvents.last?.timestamp ?? now)
            timerEvents.append(RecordedTimerEvent(timestamp: resumeTS, kind: .start))
        }

        // If interval index changed, finalize the previous lap and open a new one from the exact current baseline.
        if let activeIdx = currentLapIndex, activeIdx != intervalIndex {
            let boundaryTS = max(now, lastSampleTimestamp ?? now)
            closeCurrentLap(endTime: boundaryTS)
            currentLapIndex = intervalIndex
            currentLapName = intervalName
            currentLapStartTime = boundaryTS
            currentLapStartSampleIndex = samples.count
            currentLapStartDistanceMeters = liveDistanceMeters
            currentLapStartAscentMeters = liveAscentMeters
            currentLapTimerSeconds = 0
        }

        let clampedSpeed = max(0.0, speedMS)
        liveTimerSeconds += dt
        currentLapTimerSeconds += dt
        liveDistanceMeters += clampedSpeed * dt

        if let prevAlt = lastAltitudeMeters {
            let dy = altitudeMeters - prevAlt
            if dy > 0 && dy < 20.0 {
                liveAscentMeters += dy
            }
        }
        lastAltitudeMeters = altitudeMeters

        sampleAccumulatedTime += dt
        if sampleAccumulatedTime >= 1.0 {
            sampleAccumulatedTime = sampleAccumulatedTime.truncatingRemainder(dividingBy: 1.0)
            let sampleTS: Date
            if let prev = lastSampleTimestamp {
                // Ensure integer FIT timestamps strictly increase by >= 1s even under jitter.
                let minNext = prev.addingTimeInterval(1.0)
                sampleTS = now >= minNext ? now : minNext
            } else {
                sampleTS = now
            }
            lastSampleTimestamp = sampleTS

            let sample = RecordedSample(
                timestamp: sampleTS,
                elapsedSeconds: liveTimerSeconds,
                watts: max(0.0, watts),
                cadenceRPM: max(0.0, cadenceRPM),
                heartRateBPM: heartRateBPM,
                speedMS: clampedSpeed,
                distanceMeters: liveDistanceMeters,
                altitudeMeters: altitudeMeters,
                grade: grade
            )
            samples.append(sample)
            livePowerTrace.append(PowerTracePoint(
                workoutTime: max(0.0, workoutTime ?? liveTimerSeconds),
                watts: max(0.0, watts)
            ))
            syncPublishedCounters()
        }
    }

    /// Creates a complete `RecordedActivity` snapshot of the current ride without discarding live buffers,
    /// allowing the rider to inspect the summary and either Save/Upload, Discard, or Keep Riding.
    public func makeSnapshot(workoutName: String, ftp: Double, now: Date = Date()) -> RecordedActivity? {
        guard isRecording, let startTime, !samples.isEmpty else { return nil }
        let effectiveEnd = max(now, samples.last?.timestamp ?? now)

        var allLaps = completedLaps
        if let openLap = buildOpenLapSnapshot(endTime: effectiveEnd) {
            allLaps.append(openLap)
        }

        var events = timerEvents
        if events.last?.kind != .stop {
            events.append(RecordedTimerEvent(timestamp: effectiveEnd, kind: .stop))
        }

        let summary = RecordedActivity.summarize(
            samples: samples,
            startTime: startTime,
            endTime: effectiveEnd,
            timerSeconds: liveTimerSeconds,
            ftp: ftp,
            totalDistanceOverride: liveDistanceMeters,
            totalAscentOverride: liveAscentMeters
        )

        return RecordedActivity(
            id: recordingID,
            workoutName: workoutName.isEmpty ? self.workoutName : workoutName,
            ftp: ftp,
            isSimulated: isSimulatedSession,
            startTime: startTime,
            endTime: effectiveEnd,
            samples: samples,
            laps: allLaps,
            timerEvents: events,
            summary: summary
        )
    }

    /// Discards the active in-progress recording buffers cleanly.
    /// Does not disturb a `pendingRecoveryCheckpoint` from an earlier crashed session if no live recording was active.
    public func discardCurrentRecording() {
        let hadActiveRecording = isRecording
        isRecording = false
        isTimerPaused = false
        liveTimerSeconds = 0
        liveDistanceMeters = 0
        liveAscentMeters = 0
        startTime = nil
        lastSampleTimestamp = nil
        lastAltitudeMeters = nil
        sampleAccumulatedTime = 0
        samples = []
        livePowerTrace = []
        completedLaps = []
        timerEvents = []
        currentLapIndex = nil
        currentLapName = ""
        currentLapStartTime = nil
        currentLapStartSampleIndex = 0
        currentLapStartDistanceMeters = 0
        currentLapStartAscentMeters = 0
        currentLapTimerSeconds = 0
        syncPublishedCounters()
        if hadActiveRecording && pendingRecoveryCheckpoint == nil {
            checkpointStore.clear(sync: true)
        }
    }

    /// Updates the baseline altitude without accruing ascent when course geometry is rebuilt mid-ride.
    public func rebaseAltitude(to altitudeMeters: Double) {
        guard isRecording, lastAltitudeMeters != nil, altitudeMeters.isFinite else { return }
        lastAltitudeMeters = altitudeMeters
    }

    /// Captures the full in-progress recording + workout position as a crash-recovery checkpoint.
    public func makeRecoveryCheckpoint(
        workout: Workout,
        ftp: Double,
        intensityBias: Double,
        ergControlModeRaw: Int,
        workoutElapsedSeconds: TimeInterval,
        rideDistanceMeters: Double,
        elevationGainedMeters: Double,
        riderWeightKg: Double? = nil,
        drivetrainPresetRaw: String? = nil,
        now: Date = Date(),
        allowSimulated: Bool = false
    ) -> ActivityRecoveryCheckpoint? {
        guard isRecording,
              let startTime,
              liveTimerSeconds >= Self.minimumFinishableSeconds,
              !samples.isEmpty else {
            return nil
        }
        if isSimulatedSession && !allowSimulated {
            return nil
        }
        return ActivityRecoveryCheckpoint(
            version: 1,
            savedAt: now,
            recordingID: recordingID,
            workout: workout,
            ftp: ftp,
            intensityBias: intensityBias,
            ergControlModeRaw: ergControlModeRaw,
            workoutElapsedSeconds: workoutElapsedSeconds,
            rideDistanceMeters: rideDistanceMeters,
            elevationGainedMeters: elevationGainedMeters,
            isSimulated: isSimulatedSession,
            startTime: startTime,
            lastSampleTimestamp: lastSampleTimestamp,
            lastAltitudeMeters: lastAltitudeMeters,
            liveTimerSeconds: liveTimerSeconds,
            liveDistanceMeters: liveDistanceMeters,
            liveAscentMeters: liveAscentMeters,
            samples: samples,
            completedLaps: completedLaps,
            timerEvents: timerEvents,
            currentLapIndex: currentLapIndex,
            currentLapName: currentLapName,
            currentLapStartTime: currentLapStartTime,
            currentLapStartSampleIndex: currentLapStartSampleIndex,
            currentLapStartDistanceMeters: currentLapStartDistanceMeters,
            currentLapStartAscentMeters: currentLapStartAscentMeters,
            currentLapTimerSeconds: currentLapTimerSeconds,
            powerTrace: livePowerTrace,
            riderWeightKg: riderWeightKg,
            drivetrainPresetRaw: drivetrainPresetRaw
        )
    }

    /// Persists an in-progress checkpoint atomically (asynchronously on a background serial queue by default).
    /// If an unacknowledged crash checkpoint from an earlier session is still pending, auto-saves it to `.fit` first
    /// so starting a brand-new ride can never overwrite an earlier crashed ride.
    public func writeRecoveryCheckpoint(_ checkpoint: ActivityRecoveryCheckpoint, sync: Bool = false) {
        if let prior = pendingRecoveryCheckpoint, prior.recordingID != checkpoint.recordingID {
            if let priorActivity = prior.asRecordedActivity() {
                _ = try? saveActivity(priorActivity, title: "\(prior.workout.name) (Recovered)")
            }
            pendingRecoveryCheckpoint = nil
        }
        if sync {
            checkpointStore.writeSync(checkpoint)
        } else {
            checkpointStore.scheduleWrite(checkpoint)
        }
    }

    /// Restores live in-progress recording buffers from a crash-recovery checkpoint so the rider can continue
    /// pedaling into one seamless `.fit` activity (recording the crash gap cleanly as a timer pause).
    public func restoreFromCheckpoint(_ checkpoint: ActivityRecoveryCheckpoint) {
        recordingID = checkpoint.recordingID
        workoutName = checkpoint.workout.name
        isSimulatedSession = checkpoint.isSimulated
        startTime = checkpoint.startTime
        lastSampleTimestamp = checkpoint.lastSampleTimestamp ?? checkpoint.samples.last?.timestamp
        lastAltitudeMeters = checkpoint.lastAltitudeMeters ?? checkpoint.samples.last?.altitudeMeters
        sampleAccumulatedTime = 0
        liveTimerSeconds = checkpoint.liveTimerSeconds
        liveDistanceMeters = checkpoint.liveDistanceMeters
        liveAscentMeters = checkpoint.liveAscentMeters
        samples = checkpoint.samples
        livePowerTrace = checkpoint.powerTrace ?? checkpoint.samples.map {
            PowerTracePoint(workoutTime: $0.elapsedSeconds, watts: $0.watts)
        }
        completedLaps = checkpoint.completedLaps

        var events = checkpoint.timerEvents
        if events.last?.kind != .stop {
            let stopTS = max(checkpoint.savedAt, lastSampleTimestamp ?? checkpoint.startTime)
            events.append(RecordedTimerEvent(timestamp: stopTS, kind: .stop))
        }
        timerEvents = events

        currentLapIndex = checkpoint.currentLapIndex
        currentLapName = checkpoint.currentLapName
        currentLapStartTime = checkpoint.currentLapStartTime
        currentLapStartSampleIndex = min(checkpoint.currentLapStartSampleIndex, samples.count)
        currentLapStartDistanceMeters = checkpoint.currentLapStartDistanceMeters
        currentLapStartAscentMeters = checkpoint.currentLapStartAscentMeters
        currentLapTimerSeconds = checkpoint.currentLapTimerSeconds

        isRecording = true
        isTimerPaused = true
        pendingRecoveryCheckpoint = nil
        syncPublishedCounters()
    }

    /// Dismisses and removes an unacknowledged recovery checkpoint from disk.
    public func discardPendingRecoveryCheckpoint() {
        pendingRecoveryCheckpoint = nil
        checkpointStore.clear(sync: true)
    }

    /// Encodes `activity` to `.fit`, writes it atomically to `activitiesDirectory` (plus mirrors to
    /// iCloud Drive/RideActivities if iCloud Drive is enabled), and records it in `savedActivities`.
    public func saveActivity(
        _ activity: RecordedActivity, title: String, perceivedExertion: Int? = nil
    ) throws -> SavedActivityRecord {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? activity.workoutName : cleanTitle

        let fitData = FITActivityEncoder.encode(activity: activity, perceivedExertion: perceivedExertion)
        let fileName = Self.makeFITFileName(date: activity.startTime, title: finalTitle)

        try FileManager.default.createDirectory(at: activitiesDirectory, withIntermediateDirectories: true)
        let destURL = activitiesDirectory.appendingPathComponent(fileName, isDirectory: false)
        try fitData.write(to: destURL, options: .atomic)

        // Best-effort mirror to iCloud Drive/RideActivities if iCloud Drive is active on this Mac.
        if let mirrorDir = iCloudMirrorDirectory {
            let iCloudParent = mirrorDir.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: iCloudParent.path) {
                try? FileManager.default.createDirectory(at: mirrorDir, withIntermediateDirectories: true)
                let mirrorURL = mirrorDir.appendingPathComponent(fileName, isDirectory: false)
                try? fitData.write(to: mirrorURL, options: .atomic)
            }
        }

        let record = SavedActivityRecord(
            id: activity.id,
            title: finalTitle,
            workoutName: activity.workoutName,
            startedAt: activity.startTime,
            endedAt: activity.endTime,
            timerSeconds: activity.summary.timerSeconds,
            distanceMeters: activity.summary.distanceMeters,
            ascentMeters: activity.summary.ascentMeters,
            avgWatts: activity.summary.avgWatts,
            normalizedPower: activity.summary.normalizedPower,
            tss: activity.summary.tss,
            avgHeartRateBPM: activity.summary.avgHeartRateBPM,
            isSimulated: activity.isSimulated,
            fitFileName: fileName,
            stravaActivityID: nil,
            stravaUploadedAt: nil
        )

        savedActivities.removeAll { $0.id == record.id }
        savedActivities.insert(record, at: 0)
        if savedActivities.count > 200 {
            savedActivities = Array(savedActivities.prefix(200))
        }
        persistIndex()
        if activity.id == recordingID || activity.id == pendingRecoveryCheckpoint?.recordingID {
            if activity.id == pendingRecoveryCheckpoint?.recordingID {
                pendingRecoveryCheckpoint = nil
            }
            checkpointStore.clear(sync: true)
        }
        return record
    }

    public func markUploadedToStrava(activityID: UUID, stravaActivityID: Int64) {
        guard let idx = savedActivities.firstIndex(where: { $0.id == activityID }) else { return }
        savedActivities[idx].stravaActivityID = stravaActivityID
        savedActivities[idx].stravaUploadedAt = Date()
        persistIndex()
    }

    public func updateTitle(activityID: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = savedActivities.firstIndex(where: { $0.id == activityID }) else { return }
        savedActivities[idx].title = trimmed
        persistIndex()
    }

    // MARK: - Private Helpers

    private func syncPublishedCounters() {
        recordedSeconds = liveTimerSeconds
        recordedDistanceMeters = liveDistanceMeters
        recordedAscentMeters = liveAscentMeters
        recordedSampleCount = samples.count
    }

    private func closeCurrentLap(endTime: Date) {
        guard let lap = buildOpenLapSnapshot(endTime: endTime) else { return }
        completedLaps.append(lap)
    }

    private func buildOpenLapSnapshot(endTime: Date) -> RecordedLap? {
        guard let lapStart = currentLapStartTime, currentLapTimerSeconds > 0 else {
            return nil
        }
        let slice = currentLapStartSampleIndex < samples.count
            ? Array(samples[currentLapStartSampleIndex..<samples.count])
            : []

        let lapDistance = max(0.0, liveDistanceMeters - currentLapStartDistanceMeters)
        let lapAscent = max(0.0, liveAscentMeters - currentLapStartAscentMeters)
        let lapEnd = max(endTime, slice.last?.timestamp ?? endTime)

        let lapSummary = RecordedActivity.summarize(
            samples: slice,
            startTime: lapStart,
            endTime: lapEnd,
            timerSeconds: currentLapTimerSeconds,
            ftp: 260,
            totalDistanceOverride: lapDistance,
            totalAscentOverride: lapAscent
        )

        return RecordedLap(
            name: currentLapName.isEmpty ? "Lap \(completedLaps.count + 1)" : currentLapName,
            startTime: lapStart,
            endTime: lapEnd,
            timerSeconds: currentLapTimerSeconds,
            distanceMeters: lapDistance,
            ascentMeters: lapAscent,
            avgWatts: lapSummary.avgWatts,
            maxWatts: lapSummary.maxWatts,
            avgCadenceRPM: lapSummary.avgCadenceRPM,
            maxCadenceRPM: lapSummary.maxCadenceRPM,
            avgHeartRateBPM: lapSummary.avgHeartRateBPM,
            maxHeartRateBPM: lapSummary.maxHeartRateBPM,
            avgSpeedMS: lapSummary.avgSpeedMS,
            maxSpeedMS: lapSummary.maxSpeedMS
        )
    }

    nonisolated public static func makeFITFileName(date: Date, title: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = formatter.string(from: date)

        let asciiSafe = title
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: " ", with: "-")
        let slugChars: [Character] = asciiSafe.unicodeScalars.map { scalar in
            let v = scalar.value
            let isASCIIAlnum = (v >= 48 && v <= 57) || (v >= 65 && v <= 90) || (v >= 97 && v <= 122)
            if isASCIIAlnum || scalar == "-" || scalar == "_" {
                return Character(scalar)
            }
            return "-"
        }
        let collapsed = String(slugChars)
            .split(separator: "-")
            .joined(separator: "-")
            .prefix(48)
        let safeSlug = collapsed.isEmpty ? "Ride" : String(collapsed)
        return "\(stamp)_\(safeSlug).fit"
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexFileURL),
              let decoded = try? JSONDecoder().decode([SavedActivityRecord].self, from: data) else {
            return
        }
        savedActivities = decoded
    }

    private func loadPendingRecoveryCheckpoint() {
        guard let data = try? Data(contentsOf: recoveryCheckpointURL),
              let decoded = try? JSONDecoder().decode(ActivityRecoveryCheckpoint.self, from: data),
              !decoded.samples.isEmpty,
              decoded.liveTimerSeconds >= Self.minimumFinishableSeconds else {
            return
        }
        pendingRecoveryCheckpoint = decoded
    }

    private func persistIndex() {
        try? FileManager.default.createDirectory(at: activitiesDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(savedActivities) else { return }
        try? data.write(to: indexFileURL, options: .atomic)
    }
}
