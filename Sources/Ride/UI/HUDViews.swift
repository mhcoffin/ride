import SwiftUI

public struct TopControlBar: View {
    @ObservedObject var engine: RideEngine
    @Binding var showSetupSheet: Bool
    @Binding var showJerseyEditor: Bool
    @Binding var showUpdateSheet: Bool
    @Binding var showFinishSheet: Bool
    var updater: AppUpdater?
    @State private var showSettingsPopover = false

    public init(
        engine: RideEngine,
        showSetupSheet: Binding<Bool>,
        showJerseyEditor: Binding<Bool> = .constant(false),
        showUpdateSheet: Binding<Bool> = .constant(false),
        showFinishSheet: Binding<Bool> = .constant(false),
        updater: AppUpdater? = nil
    ) {
        self.engine = engine
        self._showSetupSheet = showSetupSheet
        self._showJerseyEditor = showJerseyEditor
        self._showUpdateSheet = showUpdateSheet
        self._showFinishSheet = showFinishSheet
        self.updater = updater
    }

    public var body: some View {
        HStack(spacing: 10) {
            // Workout picker button
            Button {
                showSetupSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "figure.indoor.cycle")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(engine.currentZone.swiftUIColor)
                    Text(engine.currentWorkout.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .opacity(0.7)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.black.opacity(0.55), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
            }
            .buttonStyle(.plain)

            // Pluggable Visual Style Switcher
            HStack(spacing: 3) {
                ForEach(VisualStyle.allCases) { style in
                    let selected = engine.visualStyle == style
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            engine.visualStyle = style
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: style.iconName)
                                .font(.system(size: 11, weight: .semibold))
                            Text(style.title)
                                .font(.system(size: 11.5, weight: selected ? .bold : .medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            selected
                                ? style.accentColor.opacity(0.85)
                                : Color.clear,
                            in: Capsule()
                        )
                        .foregroundStyle(selected ? .white : .white.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                    .help("\(style.subtitle) (Key \(style.shortcutKey))")
                }
            }
            .padding(3)
            .background(.black.opacity(0.55), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))

            Spacer()

            // Transport & Preview Speed Controls
            HStack(spacing: 6) {
                Button { engine.skipInterval(delta: -1) } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 11))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("Previous Interval")

                Button { engine.togglePlayPause() } label: {
                    Image(systemName: engine.isEffectivelyPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 28, height: 26)
                        .background(engine.currentZone.swiftUIColor.opacity(0.85), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Play / Pause (Space)")

                Button { engine.skipInterval(delta: 1) } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 11))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("Next Interval")

                Divider().frame(height: 14).overlay(.white.opacity(0.2))

                Button { engine.cyclePlaybackSpeed() } label: {
                    Text("\(Int(engine.playbackSpeed))×")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(engine.playbackSpeed > 1 ? Color.orange.opacity(0.8) : Color.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Preview Speed (1× / 4× / 12×)")

                if engine.canFreeze {
                    Button { engine.toggleFreeze() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "snowflake")
                                .font(.system(size: 11, weight: .bold))
                            Text("Freeze")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            engine.isFrozen ? Color.cyan.opacity(0.75) : Color.white.opacity(0.12),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Freeze rendering & simulation to save power (F)")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.55), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))

            // Finish & Save/Upload ride button (shown once >= 5s of ride data is recorded)
            FinishRideTopBarButton(
                recorder: engine.activityRecorder,
                isExtendedRide: engine.isExtendedRide
            ) {
                showFinishSheet = true
            }

            // Trainer status badge (opens Setup sheet)
            Button {
                showSetupSheet = true
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(engine.trainerState.isReady ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(engine.trainerState.displayTitle)
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(.black.opacity(0.55), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
            }
            .buttonStyle(.plain)

            // Update-available badge (shown quietly when a newer iCloud Drive release is ready)
            if let updater {
                UpdateTopBarBadge(updater: updater) {
                    showUpdateSheet = true
                }
            }

            // Settings affordance (section markers, wildlife density & future ride preferences)
            Button {
                showSettingsPopover.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                    Text("Settings")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.black.opacity(0.55), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Ride Settings (Section Markers, Wildlife & Preferences)")
            .popover(isPresented: $showSettingsPopover, arrowEdge: .bottom) {
                RideSettingsPopover(
                    engine: engine,
                    updater: updater,
                    onOpenJerseyEditor: {
                        showSettingsPopover = false
                        DispatchQueue.main.async {
                            showJerseyEditor = true
                        }
                    },
                    onOpenUpdates: {
                        showSettingsPopover = false
                        DispatchQueue.main.async {
                            showUpdateSheet = true
                            if updater?.availableRelease == nil {
                                updater?.checkForUpdates(userInitiated: true)
                            }
                        }
                    }
                )
            }

            // Minimal HUD toggle
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    engine.showMinimalHUD.toggle()
                }
            } label: {
                Image(systemName: engine.showMinimalHUD ? "eye.fill" : "eye.slash.fill")
                    .font(.system(size: 12))
                    .frame(width: 30, height: 30)
                    .background(.black.opacity(0.55), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Toggle Minimal HUD (H)")
        }
        .foregroundStyle(.white)
        .onChange(of: engine.isFrozen) { _, isFrozen in
            if isFrozen {
                showSettingsPopover = false
            }
        }
    }
}

/// Full-window low-power overlay shown while Desk Simulator mode is frozen (Metal render loop + timers halted).
public struct FrozenOverlayView: View {
    @ObservedObject var engine: RideEngine

    public var body: some View {
        ZStack {
            Color.black.opacity(0.46)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    engine.unfreeze()
                }

            VStack(spacing: 14) {
                Image(systemName: "snowflake")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(Color.cyan)

                VStack(spacing: 4) {
                    Text("RIDE FROZEN")
                        .font(.system(size: 18, weight: .black, design: .rounded))
                        .tracking(1.4)
                        .foregroundStyle(.white)

                    Text("3D rendering & simulation halted to save power")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                }

                Text("\(engine.currentWorkout.name) · \(formatTime(engine.elapsed)) / \(formatTime(engine.currentWorkout.totalDuration))")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.08), in: Capsule())

                Button {
                    engine.unfreeze()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text("Resume")
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(.black.opacity(0.9))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 9)
                    .background(Color.cyan, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 2)

                Text("Press F or click anywhere to resume")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 24)
            .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.cyan.opacity(0.45), lineWidth: 1.2)
            )
            .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
        }
    }
}

