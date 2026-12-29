import SwiftUI
import RideKelpWorld

/// Compact underwater depth & current variometer pill displayed in Kelp World.
/// Follows `AGENTS.md` build-speed rules: explicit typed conditional styles computed before view chains.
struct KelpSwimVariometerHUD: View {
    @ObservedObject var engine: RideEngine

    var body: some View {
        let swim = engine.kelpSwimState
        let depthMeters = Int(swim.depthMeters.rounded())
        let vertRate = swim.verticalSpeedMS
        let isRising = vertRate > 0.35
        let isDiving = vertRate < -0.35
        let inCurrent = swim.currentSpeedMultiplier > 1.06
        let inVent = swim.activeVerticalCurrent > 0
        let inShear = swim.shearIntensity > 0.14
        let isDeep = swim.depthMeters >= 68.0
        let bankNotch = swim.bankTrimNotch
        let bankDeg = abs(bankNotch) * Int(KelpSwimController.bankDegreesPerNotch)

        let depthColor: Color = isDeep
            ? Color(red: 0.45, green: 0.68, blue: 1.0)
            : Color(red: 0.36, green: 0.92, blue: 0.88)
        let borderColor: Color = inCurrent
            ? Color(red: 0.36, green: 0.94, blue: 0.88).opacity(0.45)
            : (inVent
                ? Color(red: 1.0, green: 0.68, blue: 0.28).opacity(0.45)
                : Color.white.opacity(0.16))
        let leftArrowColor: Color = bankNotch < 0 ? Color(red: 0.42, green: 0.92, blue: 0.88) : .white.opacity(0.32)
        let rightArrowColor: Color = bankNotch > 0 ? Color(red: 0.42, green: 0.92, blue: 0.88) : .white.opacity(0.32)
        let bankLabelColor: Color = bankNotch == 0 ? .white.opacity(0.68) : Color(red: 0.64, green: 0.96, blue: 0.92)
        let bankLabel: String = bankNotch == 0 ? "LEVEL" : (bankNotch < 0 ? "L \(bankDeg)°" : "R \(bankDeg)°")

        HStack(spacing: 12) {
            // Depth below sea surface (0 m surface -> -132 m deep vent trench)
            HStack(spacing: 5) {
                Image(systemName: isDeep ? "water.waves.and.arrow.down" : "bubbles.and.sparkles.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(depthColor)
                Text("-\(depthMeters)m")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }

            Divider().frame(height: 12).overlay(.white.opacity(0.22))

            // Vertical variometer
            verticalRateSection(isRising: isRising, isDiving: isDiving, vertRate: vertRate)

            if inVent {
                Divider().frame(height: 12).overlay(.white.opacity(0.22))
                HStack(spacing: 4) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(red: 1.0, green: 0.66, blue: 0.26))
                    Text("VENT")
                        .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                        .tracking(0.5)
                        .foregroundStyle(Color(red: 1.0, green: 0.82, blue: 0.48))
                }
            }

            if inCurrent {
                Divider().frame(height: 12).overlay(.white.opacity(0.22))
                HStack(spacing: 4) {
                    Image(systemName: "wind")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Color(red: 0.36, green: 0.94, blue: 0.88))
                    Text(String(format: "CURRENT ×%.1f", swim.currentSpeedMultiplier))
                        .font(.system(size: 11.5, weight: .heavy, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 0.64, green: 0.97, blue: 0.94))
                }
            }

            if inShear {
                Divider().frame(height: 12).overlay(.white.opacity(0.22))
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(red: 0.56, green: 0.92, blue: 0.72))
                    Text("SHEAR")
                        .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                        .tracking(0.5)
                        .foregroundStyle(Color(red: 0.72, green: 0.98, blue: 0.84))
                }
            }

            Divider().frame(height: 12).overlay(.white.opacity(0.22))

            // Compact live bank trim indicator
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(leftArrowColor)
                Text(bankLabel)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(bankLabelColor)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(rightArrowColor)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 6)
        .background(.black.opacity(0.46), in: Capsule())
        .overlay(Capsule().strokeBorder(borderColor, lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func verticalRateSection(isRising: Bool, isDiving: Bool, vertRate: Float) -> some View {
        HStack(spacing: 4) {
            if isRising {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color(red: 0.42, green: 0.94, blue: 0.82))
                Text(String(format: "+%.1f m/s", max(0.1, vertRate)))
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Color(red: 0.68, green: 0.98, blue: 0.90))
            } else if isDiving {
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
    }
}

/// Settings card for Kelp World marine fauna densities (`Whales`, `Sharks`, `Fish Schools`, `Octopuses`, `Squid`).
/// Kept in its own `View` struct with explicit typed styles to keep `SetupSheetView` Swift type-checking fast.
struct KelpWorldSettingsSection: View {
    @ObservedObject var engine: RideEngine

    var body: some View {
        let marineEnabled: Bool = engine.kelpFaunaDensities.anyEnabled
        let toggleTitle: String = marineEnabled ? "Turn Off" : "Turn On"
        let toggleColor: Color = marineEnabled ? Color.secondary : Color.accentColor

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Marine Life (Kelp World)", systemImage: "bubbles.and.sparkles.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    engine.kelpFaunaDensities = KelpFaunaDensitySettings.uniform(marineEnabled ? 0.0 : 0.60)
                } label: {
                    Text(toggleTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(toggleColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            ForEach(KelpFaunaSpecies.allCases) { species in
                marineSpeciesRow(species)
            }
        }
        .padding(10)
        .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func marineSpeciesRow(_ species: KelpFaunaSpecies) -> some View {
        let val: Double = engine.kelpFaunaDensities[species]
        let isOff: Bool = val <= 0.005
        let pctText: String = isOff ? "Off" : "\(Int((val * 100.0).rounded()))%"
        let labelWeight: Font.Weight = isOff ? .regular : .medium
        let labelColor: Color = isOff ? .secondary : .primary
        let pctColor: Color = isOff ? .secondary : .primary
        let binding = Binding<Double>(
            get: { engine.kelpFaunaDensities[species] },
            set: { engine.kelpFaunaDensities[species] = $0 }
        )

        HStack(spacing: 8) {
            Text(species.displayName)
                .font(.caption.weight(labelWeight))
                .foregroundStyle(labelColor)
                .frame(width: 98, alignment: .leading)
                .lineLimit(1)

            Slider(value: binding, in: 0...1, step: 0.05)
                .controlSize(.small)
                .accessibilityLabel(species.displayName)
                .accessibilityValue(pctText)

            Button {
                engine.kelpFaunaDensities[species] = isOff ? species.defaultDensity : 0.0
            } label: {
                Text(pctText)
                    .font(.caption2.bold().monospaced())
                    .monospacedDigit()
                    .foregroundStyle(pctColor)
                    .frame(width: 36, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .help(isOff ? "Enable \(species.displayName)" : "Disable \(species.displayName)")
        }
    }
}
