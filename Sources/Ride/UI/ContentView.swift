import AppKit
import SwiftUI

public struct ContentView: View {
    @ObservedObject var engine: RideEngine
    @ObservedObject var updater: AppUpdater
    @ObservedObject var strava: StravaUploader
    @Binding var showUpdateSheet: Bool
    @Binding var showFinishSheet: Bool
    @State private var showSetupSheet = false
    @State private var setupInitialTab: SetupTab = .workouts
    @State private var pendingOpenStravaSetup = false
    @State private var showJerseyEditor = false
    @StateObject private var lookKeyMonitor = HoldToLookKeyMonitor()

    public init(
        engine: RideEngine,
        updater: AppUpdater,
        strava: StravaUploader,
        showUpdateSheet: Binding<Bool> = .constant(false),
        showFinishSheet: Binding<Bool> = .constant(false)
    ) {
        self.engine = engine
        self.updater = updater
        self.strava = strava
        self._showUpdateSheet = showUpdateSheet
        self._showFinishSheet = showFinishSheet
    }

    private var isAnySheetPresented: Bool {
        showSetupSheet || showJerseyEditor || showUpdateSheet || showFinishSheet
    }

    public var body: some View {
        ZStack {
            // Full-bleed native Metal 3D arcade viewport
            MetalRideView(engine: engine)
                .ignoresSafeArea()

            // Crisp arcade HUD overlay
            VStack(spacing: 12) {
                TopControlBar(
                    engine: engine,
                    showSetupSheet: $showSetupSheet,
                    showJerseyEditor: $showJerseyEditor,
                    showUpdateSheet: $showUpdateSheet,
                    showFinishSheet: $showFinishSheet,
                    updater: updater
                )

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
            .allowsHitTesting(!engine.isFrozen)

            if engine.isFrozen {
                FrozenOverlayView(engine: engine)
            }
        }
        .frame(minWidth: 960, minHeight: 620)
        .sheet(isPresented: $showSetupSheet, onDismiss: {
            setupInitialTab = .workouts
        }) {
            SetupSheetView(engine: engine, strava: strava, initialTab: setupInitialTab)
        }
        .sheet(isPresented: $showJerseyEditor) {
            CustomJerseyEditorView(engine: engine)
        }
        .sheet(isPresented: $showUpdateSheet) {
            UpdateSheetView(updater: updater, engine: engine)
        }
        .sheet(isPresented: $showFinishSheet, onDismiss: {
            if pendingOpenStravaSetup {
                pendingOpenStravaSetup = false
                setupInitialTab = .strava
                showSetupSheet = true
            }
        }) {
            RideFinishSheetView(engine: engine, strava: strava) {
                pendingOpenStravaSetup = true
            }
        }
        .onChange(of: showSetupSheet) { _, _ in
            lookKeyMonitor.isDisabled = isAnySheetPresented || engine.isFrozen
        }
        .onChange(of: showJerseyEditor) { _, _ in
            lookKeyMonitor.isDisabled = isAnySheetPresented || engine.isFrozen
        }
        .onChange(of: showUpdateSheet) { _, _ in
            lookKeyMonitor.isDisabled = isAnySheetPresented || engine.isFrozen
        }
        .onChange(of: showFinishSheet) { _, _ in
            lookKeyMonitor.isDisabled = isAnySheetPresented || engine.isFrozen
        }
        .onChange(of: engine.isFrozen) { _, isFrozen in
            if isFrozen {
                showSetupSheet = false
                showJerseyEditor = false
                showUpdateSheet = false
                showFinishSheet = false
            }
            lookKeyMonitor.isDisabled = isAnySheetPresented || isFrozen
        }
        .onAppear {
            lookKeyMonitor.attach(to: engine)
            lookKeyMonitor.isDisabled = isAnySheetPresented || engine.isFrozen
            updater.performStartupCheckIfEnabled()
        }
        .onDisappear {
            lookKeyMonitor.detach()
        }
        .background(KeyboardShortcutCatcher(engine: engine, isSheetPresented: isAnySheetPresented))
    }
}

/// Captures hold-to-look Left/Right arrow and A/D key events cleanly (no system beep, ignores text fields
/// and modifier combos like Option+Arrow, and resets automatically on focus loss).
@MainActor
private final class HoldToLookKeyMonitor: ObservableObject {
    var isDisabled: Bool = false {
        didSet {
            if isDisabled {
                clearAll()
            }
        }
    }
    private weak var engine: RideEngine?
    private var keyMonitor: Any?
    private var resignActiveObserver: NSObjectProtocol?
    private var resignKeyObserver: NSObjectProtocol?
    private var leftArrowHeld = false
    private var rightArrowHeld = false
    private var keyAHeld = false
    private var keyDHeld = false

