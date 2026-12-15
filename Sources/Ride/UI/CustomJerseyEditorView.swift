import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Presents the standard macOS file picker for importing a cycling jersey photo (JPEG, PNG, HEIC, TIFF, WebP).
@MainActor
public func presentCustomJerseyOpenPanel(for engine: RideEngine, onImported: (() -> Void)? = nil) {
    let panel = NSOpenPanel()
    panel.title = "Choose Cycling Jersey Photo"
    panel.message = "Pick a flat-lay photo of the back of your jersey (even lighting works best)."
    panel.prompt = "Use Photo"
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.allowedContentTypes = [.image]
    if panel.runModal() == .OK, let url = panel.url {
        if engine.importCustomJerseyPhoto(from: url) {
            onImported?()
        }
    }
}

/// Interactive jersey photo framing, alignment, sleeve-mapping, and lighting editor sheet.
public struct CustomJerseyEditorView: View {
    @ObservedObject var engine: RideEngine
    @Environment(\.dismiss) private var dismiss

    @State private var draft: CustomJerseySettings
    @State private var dragStartOffset: CGSize? = nil
    @State private var lastLiveSyncTime: Date = .distantPast
    @State private var trailingSyncTask: Task<Void, Never>? = nil

    private let canvasWidth: CGFloat = 380
    private let canvasHeight: CGFloat = 350
    private let torsoFrameWidth: CGFloat = 232
    private var torsoFrameHeight: CGFloat { torsoFrameWidth / CustomJerseyAtlas.torsoAspectRatio }

    public init(engine: RideEngine) {
        self.engine = engine
        _draft = State(initialValue: engine.customJersey)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Label("Custom Cycling Jersey", systemImage: "tshirt.fill")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                Button("Choose Photo…") {
                    presentCustomJerseyOpenPanel(for: engine) {
                        draft = engine.customJersey
                    }
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)

            Divider()

            HStack(alignment: .top, spacing: 18) {
                // Left: Interactive framing canvas with torso silhouette & pocket guides
                VStack(spacing: 8) {
                    framingCanvas

                    Text("Drag photo to position · Align collar at top and rear pockets in the lower dashed band")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: canvasWidth)

                    if let err = engine.customJerseyError {
                        Text(err)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.red)
                    }
                }

