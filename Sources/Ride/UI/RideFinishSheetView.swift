import AppKit
import SwiftUI

/// Summary, rider-free wildlife postcard, `.fit` export (with Virtual Ride GPS map on
/// "The Land That Time Forgot"), and direct Strava upload sheet shown when finishing a ride.
public struct RideFinishSheetView: View {
    @ObservedObject var engine: RideEngine
    @ObservedObject var strava: StravaUploader
    var onOpenStravaSetup: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var activity: RecordedActivity?
    @State private var rideTitle: String = ""
    @State private var rideDescription: String = ""
    @State private var savedRecord: SavedActivityRecord?
    @State private var saveError: String?
    @State private var showDiscardConfirm = false
    @State private var wasPlayingBeforeSheet = false

    // Rider-free wildlife postcard state
    @State private var postcardRenderer = RidePostcardRenderer()
    @State private var postcardShots: [WildlifePostcardShot] = []
    @State private var currentShotIndex: Int = 0
    @State private var postcardImage: NSImage?
    @State private var isRenderingPostcard: Bool = false
    @State private var postcardFailed: Bool = false
    @State private var copiedPhotoFeedback: Bool = false
    @State private var postcardTask: Task<Void, Never>?

    public init(
        engine: RideEngine,
        strava: StravaUploader,
        onOpenStravaSetup: @escaping () -> Void = {}
    ) {
        self.engine = engine
        self.strava = strava
        self.onOpenStravaSetup = onOpenStravaSetup
    }

    private var currentShot: WildlifePostcardShot? {
        guard currentShotIndex >= 0, currentShotIndex < postcardShots.count else { return nil }
        return postcardShots[currentShotIndex]
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Image(systemName: "flag.checkered.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.green)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Finish Ride")
                        .font(.title3.bold())
                    if let activity {
                        Text("\(activity.workoutName) · \(activity.laps.count) lap\(activity.laps.count == 1 ? "" : "s") · \(VirtualIslandRoute.islandName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if activity?.isSimulated == true {
                    Label("Simulator", systemImage: "desktopcomputer")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.2), in: Capsule())
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            if let activity {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Rider-free wildlife postcard preview
                        postcardSection

                        // Title & notes fields
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Ride Title", text: $rideTitle)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 14, weight: .semibold))
                                .disabled(strava.uploadState.isBusy)
                                .onChange(of: rideTitle) { _, newValue in
                                    if let record = savedRecord {
                                        engine.activityRecorder.updateTitle(activityID: record.id, title: newValue)
                                    }
                                }

                            TextField("Description (optional)", text: $rideDescription)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                                .disabled(strava.uploadState.isBusy)
                        }

                        // Key metrics grid
                        let s = activity.summary
                        LazyVGrid(columns: [
                            GridItem(.flexible()),
                            GridItem(.flexible()),
                            GridItem(.flexible()),
                            GridItem(.flexible())
                        ], spacing: 10) {
                            metricCard(title: "TIME", value: formatTime(s.timerSeconds))
                            metricCard(title: "DISTANCE", value: String(format: "%.2f km", s.distanceMeters / 1000.0))
                            metricCard(title: "AVG POWER", value: s.avgWatts.map { "\(Int($0.rounded())) W" } ?? "—")
                            metricCard(title: "NORM POWER", value: s.normalizedPower.map { "\(Int($0.rounded())) W" } ?? "—")
                            metricCard(title: "AVG HR", value: s.avgHeartRateBPM.map { "\(Int($0.rounded())) bpm" } ?? "—")
                            metricCard(title: "CADENCE", value: s.avgCadenceRPM.map { "\(Int($0.rounded())) rpm" } ?? "—")
                            metricCard(title: "ASCENT", value: "\(Int(s.ascentMeters.rounded())) m")
                            metricCard(
                                title: s.tss != nil ? "TSS / kJ" : "ENERGY",
                                value: s.tss.map { "\(Int($0.rounded())) · \(Int((s.totalWorkJoules / 1000.0).rounded())) kJ" }
                                    ?? "\(Int((s.totalWorkJoules / 1000.0).rounded())) kJ"
                            )
                        }

                        if activity.isSimulated {
                            Label(
                                "This ride was recorded in Desk Simulator mode. If you upload it to Strava to test syncing, remember to delete it afterward.",
                                systemImage: "info.circle"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }

                        // Save & Strava status banner
                        statusBanner
                    }
                    .padding(20)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "bicycle")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text("No ride data recorded yet")
                        .font(.headline)
                    Text("Pedal for a few seconds to record an activity.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(36)
            }

