import SwiftUI
import AppKit
import UniformTypeIdentifiers

public enum SetupTab: String, CaseIterable, Identifiable {
    case workouts = "Library"
    case trainerRoad = "TrainerRoad"
    case quickEntry = "Quick Entry"
    case trainer = "Trainer & FTP"
    case strava = "Strava & Rides"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .workouts: return "chart.bar.xaxis"
        case .trainerRoad: return "globe"
        case .quickEntry: return "text.badge.plus"
        case .trainer: return "antenna.radiowaves.left.and.right"
        case .strava: return "arrow.up.circle"
        }
    }
}

public struct SetupSheetView: View {
    @ObservedObject var engine: RideEngine
    var strava: StravaUploader?
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: SetupTab = .workouts

    public init(engine: RideEngine, strava: StravaUploader? = nil, initialTab: SetupTab = .workouts) {
        self.engine = engine
        self.strava = strava
        self._selectedTab = State(initialValue: initialTab)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header with segmented tabs
            HStack(spacing: 14) {
                Text("Ride Setup")
                    .font(.title3.bold())

                Picker("Section", selection: $selectedTab) {
                    ForEach(SetupTab.allCases) { tab in
                        Label(tab.rawValue, systemImage: tab.icon).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 590)

                Spacer()

                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            // Active Tab Content
            switch selectedTab {
            case .workouts:
                workoutsLibraryTab
            case .trainerRoad:
                TrainerRoadCaptureView(engine: engine) {
                    dismiss()
                }
            case .quickEntry:
                QuickWorkoutBuilderView(engine: engine) {
                    dismiss()
                }
            case .trainer:
                trainerAndFTPTab
            case .strava:
                if let strava {
                    StravaSetupView(engine: engine, recorder: engine.activityRecorder, strava: strava)
                } else {
                    Text("Strava uploader unavailable.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(width: 860, height: 610)
    }

    // MARK: - Library Tab

    private var workoutsLibraryTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Structured Workouts")
                            .font(.headline)
                        Text("Pick a built-in or captured workout, or import a .zwo / .mrc / .erg file")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        selectedTab = .trainerRoad
                    } label: {
                        Label("Capture from TR", systemImage: "globe")
                    }
                    Button {
                        openWorkoutFilePicker()
                    } label: {
                        Label("Import File", systemImage: "square.and.arrow.down")
                    }
                }

                if let err = engine.importError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                VStack(spacing: 8) {
                    ForEach(engine.workouts) { workout in
                        let isSelected = workout.id == engine.currentWorkout.id
                        Button {
                            engine.selectWorkout(workout, startPlaying: false)
                            dismiss()
                        } label: {
                            HStack(spacing: 14) {
                                MiniWorkoutThumbnail(workout: workout)
                                    .frame(width: 118, height: 44)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(workout.name)
                                            .font(.system(size: 14, weight: .semibold))
                                        Text(workout.category)
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.quaternary, in: Capsule())
                                    }
                                    if !workout.subtitle.isEmpty {
                                        Text(workout.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }

                                Spacer()

                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(formatTime(workout.totalDuration))
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    Text("\(workout.intervals.count) intervals")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(10)
                            .background(
                                isSelected
                                    ? Color.accentColor.opacity(0.18)
                                    : Color.secondary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(20)
        }
    }

    // MARK: - Trainer & FTP Tab

    private var trainerAndFTPTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 18) {
                    // FTP card
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Rider FTP", systemImage: "bolt.fill")
                            .font(.headline)
                        HStack {
                            Text("\(Int(engine.ftp)) W")
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Spacer()
                            Stepper("", value: $engine.ftp, in: 100...450, step: 5)
                                .labelsHidden()
                        }
                        Slider(value: $engine.ftp, in: 100...450, step: 5)
                        Text("Used to scale %FTP workout targets into ERG watts sent to your Wahoo KICKR.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

                    // Trainer Mode card
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Smart Trainer (ERG Mode)", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.headline)
                        Picker("Mode", selection: $engine.trainerMode) {
                            ForEach(TrainerMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        if engine.trainerMode == .simulator {
                            Text("Desk Simulator tracks ERG power targets smoothly so you can test generated courses, climbs, and visual styles right at your desk.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            HStack {
                                Text(engine.trainerState.displayTitle)
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                if engine.bluetoothTrainer.rememberedTrainerName != nil || engine.bluetoothTrainer.rememberedHRName != nil {
                                    Button("Forget Saved") {
                                        engine.forgetRememberedBluetoothDevices()
                                    }
                                    .controlSize(.small)
                                }
                                Button("Scan BLE") {
                                    engine.scanBluetoothDevices()
                                }
                                .controlSize(.small)
                            }
                            if let savedName = engine.bluetoothTrainer.rememberedTrainerName ?? engine.bluetoothTrainer.rememberedHRName {
                                Text("Auto-reconnects to \(savedName) on launch or signal drop.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if engine.discoveredDevices.isEmpty {
                                Text("Spin the pedals on your Wahoo KICKR to wake it up, then click Scan BLE.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                VStack(spacing: 6) {
                                    ForEach(engine.discoveredDevices) { dev in
                                        HStack {
                                            VStack(alignment: .leading) {
                                                Text(dev.name).font(.caption.bold())
                                                Text("\(dev.kind.rawValue) · \(dev.rssi) dBm")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Button("Connect") {
                                                engine.connectBluetoothDevice(dev)
                                            }
                                            .controlSize(.small)
                                        }
                                        .padding(8)
                                        .background(.background, in: RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(20)
        }
    }

    private func openWorkoutFilePicker() {
        let panel = NSOpenPanel()
        panel.title = "Import Structured Workout"
        panel.allowedContentTypes = [
            UTType(filenameExtension: "zwo") ?? .xml,
            UTType(filenameExtension: "mrc") ?? .plainText,
            UTType(filenameExtension: "erg") ?? .plainText
        ]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            engine.importWorkout(from: url)
            if engine.importError == nil {
                dismiss()
            }
        }
    }
}

private struct MiniWorkoutThumbnail: View {
    let workout: Workout

    var body: some View {
        Canvas { context, size in
            let total = max(1, workout.totalDuration)
            let maxP = max(1.25, workout.maxPowerFraction * 1.05)
            var cursor: TimeInterval = 0
            for interval in workout.intervals {
                let x0 = CGFloat(cursor / total) * size.width
                let x1 = CGFloat((cursor + interval.duration) / total) * size.width
                let h0 = CGFloat(interval.startPowerFraction / maxP) * size.height
                let h1 = CGFloat(interval.endPowerFraction / maxP) * size.height
                var p = Path()
                p.move(to: CGPoint(x: x0, y: size.height))
                p.addLine(to: CGPoint(x: x0, y: size.height - h0))
                p.addLine(to: CGPoint(x: x1, y: size.height - h1))
                p.addLine(to: CGPoint(x: x1, y: size.height))
                p.closeSubpath()
                context.fill(p, with: .color(interval.zone.swiftUIColor.opacity(0.85)))
                cursor += interval.duration
            }
        }
        .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
