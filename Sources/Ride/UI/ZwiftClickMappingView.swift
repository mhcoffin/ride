import SwiftUI

/// Interactive diagram of the Left and Right Zwift Click V2 pods with per-button
/// click and right-click menus for assigning rider operations, plus live hardware press highlighting.
struct ZwiftClickMappingCard: View {
    @ObservedObject var engine: RideEngine
    @ObservedObject var controller: ZwiftClickController
    @State private var flashes: [ClickPod: ClickButtons] = [:]
    @AppStorage(ZwiftClickController.enabledKey) private var enabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerRow

            if enabled {
                ClickActivationControls(activation: engine.clickActivation, canStart: engine.clickActivation.canStart)
            }

            if !enabled {
                Text("Enable Zwift Click V2 to map Left and Right pod buttons to look around, adjust intensity, pause, switch worlds, or change graphics quality.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let message = controller.bluetoothMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    podDiagramColumn(
                        pod: .left,
                        top: .dpadUp,
                        left: .dpadLeft,
                        right: .dpadRight,
                        bottom: .dpadDown,
                        shift: .minus,
                        isDPad: true
                    )

                    Divider()
                        .padding(.vertical, 6)

                    podDiagramColumn(
                        pod: .right,
                        top: .buttonY,
                        left: .buttonZ,
                        right: .buttonA,
                        bottom: .buttonB,
                        shift: .plus,
                        isDPad: false
                    )
                }
                .frame(maxWidth: .infinity)

