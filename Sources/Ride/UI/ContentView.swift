import AppKit
import Combine
import SwiftUI

public struct ContentView: View {
    @ObservedObject var engine: RideEngine
    @ObservedObject private var activation: ClickActivation
    @ObservedObject var updater: AppUpdater
    @ObservedObject var strava: StravaUploader
    @Binding var showUpdateSheet: Bool
    @Binding var showFinishSheet: Bool
    @State private var showSetupSheet = false
    @State private var setupInitialTab: SetupTab = .workouts
    @State private var pendingOpenStravaSetup = false
    @State private var pendingOpenJerseyEditor = false
    @State private var pendingOpenUpdateSheet = false
    @State private var showJerseyEditor = false
    @State private var hostWindowSize: CGSize = SetupSheetView.defaultHostSize
    @StateObject private var lookKeyMonitor = HoldToLookKeyMonitor()
    @AppStorage(ZwiftClickController.enabledKey) private var clickEnabled = false

    public init(
        engine: RideEngine,
        updater: AppUpdater,
        strava: StravaUploader,
        showUpdateSheet: Binding<Bool> = .constant(false),
        showFinishSheet: Binding<Bool> = .constant(false)
    ) {
        self.engine = engine
        self.activation = engine.clickActivation
        self.updater = updater
        self.strava = strava
        self._showUpdateSheet = showUpdateSheet
        self._showFinishSheet = showFinishSheet
    }

    private var isAnySheetPresented: Bool {
        showSetupSheet || showJerseyEditor || showUpdateSheet || showFinishSheet || activation.isPresented
    }

