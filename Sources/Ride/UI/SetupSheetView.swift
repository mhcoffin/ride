import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RideKelpWorld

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
    var preferredSize: CGSize
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: SetupTab = .workouts
    @State private var workoutSubTab: WorkoutSubTab = .library
    @State private var workoutPendingDeletion: Workout?

    private let wildlifePresets: [(label: String, value: Double)] = [
        ("All Off", 0.0),
        ("Sparse", 0.25),
        ("Balanced", 0.60),
        ("Abundant", 1.0)
    ]

    public static let defaultHostSize = CGSize(width: 1280, height: 800)

    /// Computes a Settings sheet size covering ~80% of the host app window while preserving usable minimums
    /// and staying comfortably inside the host window bounds.
    public static func sheetSize(forHostSize hostSize: CGSize) -> CGSize {
        let validW = (hostSize.width.isFinite && hostSize.width > 100) ? hostSize.width : defaultHostSize.width
        let validH = (hostSize.height.isFinite && hostSize.height > 100) ? hostSize.height : defaultHostSize.height
        let width = min((validW * 0.94).rounded(), max(820, (validW * 0.80).rounded()))
        let height = min((validH * 0.94).rounded(), max(560, (validH * 0.80).rounded()))
        return CGSize(width: width, height: height)
    }

    public init(
        engine: RideEngine,
        strava: StravaUploader? = nil,
        updater: AppUpdater? = nil,
        initialTab: SetupTab = .workouts,
        preferredSize: CGSize? = nil,
        onOpenJerseyEditor: @escaping () -> Void = {},
        onOpenUpdates: @escaping () -> Void = {}
    ) {
        self.engine = engine
        self.strava = strava
        self.updater = updater
        self._selectedTab = State(initialValue: initialTab)
        self.preferredSize = preferredSize ?? Self.sheetSize(forHostSize: Self.defaultHostSize)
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
        .frame(width: preferredSize.width, height: preferredSize.height)
        .modifier(ClickActivationOverlay(controller: engine.clickController, activation: engine.clickActivation))
        .confirmationDialog(
            workoutPendingDeletion.map { "Delete “\($0.name)”?" } ?? "Delete Workout?",
            isPresented: Binding(
                get: { workoutPendingDeletion != nil },
                set: { if !$0 { workoutPendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: workoutPendingDeletion
        ) { workout in
            Button("Delete Workout", role: .destructive) {
                withAnimation(.easeInOut(duration: 0.18)) {
                    _ = engine.deleteWorkout(workout)
                }
                workoutPendingDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                workoutPendingDeletion = nil
            }
        } message: { workout in
            Text(deleteConfirmationMessage(for: workout))
        }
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

                if workoutSubTab == .library && engine.hasDeletedSampleWorkouts {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            engine.restoreBuiltInWorkouts()
                        }
                    } label: {
                        Label("Restore Built-in", systemImage: "arrow.counterclockwise")
                    }
                    .controlSize(.small)
                    .help("Restore deleted built-in workouts to the Library")
                }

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
                        WorkoutLibraryRow(
                            workout: workout,
                            isSelected: workout.id == engine.currentWorkout.id,
                            canDelete: engine.canDeleteWorkout(workout),
                            onSelect: {
                                engine.selectWorkout(workout, startPlaying: false)
                                dismiss()
                            },
                            onDelete: {
                                if engine.canDeleteWorkout(workout) {
                                    workoutPendingDeletion = workout
                                }
                            }
                        )
                    }
                }
            }
            .padding(20)
        }
    }

    // MARK: - Tab 2: Trainer & Sensors

    private var trainerAndSensorsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 18) {
                // Left column: FTP + ERG Control + Finish Behavior
                VStack(alignment: .leading, spacing: 16) {
                    // Rider Profile card: FTP (1 W precision), Weight, Units, Audio Cues
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("Rider Profile", systemImage: "bolt.fill")
                                .font(.headline)
                            Spacer()
                            Text(String(format: "%.2f W/kg", engine.ftp / max(RideEngine.minRiderWeightKg, engine.riderWeightKg)))
                                .font(.caption.weight(.bold).monospacedDigit())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.18), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }

                        // FTP (1 W precision)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text("FTP")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                TextField(
                                    "FTP",
                                    value: $engine.ftp,
                                    format: .number.precision(.fractionLength(0)).grouping(.never)
                                )
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .frame(width: 66)
                                Text("W")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                                Stepper("", value: $engine.ftp, in: 50...600, step: 1)
                                    .labelsHidden()
                            }
                            Slider(value: $engine.ftp, in: 50...600, step: 1)
                                .controlSize(.small)
                            Text("Scales %FTP workout targets into ERG watts sent to your smart trainer.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Divider()

                        // Rider Weight
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text("Rider Weight")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(engine.unitSystem.formatWeight(kg: engine.riderWeightKg))
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                if engine.unitSystem == .metric {
                                    Stepper("", value: $engine.riderWeightKg, in: 35...180, step: 0.5)
                                        .labelsHidden()
                                } else {
                                    Stepper("", value: imperialWeightBinding, in: 77...397, step: 1)
                                        .labelsHidden()
                                }
                            }
                            if engine.unitSystem == .metric {
                                Slider(value: $engine.riderWeightKg, in: 35...180, step: 0.5)
                                    .controlSize(.small)
                            } else {
                                Slider(value: imperialWeightBinding, in: 77...397, step: 1)
                                    .controlSize(.small)
                            }
                        }

                        Divider()

                        // Preferred Cadence & Standing Cadence Threshold (always visible in Strict & Soft-ERG)
                        VStack(alignment: .leading, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Preferred Cadence")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(Int(engine.softErgPreferredCadence.rounded())) RPM")
                                        .font(.caption.bold().monospaced())
                                        .monospacedDigit()
                                }
                                Slider(
                                    value: $engine.softErgPreferredCadence,
                                    in: RideEngine.preferredCadenceUIMinRPM...RideEngine.preferredCadenceUIMaxRPM,
                                    step: 1
                                )
                                .controlSize(.small)
                                Text("Neutral cruise cadence for Sky Islands & Kelp World vertical control and Soft-ERG auto-gearing.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            let maxStandingThreshold = RideEngine.maxStandingCadenceThreshold(
                                forPreferredCadence: engine.softErgPreferredCadence
                            )
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Standing Cadence Threshold")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(Int(engine.standingCadenceThresholdRPM.rounded())) RPM")
                                        .font(.caption.bold().monospaced())
                                        .monospacedDigit()
                                }
                                Slider(
                                    value: $engine.standingCadenceThresholdRPM,
                                    in: RideEngine.minStandingCadenceThresholdRPM...maxStandingThreshold,
                                    step: 1
                                )
                                .controlSize(.small)
                                Text("Pedaling below this cadence triggers out-of-the-saddle posture and Sky Islands / Kelp World standing ascent boost.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Divider()

                        // Drivetrain Preset (Road vs Climbing)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Drivetrain")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Picker("Drivetrain", selection: $engine.drivetrainPreset) {
                                    ForEach(DrivetrainPreset.allCases) { preset in
                                        Text(preset.title).tag(preset)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(width: 170)
                            }
                            Text("\(engine.drivetrainPreset.shortSpec) — \(engine.drivetrainPreset.detailDescription)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Divider()

                        // Display Units
                        HStack {
                            Text("Display Units")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Picker("Units", selection: $engine.unitSystem) {
                                ForEach(MeasurementUnitSystem.allCases) { system in
                                    Text(system.title).tag(system)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 170)
                        }

                        Divider()

                        // Interval Audio Cues & Volume
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle(isOn: $engine.intervalAudioCuesEnabled) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Interval Audio Cues")
                                        .font(.caption.weight(.semibold))
                                    Text("3-2-1 countdown ticks and transition chimes before each interval.")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .toggleStyle(.switch)
                            .controlSize(.small)

                            let volumePercent = Int((engine.intervalAudioVolume * 100.0).rounded())
                            let canPlayAudio = engine.intervalAudioCuesEnabled && engine.intervalAudioVolume > 0
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Image(systemName: intervalAudioVolumeIcon)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 16, alignment: .leading)
                                    Text("Cue Volume")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(volumePercent)%")
                                        .font(.caption.bold().monospaced())
                                        .monospacedDigit()
                                        .foregroundStyle(canPlayAudio ? .primary : .secondary)
                                    Button {
                                        engine.previewIntervalAudioCue()
                                    } label: {
                                        Text("Test")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(canPlayAudio ? Color.accentColor : Color.secondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Color.primary.opacity(0.06), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!canPlayAudio)
                                    .help("Play a sample interval chime at the current volume")
                                    .accessibilityLabel("Test interval audio cue")
                                }

                                Slider(
                                    value: $engine.intervalAudioVolume,
                                    in: RideEngine.minIntervalAudioVolume...RideEngine.maxIntervalAudioVolume,
                                    onEditingChanged: { isEditing in
                                        if !isEditing {
                                            engine.previewIntervalAudioCue()
                                        }
                                    }
                                )
                                .controlSize(.small)
                                .accessibilityLabel("Interval Audio Volume")
                                .accessibilityValue("\(volumePercent)%")
                            }
                            .disabled(!engine.intervalAudioCuesEnabled)
                            .opacity(engine.intervalAudioCuesEnabled ? 1.0 : 0.45)
                        }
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
                            Text("Wake your FTMS smart trainer (Wahoo KICKR, Tacx, Elite, Saris, etc.) by spinning the pedals, then click Scan BLE.")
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

                ZwiftClickMappingCard(engine: engine, controller: engine.clickController)
            }
            .padding(20)
        }
    }

    private var imperialWeightBinding: Binding<Double> {
        Binding(
            get: {
                let lb = (engine.riderWeightKg * MeasurementUnitSystem.poundsPerKilogram).rounded()
                return max(77.0, min(397.0, lb))
            },
            set: { newLb in
                engine.riderWeightKg = MeasurementUnitSystem.imperial.kg(fromDisplayWeight: newLb)
            }
        )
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
                // Left column: Graphics & Power, Section Markers, Rider Appearance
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

                    // Sky Islands & Kelp World Currents
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("Sky & Kelp Currents", systemImage: "wind")
                                .font(.headline)
                            Spacer()
                            if abs(engine.skyCurrentsProminence - RideEngine.defaultSkyCurrentsProminence) >= 0.005 {
                                Button("Reset") {
                                    engine.skyCurrentsProminence = RideEngine.defaultSkyCurrentsProminence
                                }
                                .font(.caption2.weight(.semibold))
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                                .help("Reset Currents Visibility back to 100%")
                                .accessibilityLabel("Reset Currents Visibility to 100%")
                            }
                        }

                        let prominencePercent = Int((engine.skyCurrentsProminence * 100.0).rounded())
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Currents Visibility")
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text("\(prominencePercent)%")
                                    .font(.caption.bold().monospaced())
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }

                            Slider(
                                value: $engine.skyCurrentsProminence,
                                in: RideEngine.minSkyCurrentsProminence...RideEngine.maxSkyCurrentsProminence,
                                step: 0.05
                            )
                            .controlSize(.small)
                            .accessibilityLabel("Currents Visibility")
                            .accessibilityValue("\(prominencePercent)%")
                        }

                        Text("Adjusts Sky Islands & Kelp World updrafts, downdrafts, and currents for different displays.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

                    // Rider Appearance (Jersey, Bibs, Socks, Shoes, Hair, Skin)
                    RiderAppearanceCard(engine: engine, onOpenJerseyEditor: onOpenJerseyEditor)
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
                            let landMatch: Bool = WildlifeSpecies.allCases.allSatisfy {
                                abs(engine.wildlifeDensities[$0] - preset.value) < 0.03
                            }
                            let marineMatch: Bool = KelpFaunaSpecies.allCases.allSatisfy {
                                abs(engine.kelpFaunaDensities[$0] - preset.value) < 0.03
                            }
                            let isUniformMatch: Bool = landMatch && marineMatch
                            let fill: Color = isUniformMatch ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.06)
                            Button {
                                engine.wildlifeDensities.setAll(preset.value)
                                engine.kelpFaunaDensities = KelpFaunaDensitySettings.uniform(preset.value)
                            } label: {
                                Text(preset.label)
                                    .font(.caption.weight(isUniformMatch ? .bold : .medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .background(fill, in: RoundedRectangle(cornerRadius: 7))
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

                    KelpWorldSettingsSection(engine: engine)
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

    private var intervalAudioVolumeIcon: String {
        if !engine.intervalAudioCuesEnabled || engine.intervalAudioVolume <= 0.005 {
            return "speaker.slash.fill"
        } else if engine.intervalAudioVolume < 0.34 {
            return "speaker.wave.1.fill"
        } else if engine.intervalAudioVolume < 0.67 {
            return "speaker.wave.2.fill"
        } else {
            return "speaker.wave.3.fill"
        }
    }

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
        if !engine.wildlifeDensities.anyEnabled && !engine.kelpFaunaDensities.anyEnabled { return "All Off" }
        let landActive = WildlifeSpecies.allCases.filter { engine.wildlifeDensities[$0] > 0.005 }.count
        let marineActive = KelpFaunaSpecies.allCases.filter { engine.kelpFaunaDensities[$0] > 0.005 }.count
        let totalCount = WildlifeSpecies.allCases.count + KelpFaunaSpecies.allCases.count
        return "\(landActive + marineActive)/\(totalCount) active"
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

    private func deleteConfirmationMessage(for workout: Workout) -> String {
        let base: String
        if workout.isBuiltInSample {
            base = "This built-in workout will be removed from your Library. You can restore built-in workouts at any time."
        } else {
            base = "This workout will be permanently removed from your Library."
        }
        guard workout.id == engine.currentWorkout.id,
              let fallback = engine.fallbackWorkoutIfDeleted(workout) else {
            return base
        }
        if engine.activityRecorder.canFinishRide && !engine.activityRecorder.isCurrentSessionSimulated {
            return "\(base) Your active ride will be saved before switching to “\(fallback.name)”."
        }
        return "\(base) Ride will switch to “\(fallback.name)”."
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

private struct WorkoutLibraryRow: View {
    let workout: Workout
    let isSelected: Bool
    let canDelete: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    @State private var isHoveringRow = false
    @State private var isHoveringDelete = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onSelect) {
                HStack(spacing: 14) {
                    MiniWorkoutThumbnail(workout: workout)
                        .frame(width: 118, height: 44)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(workout.name)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                            Text(workout.category)
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.quaternary, in: Capsule())
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        if !workout.subtitle.isEmpty {
                            Text(workout.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(formatTime(workout.totalDuration))
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                        Text("\(workout.intervals.count) intervals")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.vertical, 10)
                .padding(.leading, 10)
                .padding(.trailing, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(deleteIconColor)
                    .frame(width: 28, height: 28)
                    .background(
                        isHoveringDelete && canDelete
                            ? Color.red.opacity(0.16)
                            : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .disabled(!canDelete)
            .onHover { isHoveringDelete = $0 }
            .help(canDelete ? "Delete “\(workout.name)”" : "At least one workout must remain in the library.")
            .accessibilityLabel("Delete \(workout.name)")
            .padding(.trailing, 8)
        }
        .background(
            isSelected
                ? Color.accentColor.opacity(0.18)
                : (isHoveringRow ? Color.secondary.opacity(0.13) : Color.secondary.opacity(0.08)),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
        )
        .onHover { isHoveringRow = $0 }
        .contextMenu {
            Button {
                onSelect()
            } label: {
                Label("Load Workout", systemImage: "play.fill")
            }
            Divider()
            Button(role: .destructive, action: onDelete) {
                Label("Delete Workout…", systemImage: "trash")
            }
            .disabled(!canDelete)
        }
    }

    private var deleteIconColor: Color {
        if !canDelete {
            return Color.secondary.opacity(0.30)
        }
        if isHoveringDelete {
            return .red
        }
        return isHoveringRow ? .secondary : Color.secondary.opacity(0.65)
    }
}

private struct UpdateSettingsCard: View {
    @ObservedObject var updater: AppUpdater
    var onOpenUpdates: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Software Updates", systemImage: "arrow.down.circle")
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
            return "Update ready: \(manifest.displayVersionLabel)."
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
