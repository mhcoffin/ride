import AppKit
import SwiftUI

/// Summary, `.fit` export, and direct Strava upload sheet shown when finishing a ride.
public struct RideFinishSheetView: View {
    @ObservedObject var engine: RideEngine
    @ObservedObject var strava: StravaUploader
    var onOpenStravaSetup: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var activity: RecordedActivity?
    @State private var rideTitle: String = ""
    @State private var rideDescription: String = ""
    @State private var perceivedExertion: Int?
    @State private var savedRecord: SavedActivityRecord?
    @State private var saveError: String?
    @State private var showDiscardConfirm = false
    @State private var wasPlayingBeforeSheet = false

    public init(
        engine: RideEngine,
        strava: StravaUploader,
        onOpenStravaSetup: @escaping () -> Void = {}
    ) {
        self.engine = engine
        self.strava = strava
        self.onOpenStravaSetup = onOpenStravaSetup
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
                        Text("\(activity.workoutName) · \(activity.laps.count) lap\(activity.laps.count == 1 ? "" : "s")")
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

                        effortRating

                        // Key metrics grid
                        let s = activity.summary
                        LazyVGrid(columns: [
                            GridItem(.flexible()),
                            GridItem(.flexible()),
                            GridItem(.flexible()),
                            GridItem(.flexible())
                        ], spacing: 10) {
                            metricCard(title: "TIME", value: formatTime(s.timerSeconds))
                            metricCard(title: "DISTANCE", value: engine.unitSystem.formatDistance(meters: s.distanceMeters, decimals: 2))
                            metricCard(title: "AVG POWER", value: s.avgWatts.map { "\(Int($0.rounded())) W" } ?? "—")
                            metricCard(title: "NORM POWER", value: s.normalizedPower.map { "\(Int($0.rounded())) W" } ?? "—")
                            metricCard(title: "AVG HR", value: s.avgHeartRateBPM.map { "\(Int($0.rounded())) bpm" } ?? "—")
                            metricCard(title: "CADENCE", value: s.avgCadenceRPM.map { "\(Int($0.rounded())) rpm" } ?? "—")
                            metricCard(title: "ASCENT", value: engine.unitSystem.formatElevation(meters: s.ascentMeters))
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
                .frame(height: 360)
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
        .frame(width: 560)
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

    @ViewBuilder
    private var effortRating: some View {
        if savedRecord == nil {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("How hard was the whole ride?").font(.headline)
                    Spacer()
                    Text("RPE · Optional").font(.caption).foregroundStyle(.secondary)
                }
                Picker("Perceived exertion", selection: $perceivedExertion) {
                    Text("Skip").tag(nil as Int?)
                    ForEach(1...10, id: \.self) { score in
                        Text("\(score)").tag(Optional(score))
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(strava.uploadState.isBusy)
                HStack {
                    Text("1 · Easy")
                    Spacer()
                    Text("10 · Maximum effort")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        } else if let perceivedExertion {
            Text("Perceived effort saved in .fit · \(perceivedExertion)/10")
                .font(.subheadline.weight(.medium))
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
                    Text("Saved \(record.fitFileName)")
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
                Text("Uploading .fit file to Strava…")
                    .font(.caption.weight(.semibold))
                Spacer()
            }
            .padding(10)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        case .processing:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Strava is processing the ride…")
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
                    Text("Uploaded to Strava!")
                        .font(.caption.bold())
                    Text(perceivedExertion == nil
                         ? "TrainerRoad imports rides when Activity Sync is enabled."
                         : "If TrainerRoad asks, enter your effort rating there too.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let url = URL(string: "https://www.strava.com/activities/\(activityID)") {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label("View on Strava", systemImage: "arrow.up.right.square")
                    }
                    .controlSize(.small)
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

    @discardableResult
    private func saveFITOnly() -> SavedActivityRecord? {
        guard let activity else { return nil }
        saveError = nil
        do {
            let record = try engine.activityRecorder.saveActivity(
                activity, title: rideTitle, perceivedExertion: perceivedExertion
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
                    trainer: true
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
        var parts: [String] = ["Recorded with Ride"]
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
