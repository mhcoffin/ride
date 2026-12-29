import SwiftUI

public struct TopControlBar: View {
    @ObservedObject var engine: RideEngine
    @Binding var showSetupSheet: Bool
    @Binding var setupInitialTab: SetupTab
    @Binding var showUpdateSheet: Bool
    @Binding var showFinishSheet: Bool
    var updater: AppUpdater?
    var compactWorldPills: Bool

    public init(
        engine: RideEngine,
        showSetupSheet: Binding<Bool>,
        setupInitialTab: Binding<SetupTab> = .constant(.workouts),
        showUpdateSheet: Binding<Bool> = .constant(false),
        showFinishSheet: Binding<Bool> = .constant(false),
        updater: AppUpdater? = nil,
        compactWorldPills: Bool = false
    ) {
        self.engine = engine
        self._showSetupSheet = showSetupSheet
        self._setupInitialTab = setupInitialTab
        self._showUpdateSheet = showUpdateSheet
        self._showFinishSheet = showFinishSheet
        self.updater = updater
        self.compactWorldPills = compactWorldPills
    }

    private func openSettings(tab: SetupTab) {
        setupInitialTab = tab
        showSetupSheet = true
    }

    public var body: some View {
        let barSpacing: CGFloat = compactWorldPills ? 6 : 10
        HStack(spacing: barSpacing) {
            // Workout picker button
            Button {
                openSettings(tab: .workouts)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "figure.indoor.cycle")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(engine.currentZone.swiftUIColor)
                    Text(engine.currentWorkout.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: compactWorldPills ? 135 : nil, alignment: .leading)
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

            // Pluggable Visual Style Switcher (collapses inactive pills to icons on narrow windows >= 960 px)
            HStack(spacing: 3) {
                ForEach(VisualStyle.allCases) { style in
                    let selected = engine.visualStyle == style
                    let showTitle = !compactWorldPills || selected
                    let pillFill: Color = selected ? style.accentColor.opacity(0.85) : .clear
                    let pillText: Color = selected ? .white : .white.opacity(0.75)
                    let horizPad: CGFloat = showTitle ? (compactWorldPills ? 8 : 9) : 7
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            engine.visualStyle = style
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: style.iconName)
                                .font(.system(size: 11, weight: .semibold))
                            if showTitle {
                                Text(style.title)
                                    .font(.system(size: 11.5, weight: selected ? .bold : .medium))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, horizPad)
                        .padding(.vertical, 6)
                        .background(pillFill, in: Capsule())
                        .foregroundStyle(pillText)
                    }
                    .buttonStyle(.plain)
                    .help("\(style.title) — \(style.subtitle) (Key \(style.shortcutKey))")
                    .accessibilityLabel(style.title)
                }
            }
            .padding(3)
            .background(.black.opacity(0.55), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
            .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 0)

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

