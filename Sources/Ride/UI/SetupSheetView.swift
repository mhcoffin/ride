import SwiftUI
import AppKit
import UniformTypeIdentifiers

public enum SetupTab: String, CaseIterable, Identifiable {
    case workouts = "Workouts"
    case trainer = "Trainer & Sensors"
    case world = "World & Graphics"
    case strava = "Strava & Rides"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .workouts: return "chart.bar.xaxis"
        case .trainer: return "antenna.radiowaves.left.and.right"
        case .world: return "sparkles"
        case .strava: return "arrow.up.circle"
        }
    }
}

private enum WorkoutSubTab: String, CaseIterable, Identifiable {
    case library = "Library"
    case trainerRoad = "TrainerRoad"
    case quickEntry = "Quick Entry"

    var id: String { rawValue }
}

/// Unified Ride Settings modal with 4 logical tabs:
/// Workouts, Trainer & Sensors, World & Graphics, and Strava & Rides.
public struct SetupSheetView: View {
    @ObservedObject var engine: RideEngine
    var strava: StravaUploader?
    var updater: AppUpdater?
    var onOpenJerseyEditor: () -> Void
    var onOpenUpdates: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: SetupTab = .workouts
    @State private var workoutSubTab: WorkoutSubTab = .library
    @State private var cachedJerseyPreview: NSImage? = nil

    private let wildlifePresets: [(label: String, value: Double)] = [
        ("All Off", 0.0),
        ("Sparse", 0.25),
        ("Balanced", 0.60),
        ("Abundant", 1.0)
    ]

    public init(
        engine: RideEngine,
        strava: StravaUploader? = nil,
        updater: AppUpdater? = nil,
        initialTab: SetupTab = .workouts,
        onOpenJerseyEditor: @escaping () -> Void = {},
        onOpenUpdates: @escaping () -> Void = {}
    ) {
        self.engine = engine
        self.strava = strava
        self.updater = updater
        self._selectedTab = State(initialValue: initialTab)
        self.onOpenJerseyEditor = onOpenJerseyEditor
        self.onOpenUpdates = onOpenUpdates
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header with 4 logical tabs
            HStack(spacing: 14) {
                Text("Settings")
                    .font(.title3.bold())

                Picker("Section", selection: $selectedTab) {
                    ForEach(SetupTab.allCases) { tab in
                        Label(tab.rawValue, systemImage: tab.icon).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 620)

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
                workoutsTab
            case .trainer:
                trainerAndSensorsTab
            case .world:
                worldAndGraphicsTab
            case .strava:
                stravaAndRidesTab
            }
        }
        .frame(width: 880, height: 610)
    }

    // MARK: - Tab 1: Workouts

    private var workoutsTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Workout Source", selection: $workoutSubTab) {
                    ForEach(WorkoutSubTab.allCases) { sub in
                        Text(sub.rawValue).tag(sub)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 320)

                Spacer()