                // Right: Framing, Sleeve Fill & Lighting Controls
                VStack(alignment: .leading, spacing: 14) {
                    // Framing sliders
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Framing", systemImage: "crop")
                            .font(.system(size: 12, weight: .bold))

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Zoom")
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer()
                                Text(String(format: "%.0f%%", draft.zoom * 100))
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                            }
                            Slider(value: $draft.zoom, in: 0.50...3.50, onEditingChanged: { editing in
                                syncToEngine(force: !editing)
                            })
                            .controlSize(.small)
                            .onChange(of: draft.zoom) { _, _ in syncToEngine(force: false) }
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Straighten")
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer()
                                Text(String(format: "%+.1f°", fineRotationAngle))
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                            }
                            Slider(value: fineRotationBinding, in: -15.0...15.0, onEditingChanged: { editing in
                                syncToEngine(force: !editing)
                            })
                            .controlSize(.small)
                        }

                        HStack(spacing: 6) {
                            Button {
                                rotate90Degrees()
                            } label: {
                                Label("Rotate 90°", systemImage: "rotate.right")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .controlSize(.small)

                            Toggle(isOn: $draft.flipHorizontal) {
                                Text("Flip")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .toggleStyle(.button)
                            .controlSize(.small)
                            .onChange(of: draft.flipHorizontal) { _, _ in syncToEngine(force: true) }

                            Spacer()

                            Button("Reset Fit") {
                                draft.zoom = 1.0
                                draft.offsetX = 0.0
                                draft.offsetY = 0.0
                                draft.rotationDegrees = 0.0
                                draft.flipHorizontal = false
                                draft.brightness = 0.0
                                draft.saturation = 1.0
                                syncToEngine(force: true)
                            }
                            .controlSize(.small)
                        }
                    }

                    Divider()

                    // Sleeves mode
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Sleeves", systemImage: "person.crop.rectangle")
                            .font(.system(size: 12, weight: .bold))

                        Picker("", selection: $draft.sleeveMode) {
                            ForEach(CustomJerseySleeveMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .onChange(of: draft.sleeveMode) { _, _ in syncToEngine(force: true) }

                        Text(draft.sleeveMode.subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        if draft.sleeveMode == .solidColor {
                            HStack {
                                Text("Sleeve Color")
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer()
                                PositionedColorWell(
                                    selection: sleeveColorBinding,
                                    preferredSide: .trailing,
                                    accessibilityLabel: "Sleeve color",
                                    helpText: "Pick a solid sleeve color (\(sleeveColorBinding.wrappedValue.hexString))"
                                )
                            }
                        }
                    }

                    Divider()

                    // Outdoor sunlight match
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Sunlight Match", systemImage: "sun.max.fill")
                            .font(.system(size: 12, weight: .bold))

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Brightness")
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer()
                                Text(String(format: "%+.0f%%", draft.brightness * 100))
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                            }
                            Slider(value: $draft.brightness, in: -0.25...0.25, onEditingChanged: { editing in
                                syncToEngine(force: !editing)
                            })
                            .controlSize(.small)
                            .onChange(of: draft.brightness) { _, _ in syncToEngine(force: false) }
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Vibrance")
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer()
                                Text(String(format: "%.0f%%", draft.saturation * 100))
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                            }
                            Slider(value: $draft.saturation, in: 0.60...1.50, onEditingChanged: { editing in
                                syncToEngine(force: !editing)
                            })
                            .controlSize(.small)
                            .onChange(of: draft.saturation) { _, _ in syncToEngine(force: false) }
                        }
                    }

                    Spacer(minLength: 0)
                }
                .frame(width: 265)
            }
            .padding(18)

            Divider()

            // Footer
            HStack {
                if engine.hasCustomJerseyPhoto {
                    Button(role: .destructive) {
                        trailingSyncTask?.cancel()
                        trailingSyncTask = nil
                        engine.clearCustomJerseyPhoto()
                        dismiss()
                    } label: {
                        Text("Remove Jersey")
                    }
                    .controlSize(.regular)
                }

                Spacer()

                Button("Done") {
                    syncToEngine(force: true)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 700, height: 520)
        .onDisappear {
            syncToEngine(force: true)
        }
    }

    // MARK: - Interactive Framing Canvas

    private var framingCanvas: some View {
        ZStack {
            // Subtle backdrop showing jersey base fill color
            Color(red: draft.sleeveRed, green: draft.sleeveGreen, blue: draft.sleeveBlue)
                .opacity(0.35)

            if let nsImage = engine.customJerseySourceImage {
                let imgAspect = max(0.1, nsImage.size.width / max(1.0, nsImage.size.height))
                let drawH = torsoFrameHeight * CGFloat(draft.zoom)
                let drawW = drawH * imgAspect

                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: drawW, height: drawH)
                    .brightness(draft.brightness * 0.45)
                    .saturation(draft.saturation)
                    .scaleEffect(x: draft.flipHorizontal ? -1.0 : 1.0, y: 1.0)
                    .rotationEffect(.degrees(draft.rotationDegrees))
                    .offset(
                        x: CGFloat(draft.offsetX) * torsoFrameWidth,
                        y: CGFloat(draft.offsetY) * torsoFrameHeight
                    )
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text("No jersey photo loaded")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Button("Choose Jersey Photo…") {
                        presentCustomJerseyOpenPanel(for: engine) {
                            draft = engine.customJersey
                        }
                    }
                }
            }

            // Dimmed outer crop surround + cycling jersey back torso silhouette guide
            JerseyTorsoGuideOverlay(
                torsoWidth: torsoFrameWidth,
                torsoHeight: torsoFrameHeight,
                showPhotoSleeveBoxes: draft.sleeveMode == .fromPhotoSleeves
            )
            .allowsHitTesting(false)
        }
        .frame(width: canvasWidth, height: canvasHeight)
        .background(Color.black.opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if dragStartOffset == nil {
                        dragStartOffset = CGSize(width: draft.offsetX, height: draft.offsetY)
                    }
                    guard let start = dragStartOffset else { return }
                    draft.offsetX = max(-1.5, min(1.5, start.width + Double(value.translation.width / torsoFrameWidth)))
                    draft.offsetY = max(-1.5, min(1.5, start.height + Double(value.translation.height / torsoFrameHeight)))
                    syncToEngine(force: false)
                }
                .onEnded { _ in
                    dragStartOffset = nil
                    syncToEngine(force: true)
                }
        )
    }

    // MARK: - Bindings & Live Sync

    private var quarterTurnBase: Double {
        (draft.rotationDegrees / 90.0).rounded() * 90.0
    }

    private var fineRotationAngle: Double {
        max(-15.0, min(15.0, draft.rotationDegrees - quarterTurnBase))
    }

    private var fineRotationBinding: Binding<Double> {
        Binding(
            get: { fineRotationAngle },
            set: { newFine in
                draft.rotationDegrees = quarterTurnBase + newFine
                syncToEngine(force: false)
            }
        )
    }

    private var sleeveColorBinding: Binding<RiderColor> {
        Binding(
            get: { RiderColor(red: draft.sleeveRed, green: draft.sleeveGreen, blue: draft.sleeveBlue) },
            set: { newColor in
                let c = newColor.clamped()
                draft.sleeveRed = c.red
                draft.sleeveGreen = c.green
                draft.sleeveBlue = c.blue
                syncToEngine(force: false)
            }
        )
    }

    private func rotate90Degrees() {
        var next = draft.rotationDegrees + 90.0
        if next > 180.0 { next -= 360.0 }
        draft.rotationDegrees = next
        syncToEngine(force: true)
    }

    private func syncToEngine(force: Bool) {
        // Never write stale draft settings back if the user just removed the jersey photo
        guard engine.hasCustomJerseyPhoto else {
            trailingSyncTask?.cancel()
            trailingSyncTask = nil
            return
        }
        let now = Date()
        if force || now.timeIntervalSince(lastLiveSyncTime) >= 0.08 {
            trailingSyncTask?.cancel()
            trailingSyncTask = nil
            lastLiveSyncTime = now
            var updated = draft.clamped()
            updated.isEnabled = true
            if engine.customJersey != updated {
                engine.customJersey = updated
            }
        } else {
            // Trailing-edge sync ensures the final drag, fine-rotation, or ColorPicker update always reaches the 3D rider
            trailingSyncTask?.cancel()
            trailingSyncTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled else { return }
                syncToEngine(force: true)
            }
        }
    }
}