    private var resume3DButton: some View {
        Button("Resume 3D (G)") {
            engine.isSafeMode2D = false
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(.mint)
    }

    public var body: some View {
        let warnAboutControl = engine.shouldWarnAboutTrainerControl
        ZStack {
            // Full-bleed native Metal 3D arcade viewport
            MetalRideView(engine: engine)
                .ignoresSafeArea()

            if engine.isSafeMode2D {
                LinearGradient(
                    colors: [
                        Color(red: 0.06, green: 0.08, blue: 0.12),
                        Color(red: 0.03, green: 0.04, blue: 0.07)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }

            // Crisp arcade HUD overlay
            VStack(spacing: 12) {
                TopControlBar(
                    engine: engine,
                    showSetupSheet: $showSetupSheet,
                    setupInitialTab: $setupInitialTab,
                    showUpdateSheet: $showUpdateSheet,
                    showFinishSheet: $showFinishSheet,
                    updater: updater,
                    compactWorldPills: hostWindowSize.width < 1420
                )

                RecoveryCheckpointBanner(
                    recorder: engine.activityRecorder,
                    engine: engine
                ) {
                    setupInitialTab = .strava
                    showSetupSheet = true
                }

                if warnAboutControl {
                    HStack(spacing: 12) {
                        TrainerControlWarning {
                            setupInitialTab = .trainer
                            showSetupSheet = true
                        }
                        // Keep the workout profile visible even at the minimum window height.
                        if engine.isSafeMode2D {
                            resume3DButton
                        }
                    }
                }

                if !engine.showMinimalHUD {
                    IntervalBannerHUD(engine: engine)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    if engine.visualStyle == .skyIslands {
                        SkyFlightVariometerHUD(engine: engine)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    } else if engine.visualStyle == .kelpWorld {
                        KelpSwimVariometerHUD(engine: engine)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }

                if let feedback = engine.clickActionFeedback {
                    HStack(spacing: 7) {
                        Image(systemName: feedback.iconName)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.mint)
                        Text(feedback.title)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        if let detail = feedback.detail {
                            Text(detail)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.78))
                                .monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.68), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 1))
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .allowsHitTesting(false)
                }

                Spacer()

                if engine.isSafeMode2D && !warnAboutControl {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "shield.checkered")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.mint)
                            Text("HUD-ONLY SAFE MODE · 3D PAUSED")
                                .font(.system(size: 12, weight: .heavy, design: .rounded))
                                .tracking(0.9)
                                .foregroundStyle(.white.opacity(0.92))
                        }
                        Text("You can keep riding and recording with 3D paused.")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.62))
                        resume3DButton
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                    )

                    Spacer()
                }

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
                        if engine.visualStyle.usesFree3DNavigation {
                            Text(engine.currentZone.shortCode)
                                .font(.system(size: 14, weight: .black, design: .rounded))
                                .foregroundStyle(engine.currentZone.swiftUIColor)
                        } else {
                            Text(formatGrade(engine.currentGrade))
                                .font(.system(size: 15, weight: .bold, design: .monospaced))
                        }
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
            .animation(.easeOut(duration: 0.18), value: engine.clickActionFeedback?.id)
            .allowsHitTesting(!engine.isFrozen)

            if engine.isFrozen {
                FrozenOverlayView(engine: engine)
            }
        }
        .frame(minWidth: 960, minHeight: 620)
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        if proxy.size.width > 100 && proxy.size.height > 100 {
                            hostWindowSize = proxy.size
                        }
                    }
                    .onChange(of: proxy.size) { _, newSize in
                        if newSize.width > 100 && newSize.height > 100 && hostWindowSize != newSize {
                            hostWindowSize = newSize
                        }
                    }
            }
            .ignoresSafeArea()
        )
        .modifier(ClickActivationOverlay(controller: engine.clickController, activation: activation))
        .sheet(isPresented: $showSetupSheet, onDismiss: {
            if pendingOpenJerseyEditor {
                pendingOpenJerseyEditor = false
                showJerseyEditor = true
            } else if pendingOpenUpdateSheet {
                pendingOpenUpdateSheet = false
                showUpdateSheet = true
                if updater.availableRelease == nil {
                    updater.checkForUpdates(userInitiated: true)
                }
            } else {
                setupInitialTab = .workouts
            }
        }) {
            SetupSheetView(
                engine: engine,
                strava: strava,
                updater: updater,
                initialTab: setupInitialTab,
                preferredSize: SetupSheetView.sheetSize(forHostSize: hostWindowSize),
                onOpenJerseyEditor: {
                    pendingOpenJerseyEditor = true
                    showSetupSheet = false
                },
                onOpenUpdates: {
                    pendingOpenUpdateSheet = true
                    showSetupSheet = false
                }
            )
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
        .onChange(of: updater.state) { _, newState in
            if case .installing(_, let stage) = newState, stage == AppUpdaterCore.relaunchStageTitle {
                showUpdateSheet = false
            }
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
        .onChange(of: clickEnabled, initial: true) { _, enabled in
            if activation.shouldStartOnLaunch(clicksEnabled: enabled) { activation.start() }
            engine.clickController.setEnabled(enabled)
        }
        .onChange(of: activation.isPresented) { _, _ in
            lookKeyMonitor.isDisabled = isAnySheetPresented || engine.isFrozen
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
        .background(HostWindowAnchor { window in
            lookKeyMonitor.setHostWindow(window)
        })
    }
}

private struct HostWindowAnchor: NSViewRepresentable {
    var onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> HostWindowTrackingView {
        let view = HostWindowTrackingView()
        view.onWindowChange = onResolve
        return view
    }

    func updateNSView(_ nsView: HostWindowTrackingView, context: Context) {
        nsView.onWindowChange = onResolve
        let resolvedWindow = nsView.window
        DispatchQueue.main.async {
            onResolve(resolvedWindow)
        }
    }
}

private final class HostWindowTrackingView: NSView {
    var onWindowChange: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let resolvedWindow = window
        DispatchQueue.main.async { [weak self] in
            self?.onWindowChange?(resolvedWindow)
        }
    }
}

