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
    public var photoFileName: String?
    /// True for `.fit` files encoded with `VirtualIslandRoute` GPS coordinates and `sub_sport = 58`.
    /// Legacy records decoded as `nil` upload with `trainer = true` so Strava classifies them as indoor rides.
    public var hasVirtualGPS: Bool?
    public var stravaActivityID: Int64?
    public var stravaUploadedAt: Date?

    public var stravaURL: URL? {
        guard let stravaActivityID else { return nil }
        return URL(string: "https://www.strava.com/activities/\(stravaActivityID)")
    }

    public var stravaEditURL: URL? {
        guard let stravaActivityID else { return nil }
        return URL(string: "https://www.strava.com/activities/\(stravaActivityID)/edit")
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

    /// Minimum active recording duration before offering the top-bar "Finish" button.
    public static let minimumFinishableSeconds: TimeInterval = 5.0

    public var canFinishRide: Bool {
        isRecording && liveTimerSeconds >= Self.minimumFinishableSeconds && !samples.isEmpty
    }

    public var isCurrentSessionSimulated: Bool {
        isSimulatedSession
    }

    public let activitiesDirectory: URL
    private let iCloudMirrorDirectory: URL?
    private let indexFileURL: URL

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
        // Only load if an index already exists; avoid creating Application Support dirs lazily in tests.
        loadIndex()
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

    public func photoFileURL(for record: SavedActivityRecord) -> URL? {
        guard let name = record.photoFileName, !name.isEmpty else { return nil }
        return activitiesDirectory.appendingPathComponent(name, isDirectory: false)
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
        grade: Double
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
    public func discardCurrentRecording() {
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
    }

    /// Encodes `activity` to `.fit`, writes it atomically to `activitiesDirectory` (plus mirrors to
    /// iCloud Drive/RideActivities if iCloud Drive is enabled), optionally saves a rider-free wildlife
    /// postcard `.jpg` alongside it, and records it in `savedActivities`.
    public func saveActivity(
        _ activity: RecordedActivity,
        title: String,
        postcardJPEGData: Data? = nil
    ) throws -> SavedActivityRecord {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? activity.workoutName : cleanTitle

        let fitData = FITActivityEncoder.encode(activity: activity)
        let fileName = Self.makeFITFileName(date: activity.startTime, title: finalTitle)

        try FileManager.default.createDirectory(at: activitiesDirectory, withIntermediateDirectories: true)
        let destURL = activitiesDirectory.appendingPathComponent(fileName, isDirectory: false)
        try fitData.write(to: destURL, options: .atomic)

        var photoFileName: String? = nil
        if let postcardJPEGData, !postcardJPEGData.isEmpty {
            let jpgName = (fileName as NSString).deletingPathExtension + ".jpg"
            let jpgURL = activitiesDirectory.appendingPathComponent(jpgName, isDirectory: false)
            if (try? postcardJPEGData.write(to: jpgURL, options: .atomic)) != nil {
                photoFileName = jpgName
            }
        }

        // Best-effort mirror to iCloud Drive/RideActivities if iCloud Drive is active on this Mac.
        if let mirrorDir = iCloudMirrorDirectory {
            let iCloudParent = mirrorDir.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: iCloudParent.path) {
                try? FileManager.default.createDirectory(at: mirrorDir, withIntermediateDirectories: true)
                let mirrorURL = mirrorDir.appendingPathComponent(fileName, isDirectory: false)
                try? fitData.write(to: mirrorURL, options: .atomic)
                if let photoFileName, let postcardJPEGData {
                    let mirrorPhotoURL = mirrorDir.appendingPathComponent(photoFileName, isDirectory: false)
                    try? postcardJPEGData.write(to: mirrorPhotoURL, options: .atomic)
                }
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
            photoFileName: photoFileName,
            hasVirtualGPS: true,
            stravaActivityID: nil,
            stravaUploadedAt: nil
        )

        savedActivities.removeAll { $0.id == record.id }
        savedActivities.insert(record, at: 0)
        if savedActivities.count > 200 {
            savedActivities = Array(savedActivities.prefix(200))
        }
        persistIndex()
        return record
    }

    /// Saves or replaces the wildlife postcard `.jpg` for an already-saved activity record.
    @discardableResult
    public func savePostcardJPEGData(_ jpegData: Data, for activityID: UUID) -> URL? {
        guard !jpegData.isEmpty,
              let idx = savedActivities.firstIndex(where: { $0.id == activityID }) else {
            return nil
        }
        let record = savedActivities[idx]
        let jpgName = (record.fitFileName as NSString).deletingPathExtension + ".jpg"
        try? FileManager.default.createDirectory(at: activitiesDirectory, withIntermediateDirectories: true)
        let jpgURL = activitiesDirectory.appendingPathComponent(jpgName, isDirectory: false)
        guard (try? jpegData.write(to: jpgURL, options: .atomic)) != nil else {
            return nil
        }
        if let mirrorDir = iCloudMirrorDirectory {
            let iCloudParent = mirrorDir.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: iCloudParent.path) {
                try? FileManager.default.createDirectory(at: mirrorDir, withIntermediateDirectories: true)
                try? jpegData.write(to: mirrorDir.appendingPathComponent(jpgName, isDirectory: false), options: .atomic)
            }
        }
        savedActivities[idx].photoFileName = jpgName
        persistIndex()
        return jpgURL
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

    private func persistIndex() {
        try? FileManager.default.createDirectory(at: activitiesDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(savedActivities) else { return }
        try? data.write(to: indexFileURL, options: .atomic)
    }
}