/// Draws the dimmed outer crop mask, crisp torso frame border, collar curve, raglan shoulder guides,
/// center spine tick, and 3 rear jersey pocket guides matching `RiderMeshBuilder`'s exact torso UV layout.
private struct JerseyTorsoGuideOverlay: View {
    let torsoWidth: CGFloat
    let torsoHeight: CGFloat
    let showPhotoSleeveBoxes: Bool

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(
                x: (size.width - torsoWidth) * 0.5,
                y: (size.height - torsoHeight) * 0.5,
                width: torsoWidth,
                height: torsoHeight
            )

            // 1. Dark translucent surround outside the torso frame (leaves sleeves slightly visible)
            var maskPath = Path(CGRect(origin: .zero, size: size))
            maskPath.addRect(rect)
            ctx.fill(maskPath, with: .color(.black.opacity(0.46)), style: FillStyle(eoFill: true))

            // 2. Optional dashed Photo Sleeve sample zones (exact rects used by CustomJerseyTextureBuilder!)
            if showPhotoSleeveBoxes {
                let leftSleeveRect = CGRect(
                    x: rect.minX - 0.34 * torsoWidth,
                    y: rect.minY + 0.06 * torsoHeight,
                    width: 0.32 * torsoWidth,
                    height: 0.34 * torsoHeight
                )
                let rightSleeveRect = CGRect(
                    x: rect.minX + 1.02 * torsoWidth,
                    y: rect.minY + 0.06 * torsoHeight,
                    width: 0.32 * torsoWidth,
                    height: 0.34 * torsoHeight
                )
                let dashStyle = StrokeStyle(lineWidth: 1.4, dash: [5, 4])
                ctx.stroke(Path(roundedRect: leftSleeveRect, cornerRadius: 6), with: .color(.cyan.opacity(0.85)), style: dashStyle)
                ctx.stroke(Path(roundedRect: rightSleeveRect, cornerRadius: 6), with: .color(.cyan.opacity(0.85)), style: dashStyle)
                ctx.draw(
                    Text("L SLEEVE").font(.system(size: 8.5, weight: .bold, design: .rounded)).foregroundStyle(.cyan),
                    at: CGPoint(x: leftSleeveRect.midX, y: leftSleeveRect.maxY + 10)
                )
                ctx.draw(
                    Text("R SLEEVE").font(.system(size: 8.5, weight: .bold, design: .rounded)).foregroundStyle(.cyan),
                    at: CGPoint(x: rightSleeveRect.midX, y: rightSleeveRect.maxY + 10)
                )
            }