            Divider()

            // Footer buttons
            HStack(spacing: 10) {
                if savedRecord == nil && activity != nil {
                    Button("Discard", role: .destructive) {
                        if (activity?.summary.timerSeconds ?? 0) >= 60 {
                            showDiscardConfirm = true
                        } else {
                            discardAndClose()
                        }
                    }
                    .disabled(strava.uploadState.isBusy)
                }

                Spacer()

                if savedRecord == nil {
                    Button("Keep Riding") {
                        keepRidingAndClose()
                    }
                    .keyboardShortcut(.cancelAction)
                    .disabled(strava.uploadState.isBusy)

                    if activity != nil {
                        Button {
                            saveFITOnly()
                        } label: {
                            Label("Save .fit", systemImage: "square.and.arrow.down")
                        }
                        .disabled(strava.uploadState.isBusy)

                        if strava.isConnected {
                            Button {
                                saveAndUploadToStrava()
                            } label: {
                                Label("Save & Upload to Strava", systemImage: "arrow.up.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(strava.uploadState.isBusy)
                            .keyboardShortcut(.defaultAction)
                        } else {
                            Button {
                                onOpenStravaSetup()
                                dismiss()
                            } label: {
                                Label("Connect Strava…", systemImage: "link")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    if let record = savedRecord {
                        Button {
                            let url = engine.activityRecorder.fitFileURL(for: record)
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        } label: {
                            Label("Reveal .fit", systemImage: "folder")
                        }

                        if record.stravaActivityID == nil && !strava.uploadState.isBusy {
                            if strava.isConnected {
                                Button {
                                    uploadSavedRecordToStrava(record)
                                } label: {
                                    Label("Upload to Strava", systemImage: "arrow.up.circle.fill")
                                }
                                .buttonStyle(.borderedProminent)
                            } else {
                                Button("Connect Strava…") {
                                    onOpenStravaSetup()
                                    dismiss()
                                }
                            }
                        }
                    }

                    Button("Done") {
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(strava.uploadState.isBusy)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 590, height: 670)
        .onAppear {
            strava.resetUploadState()
            // Pause playback unconditionally (including when Bluetooth auto-paused) so no samples
            // are lost before Save and no ghost ride starts after Save or Discard.
            wasPlayingBeforeSheet = engine.isPlaying
            if engine.isPlaying || engine.isAutoPaused {
                engine.pause()
            }
            if let snap = engine.activityRecorder.makeSnapshot(
                workoutName: engine.currentWorkout.name,
                ftp: engine.ftp
            ) {
                activity = snap
                rideTitle = snap.workoutName
                rideDescription = Self.defaultDescription(for: snap)
                let riddenCourseDist: Double = (engine.ergControlMode == .softERG)
                    ? max(engine.rideDistanceMeters, snap.summary.distanceMeters)
                    : engine.course.sampleForRide(atElapsed: engine.elapsed).distance
                startPostcardDiscovery(maxDistanceRidden: riddenCourseDist)
            }
        }
        .onDisappear {
            // If the user dismissed without saving, cancel any in-flight preview render.
            // If they already saved before the photo finished, let it finish saving the `.jpg` in the background.
            if savedRecord == nil {
                postcardTask?.cancel()
                postcardTask = nil
            }
        }
        .confirmationDialog(
            "Discard this ride?",
            isPresented: $showDiscardConfirm,
            titleVisibility: .visible
        ) {
            Button("Discard Ride", role: .destructive) {
                discardAndClose()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The recorded ride data will be permanently cleared without saving a .fit file.")
        }
    }

    // MARK: - Wildlife Postcard Section

    private var postcardSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                if let img = postcardImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity)
                        .frame(height: 215)
                        .clipped()
                } else if postcardFailed {
                    ZStack {
                        Color.black.opacity(0.22)
                        Label("Ride photo unavailable", systemImage: "photo")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 215)
                } else {
                    ZStack {
                        Color.black.opacity(0.22)
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Capturing rider-free wildlife photo from your ride…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 215)
                }

                if let shot = currentShot, postcardImage != nil {
                    HStack(spacing: 6) {
                        Image(systemName: shot.species != nil ? "pawprint.fill" : "mountain.2.fill")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.green)
                        Text(shot.caption)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.62), in: Capsule())
                    .padding(10)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
            )

            HStack(spacing: 8) {
                if postcardShots.count > 1 {
                    Button {
                        cycleNextPostcardShot()
                    } label: {
                        Label(
                            "Next Shot (\(currentShotIndex + 1)/\(postcardShots.count))",
                            systemImage: "camera.rotate"
                        )
                        .font(.caption)
                    }
                    .controlSize(.small)
                    .disabled(isRenderingPostcard)
                }

                Button {
                    copyPostcardToClipboard()
                } label: {
                    Label(
                        copiedPhotoFeedback ? "Copied!" : "Copy Photo",
                        systemImage: copiedPhotoFeedback ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption)
                }
                .controlSize(.small)
                .disabled(postcardImage == nil)

                if let record = savedRecord, let photoURL = engine.activityRecorder.photoFileURL(for: record) {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([photoURL])
                    } label: {
                        Label("Reveal Photo", systemImage: "photo")
                            .font(.caption)
                    }
                    .controlSize(.small)
                }

                Spacer()

                Text("Map: \(VirtualIslandRoute.islandName) (Gulf of Maine)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if let saveError {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(saveError)
                    .font(.caption)
                    .foregroundStyle(.red)
                Spacer()
            }
            .padding(10)
            .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }

        switch strava.uploadState {
        case .idle:
            if let record = savedRecord {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(
                        record.photoFileName != nil
                            ? "Saved \(record.fitFileName) + wildlife photo"
                            : "Saved \(record.fitFileName)"
                    )
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    Spacer()
                }
                .padding(10)
                .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }
        case .uploading:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Uploading Virtual Ride .fit to Strava…")
                    .font(.caption.weight(.semibold))
                Spacer()
            }
            .padding(10)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        case .processing:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Strava is processing the ride & GPS map…")
                    .font(.caption.weight(.semibold))
                Spacer()
            }
            .padding(10)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        case .succeeded(let activityID):
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Uploaded to Strava (Virtual Ride + Map)!")
                        .font(.caption.bold())
                    Text("TrainerRoad syncs automatically. Strava's public API restricts photo uploads — click Add Photo to drop your wildlife shot in.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    if let url = URL(string: "https://www.strava.com/activities/\(activityID)") {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Label("View on Strava", systemImage: "arrow.up.right.square")
                        }
                        .controlSize(.small)
                    }
                    if let editURL = URL(string: "https://www.strava.com/activities/\(activityID)/edit") {
                        Button {
                            if let record = savedRecord,
                               let photoURL = engine.activityRecorder.photoFileURL(for: record) {
                                NSWorkspace.shared.activateFileViewerSelecting([photoURL])
                            }
                            NSWorkspace.shared.open(editURL)
                        } label: {
                            Label("Add Photo ↗", systemImage: "photo.badge.plus")
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(10)
            .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
        case .failed(let message):
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Strava upload failed (your .fit file is saved locally)")
                        .font(.caption.bold())
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(10)
            .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func metricCard(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Postcard Actions

    private func startPostcardDiscovery(maxDistanceRidden: Double) {
        let course = engine.course
        let style = engine.visualStyle
        let densities = engine.wildlifeDensities
        let ftp = engine.ftp
        let liveRenderer = engine.activeRenderer
        let courseVersion = engine.courseVersion
        let cachedWildlife = liveRenderer?.cachedWildlifeData(for: style, courseVersion: courseVersion)

        isRenderingPostcard = true
        postcardFailed = false
        postcardTask?.cancel()
        postcardTask = Task {
            defer { isRenderingPostcard = false }

            let shots: [WildlifePostcardShot]
            if let cachedWildlife {
                shots = RidePostcardRenderer.findCandidateShots(
                    course: course,
                    style: style,
                    wildlifeDensities: densities,
                    maxDistanceRidden: maxDistanceRidden,
                    precomputedWildlife: cachedWildlife
                )
            } else {
                shots = await Task.detached(priority: .userInitiated) {
                    RidePostcardRenderer.findCandidateShots(
                        course: course,
                        style: style,
                        wildlifeDensities: densities,
                        maxDistanceRidden: maxDistanceRidden
                    )
                }.value
            }
            guard !Task.isCancelled else { return }
            postcardShots = shots
            currentShotIndex = 0
            if let first = shots.first {
                let img = postcardRenderer.renderPostcard(
                    shot: first,
                    course: course,
                    style: style,
                    wildlifeDensities: densities,
                    ftp: ftp,
                    existingRenderer: liveRenderer,
                    courseVersion: courseVersion
                )
                guard !Task.isCancelled else { return }
                if let img {
                    postcardImage = img
                    postcardFailed = false
                    if let record = savedRecord, let jpeg = RidePostcardRenderer.encodeJPEG(img, quality: 0.90) {
                        _ = engine.activityRecorder.savePostcardJPEGData(jpeg, for: record.id)
                        if let updated = engine.activityRecorder.savedActivities.first(where: { $0.id == record.id }) {
                            savedRecord = updated
                        }
                    }
                } else {
                    postcardFailed = true
                }
            } else {
                postcardFailed = true
            }
        }
    }

    private func cycleNextPostcardShot() {
        guard !postcardShots.isEmpty, !isRenderingPostcard else { return }
        currentShotIndex = (currentShotIndex + 1) % postcardShots.count
        let shot = postcardShots[currentShotIndex]
        isRenderingPostcard = true
        postcardFailed = false
        copiedPhotoFeedback = false

        let course = engine.course
        let style = engine.visualStyle
        let densities = engine.wildlifeDensities
        let ftp = engine.ftp
        let liveRenderer = engine.activeRenderer
        let courseVersion = engine.courseVersion

        postcardTask?.cancel()
        postcardTask = Task {
            defer { isRenderingPostcard = false }
            let img = postcardRenderer.renderPostcard(
                shot: shot,
                course: course,
                style: style,
                wildlifeDensities: densities,
                ftp: ftp,
                existingRenderer: liveRenderer,
                courseVersion: courseVersion
            )
            guard !Task.isCancelled else { return }
            if let img {
                postcardImage = img
                if let record = savedRecord, let jpeg = RidePostcardRenderer.encodeJPEG(img, quality: 0.90) {
                    _ = engine.activityRecorder.savePostcardJPEGData(jpeg, for: record.id)
                    if let updated = engine.activityRecorder.savedActivities.first(where: { $0.id == record.id }) {
                        savedRecord = updated
                    }
                }
            } else {
                postcardFailed = true
            }
        }
    }

    private func copyPostcardToClipboard() {
        guard let postcardImage else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([postcardImage])
        copiedPhotoFeedback = true
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            copiedPhotoFeedback = false
        }
    }

    // MARK: - Save & Upload Actions

    @discardableResult
    private func saveFITOnly() -> SavedActivityRecord? {
        guard let activity else { return nil }
        saveError = nil
        do {
            let jpegData = postcardImage.flatMap { RidePostcardRenderer.encodeJPEG($0, quality: 0.90) }
            let record = try engine.activityRecorder.saveActivity(
                activity,
                title: rideTitle,
                postcardJPEGData: jpegData
            )
            savedRecord = record
            engine.activityRecorder.discardCurrentRecording()
            return record
        } catch {
            saveError = "Failed to save .fit file: \(error.localizedDescription)"
            return nil
        }
    }

    private func saveAndUploadToStrava() {
        let record = savedRecord ?? saveFITOnly()
        guard let record else { return }
        uploadSavedRecordToStrava(record)
    }

    private func uploadSavedRecordToStrava(_ record: SavedActivityRecord) {
        let fileURL = engine.activityRecorder.fitFileURL(for: record)
        let title = rideTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = title.isEmpty ? record.title : title
        engine.activityRecorder.updateTitle(activityID: record.id, title: finalTitle)
        let desc = rideDescription.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            do {
                let stravaID = try await strava.uploadFITFile(
                    at: fileURL,
                    title: finalTitle,
                    description: desc,
                    externalID: record.id.uuidString,
                    trainer: false
                )
                engine.activityRecorder.markUploadedToStrava(activityID: record.id, stravaActivityID: stravaID)
                if let updated = engine.activityRecorder.savedActivities.first(where: { $0.id == record.id }) {
                    savedRecord = updated
                }
            } catch {
                // `strava.uploadState` already reflects `.failed(message:)`
            }
        }
    }

    private func keepRidingAndClose() {
        if wasPlayingBeforeSheet && !engine.isPlaying {
            engine.togglePlayPause()
        }
        dismiss()
    }

    private func discardAndClose() {
        engine.activityRecorder.discardCurrentRecording()
        dismiss()
    }

    private static func defaultDescription(for activity: RecordedActivity) -> String {
        var parts: [String] = [VirtualIslandRoute.islandName, "Recorded with Ride"]
        if let np = activity.summary.normalizedPower {
            parts.append("\(Int(np.rounded()))W NP")
        } else if let avg = activity.summary.avgWatts {
            parts.append("\(Int(avg.rounded()))W avg")
        }
        if let tss = activity.summary.tss {
            parts.append("\(Int(tss.rounded())) TSS")
        }
        return parts.joined(separator: " · ")
    }
}