/// Captures hold-to-look Left/Right arrow and A/D key events cleanly (no system beep, ignores text fields
/// and modifier combos like Option+Arrow, and resets automatically on focus loss).
@MainActor
private final class HoldToLookKeyMonitor: ObservableObject {
    var isDisabled: Bool = false {
        didSet {
            if isDisabled {
                clearAll(clearSharedEngine: hostWindow?.isKeyWindow == true)
            } else if oldValue {
                syncClickBaselineIfEligible()
            }
        }
    }
    private weak var engine: RideEngine?
    private weak var hostWindow: NSWindow?
    private var clickSubscription: AnyCancellable?
    private var keyMonitor: Any?
    private var becomeActiveObserver: NSObjectProtocol?
    private var resignActiveObserver: NSObjectProtocol?
    private var becomeKeyObserver: NSObjectProtocol?
    private var resignKeyObserver: NSObjectProtocol?
    private var leftArrowHeld = false
    private var rightArrowHeld = false
    private var keyAHeld = false
    private var keyDHeld = false

    private var canDispatchClick: Bool {
        guard !isDisabled, NSApp.isActive else { return false }
        guard let hostWindow else { return false }
        return hostWindow.isKeyWindow
    }

    func setHostWindow(_ window: NSWindow?) {
        guard hostWindow !== window else { return }
        removeWindowObservers()
        hostWindow = window
        guard let window else { return }
        becomeKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncClickBaselineIfEligible() }
        }
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearAll(clearSharedEngine: true) }
        }
        syncClickBaselineIfEligible()
    }

    private func syncClickBaselineIfEligible() {
        guard canDispatchClick, let engine else { return }
        engine.syncClickHeldBaseline(engine.clickController.buttons)
    }

    func attach(to engine: RideEngine) {
        detach()
        self.engine = engine
        syncClickBaselineIfEligible()
        clickSubscription = engine.clickController.$buttons
            .dropFirst()
            .sink { [weak self] buttons in
                guard let self, self.canDispatchClick, let engine = self.engine else { return }
                engine.setClickHeld(
                    buttons,
                    suppressedDiscrete: engine.clickController.suppressedDiscreteButtons
                )
            }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyEvent(event)
        }
        becomeActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncClickBaselineIfEligible() }
        }
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearAll(clearSharedEngine: true) }
        }
    }

    private func removeWindowObservers() {
        if let obs = becomeKeyObserver {
            NotificationCenter.default.removeObserver(obs)
            becomeKeyObserver = nil
        }
        if let obs = resignKeyObserver {
            NotificationCenter.default.removeObserver(obs)
            resignKeyObserver = nil
        }
    }

    func detach() {
        clickSubscription = nil
        clearAll(clearSharedEngine: hostWindow?.isKeyWindow == true)
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let obs = becomeActiveObserver {
            NotificationCenter.default.removeObserver(obs)
            becomeActiveObserver = nil
        }
        if let obs = resignActiveObserver {
            NotificationCenter.default.removeObserver(obs)
            resignActiveObserver = nil
        }
        engine = nil
    }

    deinit {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let obs = becomeActiveObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = resignActiveObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = becomeKeyObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = resignKeyObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    private func clearAll(clearSharedEngine: Bool) {
        leftArrowHeld = false
        rightArrowHeld = false
        keyAHeld = false
        keyDHeld = false
        if clearSharedEngine {
            engine?.resetLook()
        }
    }

    private func syncEngine() {
        engine?.setLookLeftHeld(leftArrowHeld || keyAHeld)
        engine?.setLookRightHeld(rightArrowHeld || keyDHeld)
    }

    private func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
        let isLeftArrow = (event.keyCode == 123)
        let isRightArrow = (event.keyCode == 124)
        let isDownArrow = (event.keyCode == 125)
        let isUpArrow = (event.keyCode == 126)
        let ch = event.charactersIgnoringModifiers?.lowercased()
        let isA = (ch == "a")
        let isD = (ch == "d")
        let isW = (ch == "w")
        let isS = (ch == "s")
        let isZero = (ch == "0")

        if isDownArrow || isUpArrow {
            guard event.type == .keyDown else { return event }
            guard !isDisabled, let engine, !engine.isFrozen else { return event }
            if NSApp.keyWindow?.firstResponder is NSTextView { return event }
            let blockedMods: NSEvent.ModifierFlags = [.command, .option, .control]
            guard event.modifierFlags.intersection(blockedMods).isEmpty else { return event }
            let step = event.modifierFlags.contains(.shift) ? 0.05 : 0.01
            engine.adjustIntensity(delta: isUpArrow ? step : -step)
            return nil
        }

        if isW || isS || isZero {
            guard event.type == .keyDown else { return event }
            guard !isDisabled, let engine, !engine.isFrozen, engine.trainerMode == .simulator else { return event }
            guard hostWindow?.isKeyWindow == true else { return event }
            if NSApp.keyWindow?.firstResponder is NSTextView { return event }
            let blockedMods: NSEvent.ModifierFlags = [.command, .option, .control]
            guard event.modifierFlags.intersection(blockedMods).isEmpty else { return event }
            if isZero {
                guard !event.modifierFlags.contains(.shift) else { return event }
                engine.resetSimulatedCadenceToAuto()
            } else {
                let step = event.modifierFlags.contains(.shift)
                    ? RideEngine.coarseSimulatedCadenceStepRPM
                    : RideEngine.defaultSimulatedCadenceStepRPM
                engine.adjustSimulatedCadence(delta: isW ? step : -step)
            }
            return nil
        }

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
                engine.visualStyle = .riverValley
            }.keyboardShortcut("3", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.visualStyle = .skyIslands
            }.keyboardShortcut("4", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.visualStyle = .kelpWorld
            }.keyboardShortcut("5", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.showMinimalHUD.toggle()
            }.keyboardShortcut("h", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.toggleSafeMode2D()
            }.keyboardShortcut("g", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.adjustIntensity(delta: -0.01)
            }.keyboardShortcut("[", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.adjustIntensity(delta: 0.01)
            }.keyboardShortcut("]", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.adjustIntensity(delta: -0.05)
            }.keyboardShortcut("{", modifiers: [])
            Button("") {
                guard !isSheetPresented, !engine.isFrozen else { return }
                engine.adjustIntensity(delta: 0.05)
            }.keyboardShortcut("}", modifiers: [])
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