    func attach(to engine: RideEngine) {
        detach()
        self.engine = engine

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyEvent(event)
        }
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.clearAll() }
        }
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.clearAll() }
        }
    }

    func detach() {
        clearAll()
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let obs = resignActiveObserver {
            NotificationCenter.default.removeObserver(obs)
            resignActiveObserver = nil
        }
        if let obs = resignKeyObserver {
            NotificationCenter.default.removeObserver(obs)
            resignKeyObserver = nil
        }
        engine = nil
    }

    deinit {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let obs = resignActiveObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = resignKeyObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    private func clearAll() {
        leftArrowHeld = false
        rightArrowHeld = false
        keyAHeld = false
        keyDHeld = false
        engine?.resetLook()
    }

    private func syncEngine() {
        engine?.setLookLeftHeld(leftArrowHeld || keyAHeld)
        engine?.setLookRightHeld(rightArrowHeld || keyDHeld)
    }

    private func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
        let isLeftArrow = (event.keyCode == 123)
        let isRightArrow = (event.keyCode == 124)
        let ch = event.charactersIgnoringModifiers?.lowercased()
        let isA = (ch == "a")
        let isD = (ch == "d")
        guard isLeftArrow || isRightArrow || isA || isD else { return event }

        if event.type == .keyUp {
            var wasHeld = false
            if isLeftArrow && leftArrowHeld { leftArrowHeld = false; wasHeld = true }
            if isRightArrow && rightArrowHeld { rightArrowHeld = false; wasHeld = true }
            if isA && keyAHeld { keyAHeld = false; wasHeld = true }
            if isD && keyDHeld { keyDHeld = false; wasHeld = true }
            if wasHeld {
                syncEngine()
                return nil
            }
            return event
        }

        // Key-down: ignore when a modal sheet is open, a text input is focused, or Cmd/Opt/Ctrl is held.
        guard !isDisabled else { return event }
        if NSApp.keyWindow?.firstResponder is NSTextView { return event }
        let blockedMods: NSEvent.ModifierFlags = [.command, .option, .control]
        guard event.modifierFlags.intersection(blockedMods).isEmpty else { return event }

        if isLeftArrow { leftArrowHeld = true }
        if isRightArrow { rightArrowHeld = true }
        if isA { keyAHeld = true }
        if isD { keyDHeld = true }
        syncEngine()
        return nil
    }
}

/// Hidden button group providing clean macOS keyboard shortcuts for live testing & riding.
private struct KeyboardShortcutCatcher: View {
    @ObservedObject var engine: RideEngine
    var isSheetPresented: Bool

    var body: some View {
        ZStack {
            Button("") {
                guard !isSheetPresented else { return }
                engine.toggleFreeze()
            }.keyboardShortcut("f", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.togglePlayPause()
            }.keyboardShortcut(.space, modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.visualStyle = .forestValley
            }.keyboardShortcut("1", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.visualStyle = .alpineHigh
            }.keyboardShortcut("2", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.showMinimalHUD.toggle()
            }.keyboardShortcut("h", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.adjustIntensity(delta: -0.05)
            }.keyboardShortcut("[", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.adjustIntensity(delta: 0.05)
            }.keyboardShortcut("]", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.skipInterval(delta: -1)
            }.keyboardShortcut(.leftArrow, modifiers: [.option])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.skipInterval(delta: 1)
            }.keyboardShortcut(.rightArrow, modifiers: [.option])
        }
        .opacity(0)
        .allowsHitTesting(false)
    }
}
