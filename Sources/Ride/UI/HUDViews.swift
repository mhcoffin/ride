import SwiftUI

public struct TopControlBar: View {
    @ObservedObject var engine: RideEngine
    @Binding var showSetupSheet: Bool
    @State private var showSettingsPopover = false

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
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.55), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))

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
                RideSettingsPopover(engine: engine)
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

                Text(engine.isExtendedRide ? "+\(formatTime(engine.extendedRideDuration))" : formatTime(engine.intervalRemaining))
                    .font(.system(size: 22, weight: .heavy, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(engine.isExtendedRide ? Color.mint : .white)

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

            if engine.isAutoPaused {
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
            // Left: Primary ERG Power Card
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
                                .foregroundStyle(.white)
                            Text("W")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("ERG TARGET")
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
                    Text("ERG")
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
                }
                .foregroundStyle(.white)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.black.opacity(0.54), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(engine.currentZone.swiftUIColor.opacity(0.45), lineWidth: 1.2)
            )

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

public struct RideSettingsPopover: View {
    @ObservedObject var engine: RideEngine

    private let wildlifePresets: [(label: String, value: Double)] = [
        ("Off", 0.0),
        ("Sparse", 0.25),
        ("Balanced", 0.60),
        ("Abundant", 1.0)
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Settings", systemImage: "gearshape.fill")
                    .font(.system(size: 14, weight: .bold))
                Spacer()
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

            // Section 2: Scene Wildlife
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Scene Wildlife", systemImage: "pawprint.fill")
                        .font(.system(size: 12, weight: .bold))
                    Spacer()
                    Text(engine.wildlifeDensity <= 0.01 ? "Off" : "\(Int((engine.wildlifeDensity * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Slider(value: $engine.wildlifeDensity, in: 0...1)

                HStack(spacing: 6) {
                    ForEach(wildlifePresets, id: \.label) { preset in
                        let active = abs(engine.wildlifeDensity - preset.value) < 0.04
                        Button {
                            engine.wildlifeDensity = preset.value
                        } label: {
                            Text(preset.label)
                                .font(.system(size: 11, weight: active ? .bold : .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    active ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 7)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Toggle(isOn: $engine.includePrehistoricWildlife) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Dinosaurs & Pterodactyls")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Brachiosaurus, Triceratops & soaring Pteranodons")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)

                Text("Also includes red deer stags, alpine ibex, brown bears, eagles, perched ravens & foraging grouse.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
        }
        .padding(16)
        .frame(width: 296)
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