public struct IntervalBannerHUD: View {
    @ObservedObject var engine: RideEngine

    public var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 14) {
                // Zone badge
                Text(engine.currentZone.shortCode)
                    .font(.system(size: 12, weight: .black, design: .rounded))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(engine.currentZone.swiftUIColor, in: Capsule())
                    .foregroundStyle(.black.opacity(0.85))

                Text(engine.currentIntervalName.uppercased())
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(.white)

                if engine.isExtendedRide {
                    Text("+\(formatTime(engine.extendedRideDuration))")
                        .font(.system(size: 22, weight: .heavy, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Color.mint)
                } else if engine.ergControlMode == .softERG {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        HStack(spacing: 4) {
                            Image(systemName: "flag.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Color.orange)
                            Text(formatSegmentDistance(engine.segmentRemainingMeters))
                                .font(.system(size: 22, weight: .heavy, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                        }

                        Text("~\(formatTime(engine.intervalRemaining))")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.white.opacity(0.10), in: Capsule())
                    }
                } else {
                    Text(formatTime(engine.intervalRemaining))
                        .font(.system(size: 22, weight: .heavy, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }

                // Road Grade pill synced to power output
                HStack(spacing: 4) {
                    Image(systemName: engine.currentGrade >= 0.005 ? "arrow.up.right" : (engine.currentGrade <= -0.005 ? "arrow.down.right" : "arrow.right"))
                        .font(.system(size: 11, weight: .bold))
                    Text(formatGrade(engine.currentGrade))
                        .font(.system(size: 15, weight: .heavy, design: .monospaced))
                        .monospacedDigit()
                }
                .foregroundStyle(gradeColor(engine.currentGrade))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(.white.opacity(0.10), in: Capsule())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.black.opacity(0.52), in: Capsule())
            .overlay(Capsule().strokeBorder(engine.currentZone.swiftUIColor.opacity(0.55), lineWidth: 1.2))

            if engine.trainerMode == .bluetooth
                && (engine.isPlaying || engine.activityRecorder.isRecording)
                && (engine.isBluetoothTelemetryStale || engine.trainerState.isReconnecting || {
                    if case .error = engine.trainerState { return true }
                    return false
                }())
            {
                let warningText: String = {
                    if case .error(let msg) = engine.trainerState {
                        return "\(msg.uppercased()) · CHECK TRAINER"
                    }
                    if engine.trainerState.isReconnecting {
                        return "TRAINER DISCONNECTED · RECONNECTING…"
                    }
                    return "TRAINER SIGNAL LOST · WAITING FOR DATA…"
                }()
                HStack(spacing: 6) {
                    Image(systemName: "antenna.radiowaves.left.and.right.slash")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.yellow)
                    Text(warningText)
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 5)
                .background(.black.opacity(0.72), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.yellow.opacity(0.75), lineWidth: 1))
            } else if engine.isWaitingToStart {
                Button {
                    engine.togglePlayPause()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "figure.indoor.cycle")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.green)
                        Text(
                            engine.trainerMode == .bluetooth
                                ? "PAUSED · PEDAL TO START"
                                : "PAUSED · PEDAL TO START (SPACE)"
                        )
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.66), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.green.opacity(0.70), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Start pedaling on your trainer (or press Space) to begin the workout")
            } else if engine.isAutoPaused {
                HStack(spacing: 6) {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.orange)
                    Text("AUTO-PAUSED · PEDAL TO RESUME")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(.black.opacity(0.62), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.orange.opacity(0.65), lineWidth: 1))
            } else if !engine.isPlaying {
                HStack(spacing: 6) {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("PAUSED · PRESS SPACE TO RESUME")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.92))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(.black.opacity(0.58), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 1))
            } else if engine.isExtendedRide, let next = engine.nextIntervalSummary {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.mint)
                    Text(next.uppercased())
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(.black.opacity(0.50), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.mint.opacity(0.45), lineWidth: 1))
            } else if let next = engine.nextIntervalSummary {
                Text("NEXT: \(next)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.82))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.38), in: Capsule())
            }
        }
    }

    private func gradeColor(_ g: Double) -> Color {
        if g >= 0.09 { return Color(red: 1.0, green: 0.25, blue: 0.35) }
        if g >= 0.05 { return Color(red: 1.0, green: 0.65, blue: 0.15) }
        if g <= -0.015 { return Color(red: 0.30, green: 0.85, blue: 1.0) }
        return .white
    }
}