                Button {
                    openWorkoutFilePicker()
                } label: {
                    Label("Import .zwo / .mrc / .erg", systemImage: "square.and.arrow.down")
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            Divider()

            switch workoutSubTab {
            case .library:
                workoutsLibraryList
            case .trainerRoad:
                TrainerRoadCaptureView(engine: engine) {
                    dismiss()
                }
            case .quickEntry:
                QuickWorkoutBuilderView(engine: engine) {
                    dismiss()
                }
            }
        }
    }

    private var workoutsLibraryList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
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

    // MARK: - Tab 2: Trainer & Sensors

    private var trainerAndSensorsTab: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 18) {
                // Left column: FTP + ERG Control + Finish Behavior
                VStack(alignment: .leading, spacing: 16) {
                    // FTP card
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Rider FTP", systemImage: "bolt.fill")
                            .font(.headline)
                        HStack {
                            Text("\(Int(engine.ftp)) W")
                                .font(.system(size: 30, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Spacer()
                            Stepper("", value: $engine.ftp, in: 100...450, step: 5)
                                .labelsHidden()
                        }
                        Slider(value: $engine.ftp, in: 100...450, step: 5)
                        Text("Scales %FTP workout targets into ERG watts sent to your Wahoo KICKR.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

                    // ERG Control Mode card
                    VStack(alignment: .leading, spacing: 10) {
                        Label("ERG Control Mode", systemImage: "dial.medium.fill")
                            .font(.headline)

                        HStack(spacing: 6) {
                            ForEach(ErgControlMode.allCases) { mode in
                                let selected = engine.ergControlMode == mode
                                Button {
                                    engine.ergControlMode = mode
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: mode.iconName)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(mode.title)
                                            .font(.system(size: 12, weight: selected ? .bold : .medium))
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(
                                        selected ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .strokeBorder(selected ? Color.accentColor.opacity(0.70) : Color.clear, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Text(engine.ergControlMode.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        if engine.ergControlMode == .softERG {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Auto-Gear Cadence")
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    Text("\(Int(engine.softErgPreferredCadence.rounded())) RPM")
                                        .font(.caption.bold().monospaced())
                                        .monospacedDigit()
                                }
                                Slider(value: $engine.softErgPreferredCadence, in: 70...100, step: 1)
                                    .controlSize(.small)
                                HStack {
                                    Text(String(format: "Zwift Cog Auto-Cal: %.2f×", engine.softErgDrivetrainScale))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if abs(engine.softErgDrivetrainScale - 1.0) >= 0.03 {
                                        Button("Reset") {
                                            engine.resetSoftErgCalibration()
                                        }
                                        .font(.caption2.weight(.semibold))
                                        .buttonStyle(.plain)
                                        .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                            .padding(10)
                            .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                        }

                        Divider()

                        Toggle(isOn: $engine.continueAfterWorkout) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Continue Past Finish")
                                    .font(.caption.weight(.semibold))
                                Text("Keep riding at the final ERG target after the workout ends.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                    .padding(16)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                }
                .frame(maxWidth: .infinity)

                // Right column: Trainer Mode + Connected Sensors + BLE Discovery
                VStack(alignment: .leading, spacing: 14) {
                    Label("Smart Trainer & Sensors", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.headline)

                    Picker("Mode", selection: $engine.trainerMode) {
                        ForEach(TrainerMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    ClickSettingsView(controller: engine.clickController)

                    if engine.trainerMode == .simulator {
                        Text("Desk Simulator tracks ERG power targets smoothly so you can preview generated courses, climbs, and visual styles right at your desk.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        connectedSensorsPanel

                        Divider()

                        HStack {
                            Text("Nearby BLE Sensors")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if engine.bluetoothSensorStatus.rememberedTrainerName != nil ||
                                engine.bluetoothSensorStatus.rememberedHeartRateName != nil {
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

                        if let savedName = engine.bluetoothSensorStatus.rememberedTrainerName ?? engine.bluetoothSensorStatus.rememberedHeartRateName {
                            Text("Auto-reconnects to \(savedName) on launch or signal drop.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        if engine.discoveredDevices.isEmpty {
                            Text("Spin the pedals on your Wahoo KICKR to wake it up, then click Scan BLE.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        } else {
                            VStack(spacing: 6) {
                                ForEach(engine.discoveredDevices) { dev in
                                    discoveredDeviceRow(dev)
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(20)
        }
    }

    private var connectedSensorsPanel: some View {
        let status = engine.bluetoothSensorStatus
        return VStack(alignment: .leading, spacing: 8) {
            Text("Connected Sensors")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)

            // Trainer status row
            HStack(spacing: 10) {
                Circle()
                    .fill(
                        status.connectedTrainerID != nil
                            ? Color.green
                            : (status.connectingTrainerID != nil ? Color.orange : Color.secondary.opacity(0.45))
                    )
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 2) {
                    if let name = status.connectedTrainerName {
                        HStack(spacing: 6) {
                            Text(name)
                                .font(.caption.bold())
                            Text(status.hasTrainerControl ? "ERG Ready" : "Acquiring ERG…")
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    (status.hasTrainerControl ? Color.green : Color.orange).opacity(0.20),
                                    in: Capsule()
                                )
                                .foregroundStyle(status.hasTrainerControl ? Color.green : Color.orange)
                        }
                        Text("\(Int(engine.currentWatts.rounded())) W · \(Int(engine.cadenceRPM.rounded())) RPM")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else if let name = status.connectingTrainerName {
                        HStack(spacing: 6) {
                            Text(name).font(.caption.bold())
                            ProgressView().controlSize(.mini)
                        }
                        Text(engine.trainerState.displayTitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Smart Trainer")
                            .font(.caption.bold())
                        Text(engine.trainerState.displayTitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if status.connectedTrainerID != nil || status.connectingTrainerID != nil {
                    Button("Disconnect") {
                        engine.disconnectBluetoothTrainer()
                    }
                    .controlSize(.mini)
                }
            }
            .padding(9)
            .background(.background, in: RoundedRectangle(cornerRadius: 8))

            // Heart Rate status row
            HStack(spacing: 10) {
                Circle()
                    .fill(
                        status.connectedHeartRateID != nil
                            ? Color.green
                            : (status.connectingHeartRateID != nil ? Color.orange : Color.secondary.opacity(0.45))
                    )
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 2) {
                    if let hrName = status.connectedHeartRateName {
                        Text(hrName)
                            .font(.caption.bold())
                        Text(engine.heartRateBPM.map { "\($0) BPM" } ?? "Waiting for heart rate…")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else if let hrName = status.connectingHeartRateName {
                        HStack(spacing: 6) {
                            Text(hrName).font(.caption.bold())
                            ProgressView().controlSize(.mini)
                        }
                        Text("Connecting…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Heart Rate Monitor")
                            .font(.caption.bold())
                        Text("Not connected")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if status.connectedHeartRateID != nil || status.connectingHeartRateID != nil {
                    Button("Disconnect") {
                        engine.disconnectBluetoothHeartRate()
                    }
                    .controlSize(.mini)
                }
            }
            .padding(9)
            .background(.background, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func discoveredDeviceRow(_ dev: DiscoveredDevice) -> some View {
        let rowState = engine.bluetoothSensorStatus.rowState(for: dev.id)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(dev.name).font(.caption.bold())
                Text("\(dev.kind.rawValue) · \(dev.rssi) dBm")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            switch rowState {
            case .connected:
                HStack(spacing: 6) {
                    Label("Connected", systemImage: "checkmark.circle.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.green)
                    Button("Disconnect") {
                        if dev.kind == .heartRate {
                            engine.disconnectBluetoothHeartRate()
                        } else {
                            engine.disconnectBluetoothTrainer()
                        }
                    }
                    .controlSize(.mini)
                }
            case .connecting:
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Connecting…")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            case .disconnected:
                Button("Connect") {
                    engine.connectBluetoothDevice(dev)
                }
                .controlSize(.small)
            }
        }
        .padding(8)
        .background(
            rowState == .connected ? Color.green.opacity(0.08) : Color(nsColor: .textBackgroundColor).opacity(0.55),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(rowState == .connected ? Color.green.opacity(0.45) : Color.clear, lineWidth: 1)
        )
    }

    // MARK: - Tab 3: World & Graphics

    private var worldAndGraphicsTab: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 18) {
                // Left column: Graphics & Power, Section Markers, Rider Jersey, 3D Assets
                VStack(alignment: .leading, spacing: 16) {
                    // Graphics & Power
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Graphics & Power", systemImage: "fan.fill")
                                .font(.headline)
                            Spacer()
                            Text(graphicsSummaryText)
                                .font(.caption.weight(.semibold).monospaced())
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 6) {
                            ForEach(GraphicsQualityPreset.allCases) { preset in
                                let selected = engine.renderPerformance.matchingQuickPreset == preset
                                Button {
                                    switch preset {
                                    case .high: engine.renderPerformance = .high
                                    case .balanced: engine.renderPerformance = .balanced
                                    case .quiet: engine.renderPerformance = .quiet
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: preset.iconName)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(preset.title)
                                            .font(.system(size: 11.5, weight: selected ? .bold : .medium))
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(
                                        selected ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .strokeBorder(selected ? Color.accentColor.opacity(0.70) : Color.clear, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Text(engine.renderPerformance.quality.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        VStack(alignment: .leading, spacing: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Render Scale")
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    Text(renderScaleDetailText)
                                        .font(.caption.bold().monospaced())
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }

                                Slider(
                                    value: $engine.renderPerformance.renderScale,
                                    in: RenderPerformanceSettings.minRenderScale...RenderPerformanceSettings.maxRenderScale,
                                    step: 0.05
                                )
                                .controlSize(.small)
                            }

                            HStack(spacing: 6) {
                                Text("Frame Cap")
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                ForEach(RenderFrameRateCap.allCases) { cap in
                                    let selected = engine.renderPerformance.maxFPS == cap
                                    Button {
                                        engine.renderPerformance.maxFPS = cap
                                    } label: {
                                        Text(cap.title)
                                            .font(.caption.weight(selected ? .bold : .medium).monospaced())
                                            .monospacedDigit()
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(
                                                selected ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.06),
                                                in: RoundedRectangle(cornerRadius: 6)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 6)
                                                    .strokeBorder(selected ? Color.accentColor.opacity(0.70) : Color.clear, lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            Divider().opacity(0.4)

                            Toggle(isOn: $engine.isSafeMode2D) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("HUD-Only Safe Mode (Pause 3D · Key G)")
                                        .font(.caption.weight(.semibold))
                                    Text("Suspends 3D Metal rendering while keeping trainer ERG control and FIT power recording active.")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .padding(16)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

                    // Section Markers
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Section Markers", systemImage: "signpost.right.fill")
                            .font(.headline)

                        HStack(spacing: 6) {
                            ForEach(SectionMarkerStyle.allCases) { style in
                                let selected = engine.sectionMarkerStyle == style
                                Button {
                                    engine.sectionMarkerStyle = style
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: style.iconName)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(style.title)
                                            .font(.system(size: 12, weight: selected ? .bold : .medium))
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(
                                        selected ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .strokeBorder(selected ? Color.accentColor.opacity(0.70) : Color.clear, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Text(engine.sectionMarkerStyle.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

                    // Rider Jersey
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Rider Jersey", systemImage: "tshirt.fill")
                            .font(.headline)

                        HStack(spacing: 6) {
                            let usingCustom = engine.customJersey.isEnabled && engine.hasCustomJerseyPhoto
                            Button {
                                engine.customJersey.isEnabled = false
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "flame.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text("Zone Color")
                                        .font(.system(size: 12, weight: !usingCustom ? .bold : .medium))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    !usingCustom ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(!usingCustom ? Color.accentColor.opacity(0.70) : Color.clear, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)

                            Button {
                                if engine.hasCustomJerseyPhoto {
                                    engine.customJersey.isEnabled = true
                                } else {
                                    presentCustomJerseyOpenPanel(for: engine) {
                                        onOpenJerseyEditor()
                                    }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "photo.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text("Custom Photo")
                                        .font(.system(size: 12, weight: usingCustom ? .bold : .medium))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    usingCustom ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(usingCustom ? Color.accentColor.opacity(0.70) : Color.clear, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        if engine.hasCustomJerseyPhoto {
                            HStack(spacing: 10) {
                                if let preview = cachedJerseyPreview {
                                    Image(nsImage: preview)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: 46, height: 54)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
                                        )
                                }

                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 6) {
                                        Button("Adjust Fit…") {
                                            engine.customJersey.isEnabled = true
                                            onOpenJerseyEditor()
                                        }
                                        .controlSize(.small)

                                        Button("Replace…") {
                                            presentCustomJerseyOpenPanel(for: engine) {
                                                onOpenJerseyEditor()
                                            }
                                        }
                                        .controlSize(.small)
                                    }

                                    Button(role: .destructive) {
                                        engine.clearCustomJerseyPhoto()
                                    } label: {
                                        Text("Remove Photo")
                                            .font(.caption2.weight(.medium))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(8)
                            .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                        } else {
                            Text("Pick a flat-lay photo of the back of your jersey to wear it on the 3D cyclist.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if let err = engine.customJerseyError {
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    .padding(16)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                    .onAppear { refreshJerseyPreview() }
                    .onChange(of: engine.customJerseyPhotoID) { _, _ in refreshJerseyPreview() }
                    .onChange(of: engine.customJersey) { _, _ in refreshJerseyPreview() }

                    // Custom 3D Assets
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Custom 3D Assets (.usdz / .glb)", systemImage: "cube.transparent.fill")
                            .font(.headline)
                        Text("Drop named models (e.g. bear.usdz, stag.glb, conifer.glb) into the Assets folder to override procedural meshes with PBR textures.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button {
                                let dir = AssetCatalog.userAssetsDirectory
                                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                                NSWorkspace.shared.open(dir)
                            } label: {
                                Label("Open Folder", systemImage: "folder")
                            }
                            .controlSize(.small)

                            Button {
                                NotificationCenter.default.post(name: MetalRideRenderer.reloadAssetsNotification, object: nil)
                            } label: {
                                Label("Reload", systemImage: "arrow.clockwise")
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(16)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                }
                .frame(maxWidth: .infinity)

                // Right column: Scene Wildlife
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Scene Wildlife", systemImage: "pawprint.fill")
                            .font(.headline)
                        Spacer()
                        Text(wildlifeSummaryText)
                            .font(.caption.weight(.semibold).monospaced())
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 6) {
                        ForEach(wildlifePresets, id: \.label) { preset in
                            let isUniformMatch = WildlifeSpecies.allCases.allSatisfy {
                                abs(engine.wildlifeDensities[$0] - preset.value) < 0.03
                            }
                            Button {
                                engine.wildlifeDensities.setAll(preset.value)
                            } label: {
                                Text(preset.label)
                                    .font(.caption.weight(isUniformMatch ? .bold : .medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .background(
                                        isUniformMatch ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 7)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    ForEach(WildlifeCategory.allCases) { category in
                        let catEnabled = engine.wildlifeDensities.isCategoryEnabled(category)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label(category.title, systemImage: category.iconName)
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    engine.wildlifeDensities.setCategory(category, to: catEnabled ? 0.0 : 0.60)
                                } label: {
                                    Text(catEnabled ? "Turn Off" : "Turn On")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(catEnabled ? Color.secondary : Color.accentColor)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }

                            ForEach(category.species) { species in
                                speciesSliderRow(species)
                            }
                        }
                        .padding(10)
                        .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(20)
        }
    }

    // MARK: - Tab 4: Strava & Rides (+ Software Updates)

    private var stravaAndRidesTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let strava {
                    StravaSetupView(engine: engine, recorder: engine.activityRecorder, strava: strava, embeddedInScrollView: true)
                } else {
                    Text("Strava uploader unavailable.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(20)
                }

                if let updater {
                    UpdateSettingsCard(updater: updater, onOpenUpdates: onOpenUpdates)
                }
            }
            .padding(20)
        }
    }

    // MARK: - Helpers

    private var graphicsSummaryText: String {
        let pct = Int((engine.renderPerformance.renderScale * 100.0).rounded())
        let fps = engine.renderPerformance.maxFPS.rawValue
        if engine.renderPerformance.matchingQuickPreset == nil {
            return "Custom · \(pct)% · \(fps) FPS"
        }
        return "\(pct)% · \(fps) FPS"
    }

    private var renderScaleDetailText: String {
        let pct = Int((engine.renderPerformance.renderScale * 100.0).rounded())
        if pct >= 100 {
            return "100% (Native)"
        }
        let pxPct = Int((engine.renderPerformance.relativePixelLoad * 100.0).rounded())
        return "\(pct)% (\(pxPct)% px)"
    }

    private var wildlifeSummaryText: String {
        if !engine.wildlifeDensities.anyEnabled { return "All Off" }
        let activeCount = WildlifeSpecies.allCases.filter { engine.wildlifeDensities[$0] > 0.005 }.count
        return "\(activeCount)/\(WildlifeSpecies.allCases.count) active"
    }

    private func refreshJerseyPreview() {
        guard let cgSrc = engine.customJerseySourceCGImage else {
            cachedJerseyPreview = nil
            return
        }
        cachedJerseyPreview = CustomJerseyTextureBuilder.makeTorsoPreviewImage(
            source: cgSrc,
            settings: engine.customJersey,
            width: 84,
            height: 98
        )
    }

    @ViewBuilder
    private func speciesSliderRow(_ species: WildlifeSpecies) -> some View {
        let val = engine.wildlifeDensities[species]
        let isOff = val <= 0.005
        let binding = Binding<Double>(
            get: { engine.wildlifeDensities[species] },
            set: { engine.wildlifeDensities[species] = $0 }
        )

        HStack(spacing: 8) {
            Text(species.displayName)
                .font(.caption.weight(isOff ? .regular : .medium))
                .foregroundStyle(isOff ? .secondary : .primary)
                .frame(width: 98, alignment: .leading)
                .lineLimit(1)

            Slider(value: binding, in: 0...1, step: 0.05)
                .controlSize(.small)

            Button {
                engine.wildlifeDensities[species] = isOff ? species.defaultDensity : 0.0
            } label: {
                Text(isOff ? "Off" : "\(Int((val * 100).rounded()))%")
                    .font(.caption2.bold().monospaced())
                    .monospacedDigit()
                    .foregroundStyle(isOff ? .secondary : .primary)
                    .frame(width: 36, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .help("Click to toggle \(species.displayName) on/off")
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

private struct UpdateSettingsCard: View {
    @ObservedObject var updater: AppUpdater
    var onOpenUpdates: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Software Updates", systemImage: "icloud.and.arrow.down")
                    .font(.headline)
                Spacer()
                Text(updater.currentVersion.description)
                    .font(.caption.weight(.medium).monospaced())
                    .foregroundStyle(.secondary)
            }

            Text(statusSubtitle)
                .font(.caption)
                .foregroundStyle(statusColor)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Button(action: onOpenUpdates) {
                    Label(
                        updater.availableRelease != nil ? "Install Update…" : "Check for Updates…",
                        systemImage: updater.availableRelease != nil ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath"
                    )
                }
                .controlSize(.small)

                Spacer()

                Toggle("Check automatically on launch", isOn: $updater.autoCheckOnLaunch)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.caption)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }

    private var statusSubtitle: String {
        switch updater.state {
        case .idle:
            return "Checks \(updater.displayReleasesPath) for published builds."
        case .checking:
            return "Checking \(updater.displayReleasesPath)…"
        case .upToDate(let checkedAt):
            return "Up to date (checked \(checkedAt.formatted(date: .omitted, time: .shortened)))."
        case .updateAvailable(let manifest):
            return "Update ready: v\(manifest.version) (build \(manifest.build))."
        case .downloadingFromICloud(let manifest):
            return "Downloading v\(manifest.version) from iCloud Drive…"
        case .installing(_, let stage):
            return stage
        case .folderUnavailable:
            return "Releases folder not found yet (\(updater.displayReleasesPath))."
        case .failed(let message):
            return message
        }
    }

    private var statusColor: Color {
        switch updater.state {
        case .updateAvailable: return .green
        case .folderUnavailable: return .orange
        case .failed: return .red
        default: return .secondary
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

private struct ClickSettingsView: View {
    @ObservedObject var controller: ZwiftClickController
    @AppStorage(ZwiftClickController.enabledKey) private var enabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Zwift Click V2", isOn: $enabled)
                .font(.subheadline.weight(.semibold))
                .toggleStyle(.switch)
                .controlSize(.small)
            Text("Hold − to look left or + to look right. Release to center.")
                .foregroundStyle(.secondary)
            if enabled {
                if let message = controller.bluetoothMessage {
                    Text(message).foregroundStyle(.orange)
                } else {
                    HStack(spacing: 12) {
                        podStatus(.left, "− Left", .minus)
                        podStatus(.right, "+ Right", .plus)
                    }
                    if controller.status.count < 2 {
                        Text("Press a button on each pod to wake it. Ride connects automatically.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
    }

    private func podStatus(_ side: ClickPod, _ label: String, _ button: ClickButtons) -> some View {
        let pressed = controller.buttons.contains(button)
        return VStack(alignment: .leading, spacing: 2) {
            Text(label).bold()
            Text(pressed ? "Pressed" : controller.status[side] ?? "Searching…")
                .foregroundStyle(pressed ? Color.green : .secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