                if engine.trainerMode == .simulator {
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
                        let freezeBg: Color = engine.isFrozen ? Color.cyan.opacity(0.75) : Color.white.opacity(0.12)
                        let freezePad: CGFloat = compactWorldPills ? 6 : 8
                        Button { engine.toggleFreeze() } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "snowflake")
                                    .font(.system(size: 11, weight: .bold))
                                if !compactWorldPills {
                                    Text("Freeze")
                                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                                }
                            }
                            .padding(.horizontal, freezePad)
                            .padding(.vertical, 4)
                            .background(freezeBg, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Freeze rendering & simulation to save power (F)")
                        .accessibilityLabel("Freeze")
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.55), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
            .fixedSize(horizontal: true, vertical: false)

            // Finish & Save/Upload ride button (shown once >= 5s of ride data is recorded)
            FinishRideTopBarButton(
                recorder: engine.activityRecorder,
                isExtendedRide: engine.isExtendedRide,
                compact: compactWorldPills
            ) {
                showFinishSheet = true
            }

            // Trainer status badge (opens Settings -> Trainer & Sensors)
            let trainerDotColor: Color = engine.trainerState.isReady ? Color.green : Color.orange
            Button {
                openSettings(tab: .trainer)
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(trainerDotColor)
                        .frame(width: 7, height: 7)
                    Text(engine.trainerState.displayTitle)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
                .padding(.horizontal, compactWorldPills ? 9 : 11)
                .padding(.vertical, 7)
                .background(.black.opacity(0.55), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)

            // Update-available badge (shown quietly when a newer iCloud Drive release is ready)
            if let updater {
                UpdateTopBarBadge(updater: updater) {
                    showUpdateSheet = true
                }
            }

            // Unified Settings sheet button (opens Settings -> World & Graphics)
            let settingsPad: CGFloat = compactWorldPills ? 8 : 10
            Button {
                openSettings(tab: .world)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                    if !compactWorldPills {
                        Text("Settings")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .padding(.horizontal, settingsPad)
                .padding(.vertical, 7)
                .background(.black.opacity(0.55), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Ride Settings (Workouts, Trainer & Sensors, World & Graphics, Strava)")
            .accessibilityLabel("Settings")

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

/// Compact aerial flight variometer & wind-cue pill displayed in the Sky Islands world.
public struct SkyFlightVariometerHUD: View {
    @ObservedObject var engine: RideEngine

    public init(engine: RideEngine) {
        self.engine = engine
    }

    public var body: some View {
        let flight = engine.skyFlightState
        let altMeters = Int(flight.altitudeAboveClouds.rounded())
        let vertRate = flight.verticalSpeedMS
        let isRising = vertRate > 0.55
        let isSinking = vertRate < -0.55
        let inJet = flight.jetStreamMultiplier > 1.06
        let inShear = flight.shearIntensity > 0.14
        let inCloud = flight.isInsideCloud
        let isPanoramic = flight.altitudeAboveClouds >= 42.0

        HStack(spacing: 12) {
            // Altitude relative to lower cloud deck (negative when diving deep into cloud rifts)
            HStack(spacing: 5) {
                Image(systemName: inCloud ? "cloud.fill" : (isPanoramic ? "sparkles" : "cloud.sun.fill"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(inCloud ? Color(red: 0.88, green: 0.95, blue: 1.0) : (isPanoramic ? Color(red: 1.0, green: 0.84, blue: 0.42) : .white.opacity(0.82)))
                Text(altMeters >= 0 ? "+\(altMeters)m" : "\(altMeters)m")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }

            Divider().frame(height: 12).overlay(.white.opacity(0.22))

            // Vertical variometer (Updraft amber / Downdraft sapphire / Level glide)
            HStack(spacing: 4) {
                if isRising {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.30))
                    Text(String(format: "+%.1f m/s", max(0.1, vertRate)))
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 1.0, green: 0.86, blue: 0.52))
                } else if isSinking {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Color(red: 0.48, green: 0.72, blue: 1.0))
                    Text(String(format: "%.1f m/s", min(-0.1, vertRate)))
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 0.68, green: 0.84, blue: 1.0))
                } else {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                    Text("GLIDE")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .tracking(0.6)
                        .foregroundStyle(.white.opacity(0.68))
                }
            }

            if inJet {
                Divider().frame(height: 12).overlay(.white.opacity(0.22))
                HStack(spacing: 4) {
                    Image(systemName: "wind")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Color(red: 0.56, green: 0.94, blue: 1.0))
                    Text(String(format: "JET ×%.1f", flight.jetStreamMultiplier))
                        .font(.system(size: 11.5, weight: .heavy, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 0.74, green: 0.97, blue: 1.0))
                }
            }

            if inShear {
                Divider().frame(height: 12).overlay(.white.opacity(0.22))
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(red: 0.64, green: 0.94, blue: 0.62))
                    Text("SHEAR")
                        .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                        .tracking(0.5)
                        .foregroundStyle(Color(red: 0.78, green: 0.98, blue: 0.74))
                }
            }

            Divider().frame(height: 12).overlay(.white.opacity(0.22))

            // Compact live bank trim indicator (← / → or Zwift Click − / +, both to level)
            let bankNotch = flight.bankTrimNotch
            let bankDeg = abs(bankNotch) * Int(SkyFlightController.bankDegreesPerNotch)
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(bankNotch < 0 ? Color(red: 0.48, green: 0.88, blue: 1.0) : .white.opacity(0.32))
                Text(bankNotch == 0 ? "LEVEL" : (bankNotch < 0 ? "L \(bankDeg)°" : "R \(bankDeg)°"))
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(bankNotch == 0 ? .white.opacity(0.68) : Color(red: 0.72, green: 0.94, blue: 1.0))
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(bankNotch > 0 ? Color(red: 0.48, green: 0.88, blue: 1.0) : .white.opacity(0.32))
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 6)
        .background(.black.opacity(0.46), in: Capsule())
        .overlay(
            Capsule().strokeBorder(
                inJet
                    ? Color(red: 0.56, green: 0.94, blue: 1.0).opacity(0.45)
                    : (isRising
                        ? Color(red: 1.0, green: 0.78, blue: 0.30).opacity(0.45)
                        : Color.white.opacity(0.16)),
                lineWidth: 1
            )
        )
        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
        .allowsHitTesting(false)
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
                            Text(engine.unitSystem.formatShortDistance(meters: engine.segmentRemainingMeters))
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

                if engine.visualStyle.usesFree3DNavigation {
                    // Target wattage pill in free-3D worlds (where there is no virtual road grade)
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text("\(Int(engine.targetWatts.rounded()))W")
                            .font(.system(size: 15, weight: .heavy, design: .monospaced))
                            .monospacedDigit()
                    }
                    .foregroundStyle(engine.currentZone.swiftUIColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.10), in: Capsule())
                } else {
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
                                : "SIMULATOR PAUSED · PRESS PLAY OR SPACE"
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
                .help(
                    engine.trainerMode == .bluetooth
                        ? "Start pedaling on your smart trainer (or press Space) to begin the workout"
                        : "Press Play or Space to start the Desk Simulator preview"
                )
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
                            HStack(spacing: 6) {
                                Text("POWER")
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .tracking(1.1)
                                    .foregroundStyle(.white.opacity(0.65))
                                Text(String(format: "%.2f W/kg", engine.currentWattsPerKg))
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.78))
                            }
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

                    // Workout Intensity Control (TrainerRoad-style 1% multiplicative scaling, 50%–200%)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            Text("INTENSITY")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .tracking(0.6)
                                .foregroundStyle(.white.opacity(0.62))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)

                            Button { engine.adjustIntensity(delta: -0.01) } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .frame(width: 22, height: 20)
                                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                            }
                            .buttonStyle(.plain)
                            .disabled(engine.intensityBias <= RideEngine.minIntensityBias)
                            .accessibilityLabel("Decrease workout intensity by 1%")
                            .help("Decrease intensity 1% (↓ or [ · Shift for 5%)")

                            Button { engine.resetIntensity() } label: {
                                Text("\(Int((engine.intensityBias * 100).rounded()))%")
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(intensityAccentColor)
                                    .lineLimit(1)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(
                                        abs(engine.intensityBias - 1.0) >= 0.005
                                            ? intensityAccentColor.opacity(0.18)
                                            : Color.clear,
                                        in: Capsule()
                                    )
                                    .frame(minWidth: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Workout intensity \(Int((engine.intensityBias * 100).rounded())) percent")
                            .help(abs(engine.intensityBias - 1.0) >= 0.005 ? "Click to reset intensity to 100%" : "Workout intensity (100%)")

                            Button { engine.adjustIntensity(delta: 0.01) } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .frame(width: 22, height: 20)
                                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                            }
                            .buttonStyle(.plain)
                            .disabled(engine.intensityBias >= RideEngine.maxIntensityBias)
                            .accessibilityLabel("Increase workout intensity by 1%")
                            .help("Increase intensity 1% (↑ or ] · Shift for 5%)")

                            if engine.ergControlMode == .softERG {
                                Spacer(minLength: 2)
                                Text("SOFT-ERG")
                                    .font(.system(size: 8.5, weight: .black, design: .rounded))
                                    .tracking(0.4)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.24), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.orange.opacity(0.65), lineWidth: 0.8))
                                    .foregroundStyle(Color.orange)
                            }
                        }

                        HStack(spacing: 6) {
                            Text("50%")
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.45))

                            IntensitySliderTrack(
                                value: Binding(
                                    get: { engine.intensityBias },
                                    set: { engine.setIntensityBias($0) }
                                ),
                                accentColor: intensityAccentColor
                            )

                            Text("200%")
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                    }
                    .foregroundStyle(.white)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(width: 272, alignment: .leading)
                .background(.black.opacity(0.54), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(engine.currentZone.swiftUIColor.opacity(0.45), lineWidth: 1.2)
                )
            }

            Spacer()

            // Right column: Desk Simulator Cadence Control (when simulating) + Telemetry Metrics Bar
            VStack(alignment: .trailing, spacing: 8) {
                if engine.trainerMode == .simulator {
                    SimulatedCadenceCard(engine: engine)
                }

                // Right: Cadence (with optional target), Gear, HR, Speed, Climb, Elapsed
                HStack(spacing: 12) {
                    cadenceTile
                    metricTile(label: "GEAR", value: engine.currentGear.label, unit: "")
                    metricTile(label: "HEART RATE", value: engine.heartRateBPM.map { "\($0)" } ?? "--", unit: "BPM")
                    Divider().frame(height: 30).overlay(.white.opacity(0.18))
                    metricTile(
                        label: "SPEED",
                        value: engine.unitSystem.formatSpeedValue(fromKmh: engine.currentSpeedKmh),
                        unit: engine.unitSystem.speedUnitLabel
                    )
                    metricTile(
                        label: "CLIMB",
                        value: "\(Int(engine.unitSystem.elevationValue(fromMeters: engine.elevationGainedMeters).rounded()))",
                        unit: engine.unitSystem.elevationUnitLabel
                    )
                    metricTile(label: "ELAPSED", value: formatTime(engine.elapsed), unit: "/ \(formatTime(engine.currentWorkout.totalDuration))")
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 12)
                .background(.black.opacity(0.54), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.white.opacity(0.15), lineWidth: 1)
                )
            }
        }
    }

    private var intensityAccentColor: Color {
        if engine.intensityBias < 0.995 { return Color(red: 0.36, green: 0.84, blue: 1.0) }
        if engine.intensityBias > 1.005 { return Color.orange }
        return .white
    }

    private var powerReadoutColor: Color {
        guard engine.ergControlMode == .softERG, engine.targetWatts > 1 else { return .white }
        let ratio = engine.currentWatts / engine.targetWatts
        if ratio >= 1.48 { return Color(red: 1.0, green: 0.34, blue: 0.45) }
        if ratio >= 1.12 { return Color.orange }
        if ratio <= 0.88 { return Color(red: 0.45, green: 0.85, blue: 1.0) }
        return .white
    }

    private var cadenceTile: some View {
        let targetCad = engine.currentTargetCadence
        let tint: Color = {
            guard let targetCad, !engine.isEffectivelyPaused, engine.cadenceRPM >= 5 else { return .white }
            let delta = abs(engine.cadenceRPM - Double(targetCad))
            if delta <= 5.0 { return .mint }
            if delta <= 12.0 { return .white }
            return .orange
        }()
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text("CADENCE")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(1.0)
                    .foregroundStyle(.white.opacity(0.6))
                if let targetCad {
                    Text("· TGT \(targetCad)")
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Color.cyan.opacity(0.9))
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(Int(engine.cadenceRPM.rounded()))")
                    .font(.system(size: 20, weight: .heavy, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                Text("RPM")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private func metricTile(label: String, value: String, unit: String, tint: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.0)
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 19, weight: .heavy, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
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

/// Pure helper computing Desk Simulator cadence presets adapted to the rider's preferred cadence and standing threshold.
public enum SimulatedCadencePresets {
    public struct Preset: Equatable, Sendable {
        public let label: String
        public let rpm: Double?

        public init(label: String, rpm: Double?) {
            self.label = label
            self.rpm = rpm
        }
    }

    public static func presets(
        preferredCadenceRPM: Double,
        standingThresholdRPM: Double
    ) -> [Preset] {
        let pref = preferredCadenceRPM.isFinite
            ? max(RideEngine.minPreferredCadenceRPM, min(RideEngine.maxPreferredCadenceRPM, preferredCadenceRPM))
            : RideEngine.defaultPreferredCadenceRPM
        let standEdge = min(
            standingThresholdRPM.isFinite ? standingThresholdRPM : RideEngine.defaultStandingCadenceThresholdRPM,
            pref - RideEngine.minStandingPreferredGapRPM
        )
        let transW = max(4.0, min(8.0, 0.42 * (pref - standEdge - 2.5)))
        let standRPM = max(35.0, (standEdge - 6.0).rounded())
        let valleyLo = standEdge + transW + 1.0
        let valleyHi = pref - 3.0
        let dropRPM = max(valleyLo, min(valleyHi, pref - 14.0)).rounded()
        let cruiseRPM = pref.rounded()
        let climbRPM = min(RideEngine.maxSimulatedCadenceRPM, (pref + 12.0).rounded())

        return [
            Preset(label: "Coast", rpm: 0.0),
            Preset(label: "Stand", rpm: standRPM),
            Preset(label: "Drop", rpm: dropRPM),
            Preset(label: "Cruise", rpm: cruiseRPM),
            Preset(label: "Climb", rpm: climbRPM),
            Preset(label: "Auto", rpm: nil)
        ]
    }

    public enum ModeBadge: String, Equatable, Sendable {
        case auto = "AUTO"
        case coast = "COAST"
        case low = "LOW"
        case standing = "STANDING"
        case climb = "CLIMB"
        case descend = "DESCEND"
        case cruise = "CRUISE"
    }

    /// Classifies the Desk Simulator cadence badge consistently with both trainer coasting (`<= 0.5 RPM`),
    /// avatar standing threshold, and Sky Islands' exact `cadenceClimbRateMS` curve.
    public static func modeBadge(
        overrideRPM: Double?,
        powerWatts: Double,
        ftpWatts: Double,
        preferredCadenceRPM: Double,
        standingThresholdRPM: Double
    ) -> ModeBadge {
        guard let overrideRPM, overrideRPM.isFinite else { return .auto }
        if overrideRPM <= 0.5 { return .coast }
        if overrideRPM <= 12.0 { return .low }
        if overrideRPM < standingThresholdRPM { return .standing }
        let climbMS = SkyFlightController.cadenceClimbRateMS(
            cadenceRPM: overrideRPM,
            powerWatts: powerWatts,
            ftpWatts: ftpWatts,
            preferredCadenceRPM: preferredCadenceRPM,
            standingThresholdRPM: standingThresholdRPM
        )
        if climbMS > 0.35 { return .climb }
        if climbMS < -0.35 { return .descend }
        return .cruise
    }
}

/// Interactive Desk Simulator cadence slider & quick presets (`W`/`S` ±3 RPM, `Shift+W/S` ±10 RPM, `0` = Auto)
/// so riders can test standing posture and Sky Islands cadence climb/descent right at their desk.
public struct SimulatedCadenceCard: View {
    @ObservedObject var engine: RideEngine

    public init(engine: RideEngine) {
        self.engine = engine
    }

    private var displayedCadence: Double {
        engine.simulatedCadenceOverrideRPM ?? engine.cadenceRPM
    }

    private var activeBadge: SimulatedCadencePresets.ModeBadge {
        let effectiveWatts = engine.isEffectivelyPaused ? engine.targetWatts : engine.currentWatts
        return SimulatedCadencePresets.modeBadge(
            overrideRPM: engine.simulatedCadenceOverrideRPM,
            powerWatts: effectiveWatts,
            ftpWatts: engine.ftp,
            preferredCadenceRPM: engine.softErgPreferredCadence,
            standingThresholdRPM: engine.standingCadenceThresholdRPM
        )
    }

    private var accentColor: Color {
        switch activeBadge {
        case .auto:
            return Color.white.opacity(0.82)
        case .coast, .low:
            return Color.white.opacity(0.68)
        case .standing:
            return Color(red: 1.0, green: 0.72, blue: 0.25)
        case .climb:
            return Color(red: 1.0, green: 0.78, blue: 0.30)
        case .descend:
            return Color(red: 0.42, green: 0.80, blue: 1.0)
        case .cruise:
            return Color.mint
        }
    }

    private var modeBadgeText: String {
        activeBadge.rawValue
    }

    public var body: some View {
        let presets = SimulatedCadencePresets.presets(
            preferredCadenceRPM: engine.softErgPreferredCadence,
            standingThresholdRPM: engine.standingCadenceThresholdRPM
        )
        let sliderBinding = Binding<Double>(
            get: { displayedCadence },
            set: { engine.setSimulatedCadenceOverride($0) }
        )

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "figure.outdoor.cycle")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(accentColor)
                    Text("SIM CADENCE")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(0.85)
                        .foregroundStyle(.white.opacity(0.75))
                }

                Text("W/S")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))

                Spacer(minLength: 4)

                Text(modeBadgeText)
                    .font(.system(size: 9, weight: .black, design: .rounded))
                    .tracking(0.5)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(accentColor.opacity(0.22), in: Capsule())
                    .overlay(Capsule().strokeBorder(accentColor.opacity(0.65), lineWidth: 0.8))
                    .foregroundStyle(accentColor)

                Text("\(Int(displayedCadence.rounded())) RPM")
                    .font(.system(size: 11.5, weight: .heavy, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(minWidth: 54, alignment: .trailing)
            }

            HStack(spacing: 7) {
                Text("0")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.48))

                SimulatedCadenceSliderTrack(
                    value: sliderBinding,
                    preferredCadenceRPM: engine.softErgPreferredCadence,
                    standingThresholdRPM: engine.standingCadenceThresholdRPM,
                    accentColor: accentColor,
                    isManual: engine.simulatedCadenceOverrideRPM != nil
                )

                Text("130")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.48))
            }

            HStack(spacing: 4) {
                ForEach(presets, id: \.label) { preset in
                    let isSelected: Bool = {
                        if let rpm = preset.rpm {
                            guard let active = engine.simulatedCadenceOverrideRPM else { return false }
                            return abs(active - rpm) < 0.5
                        }
                        return engine.simulatedCadenceOverrideRPM == nil
                    }()
                    let fillColor: Color = isSelected ? accentColor.opacity(0.30) : .white.opacity(0.08)
                    let borderColor: Color = isSelected ? accentColor.opacity(0.85) : .white.opacity(0.12)
                    let labelColor: Color = isSelected ? .white : .white.opacity(0.78)
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            if let rpm = preset.rpm {
                                engine.setSimulatedCadenceOverride(rpm)
                            } else {
                                engine.resetSimulatedCadenceToAuto()
                            }
                        }
                    } label: {
                        Text(preset.label)
                            .font(.system(size: 9.5, weight: isSelected ? .bold : .semibold, design: .rounded))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(fillColor, in: Capsule())
                            .overlay(Capsule().strokeBorder(borderColor, lineWidth: 0.8))
                            .foregroundStyle(labelColor)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .frame(width: 336, alignment: .leading)
        .background(.black.opacity(0.56), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    engine.simulatedCadenceOverrideRPM != nil ? accentColor.opacity(0.48) : Color.white.opacity(0.15),
                    lineWidth: 1.0
                )
        )
        .help("Adjust simulated cadence (W/S ±3 RPM · Shift+W/S ±10 RPM · 0 = Auto)")
    }
}