public struct PowerAndMetricsHUD: View {
    @ObservedObject var engine: RideEngine

    public var body: some View {
        HStack(alignment: .bottom, spacing: 14) {
            // Left column: Soft-ERG Effort Slider (when active) + Primary Power Card
            VStack(alignment: .leading, spacing: 8) {
                if engine.ergControlMode == .softERG {
                    SoftErgEffortCard(engine: engine)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("POWER")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .tracking(1.1)
                                .foregroundStyle(.white.opacity(0.65))
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text("\(Int(engine.currentWatts.rounded()))")
                                    .font(.system(size: 46, weight: .black, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(powerReadoutColor)
                                Text("W")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(engine.ergControlMode == .softERG ? "TARGET GUIDE" : "ERG TARGET")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .tracking(1.0)
                                .foregroundStyle(engine.currentZone.swiftUIColor)
                            Text("\(Int(engine.targetWatts.rounded())) W")
                                .font(.system(size: 20, weight: .heavy, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(engine.currentZone.swiftUIColor)
                            Text("\(Int((engine.targetWatts / max(1, engine.ftp) * 100).rounded()))% FTP")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.72))
                        }
                    }

                    // ERG Bias Control
                    HStack(spacing: 8) {
                        Text(engine.ergControlMode == .softERG ? "BIAS" : "ERG")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.6))
                        Button { engine.adjustIntensity(delta: -0.05) } label: {
                            Image(systemName: "minus")
                                .font(.system(size: 10, weight: .bold))
                                .frame(width: 22, height: 20)
                                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)

                        Text("\(Int((engine.intensityBias * 100).rounded()))%")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .frame(minWidth: 38)

                        Button { engine.adjustIntensity(delta: 0.05) } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                                .frame(width: 22, height: 20)
                                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)

                        if engine.ergControlMode == .softERG {
                            Spacer(minLength: 6)
                            Text("SOFT-ERG")
                                .font(.system(size: 9.5, weight: .black, design: .rounded))
                                .tracking(0.6)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.orange.opacity(0.24), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.orange.opacity(0.65), lineWidth: 0.8))
                                .foregroundStyle(Color.orange)
                        }
                    }
                    .foregroundStyle(.white)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(width: engine.ergControlMode == .softERG ? 272 : nil, alignment: .leading)
                .background(.black.opacity(0.54), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(engine.currentZone.swiftUIColor.opacity(0.45), lineWidth: 1.2)
                )
            }

            Spacer()

            // Right: Cadence, HR, Speed, Distance, Elevation
            HStack(spacing: 16) {
                metricTile(label: "CADENCE", value: "\(Int(engine.cadenceRPM.rounded()))", unit: "RPM")
                metricTile(label: "HEART RATE", value: engine.heartRateBPM.map { "\($0)" } ?? "--", unit: "BPM", tint: .red.opacity(0.95))
                Divider().frame(height: 30).overlay(.white.opacity(0.18))
                metricTile(label: "SPEED", value: String(format: "%.1f", engine.currentSpeedKmh), unit: "KM/H")
                metricTile(label: "CLIMB", value: "\(Int(engine.elevationGainedMeters.rounded()))", unit: "M")
                metricTile(label: "ELAPSED", value: formatTime(engine.elapsed), unit: "/ \(formatTime(engine.currentWorkout.totalDuration))")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.black.opacity(0.54), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.15), lineWidth: 1)
            )
        }
    }

    private var powerReadoutColor: Color {
        guard engine.ergControlMode == .softERG, engine.targetWatts > 1 else { return .white }
        let ratio = engine.currentWatts / engine.targetWatts
        if ratio >= 1.48 { return Color(red: 1.0, green: 0.34, blue: 0.45) }
        if ratio >= 1.12 { return Color.orange }
        if ratio <= 0.88 { return Color(red: 0.45, green: 0.85, blue: 1.0) }
        return .white
    }

    private func metricTile(label: String, value: String, unit: String, tint: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.0)
                .foregroundStyle(.white.opacity(0.6))
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 20, weight: .heavy, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                Text(unit)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }
}

