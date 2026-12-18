import AppKit
import SwiftUI

private final class StravaBrandingBundleToken {}

/// Strava OAuth2 connection setup + recent recorded `.fit` ride history with 1-click upload/retry.
public struct StravaSetupView: View {
    @ObservedObject var engine: RideEngine
    @ObservedObject var recorder: ActivityRecorder
    @ObservedObject var strava: StravaUploader
    var embeddedInScrollView: Bool = false

    private static let stravaOrange = Color(red: 252.0 / 255.0, green: 82.0 / 255.0, blue: 0.0 / 255.0)
    private static let connectWithStravaImage: NSImage? = loadConnectWithStravaButtonImage()

    /// Safely resolves the official Strava Connect button artwork across `Ride.app`,
    /// `.build/release/Ride`, and `swift test` without trapping via SwiftPM's `Bundle.module`.
    internal static func loadConnectWithStravaButtonImage() -> NSImage? {
        let fileName = "btn_strava_connect_with_orange_x2.png"
        let fm = FileManager.default
        var candidates: [URL] = []

        func appendCandidates(for bundle: Bundle) {
            if let resURL = bundle.resourceURL {
                candidates.append(resURL.appendingPathComponent("Strava/\(fileName)"))
                if let nested = Bundle(url: resURL.appendingPathComponent("Ride_Ride.bundle", isDirectory: true))?.resourceURL {
                    candidates.append(nested.appendingPathComponent("Strava/\(fileName)"))
                }
            }
            if let sibling = Bundle(url: bundle.bundleURL.appendingPathComponent("Ride_Ride.bundle", isDirectory: true))?.resourceURL {
                candidates.append(sibling.appendingPathComponent("Strava/\(fileName)"))
            }
            let parentDir = bundle.bundleURL.deletingLastPathComponent()
            if let parentBundle = Bundle(url: parentDir.appendingPathComponent("Ride_Ride.bundle", isDirectory: true))?.resourceURL {
                candidates.append(parentBundle.appendingPathComponent("Strava/\(fileName)"))
            }
            candidates.append(parentDir.appendingPathComponent("Strava/\(fileName)"))
        }

        appendCandidates(for: Bundle.main)
        appendCandidates(for: Bundle(for: StravaBrandingBundleToken.self))

        if let exeDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            if let exeBundle = Bundle(url: exeDir.appendingPathComponent("Ride_Ride.bundle", isDirectory: true))?.resourceURL {
                candidates.append(exeBundle.appendingPathComponent("Strava/\(fileName)"))
            }
            candidates.append(exeDir.appendingPathComponent("Strava/\(fileName)"))
        }

        for bundle in Bundle.allBundles {
            appendCandidates(for: bundle)
        }