/// Non-blocking banner shown on launch if a previous ride left an unsaved on-disk recovery checkpoint.
private struct RecoveryCheckpointBanner: View {
    @ObservedObject var recorder: ActivityRecorder
    let engine: RideEngine
    let onSaved: () -> Void

    var body: some View {
        if let cp = recorder.pendingRecoveryCheckpoint {
            let summary = cp.summary
            HStack(spacing: 12) {
                Image(systemName: "arrow.clockwise.circle.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.mint)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Unsaved Ride Recovered: \(cp.workout.name)")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(.white)
                    HStack(spacing: 6) {
                        Text(formatTime(cp.liveTimerSeconds))
                            .monospacedDigit()
                        if let avgW = summary.avgWatts {
                            Text("· \(Int(avgW.rounded())) W avg")
                                .monospacedDigit()
                        }
                        Text("· \(engine.unitSystem.formatDistance(meters: cp.liveDistanceMeters))")
                            .monospacedDigit()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                }

                Spacer(minLength: 8)

                Button {
                    engine.resumeRecoveredRide()
                } label: {
                    Text("Resume Ride")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.black.opacity(0.9))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Color.mint, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Restore workout position, reconnect trainer, and continue recording into one .fit file")

                Button {
                    if engine.saveRecoveredRide() != nil {
                        onSaved()
                    }
                } label: {
                    Text("Save .FIT")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Save the recovered ride as a .fit file and open Strava upload")

                Button {
                    engine.discardRecoveredRide()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 24, height: 24)
                        .background(.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Discard recovered checkpoint")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.mint.opacity(0.55), lineWidth: 1.2)
            )
            .shadow(color: .black.opacity(0.35), radius: 14, y: 5)
        }
    }
}