/// Interactive rider-power / effort slider shown when Soft-ERG is active so you can punch the pedals
/// to crest hills sooner or soft-pedal to recover (and shows live FTMS Simulation Grade on a real trainer).
public struct SoftErgEffortCard: View {
    @ObservedObject var engine: RideEngine

    private let presets: [(label: String, value: Double)] = [
        ("Soft", 0.70),
        ("Target", 1.00),
        ("Punch", 1.35),
        ("Sprint", 1.65)
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if engine.trainerMode == .simulator {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(effortAccentColor)
                        Text("RIDER EFFORT")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .tracking(0.9)
                            .foregroundStyle(.white.opacity(0.75))
                    }

                    Spacer(minLength: 6)

                    Text(effortBadgeText)
                        .font(.system(size: 9.5, weight: .black, design: .rounded))
                        .tracking(0.5)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(effortAccentColor.opacity(0.24), in: Capsule())
                        .overlay(Capsule().strokeBorder(effortAccentColor.opacity(0.70), lineWidth: 0.8))
                        .foregroundStyle(effortAccentColor)
                }

                HStack(spacing: 8) {
                    Text("Soft")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))

                    EffortSliderTrack(
                        value: $engine.simulatedEffortMultiplier,
                        range: 0.45...1.75,
                        accentColor: effortAccentColor
                    )

                    Text("Punch")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }

                HStack(spacing: 5) {
                    ForEach(presets, id: \.label) { preset in
                        let isSelected = abs(engine.simulatedEffortMultiplier - preset.value) < 0.04
                        Button {
                            withAnimation(.easeOut(duration: 0.14)) {
                                engine.simulatedEffortMultiplier = preset.value
                            }
                        } label: {
                            Text(preset.label)
                                .font(.system(size: 10, weight: isSelected ? .bold : .semibold, design: .rounded))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    isSelected ? effortAccentColor.opacity(0.32) : Color.white.opacity(0.09),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(
                                        isSelected ? effortAccentColor.opacity(0.85) : Color.white.opacity(0.12),
                                        lineWidth: 0.8
                                    )
                                )
                                .foregroundStyle(isSelected ? .white : .white.opacity(0.78))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer(minLength: 4)

                    Text(effortDeltaText)
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(effortAccentColor)
                }
            } else {
                // Live Bluetooth trainer in Auto-Geared FTMS Simulation Mode (zero shifting required on Zwift Cog!)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Image(systemName: "gearshape.2.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color.orange)
                            Text("AUTO-GEAR")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .tracking(0.8)
                                .foregroundStyle(.white.opacity(0.75))
                        }

                        Spacer(minLength: 4)

                        Text(String(format: "SIM %+.1f%%", engine.softErgCommandedGradePercent))
                            .font(.system(size: 12.5, weight: .heavy, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }

                    HStack(spacing: 8) {
                        Text("\(Int(engine.softErgPreferredCadence.rounded())) RPM cruise")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.68))

                        Spacer(minLength: 4)

                        if abs(engine.softErgGradeOffsetPercent) >= 0.1 {
                            Text(String(format: "Guardrail %+.1f%%", engine.softErgGradeOffsetPercent))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.orange)
                        } else {
                            Text("Free Band ±5%")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.mint)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 272, alignment: .leading)
        .background(.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(effortAccentColor.opacity(0.45), lineWidth: 1.1)
        )
    }

    private var effortAccentColor: Color {
        let m = engine.trainerMode == .simulator
            ? engine.simulatedEffortMultiplier
            : (engine.targetWatts > 1 ? engine.currentWatts / engine.targetWatts : 1.0)
        if m >= 1.48 { return Color(red: 1.0, green: 0.34, blue: 0.45) }
        if m >= 1.12 { return Color.orange }
        if m <= 0.88 { return Color(red: 0.35, green: 0.82, blue: 1.0) }
        return Color.mint
    }

    private var effortBadgeText: String {
        let m = engine.simulatedEffortMultiplier
        if m >= 1.48 { return "SPRINT!" }
        if m >= 1.12 { return "PUNCHING" }
        if m <= 0.88 { return "SOFT-PEDAL" }
        return "ON TARGET"
    }

    private var effortDeltaText: String {
        let pct = Int(((engine.simulatedEffortMultiplier - 1.0) * 100.0).rounded())
        if abs(pct) <= 1 { return "100%" }
        return pct > 0 ? "+\(pct)%" : "\(pct)%"
    }
}