        for url in candidates where fm.fileExists(atPath: url.path) {
            if let image = NSImage(contentsOf: url) {
                return image
            }
        }
        return nil
    }

    @State private var uploadingRecordID: UUID?
    @State private var rowErrorMessage: String?
    @State private var showAdvancedPersonalApp: Bool = false

    private var isAuthInProgress: Bool {
        switch strava.authState {
        case .waitingForBrowser, .exchangingToken:
            return true
        default:
            return false
        }
    }

    public init(
        engine: RideEngine,
        recorder: ActivityRecorder,
        strava: StravaUploader,
        embeddedInScrollView: Bool = false
    ) {
        self.engine = engine
        self.recorder = recorder
        self.strava = strava
        self.embeddedInScrollView = embeddedInScrollView
    }

    public var body: some View {
        if embeddedInScrollView {
            contentCards
        } else {
            ScrollView {
                contentCards
                    .padding(20)
            }
        }
    }

    private var contentCards: some View {
        VStack(alignment: .leading, spacing: 18) {
                // Card 1: Strava Connection
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Strava Connection", systemImage: "arrow.up.circle.fill")
                            .font(.headline)
                        Spacer()
                        authBadge
                    }

                    Text("Ride records standard .fit files and uploads them directly to Strava. To update your TrainerRoad calendar automatically, link Strava in TrainerRoad's Activity Sync settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if !strava.isConnected {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 14) {
                                Button {
                                    strava.startBrokerAuthorization()
                                } label: {
                                    if let stravaButtonImage = Self.connectWithStravaImage {
                                        Image(nsImage: stravaButtonImage)
                                            .resizable()
                                            .interpolation(.high)
                                            .aspectRatio(contentMode: .fit)
                                            .frame(height: 48)
                                            .opacity(strava.isBrokerConfigured && !isAuthInProgress ? 1.0 : 0.45)
                                            .contentShape(Rectangle())
                                    } else {
                                        HStack(spacing: 8) {
                                            Image(systemName: "arrow.up.right.circle.fill")
                                                .font(.system(size: 14, weight: .semibold))
                                            Text("Connect with Strava")
                                                .font(.system(size: 13, weight: .semibold))
                                        }
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 8)
                                        .background(
                                            Self.stravaOrange.opacity(strava.isBrokerConfigured && !isAuthInProgress ? 1.0 : 0.45),
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        )
                                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                }
                                .buttonStyle(.plain)
                                .disabled(!strava.isBrokerConfigured || isAuthInProgress)
                                .accessibilityLabel("Connect with Strava")

                                if strava.isBrokerConfigured {
                                    Text("One-click sign-in via Strava. Your .fit rides upload directly from your Mac to Strava.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            if !strava.isBrokerConfigured {
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "info.circle")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .padding(.top, 1)
                                    Text("1-click Strava sign-in isn't configured in this build yet (set RIDE_STRAVA_CLIENT_ID and RIDE_STRAVA_BROKER_URL when bundling, or expand Advanced below to use your own Strava API app).")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Divider()

                            DisclosureGroup(isExpanded: $showAdvancedPersonalApp) {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 8) {
                                        Text("Create a personal API app on Strava with Authorization Callback Domain set to")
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
                                            .disabled(isAuthInProgress)
                                        SecureField("Client Secret", text: $strava.clientSecret)
                                            .textFieldStyle(.roundedBorder)
                                            .disabled(isAuthInProgress)

                                        Button {
                                            strava.startPersonalAppAuthorization()
                                        } label: {
                                            Label("Connect Personal App", systemImage: "link")
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .disabled(
                                            isAuthInProgress ||
                                            strava.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                            strava.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        )
                                    }
                                }
                                .padding(.top, 8)
                            } label: {
                                Text("Advanced: Use personal Strava API app")
                                    .font(.caption.weight(.medium))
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
                                Text(
                                    strava.connectedAuthMode == .broker
                                        ? "Tokens are stored locally with owner-only permissions. The sign-in service handles token exchange and refresh without storing them."
                                        : "Connected via your personal Strava API app. OAuth tokens refresh automatically and are stored locally with owner-only permissions."
                                )
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Disconnect", role: .destructive) {
                                strava.disconnect()
                            }
                            .controlSize(.small)
                            .disabled(strava.uploadState.isBusy)
                        }
                    }

                    if case .waitingForBrowser = strava.authState {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Waiting for you to authorize Ride in Strava…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Cancel") {
                                strava.cancelAuthorization()
                            }
                            .controlSize(.small)
                        }
                    } else if case .exchangingToken = strava.authState {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Finishing Strava sign-in…")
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

            if let stravaURL = record.stravaURL {
                Button {
                    NSWorkspace.shared.open(stravaURL)
                } label: {
                    Label("View on Strava", systemImage: "arrow.up.right.square")
                        .bold()
                        .foregroundStyle(Self.stravaOrange)
                }
                .controlSize(.small)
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
            engine.unitSystem.formatDistance(meters: r.distanceMeters)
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
                let stravaID = try await strava.uploadFITFile(
                    at: fileURL,
                    title: record.title,
                    description: "Recorded with Ride",
                    externalID: record.id.uuidString,
                    trainer: true
                )
                recorder.markUploadedToStrava(activityID: record.id, stravaActivityID: stravaID)
            } catch {
                rowErrorMessage = error.localizedDescription
            }
        }
    }
}