            // 3. Crisp outer torso crop frame
            ctx.stroke(
                Path(rect),
                with: .color(.white.opacity(0.88)),
                style: StrokeStyle(lineWidth: 1.5)
            )

            // 4. Subtle collar dip + raglan shoulder guides
            var collar = Path()
            collar.move(to: CGPoint(x: rect.minX + torsoWidth * 0.33, y: rect.minY))
            collar.addQuadCurve(
                to: CGPoint(x: rect.minX + torsoWidth * 0.67, y: rect.minY),
                control: CGPoint(x: rect.midX, y: rect.minY + torsoHeight * 0.06)
            )
            ctx.stroke(collar, with: .color(.white.opacity(0.60)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))

            // Subtle vertical center-spine hairline
            var spine = Path()
            spine.move(to: CGPoint(x: rect.midX, y: rect.minY + torsoHeight * 0.05))
            spine.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - torsoHeight * 0.05))
            ctx.stroke(spine, with: .color(.white.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))

            // 5. Three sculpted rear cycling jersey pocket guides (matches RiderRig pocket geometry: t = 0.22..0.34 -> v = 0.80..0.94, |cos(phi)| < 0.72 -> u = 0.24..0.76)
            let pocketTopY = rect.minY + torsoHeight * 0.80
            let pocketBotY = rect.minY + torsoHeight * 0.94
            let pocketLeftX = rect.minX + torsoWidth * 0.24
            let pocketRightX = rect.minX + torsoWidth * 0.76
            let pocketRect = CGRect(
                x: pocketLeftX,
                y: pocketTopY,
                width: pocketRightX - pocketLeftX,
                height: pocketBotY - pocketTopY
            )
            ctx.stroke(
                Path(roundedRect: pocketRect, cornerRadius: 4),
                with: .color(.white.opacity(0.45)),
                style: StrokeStyle(lineWidth: 1.0, dash: [4, 3])
            )
            for frac: CGFloat in [1.0 / 3.0, 2.0 / 3.0] {
                let divX = pocketRect.minX + pocketRect.width * frac
                var div = Path()
                div.move(to: CGPoint(x: divX, y: pocketTopY))
                div.addLine(to: CGPoint(x: divX, y: pocketBotY))
                ctx.stroke(div, with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1.0, dash: [3, 3]))
            }

            // Compact guide labels
            ctx.draw(
                Text("COLLAR").font(.system(size: 8.5, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.65)),
                at: CGPoint(x: rect.midX, y: rect.minY + 11)
            )
            ctx.draw(
                Text("REAR POCKETS").font(.system(size: 8.5, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.60)),
                at: CGPoint(x: rect.midX, y: pocketTopY - 8)
            )
        }
    }
}