/// Custom tactile SwiftUI cadence slider (`0...130 RPM`) with standing-threshold and preferred-cadence markers.
private struct SimulatedCadenceSliderTrack: View {
    @Binding var value: Double
    let preferredCadenceRPM: Double
    let standingThresholdRPM: Double
    let accentColor: Color
    let isManual: Bool

    var body: some View {
        let minRPM = RideEngine.minSimulatedCadenceRPM
        let maxRPM = RideEngine.maxSimulatedCadenceRPM
        let span = max(1.0, maxRPM - minRPM)

        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let thumbR: CGFloat = 6.5
            let inset = min(thumbR, w * 0.5)
            let travel = max(1, w - 2 * inset)

            let xForRPM: (Double) -> CGFloat = { rpm in
                let norm = CGFloat(max(0.0, min(1.0, (rpm - minRPM) / span)))
                return inset + norm * travel
            }
            let thumbX = xForRPM(value)
            let prefX = xForRPM(preferredCadenceRPM)
            let standX = xForRPM(standingThresholdRPM)
            let trackY = geo.size.height * 0.5

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.16))
                    .frame(height: 5)

                let fillStart = min(prefX, thumbX)
                let fillWidth = max(3, abs(thumbX - prefX))
                Capsule()
                    .fill(accentColor.opacity(isManual ? 0.88 : 0.40))
                    .frame(width: fillWidth, height: 5)
                    .offset(x: fillStart)

                // Standing cadence threshold tick (amber)
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color(red: 1.0, green: 0.72, blue: 0.25).opacity(0.85))
                    .frame(width: 2, height: 10)
                    .offset(x: standX - 1)

                // Preferred cadence neutral tick (white)
                RoundedRectangle(cornerRadius: 1)
                    .fill(.white.opacity(0.80))
                    .frame(width: 2, height: 12)
                    .offset(x: prefX - 1)

                Circle()
                    .fill(.white)
                    .frame(width: thumbR * 2, height: thumbR * 2)
                    .overlay(Circle().strokeBorder(accentColor, lineWidth: 2.0))
                    .shadow(color: accentColor.opacity(isManual ? 0.60 : 0.25), radius: 3.5, y: 0)
                    .position(x: thumbX, y: trackY)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let norm = Double(max(0, min(1, (drag.location.x - inset) / travel)))
                        let raw = minRPM + norm * span
                        // Gentle magnetic detent around preferred cadence so neutral level glide is effortless
                        value = abs(raw - preferredCadenceRPM) < 1.5 ? preferredCadenceRPM.rounded() : raw.rounded()
                    }
            )
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityLabel("Simulated cadence")
        .accessibilityValue("\(Int(value.rounded())) RPM")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                value = min(maxRPM, value + RideEngine.defaultSimulatedCadenceStepRPM)
            case .decrement:
                value = max(minRPM, value - RideEngine.defaultSimulatedCadenceStepRPM)
            @unknown default:
                break
            }
        }
    }
}

