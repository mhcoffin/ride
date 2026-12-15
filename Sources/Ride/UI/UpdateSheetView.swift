import AppKit
import SwiftUI

/// Modal sheet for checking, reviewing, and installing Ride updates from GitHub Releases or a local folder.
public struct UpdateSheetView: View {
    @ObservedObject var updater: AppUpdater
    @ObservedObject var engine: RideEngine
    @Environment(\.dismiss) private var dismiss

    public init(updater: AppUpdater, engine: RideEngine) {
        self.updater = updater
        self.engine = engine
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Ride Updates")
                        .font(.title3.bold())
                    Text(installedVersionLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer()

                Button("Done") {
                    if updater.state.isCancellable {
                        updater.cancelActiveOperation()
                    }
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(updater.state.isBusy && !updater.state.isCancellable)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            // Main status content
            VStack(alignment: .leading, spacing: 14) {
                statusCard

                Divider()

                // Settings & releases folder
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Check for updates automatically on launch", isOn: $updater.autoCheckOnLaunch)
                        .font(.system(size: 12.5, weight: .medium))

                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Update Source")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                            Text(updater.displayReleasesPath)
                                .font(.system(size: 11.5, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(updater.isUsingCustomFolder ? updater.releasesDirectory.path : AppUpdaterCore.defaultGitHubReleasesPageURL.absoluteString)
                        }

                        Spacer()

                        if updater.isUsingCustomFolder {
                            Button("Use GitHub") {
                                updater.setCustomReleasesFolder(nil)
                            }
                            .controlSize(.small)
                            .disabled(updater.state.isBusy)

                            if FileManager.default.fileExists(atPath: updater.releasesDirectory.path) {
                                Button("Reveal") {
                                    NSWorkspace.shared.open(updater.releasesDirectory)
                                }
                                .controlSize(.small)
                            }
                        } else {
                            Button("View Releases ↗") {
                                NSWorkspace.shared.open(AppUpdaterCore.defaultGitHubReleasesPageURL)
                            }
                            .controlSize(.small)
                        }

                        Button("Local Folder…") {
                            chooseReleasesFolder()
                        }
                        .controlSize(.small)
                        .disabled(updater.state.isBusy)
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 500)
        .onAppear {
            if case .idle = updater.state {
                updater.checkForUpdates(userInitiated: true)
            }
        }
    }

    private var installedVersionLabel: String {
        if let commit = updater.currentGitCommit {
            return "Installed: \(updater.currentVersion.description) · \(commit)"
        }
        return "Installed: \(updater.currentVersion.description)"
    }

    @ViewBuilder
    private var statusCard: some View {
        switch updater.state {
        case .idle, .checking:
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Checking for updates…")
                        .font(.headline)
                    Text("Checking \(updater.displayReleasesPath)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if case .checking = updater.state {
                    Button("Cancel") {
                        updater.cancelActiveOperation()
                    }
                    .controlSize(.small)
                }
            }
            .padding(14)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))

        case .upToDate(let checkedAt):
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ride is up to date")
                        .font(.headline)
                    Text("Checked \(checkedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Check Again") {
                    updater.checkForUpdates(userInitiated: true)
                }
            }
            .padding(14)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))

        case .updateAvailable(let manifest):
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("Update Available")
                                .font(.headline)
                            Text(manifest.displayVersionLabel)
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.2), in: Capsule())
                                .foregroundStyle(.green)
                        }

                        Text(releaseMetadataLine(manifest))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let pageURL = manifest.releasePageURL {
                        Button("Release Notes ↗") {
                            NSWorkspace.shared.open(pageURL)
                        }
                        .controlSize(.small)
                    }
                }

                if let notes = manifest.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                    ScrollView {
                        Text(notes)
                            .font(.system(size: 12))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 120)
                    .padding(10)
                    .background(.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(.primary.opacity(0.1), lineWidth: 1)
                    )
                }

                if engine.isPlaying && engine.elapsed > 0 {
                    Label(
                        "A workout is currently running. Updating will close and relaunch Ride.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }

                if !updater.canInstallInPlace {
                    Label(
                        "In-app install only applies to a packaged Ride.app bundle (not swift run).",
                        systemImage: "info.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                HStack {
                    Button("Check Again") {
                        updater.checkForUpdates(userInitiated: true)
                    }
                    Spacer()
                    Button("Later") {
                        dismiss()
                    }
                    Button {
                        updater.installAvailableUpdate()
                    } label: {
                        Label("Update & Relaunch", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!updater.canInstallInPlace)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(14)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))

        case .downloadingFromICloud(let manifest):
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Downloading Ride v\(manifest.version) from iCloud Drive…")
                        .font(.headline)
                    Text("Waiting for iCloud Drive to finish syncing \(manifest.archiveFile)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    updater.cancelActiveOperation()
                }
                .controlSize(.small)
            }
            .padding(14)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))

        case .installing(let manifest, let stage):
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Installing Ride v\(manifest.version)…")
                        .font(.headline)
                    Text(stage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if updater.state.isCancellable {
                    Button("Cancel") {
                        updater.cancelActiveOperation()
                    }
                    .controlSize(.small)
                }
            }
            .padding(14)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))

        case .folderUnavailable(let path):
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 22))
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Releases Folder Not Found")
                            .font(.headline)
                        Text("Could not find \(path). Choose another local folder or switch back to GitHub Releases below.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    Spacer()
                    Button("Check Again") {
                        updater.checkForUpdates(userInitiated: true)
                    }
                }
            }
            .padding(14)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))

        case .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.red)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Update Failed")
                            .font(.headline)
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    Spacer()
                    Button("Try Again") {
                        updater.checkForUpdates(userInitiated: true)
                    }
                }
            }
            .padding(14)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func releaseMetadataLine(_ manifest: AppReleaseManifest) -> String {
        var parts: [String] = []
        if let publishedAt = manifest.publishedAt {
            parts.append("Published \(publishedAt.formatted(date: .abbreviated, time: .shortened))")
        }
        if let size = manifest.formattedSize {
            parts.append(size)
        }
        if let commit = manifest.gitCommit, !commit.isEmpty {
            parts.append(commit)
        }
        return parts.isEmpty ? manifest.archiveFile : parts.joined(separator: " · ")
    }

    private func chooseReleasesFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Ride Releases Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if FileManager.default.fileExists(atPath: updater.releasesDirectory.path) {
            panel.directoryURL = updater.releasesDirectory
        }
        if panel.runModal() == .OK, let url = panel.url {
            updater.setCustomReleasesFolder(url)
        }
    }
}
