import SwiftUI

public struct ContentView: View {
    @ObservedObject var engine: RideEngine
    @State private var showSetupSheet = false

    public init(engine: RideEngine) {
        self.engine = engine
    }

    public var body: some View {
        ZStack {
            // Full-bleed native Metal 3D arcade viewport
            MetalRideView(engine: engine)
                .ignoresSafeArea()

            // Crisp arcade HUD overlay
            VStack(spacing: 12) {
                TopControlBar(engine: engine, showSetupSheet: $showSetupSheet)

                if !engine.showMinimalHUD {
                    IntervalBannerHUD(engine: engine)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                Spacer()

                if !engine.showMinimalHUD {
                    VStack(spacing: 10) {
                        PowerAndMetricsHUD(engine: engine)
                        WorkoutProfileView(engine: engine, height: 68)
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    // Minimal Zen HUD pill at bottom
                    HStack(spacing: 16) {
                        Text("\(Int(engine.currentWatts.rounded()))W")
                            .font(.system(size: 22, weight: .black, design: .rounded))
                            .monospacedDigit()
                        Text("/ \(Int(engine.targetWatts.rounded()))W")
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .foregroundStyle(engine.currentZone.swiftUIColor)
                        Text(formatGrade(engine.currentGrade))
                            .font(.system(size: 15, weight: .bold, design: .monospaced))
                        Text(formatTime(engine.intervalRemaining))
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.45), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
                }
            }
            .padding(16)
        }
        .frame(minWidth: 960, minHeight: 620)
        .sheet(isPresented: $showSetupSheet) {
            SetupSheetView(engine: engine)
        }
        .background(KeyboardShortcutCatcher(engine: engine))
    }
}

/// Hidden button group providing clean macOS keyboard shortcuts for live testing & riding.
private struct KeyboardShortcutCatcher: View {
    @ObservedObject var engine: RideEngine

    var body: some View {
        ZStack {
            Button("") { engine.togglePlayPause() }.keyboardShortcut(.space, modifiers: [])
            Button("") { engine.visualStyle = .neonHorizon }.keyboardShortcut("1", modifiers: [])
            Button("") { engine.visualStyle = .lowPolyAlpine }.keyboardShortcut("2", modifiers: [])
            Button("") { engine.visualStyle = .vectorGrid }.keyboardShortcut("3", modifiers: [])
            Button("") { engine.visualStyle = .forestValley }.keyboardShortcut("4", modifiers: [])
            Button("") { engine.visualStyle = .alpineHigh }.keyboardShortcut("5", modifiers: [])
            Button("") { engine.showMinimalHUD.toggle() }.keyboardShortcut("h", modifiers: [])
            Button("") { engine.adjustIntensity(delta: -0.05) }.keyboardShortcut("[", modifiers: [])
            Button("") { engine.adjustIntensity(delta: 0.05) }.keyboardShortcut("]", modifiers: [])
            Button("") { engine.skipInterval(delta: -1) }.keyboardShortcut(.leftArrow, modifiers: [.option])
            Button("") { engine.skipInterval(delta: 1) }.keyboardShortcut(.rightArrow, modifiers: [.option])
        }
        .opacity(0)
        .allowsHitTesting(false)
    }
}