                liveSignalFooter
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }

    private var headerRow: some View {
        HStack(spacing: 12) {
            Label("Zwift Click V2", systemImage: "gamecontroller.fill")
                .font(.headline)

            Toggle("Enable Zwift Click V2", isOn: $enabled)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()

            if enabled && controller.bluetoothMessage == nil {
                HStack(spacing: 8) {
                    podStatusBadge(.left)
                    podStatusBadge(.right)
                }
            }

            Spacer()

            if enabled {
                Button("Reset Defaults") {
                    engine.resetClickButtonMapping()
                }
                .controlSize(.small)
                .disabled(engine.clickButtonMapping == .default)
            }
        }
    }

    private func podStatusBadge(_ pod: ClickPod) -> some View {
        let direct = controller.status[pod]
        let viaPeer = direct != "Connected" && controller.lastPress[pod] != nil
        let state: String = viaPeer ? "Input seen" : (direct ?? "Searching…")
        let isConnected = (state == "Connected")
        let isWaiting = (viaPeer || state == "Connecting…" || state == "Press a button")
        let dotColor: Color = isConnected ? .green : (isWaiting ? .orange : .secondary.opacity(0.6))
        return HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            Text("\(pod == .left ? "L" : "R"): \(state)")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .help(viaPeer ? "Ride received this side’s input. Direct link · \(direct ?? "Searching…")" : state)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.background.opacity(0.55), in: Capsule())
    }

    private func podDiagramColumn(
        pod: ClickPod,
        top: ClickButton,
        left: ClickButton,
        right: ClickButton,
        bottom: ClickButton,
        shift: ClickButton,
        isDPad: Bool
    ) -> some View {
        VStack(spacing: 8) {
            ClickInputLabel(pod: pod, press: controller.lastPress[pod])
                .task(id: controller.lastPress[pod]) {
                    flashes[pod] = nil
                    guard let press = controller.lastPress[pod], press.highlightUntil > .now else { return }
                    flashes[pod] = press.buttons
                    do { try await Task.sleep(until: press.highlightUntil, clock: .continuous) } catch { return }
                    flashes[pod] = nil
                }

            // Top button callout
            calloutChip(for: top)

            // Left callout — Stylized Click Pod — Right callout
            HStack(spacing: 8) {
                calloutChip(for: left)
                    .frame(minWidth: 96, maxWidth: 114, alignment: .trailing)

                podBody(
                    top: top,
                    left: left,
                    right: right,
                    bottom: bottom,
                    shift: shift,
                    isDPad: isDPad
                )

                calloutChip(for: right)
                    .frame(minWidth: 96, maxWidth: 114, alignment: .leading)
            }

            // Bottom cluster button callout
            calloutChip(for: bottom)

            // Shift (- / +) button callout
            calloutChip(for: shift)
        }
        .frame(maxWidth: .infinity)
    }

    private func podBody(
        top: ClickButton,
        left: ClickButton,
        right: ClickButton,
        bottom: ClickButton,
        shift: ClickButton,
        isDPad: Bool
    ) -> some View {
        VStack(spacing: 12) {
            // 4-way cluster (D-Pad on Left, Y/Z/A/B diamond on Right)
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.05))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                    .frame(width: 92, height: 92)

                if isDPad {
                    Circle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 12, height: 12)
                }

                VStack(spacing: 2) {
                    podButtonCap(for: top, size: CGSize(width: 28, height: 28), isCircular: !isDPad)
                    HStack(spacing: 24) {
                        podButtonCap(for: left, size: CGSize(width: 28, height: 28), isCircular: !isDPad)
                        podButtonCap(for: right, size: CGSize(width: 28, height: 28), isCircular: !isDPad)
                    }
                    podButtonCap(for: bottom, size: CGSize(width: 28, height: 28), isCircular: !isDPad)
                }
            }

            // Shift pill button (- on Left, + on Right)
            podButtonCap(for: shift, size: CGSize(width: 78, height: 28), isCircular: false, isPill: true)
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 10)
        .frame(width: 112)
        .background(
            LinearGradient(
                colors: [
                    Color(white: 0.20),
                    Color(white: 0.11)
                ],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 26, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1.2)
        )
        .shadow(color: .black.opacity(0.24), radius: 6, y: 3)
    }

    private func podButtonCap(
        for button: ClickButton,
        size: CGSize,
        isCircular: Bool,
        isPill: Bool = false
    ) -> some View {
        let isPressed = controller.buttons.contains(button.flag) || flashes[button.pod]?.contains(button.flag) == true
        let action = engine.clickButtonMapping.action(for: button)
        let isAssigned = (action != .none)
        let cornerRadius: CGFloat = isCircular ? size.height / 2 : (isPill ? size.height / 2 : 7)
        let labelColor: Color = isPressed ? .black : (isAssigned ? .white : .white.opacity(0.72))
        let fillColor: Color = isPressed ? .green : (isAssigned ? .accentColor.opacity(0.85) : .white.opacity(0.16))
        let borderColor: Color = isPressed ? .green.opacity(0.95) : .white.opacity(isAssigned ? 0.40 : 0.22)

        return Menu {
            actionMenuItems(for: button)
        } label: {
            Text(button.capLabel)
                .font(.system(size: isPill ? 16 : 12.5, weight: .bold, design: .rounded))
                .foregroundStyle(labelColor)
                .frame(width: size.width, height: size.height)
                .background(fillColor, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 1)
                )
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .contextMenu {
            actionMenuItems(for: button)
        }
        .help("\(button.displayName): \(action.title). Click or right-click to change.")
    }

    private func calloutChip(for button: ClickButton) -> some View {
        let isPressed = controller.buttons.contains(button.flag) || flashes[button.pod]?.contains(button.flag) == true
        let action = engine.clickButtonMapping.action(for: button)
        let isAssigned = (action != .none)

        return Menu {
            actionMenuItems(for: button)
        } label: {
            HStack(spacing: 5) {
                Text(button.capLabel)
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(isPressed ? .black : .primary)
                    .frame(width: 17, height: 17)
                    .background(
                        isPressed ? Color.green : Color.primary.opacity(0.12),
                        in: Circle()
                    )

                Text(action.shortLabel)
                    .font(.system(size: 10.5, weight: isAssigned ? .semibold : .regular))
                    .foregroundStyle(isAssigned ? .primary : .secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                isPressed
                    ? Color.green.opacity(0.24)
                    : Color(nsColor: .controlBackgroundColor).opacity(0.75),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isPressed ? Color.green : (isAssigned ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.12)),
                        lineWidth: 1
                    )
            )
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .contextMenu {
            actionMenuItems(for: button)
        }
        .help("\(button.displayName): \(action.title). Click or right-click to change.")
    }

    @ViewBuilder
    private func actionMenuItems(for button: ClickButton) -> some View {
        let current = engine.clickButtonMapping.action(for: button)

        Button {
            engine.clickButtonMapping.setAction(.none, for: button)
        } label: {
            if current == .none {
                Label(ClickAction.none.title, systemImage: "checkmark")
            } else {
                Text(ClickAction.none.title)
            }
        }

        Divider()

        ForEach(ClickActionCategory.allCases) { category in
            Section(category.rawValue) {
                ForEach(ClickAction.actions(in: category)) { action in
                    Button {
                        engine.clickButtonMapping.setAction(action, for: button)
                    } label: {
                        if current == action {
                            Label(action.title, systemImage: "checkmark")
                        } else {
                            Label(action.title, systemImage: action.iconName)
                        }
                    }
                }
            }
        }
    }

    private var linkReports: String {
        ClickPod.allCases.compactMap { pod -> String? in
            guard let mask = controller.podButtons[pod] else { return nil }
            let hex = String(format: "0x%04X", mask.rawValue)
            return "\(pod.title) link · \(hex)"
        }.joined(separator: "\n")
    }

    private var liveSignalFooter: some View {
        let combined = controller.buttons
        return HStack(spacing: 8) {
            if !combined.isEmpty {
                let hasUnknown = combined.unknownBits != 0
                let names = ClickButton.allCases.filter { combined.contains($0.flag) }
                    .map(\.displayName).joined(separator: " + ")
                let hex = String(format: "0x%04X", combined.rawValue)
                let extra = hasUnknown ? String(format: " + unknown 0x%04X", combined.unknownBits) : ""
                let podSummary: String = names.isEmpty ? "Unknown buttons [\(hex)]" : "\(names) [\(hex)]\(extra)"

                Circle()
                    .fill(hasUnknown ? Color.orange : Color.green)
                    .frame(width: 7, height: 7)
                Text(podSummary)
                    .help(linkReports)
                    .font(.caption.monospaced())
                    .foregroundStyle(hasUnknown ? .orange : .green)
            } else {
                Image(systemName: "hand.tap")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Click or right-click to assign. Press a button on each Click to check input. Either Click can relay a press.")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.background.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Show the last logical press even if the link that delivered it was the other pod.
struct ClickInputLabel: View {
    let pod: ClickPod
    let press: ClickPress?

    var body: some View {
        HStack(spacing: 6) {
            Text(pod.title).fontWeight(.bold)
            if let press {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Last \(press.label) · \(press.count)").monospacedDigit()
            } else {
                Text("Press a button").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }
}