/// Piecewise-linear mapping for the workout intensity slider:
/// `50%–99%` occupies the left side (`0.0 ..< 0.5 - d`) for fine control when easing hard intervals,
/// `100%` sits in a magnetic center detent (`0.5 ± d`, rendered at `0.5`), and `101%–200%` occupies
/// the right side (`0.5 + d < .. 1.0`). Every integer percentage `50...200` is reachable and round-trips
/// without jumping when grabbed at its displayed thumb position.
public enum IntensitySliderMapping {
    public static let defaultDetentHalfWidth: Double = 0.015
    public static let thumbRadius: CGFloat = 6.5

    public static func normalizedPosition(
        for bias: Double,
        detentHalfWidth: Double = defaultDetentHalfWidth
    ) -> Double {
        let b = RideEngine.clampedIntensityBias(bias)
        let d = max(0.0, min(0.25, detentHalfWidth))
        let sideSpan = 0.5 - d
        let pct = Int((b * 100.0).rounded())
        if pct == 100 {
            return 0.5
        } else if pct < 100 {
            return ((b - RideEngine.minIntensityBias) / 0.495) * sideSpan
        } else {
            return (0.5 + d) + ((b - 1.005) / 0.995) * sideSpan
        }
    }

    public static func bias(
        forNormalizedPosition norm: Double,
        detentHalfWidth: Double = defaultDetentHalfWidth
    ) -> Double {
        guard norm.isFinite else { return 1.0 }
        let n = max(0.0, min(1.0, norm))
        let d = max(0.0, min(0.25, detentHalfWidth))
        let sideSpan = 0.5 - d
        if n < 0.5 - d {
            let raw = RideEngine.minIntensityBias + (n / sideSpan) * 0.495
            return min(0.99, RideEngine.clampedIntensityBias(raw))
        } else if n > 0.5 + d {
            let raw = 1.005 + ((n - (0.5 + d)) / sideSpan) * 0.995
            return max(1.01, RideEngine.clampedIntensityBias(raw))
        } else {
            return 1.0
        }
    }

