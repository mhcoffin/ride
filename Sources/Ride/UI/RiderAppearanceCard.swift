import AppKit
import SwiftUI

/// Rider kit & physical appearance customization card for Ride Settings:
/// - 3-mode Jersey picker (Live Power Zone / Custom Solid Color / Custom Photo)
/// - Curated cycling color swatches + full macOS ColorPicker for Jersey, Bibs, Socks, Shoes, Hair, and Skin
/// - Live stylized rear-view cyclist silhouette preview
public struct RiderAppearanceCard: View {
    @ObservedObject var engine: RideEngine
    var onOpenJerseyEditor: () -> Void

    @State private var cachedJerseyPreview: NSImage? = nil
    @State private var cachedLeftSleeveColor: RiderColor? = nil
    @State private var cachedRightSleeveColor: RiderColor? = nil

    private enum JerseyMode: Int, CaseIterable, Identifiable {
        case zone = 0
        case solidColor = 1
        case photo = 2

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .zone: return "Zone"
            case .solidColor: return "Color"
            case .photo: return "Photo"
            }
        }

        var iconName: String {
            switch self {
            case .zone: return "flame.fill"
            case .solidColor: return "paintpalette.fill"
            case .photo: return "photo.fill"
            }
        }
    }

    public init(engine: RideEngine, onOpenJerseyEditor: @escaping () -> Void) {
        self.engine = engine
        self.onOpenJerseyEditor = onOpenJerseyEditor
    }

    private var activeJerseyMode: JerseyMode {
        if engine.customJersey.isEnabled && engine.hasCustomJerseyPhoto {
            return .photo
        }
        if engine.riderAppearance.useCustomJerseyColor {
            return .solidColor
        }
        return .zone
    }

    private var hasCustomColors: Bool {
        engine.riderAppearance != .default
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Card Header
            HStack {
                Label("Rider Appearance", systemImage: "figure.outdoor.cycle")
                    .font(.headline)
                Spacer()
                if hasCustomColors {
                    Button("Reset Colors") {
                        engine.riderAppearance = .default
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .help("Reset jersey, bibs, socks, shoes, hair, and skin back to defaults")
                }
            }

            // Top row: Live rear-view cyclist preview + Jersey mode & jersey controls
            HStack(alignment: .top, spacing: 12) {
                let fallbackSleeve = Color(
                    .sRGB,
                    red: engine.customJersey.sleeveRed,
                    green: engine.customJersey.sleeveGreen,
                    blue: engine.customJersey.sleeveBlue,
                    opacity: 1.0
                )
                RiderKitPreviewView(
                    appearance: engine.riderAppearance,
                    activeZoneColor: engine.currentZone.swiftUIColor,
                    isPhotoJerseyActive: activeJerseyMode == .photo,
                    jerseyPhotoPreview: cachedJerseyPreview,
                    photoLeftSleeveColor: cachedLeftSleeveColor?.swiftUIColor ?? fallbackSleeve,
                    photoRightSleeveColor: cachedRightSleeveColor?.swiftUIColor ?? fallbackSleeve
                )

                VStack(alignment: .leading, spacing: 8) {
                    Text("Jersey")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 5) {
                        ForEach(JerseyMode.allCases) { mode in
                            let selected = activeJerseyMode == mode
                            Button {
                                selectJerseyMode(mode)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: mode.iconName)
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(mode.title)
                                        .font(.system(size: 11.5, weight: selected ? .bold : .medium))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(
                                    selected ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 7)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .strokeBorder(selected ? Color.accentColor.opacity(0.70) : Color.clear, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    switch activeJerseyMode {
                    case .zone:
                        Text("Jersey shifts color dynamically with your live training zone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                    case .solidColor:
                        JerseyCompactColorPicker(
                            selection: Binding(
                                get: { engine.riderAppearance.jerseyColor },
                                set: { newVal in
                                    var updated = engine.riderAppearance
                                    updated.jerseyColor = newVal
                                    updated.useCustomJerseyColor = true
                                    if engine.riderAppearance != updated {
                                        engine.riderAppearance = updated
                                    }
                                    if engine.customJersey.isEnabled {
                                        engine.customJersey.isEnabled = false
                                    }
                                }
                            )
                        )

                    case .photo:
                        if engine.hasCustomJerseyPhoto {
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
                        }
                    }

                    if activeJerseyMode != .photo && engine.hasCustomJerseyPhoto {
                        HStack(spacing: 6) {
                            Text("Saved photo ready")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Button("Use Photo") {
                                engine.customJersey.isEnabled = true
                            }
                            .font(.caption2.weight(.semibold))
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let err = engine.customJerseyError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            // Kit & Physical Appearance Color Rows
            VStack(spacing: 7) {
                RiderColorPickerRow(
                    title: "Bibs",
                    presets: RiderAppearanceSettings.bibPresets,
                    selection: $engine.riderAppearance.bibColor
                )
                Divider().opacity(0.35)
                RiderColorPickerRow(
                    title: "Socks",
                    presets: RiderAppearanceSettings.sockPresets,
                    selection: $engine.riderAppearance.sockColor
                )
                Divider().opacity(0.35)
                RiderColorPickerRow(
                    title: "Shoes",
                    presets: RiderAppearanceSettings.shoePresets,
                    selection: $engine.riderAppearance.shoeColor
                )
                Divider().opacity(0.35)
                RiderColorPickerRow(
                    title: "Hair",
                    presets: RiderAppearanceSettings.hairPresets,
                    selection: $engine.riderAppearance.hairColor
                )
                Divider().opacity(0.35)
                RiderColorPickerRow(
                    title: "Skin",
                    presets: RiderAppearanceSettings.skinPresets,
                    selection: $engine.riderAppearance.skinColor
                )
            }
            .padding(10)
            .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(16)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
        .onAppear { refreshJerseyPreview() }
        .onChange(of: engine.customJerseyPhotoID) { _, _ in refreshJerseyPreview() }
        .onChange(of: engine.customJersey) { _, _ in refreshJerseyPreview() }
    }

    private func selectJerseyMode(_ mode: JerseyMode) {
        switch mode {
        case .zone:
            if engine.customJersey.isEnabled {
                engine.customJersey.isEnabled = false
            }
            if engine.riderAppearance.useCustomJerseyColor {
                engine.riderAppearance.useCustomJerseyColor = false
            }
        case .solidColor:
            if engine.customJersey.isEnabled {
                engine.customJersey.isEnabled = false
            }
            if !engine.riderAppearance.useCustomJerseyColor {
                engine.riderAppearance.useCustomJerseyColor = true
            }
        case .photo:
            if engine.hasCustomJerseyPhoto {
                engine.customJersey.isEnabled = true
            } else {
                presentCustomJerseyOpenPanel(for: engine) {
                    onOpenJerseyEditor()
                }
            }
        }
    }

    private func refreshJerseyPreview() {
        guard let cgSrc = engine.customJerseySourceCGImage else {
            cachedJerseyPreview = nil
            cachedLeftSleeveColor = nil
            cachedRightSleeveColor = nil
            return
        }
        cachedJerseyPreview = CustomJerseyTextureBuilder.makeTorsoPreviewImage(
            source: cgSrc,
            settings: engine.customJersey,
            width: 84,
            height: 98
        )
        let sleeves = CustomJerseyTextureBuilder.samplePreviewSleeveColors(
            source: cgSrc,
            settings: engine.customJersey
        )
        cachedLeftSleeveColor = sleeves.left
        cachedRightSleeveColor = sleeves.right
    }
}

// MARK: - Compact Jersey Color Picker (fits beside live rider preview)

private struct JerseyCompactColorPicker: View {
    @Binding var selection: RiderColor

    private let presets = RiderAppearanceSettings.jerseyPresets

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                ForEach(presets.prefix(8)) { swatch in
                    RiderSwatchButton(
                        swatch: swatch,
                        isSelected: selection.isClose(to: swatch.color),
                        diameter: 18
                    ) {
                        selection = swatch.color
                    }
                }
            }

            HStack(spacing: 8) {
                ColorPicker(selection: swiftUIBinding, supportsOpacity: false) {
                    Text("Custom Color…")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .controlSize(.small)

                Spacer(minLength: 0)

                Text(selection.hexString)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var swiftUIBinding: Binding<Color> {
        Binding(
            get: { selection.swiftUIColor },
            set: { newColor in
                if let converted = RiderColor(swiftUIColor: newColor), converted != selection {
                    selection = converted
                }
            }
        )
    }
}

// MARK: - Inline Swatch + Full ColorPicker Row

private struct RiderColorPickerRow: View {
    let title: String
    let presets: [RiderColorSwatch]
    @Binding var selection: RiderColor

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(width: 42, alignment: .leading)
                .lineLimit(1)

            HStack(spacing: 5.5) {
                ForEach(presets) { swatch in
                    RiderSwatchButton(
                        swatch: swatch,
                        isSelected: selection.isClose(to: swatch.color),
                        diameter: 18
                    ) {
                        selection = swatch.color
                    }
                }
            }

            Spacer(minLength: 4)

            ColorPicker("", selection: swiftUIBinding, supportsOpacity: false)
                .labelsHidden()
                .controlSize(.small)
                .help("Pick any custom \(title.lowercased()) color (\(selection.hexString))")
        }
    }

    private var swiftUIBinding: Binding<Color> {
        Binding(
            get: { selection.swiftUIColor },
            set: { newColor in
                if let converted = RiderColor(swiftUIColor: newColor), converted != selection {
                    selection = converted
                }
            }
        )
    }
}

private struct RiderSwatchButton: View {
    let swatch: RiderColorSwatch
    let isSelected: Bool
    let diameter: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(swatch.color.swiftUIColor)
                .frame(width: diameter, height: diameter)
                .overlay(
                    Circle()
                        .strokeBorder(
                            isSelected ? Color.white.opacity(0.95) : Color.primary.opacity(0.24),
                            lineWidth: isSelected ? 1.8 : 0.85
                        )
                )
                .overlay(
                    Circle()
                        .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.6)
                        .padding(-1.6)
                )
                .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
                .scaleEffect(isSelected ? 1.08 : 1.0)
                .animation(.easeOut(duration: 0.12), value: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(swatch.name)
        .help("\(swatch.name) (\(swatch.color.hexString))")
    }
}

// MARK: - Stylized Live Rear-View Cyclist Kit Preview

private struct RiderKitPreviewView: View {
    let appearance: RiderAppearanceSettings
    let activeZoneColor: Color
    let isPhotoJerseyActive: Bool
    let jerseyPhotoPreview: NSImage?
    let photoLeftSleeveColor: Color
    let photoRightSleeveColor: Color

    private let previewWidth: CGFloat = 86
    private let previewHeight: CGFloat = 114

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.14, green: 0.17, blue: 0.23),
                    Color(red: 0.08, green: 0.10, blue: 0.14)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            Canvas { ctx, size in
                let cx = size.width * 0.5

                // Subtle rear road tire & seatpost silhouette behind rider
                let wheelRect = CGRect(x: cx - 3.2, y: 74, width: 6.4, height: 34)
                ctx.fill(Path(roundedRect: wheelRect, cornerRadius: 3.2), with: .color(Color(white: 0.20)))
                ctx.stroke(Path(roundedRect: wheelRect, cornerRadius: 3.2), with: .color(Color.white.opacity(0.10)), lineWidth: 0.7)

                let saddleRect = CGRect(x: cx - 8.5, y: 69, width: 17, height: 4.5)
                ctx.fill(Path(roundedRect: saddleRect, cornerRadius: 2.2), with: .color(Color(white: 0.15)))

                let skin = appearance.skinColor.swiftUIColor
                let bib = appearance.bibColor.swiftUIColor
                let sock = appearance.sockColor.swiftUIColor
                let shoe = appearance.shoeColor.swiftUIColor
                let hair = appearance.hairColor.swiftUIColor
                let jersey: Color = isPhotoJerseyActive
                    ? photoLeftSleeveColor
                    : (appearance.useCustomJerseyColor ? appearance.jerseyColor.swiftUIColor : activeZoneColor)

                // Bare forearms angling out toward handlebar hoods
                for side: CGFloat in [-1, 1] {
                    var arm = Path()
                    arm.move(to: CGPoint(x: cx + side * 22, y: 46))
                    arm.addLine(to: CGPoint(x: cx + side * 26, y: 61))
                    ctx.stroke(arm, with: .color(skin), style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
                    // Dark glove at handlebar hood
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: cx + side * 26 - 3.2, y: 59, width: 6.4, height: 5.2)),
                        with: .color(Color(red: 0.16, green: 0.17, blue: 0.20))
                    )
                }

                // Legs: thighs (bibs), bare calves (skin), pro socks, cycling shoes + carbon soles
                for side: CGFloat in [-1, 1] {
                    let legX = cx + side * 9.5
                    let footOffsetY: CGFloat = side > 0 ? 3.5 : -2.5

                    // Bare leg (lower quad + calf)
                    let calfRect = CGRect(x: legX - 4.3, y: 76, width: 8.6, height: 17 + footOffsetY)
                    ctx.fill(Path(roundedRect: calfRect, cornerRadius: 4), with: .color(skin))

                    // Pro cycling sock
                    let sockTopY = 87 + footOffsetY
                    let sockRect = CGRect(x: legX - 3.7, y: sockTopY, width: 7.4, height: 10.5)
                    ctx.fill(Path(roundedRect: sockRect, cornerRadius: 2.2), with: .color(sock))

                    // Cycling shoe upper + dark carbon sole
                    let shoeY = sockTopY + 9.0
                    let shoeRect = CGRect(x: legX - 4.8, y: shoeY, width: 9.6, height: 6.8)
                    ctx.fill(Path(roundedRect: shoeRect, cornerRadius: 3.2), with: .color(shoe))
                    let soleRect = CGRect(x: legX - 4.8, y: shoeY + 4.8, width: 9.6, height: 2.4)
                    ctx.fill(Path(roundedRect: soleRect, cornerRadius: 1.2), with: .color(Color(red: 0.14, green: 0.15, blue: 0.18)))

                    // Bib short thigh panel
                    let bibThighRect = CGRect(x: legX - 5.6, y: 63, width: 11.2, height: 16)
                    ctx.fill(Path(roundedRect: bibThighRect, cornerRadius: 4.5), with: .color(bib))
                }

                // Bib shorts pelvis band
                let pelvisRect = CGRect(x: cx - 15.5, y: 58, width: 31, height: 15)
                ctx.fill(Path(roundedRect: pelvisRect, cornerRadius: 7), with: .color(bib))

                // Raglan jersey sleeves
                for side: CGFloat in [-1, 1] {
                    let sleeveColor: Color = isPhotoJerseyActive
                        ? (side < 0 ? photoLeftSleeveColor : photoRightSleeveColor)
                        : jersey
                    var sleeve = Path()
                    sleeve.move(to: CGPoint(x: cx + side * 14, y: 31))
                    sleeve.addLine(to: CGPoint(x: cx + side * 22.5, y: 46.5))
                    ctx.stroke(sleeve, with: .color(sleeveColor), style: StrokeStyle(lineWidth: 9.5, lineCap: .round))
                    // Dark aero sleeve cuff
                    var cuff = Path()
                    cuff.move(to: CGPoint(x: cx + side * 21.8, y: 45.2))
                    cuff.addLine(to: CGPoint(x: cx + side * 23.0, y: 47.4))
                    ctx.stroke(cuff, with: .color(Color(red: 0.18, green: 0.20, blue: 0.24)), style: StrokeStyle(lineWidth: 9.2, lineCap: .butt))
                }

                // Jersey torso silhouette
                let torsoPath = JerseyTorsoPreviewShape.path(in: size)
                ctx.fill(torsoPath, with: .color(jersey))

                // Subtle dark elastic waist hem & collar trim
                ctx.fill(
                    Path(roundedRect: CGRect(x: cx - 13.8, y: 58.2, width: 27.6, height: 2.5), cornerRadius: 1.2),
                    with: .color(Color(red: 0.18, green: 0.20, blue: 0.24))
                )
                ctx.fill(
                    Path(roundedRect: CGRect(x: cx - 6.8, y: 25.0, width: 13.6, height: 3.0), cornerRadius: 1.4),
                    with: .color(Color(red: 0.18, green: 0.20, blue: 0.24))
                )

                // Neck (skin)
                ctx.fill(
                    Path(roundedRect: CGRect(x: cx - 4.4, y: 20.0, width: 8.8, height: 7.0), cornerRadius: 3),
                    with: .color(skin)
                )

                // Ears & lower skull edge (skin)
                for side: CGFloat in [-1, 1] {
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: cx + side * 9.8 - 1.8, y: 15.8, width: 3.6, height: 5.2)),
                        with: .color(skin)
                    )
                }

                // Back-of-head hair peeking cleanly beneath helmet rim
                ctx.fill(
                    Path(ellipseIn: CGRect(x: cx - 9.4, y: 13.5, width: 18.8, height: 10.2)),
                    with: .color(hair)
                )

                // Sculpted white aero road helmet + dorsal zone stripe + rear vents
                let helmetRect = CGRect(x: cx - 10.6, y: 6.5, width: 21.2, height: 13.5)
                ctx.fill(Path(ellipseIn: helmetRect), with: .color(Color(red: 0.93, green: 0.94, blue: 0.96)))
                ctx.fill(
                    Path(roundedRect: CGRect(x: cx - 2.0, y: 7.0, width: 4.0, height: 11.2), cornerRadius: 1.8),
                    with: .color(activeZoneColor)
                )
                for side: CGFloat in [-1, 1] {
                    ctx.fill(
                        Path(roundedRect: CGRect(x: cx + side * 5.2 - 1.7, y: 13.2, width: 3.4, height: 4.0), cornerRadius: 1.2),
                        with: .color(Color(red: 0.16, green: 0.17, blue: 0.20))
                    )
                }
            }

            // Custom jersey photo overlay clipped neatly to the jersey torso shape
            if isPhotoJerseyActive, let photo = jerseyPhotoPreview {
                Image(nsImage: photo)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 34, height: 34)
                    .position(x: previewWidth * 0.5, y: 43)
                    .clipShape(JerseyTorsoPreviewShape())
            }

            // Subtle pocket divider stitches over torso (visible in both solid color & zone modes)
            if !isPhotoJerseyActive {
                Canvas { ctx, size in
                    let cx = size.width * 0.5
                    let pocketTop = Path(CGRect(x: cx - 10.5, y: 48.0, width: 21.0, height: 0.9))
                    ctx.fill(pocketTop, with: .color(.white.opacity(0.28)))
                    for side: CGFloat in [-1, 1] {
                        let seam = Path(CGRect(x: cx + side * 3.6, y: 48.8, width: 0.8, height: 8.4))
                        ctx.fill(seam, with: .color(.black.opacity(0.18)))
                    }
                }
            }
        }
        .frame(width: previewWidth, height: previewHeight)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
    }
}

private struct JerseyTorsoPreviewShape: Shape {
    static func path(in size: CGSize) -> Path {
        let cx = size.width * 0.5
        var p = Path()
        p.move(to: CGPoint(x: cx - 15.5, y: 28.5))
        p.addQuadCurve(to: CGPoint(x: cx + 15.5, y: 28.5), control: CGPoint(x: cx, y: 25.5))
        p.addLine(to: CGPoint(x: cx + 13.6, y: 59.0))
        p.addQuadCurve(to: CGPoint(x: cx - 13.6, y: 59.0), control: CGPoint(x: cx, y: 60.8))
        p.closeSubpath()
        return p
    }

    func path(in rect: CGRect) -> Path {
        Self.path(in: rect.size)
    }
}