/// Custom tactile SwiftUI effort slider with 100% target tick mark & vivid zone fill.
private struct EffortSliderTrack: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let accentColor: Color

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let span = max(0.01, range.upperBound - range.lowerBound)
            let norm = CGFloat(max(0, min(1, (value - range.lowerBound) / span)))
            let targetNorm = CGFloat(max(0, min(1, (1.0 - range.lowerBound) / span)))
            let thumbX = norm * w
            let targetX = targetNorm * w
            let trackY = geo.size.height * 0.5

            ZStack(alignment: .leading) {
                // Dark glass rail
                Capsule()
                    .fill(.white.opacity(0.16))
                    .frame(height: 6)

                // Active fill from 100% target mark (or left rail) to thumb
                let fillStart = min(targetX, thumbX)
                let fillWidth = max(4, abs(thumbX - targetX))
                Capsule()
                    .fill(accentColor.opacity(0.92))
                    .frame(width: fillWidth, height: 6)
                    .offset(x: fillStart)

                // Crisp 100% Target tick marker
                RoundedRectangle(cornerRadius: 1)
                    .fill(.white.opacity(0.75))
                    .frame(width: 2, height: 12)
                    .offset(x: targetX - 1)

                // Tactile glowing thumb handle
                Circle()
                    .fill(.white)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(accentColor, lineWidth: 2.2))
                    .shadow(color: accentColor.opacity(0.65), radius: 4, y: 0)
                    .position(x: max(7, min(w - 7, thumbX)), y: trackY)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let frac = Double(max(0, min(1, drag.location.x / w)))
                        let raw = range.lowerBound + frac * span
                        // Gentle magnetic detent right around 100% target
                        value = abs(raw - 1.0) < 0.025 ? 1.0 : raw
                    }
            )
        }
        .frame(height: 18)
    }
}