    public static func thumbX(
        for bias: Double,
        trackWidth: CGFloat,
        detentHalfWidth: Double = defaultDetentHalfWidth
    ) -> CGFloat {
        let inset = min(thumbRadius, trackWidth * 0.5)
        let travel = max(0, trackWidth - 2 * inset)
        let norm = CGFloat(normalizedPosition(for: bias, detentHalfWidth: detentHalfWidth))
        return inset + norm * travel
    }

    public static func bias(
        forTrackX x: CGFloat,
        trackWidth: CGFloat,
        detentHalfWidth: Double = defaultDetentHalfWidth
    ) -> Double {
        let inset = min(thumbRadius, trackWidth * 0.5)
        let travel = trackWidth - 2 * inset
        guard travel > 0 else { return 1.0 }
        let norm = Double(max(0, min(1, (x - inset) / travel)))
        return bias(forNormalizedPosition: norm, detentHalfWidth: detentHalfWidth)
    }
}

/// Custom tactile SwiftUI workout intensity slider centered at 100% (`50% | 100% | 200%`).
private struct IntensitySliderTrack: View {
    @Binding var value: Double
    let accentColor: Color

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let thumbX = IntensitySliderMapping.thumbX(for: value, trackWidth: w)
            let centerX = IntensitySliderMapping.thumbX(for: 1.0, trackWidth: w)
            let trackY = geo.size.height * 0.5

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.16))
                    .frame(height: 5)

                let rawDelta = abs(thumbX - centerX)
                let fillWidth = max(3, rawDelta)
                let fillStart = rawDelta < 3 ? (centerX - fillWidth * 0.5) : min(centerX, thumbX)
                Capsule()
                    .fill(accentColor.opacity(abs(value - 1.0) >= 0.005 ? 0.90 : 0.45))
                    .frame(width: fillWidth, height: 5)
                    .offset(x: fillStart)

                RoundedRectangle(cornerRadius: 1)
                    .fill(.white.opacity(0.72))
                    .frame(width: 2, height: 11)
                    .offset(x: centerX - 1)

                Circle()
                    .fill(.white)
                    .frame(width: IntensitySliderMapping.thumbRadius * 2, height: IntensitySliderMapping.thumbRadius * 2)
                    .overlay(Circle().strokeBorder(accentColor, lineWidth: 2.0))
                    .shadow(color: accentColor.opacity(0.55), radius: 3.5, y: 0)
                    .position(x: thumbX, y: trackY)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        value = IntensitySliderMapping.bias(forTrackX: drag.location.x, trackWidth: w)
                    }
            )
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityLabel("Workout intensity")
        .accessibilityValue("\(Int((value * 100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                value = RideEngine.clampedIntensityBias(value + 0.01)
            case .decrement:
                value = RideEngine.clampedIntensityBias(value - 0.01)
            @unknown default:
                break
            }
        }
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
    var compact: Bool = false
    var onTap: () -> Void

    var body: some View {
        if recorder.canFinishRide {
            let iconColor: Color = isExtendedRide ? Color.green : Color.white.opacity(0.9)
            let bgColor: Color = isExtendedRide ? Color.green.opacity(0.24) : Color.black.opacity(0.55)
            let borderColor: Color = isExtendedRide ? Color.green.opacity(0.65) : Color.white.opacity(0.16)
            let labelTitle: String = isExtendedRide ? "Finish & Save" : "Finish"
            let hPad: CGFloat = compact ? 8 : 10
            Button(action: onTap) {
                HStack(spacing: 5) {
                    Image(systemName: "flag.checkered")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(iconColor)
                    if !compact {
                        Text(labelTitle)
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, hPad)
                .padding(.vertical, 7)
                .background(bgColor, in: Capsule())
                .overlay(Capsule().strokeBorder(borderColor, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .help("Finish Ride, Save .fit & Upload to Strava")
            .accessibilityLabel(labelTitle)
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
