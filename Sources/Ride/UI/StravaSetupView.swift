import AppKit
import SwiftUI

/// Strava OAuth2 connection setup + recent recorded `.fit` ride history with 1-click upload/retry.
public struct StravaSetupView: View {
    @ObservedObject var engine: RideEngine
    @ObservedObject var recorder: ActivityRecorder
    @ObservedObject var strava: StravaUploader

    @State private var uploadingRecordID: UUID?
    @State private var rowErrorMessage: String?

    public init(engine: RideEngine, recorder: ActivityRecorder, strava: StravaUploader) {
        self.engine = engine
        self.recorder = recorder
        self.strava = strava
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Card 1: Strava Connection
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Strava Connection (Syncs to TrainerRoad)", systemImage: "arrow.up.circle.fill")
                            .font(.headline)
                        Spacer()
                        authBadge
                    }

                    Text("Ride records standard .fit files and uploads them directly to Strava. With Strava linked in TrainerRoad Activity Sync, uploaded rides flow into your TrainerRoad calendar automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if !strava.isConnected {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text("1. Create a free personal API app on Strava with Authorization Callback Domain set to")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("localhost")
                                    .font(.caption.monospaced().bold())
                                Button("Open Strava API Settings ↗") {
                                    if let url = URL(string: "https://www.strava.com/settings/api") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }
                                .controlSize(.small)
                            }

                            HStack(spacing: 10) {
                                TextField("Client ID", text: $strava.clientID)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 140)
                                SecureField("Client Secret", text: $strava.clientSecret)
                                    .textFieldStyle(.roundedBorder)

                                if case .waitingForBrowser = strava.authState {
                                    Button("Cancel") {
                                        strava.cancelAuthorization()
                                    }
                                } else if case .exchangingToken = strava.authState {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Button {
                                        strava.startAuthorization()
                                    } label: {
                                        Label("Connect with Strava", systemImage: "link")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(
                                        strava.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                        strava.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    )
                                }
                            }
                        }
                    } else {
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(strava.connectedAthleteName.map { "Connected as \($0)" } ?? "Connected to Strava")
                                    .font(.subheadline.bold())
                                Text("OAuth tokens refresh automatically and are stored locally with owner-only permissions.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Disconnect", role: .destructive) {
                                strava.disconnect()
                            }
                            .controlSize(.small)
                        }
                    }

                    if case .waitingForBrowser = strava.authState {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Waiting for you to authorize Ride in your browser…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if case .failed(let message) = strava.authState {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(16)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

                // Card 2: Recorded Activities History (.fit backup & retry upload)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Recorded Rides (.fit)", systemImage: "doc.text.fill")
                                .font(.headline)
                            Text("Every finished ride is saved as a .fit file locally (and mirrored to iCloud Drive/RideActivities when enabled).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            try? FileManager.default.createDirectory(at: recorder.activitiesDirectory, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(recorder.activitiesDirectory)
                        } label: {
                            Label("Open Folder", systemImage: "folder")
                        }
                        .controlSize(.small)
                    }

                    if let rowErrorMessage {
                        Label(rowErrorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    if recorder.savedActivities.isEmpty {
                        Text("No saved rides yet. Spin the pedals and click Finish in the top bar when done to save a .fit file and upload to Strava.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(recorder.savedActivities.prefix(20)) { record in
                                activityRow(record)
                            }
                        }
                    }
                }
                .padding(16)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private var authBadge: some View {
        switch strava.authState {
        case .connected:
            Label("Connected", systemImage: "checkmark.circle.fill")
                .font(.caption.bold())
                .foregroundStyle(.green)
        case .waitingForBrowser, .exchangingToken:
            Label("Connecting…", systemImage: "hourglass")
                .font(.caption.bold())
                .foregroundStyle(.orange)
        case .failed:
            Label("Error", systemImage: "exclamationmark.triangle.fill")
                .font(.caption.bold())
                .foregroundStyle(.red)
        case .disconnected:
            Text("Not Connected")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func activityRow(_ record: SavedActivityRecord) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(record.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if record.isSimulated {
                        Text("SIM")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.22), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
                Text(metadataLine(record))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            Button {
                let url = recorder.fitFileURL(for: record)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Image(systemName: "folder")
            }
            .controlSize(.small)
            .help("Reveal \(record.fitFileName) in Finder")

            if let photoURL = recorder.photoFileURL(for: record) {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([photoURL])
                } label: {
                    Image(systemName: "photo")
                }
                .controlSize(.small)
                .help("Reveal wildlife photo in Finder")
            }

            if let stravaURL = record.stravaURL {
                Button {
                    NSWorkspace.shared.open(stravaURL)
                } label: {
                    Label("Strava ↗", systemImage: "checkmark.circle.fill")
                }
                .controlSize(.small)
                .tint(.green)
            } else if uploadingRecordID == record.id {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button("Upload") {
                    upload(record)
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .disabled(!strava.isConnected || strava.uploadState.isBusy)
            }
        }
        .padding(10)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
    }

    private func metadataLine(_ r: SavedActivityRecord) -> String {
        var parts: [String] = [
            r.startedAt.formatted(date: .abbreviated, time: .shortened),
            formatTime(r.timerSeconds),
            String(format: "%.1f km", r.distanceMeters / 1000.0)
        ]
        if let np = r.normalizedPower {
            parts.append("\(Int(np.rounded()))W NP")
        } else if let avg = r.avgWatts {
            parts.append("\(Int(avg.rounded()))W")
        }
        if let tss = r.tss {
            parts.append("\(Int(tss.rounded())) TSS")
        }
        return parts.joined(separator: " · ")
    }

    private func upload(_ record: SavedActivityRecord) {
        rowErrorMessage = nil
        uploadingRecordID = record.id
        let fileURL = recorder.fitFileURL(for: record)

        Task {
            defer { uploadingRecordID = nil }
            do {
                let isLegacyIndoorOnly = !(record.hasVirtualGPS ?? false)
                let stravaID = try await strava.uploadFITFile(
                    at: fileURL,
                    title: record.title,
                    description: isLegacyIndoorOnly ? "Recorded with Ride" : "\(VirtualIslandRoute.islandName) · Recorded with Ride",
                    externalID: record.id.uuidString,
                    trainer: isLegacyIndoorOnly
                )
                recorder.markUploadedToStrava(activityID: record.id, stravaActivityID: stravaID)
            } catch {
                rowErrorMessage = error.localizedDescription
            }
        }
    }
}