public struct RideSettingsPopover: View {
    @ObservedObject var engine: RideEngine
    var updater: AppUpdater? = nil
    var onOpenJerseyEditor: () -> Void = {}
    var onOpenUpdates: () -> Void = {}
    @State private var cachedJerseyPreview: NSImage? = nil

    private let wildlifePresets: [(label: String, value: Double)] = [
        ("All Off", 0.0),
        ("Sparse", 0.25),
        ("Balanced", 0.60),
        ("Abundant", 1.0)
    ]

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Settings", systemImage: "gearshape.fill")
                        .font(.system(size: 14, weight: .bold))
                    Spacer()
                }

                Divider()

                // Section 0: ERG Control Mode (Strict ERG vs Soft-ERG location-based goals)
                VStack(alignment: .leading, spacing: 8) {
                    Label("ERG Control", systemImage: "dial.medium.fill")
                        .font(.system(size: 12, weight: .bold))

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

                    Text(engine.ergControlMode.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if engine.ergControlMode == .softERG {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Auto-Gear Cadence")
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer()
                                Text("\(Int(engine.softErgPreferredCadence.rounded())) RPM")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                            }

                            Slider(value: $engine.softErgPreferredCadence, in: 70...100, step: 1)
                                .controlSize(.small)

                            HStack {
                                Text(String(format: "Zwift Cog Auto-Cal: %.2f×", engine.softErgDrivetrainScale))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if abs(engine.softErgDrivetrainScale - 1.0) >= 0.03 {
                                    Button("Reset") {
                                        engine.resetSoftErgCalibration()
                                    }
                                    .font(.system(size: 10, weight: .semibold))
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .padding(9)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }

                Divider()

                // Section 0b: Graphics & Power (Render Scale, FPS Cap & Quality Presets for 4K/5K quiet riding)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Graphics & Power", systemImage: "fan.fill")
                            .font(.system(size: 12, weight: .bold))
                        Spacer()
                        Text(graphicsSummaryText)
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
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
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(preset.title)
                                        .font(.system(size: 11, weight: selected ? .bold : .medium))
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
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Render Scale")
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer()
                                Text(renderScaleDetailText)
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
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
                                .font(.system(size: 11, weight: .semibold))
                            Spacer()
                            ForEach(RenderFrameRateCap.allCases) { cap in
                                let selected = engine.renderPerformance.maxFPS == cap
                                Button {
                                    engine.renderPerformance.maxFPS = cap
                                } label: {
                                    Text(cap.title)
                                        .font(.system(size: 10.5, weight: selected ? .bold : .medium, design: .monospaced))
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

                        Divider().opacity(0.35)

                        Toggle(isOn: $engine.isSafeMode2D) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("HUD-Only Safe Mode (Pause 3D · Key G)")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("Suspends 3D Metal rendering while keeping trainer ERG control and FIT power recording active.")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                    .padding(9)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }

                Divider()

                // Section 1: Section Markers (Road Sign vs Overhead Gate)
                VStack(alignment: .leading, spacing: 8) {
                    Label("Section Markers", systemImage: "signpost.right.fill")
                        .font(.system(size: 12, weight: .bold))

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

                    Text(engine.sectionMarkerStyle.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                // Section 1b: Rider Cycling Jersey (Zone Color vs. Custom Photo)
                VStack(alignment: .leading, spacing: 8) {
                    Label("Rider Jersey", systemImage: "tshirt.fill")
                        .font(.system(size: 12, weight: .bold))

                    HStack(spacing: 6) {
                        let usingCustom = engine.customJersey.isEnabled && engine.hasCustomJerseyPhoto
                        Button {
                            engine.customJersey.isEnabled = false
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "flame.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("Zone Color")
                                    .font(.system(size: 11.5, weight: !usingCustom ? .bold : .medium))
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
                                    .font(.system(size: 11.5, weight: usingCustom ? .bold : .medium))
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
                                        .font(.system(size: 10.5, weight: .medium))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 0)
                        }
                        .padding(8)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    } else {
                        Text("Pick a flat-lay photo of the back of your jersey to wear it on the 3D cyclist.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let err = engine.customJerseyError {
                        Text(err)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.red)
                    }
                }
                .onAppear { refreshJerseyPreview() }
                .onChange(of: engine.customJerseyPhotoID) { _, _ in refreshJerseyPreview() }
                .onChange(of: engine.customJersey) { _, _ in refreshJerseyPreview() }

                Divider()

                // Section 2: Per-Species Wildlife Density Controls (Categorized & Extensible)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Scene Wildlife", systemImage: "pawprint.fill")
                            .font(.system(size: 12, weight: .bold))
                        Spacer()
                        Text(wildlifeSummaryText)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    // Global quick presets
                    HStack(spacing: 6) {
                        ForEach(wildlifePresets, id: \.label) { preset in
                            let isUniformMatch = WildlifeSpecies.allCases.allSatisfy {
                                abs(engine.wildlifeDensities[$0] - preset.value) < 0.03
                            }
                            Button {
                                engine.wildlifeDensities.setAll(preset.value)
                            } label: {
                                Text(preset.label)
                                    .font(.system(size: 10.5, weight: isUniformMatch ? .bold : .medium))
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

                    // Categorized per-species sliders (Animals, Birds, Prehistoric, and future Whimsical!)
                    ForEach(WildlifeCategory.allCases) { category in
                        let catEnabled = engine.wildlifeDensities.isCategoryEnabled(category)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label(category.title, systemImage: category.iconName)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    engine.wildlifeDensities.setCategory(category, to: catEnabled ? 0.0 : 0.60)
                                } label: {
                                    Text(catEnabled ? "Turn Off" : "Turn On")
                                        .font(.system(size: 10, weight: .semibold))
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
                        .padding(9)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }

                Divider()

                // Section 3: Workout Finish Behavior
                Toggle(isOn: $engine.continueAfterWorkout) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Continue Past Finish")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Keep riding at the final ERG target after the workout ends")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Divider()

                // Section 4: Custom 3D Assets (USDZ / glTF / GLB PBR drop-in folder)
                VStack(alignment: .leading, spacing: 6) {
                    Label("Custom 3D Assets (.usdz / .glb)", systemImage: "cube.transparent.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Drop named models (e.g. bear.usdz, stag.glb, conifer.glb) into the Assets folder to override procedural meshes with PBR textures.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button {
                            let dir = AssetCatalog.userAssetsDirectory
                            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(dir)
                        } label: {
                            Label("Open Folder", systemImage: "folder")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            NotificationCenter.default.post(name: MetalRideRenderer.reloadAssetsNotification, object: nil)
                        } label: {
                            Label("Reload", systemImage: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                if let updater {
                    Divider()
                    UpdateSettingsSection(updater: updater, onOpenUpdates: onOpenUpdates)
                }
            }
            .padding(16)
        }
        .frame(width: 344)
        .frame(maxHeight: 560)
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
                .font(.system(size: 11.5, weight: isOff ? .regular : .medium))
                .foregroundStyle(isOff ? .secondary : .primary)
                .frame(width: 98, alignment: .leading)
                .lineLimit(1)

            Slider(value: binding, in: 0...1, step: 0.05)
                .controlSize(.small)

            Button {
                engine.wildlifeDensities[species] = isOff ? species.defaultDensity : 0.0
            } label: {
                Text(isOff ? "Off" : "\(Int((val * 100).rounded()))%")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(isOff ? .secondary : .primary)
                    .frame(width: 36, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .help("Click to toggle \(species.displayName) on/off")
        }
    }
}

public func formatTime(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds.rounded(.down)))
    let mins = total / 60
    let secs = total % 60
    return String(format: "%02d:%02d", mins, secs)
}

public func formatGrade(_ grade: Double) -> String {
    let pct = grade * 100.0
    let sign = pct >= 0.05 ? "+" : ""
    return String(format: "%@%.1f%%", sign, pct)
}

public func formatSegmentDistance(_ meters: Double) -> String {
    let clamped = max(0, meters)
    if clamped >= 1000.0 {
        return String(format: "%.2f km", clamped / 1000.0)
    }
    if clamped >= 100.0 {
        let rounded = Int((clamped / 5.0).rounded()) * 5
        return "\(rounded) m"
    }
    return "\(Int(clamped.rounded())) m"
}

private struct FinishRideTopBarButton: View {
    @ObservedObject var recorder: ActivityRecorder
    let isExtendedRide: Bool
    var onTap: () -> Void

    var body: some View {
        if recorder.canFinishRide {
            Button(action: onTap) {
                HStack(spacing: 5) {
                    Image(systemName: "flag.checkered")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(isExtendedRide ? Color.green : Color.white.opacity(0.9))
                    Text(isExtendedRide ? "Finish & Save" : "Finish")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    isExtendedRide ? Color.green.opacity(0.24) : Color.black.opacity(0.55),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        isExtendedRide ? Color.green.opacity(0.65) : Color.white.opacity(0.16),
                        lineWidth: 1
                    )
                )
            }
            .buttonStyle(.plain)
            .help("Finish Ride, Save .fit & Upload to Strava")
        }
    }
}

private struct UpdateTopBarBadge: View {
    @ObservedObject var updater: AppUpdater
    var onTap: () -> Void

    var body: some View {
        if let manifest = updater.availableRelease {
            Button(action: onTap) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Color.green)
                    Text("Update v\(manifest.version)")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.green.opacity(0.22), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.green.opacity(0.6), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Ride v\(manifest.version) (build \(manifest.build)) is ready to install")
        }
    }
}

private struct UpdateSettingsSection: View {
    @ObservedObject var updater: AppUpdater
    var onOpenUpdates: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Software Updates", systemImage: "icloud.and.arrow.down")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(updater.currentVersion.description)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Text(statusSubtitle)
                .font(.system(size: 10))
                .foregroundStyle(statusColor)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(action: onOpenUpdates) {
                    Label(
                        updater.availableRelease != nil ? "Install Update…" : "Check for Updates…",
                        systemImage: updater.availableRelease != nil ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath"
                    )
                    .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Toggle("Auto-check", isOn: $updater.autoCheckOnLaunch)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 10.5))
            }
        }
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
        case .updateAvailable:
            return .green
        case .folderUnavailable:
            return .orange
        case .failed:
            return .red
        default:
            return .secondary
        }
    }
}
