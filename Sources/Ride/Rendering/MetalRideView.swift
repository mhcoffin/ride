import AppKit
import QuartzCore
import SwiftUI
import MetalKit

/// `MTKView` subclass that notifies its coordinator deterministically the instant it moves into a window,
/// even if the ride is paused and SwiftUI hasn't scheduled another `updateNSView`.
private final class WindowAwareMTKView: MTKView {
    var onWindowChanged: ((MTKView) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChanged?(self)
    }
}

public struct MetalRideView: NSViewRepresentable {
    @ObservedObject var engine: RideEngine

    public init(engine: RideEngine) {
        self.engine = engine
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(engine: engine)
    }

    public func makeNSView(context: Context) -> MTKView {
        let view = WindowAwareMTKView()
        view.enableSetNeedsDisplay = false
        context.coordinator.renderer?.configure(view: view)
        let coord = context.coordinator
        view.onWindowChanged = { [weak coord] mtkView in
            coord?.attach(to: mtkView)
        }
        coord.attach(to: view)
        coord.syncPerformanceSettings(on: view, settings: engine.renderPerformance, force: true)
        coord.syncRenderPausedState(on: view, isPaused: engine.isFrozen || engine.isSafeMode2D, force: true)
        return view
    }

    public func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.attach(to: nsView)
        context.coordinator.syncPerformanceSettings(on: nsView, settings: engine.renderPerformance)
        context.coordinator.syncRenderPausedState(on: nsView, isPaused: engine.isFrozen || engine.isSafeMode2D)
    }

    public static func dismantleNSView(_ nsView: MTKView, coordinator: Coordinator) {
        if let aware = nsView as? WindowAwareMTKView {
            aware.onWindowChanged = nil
        }
        coordinator.teardown()
        nsView.isPaused = true
        nsView.delegate = nil
    }

    @MainActor
    public final class Coordinator {
        let renderer: MetalRideRenderer?
        private weak var attachedView: MTKView?
        private weak var observedWindow: NSWindow?
        private var windowObservers: [NSObjectProtocol] = []
        private var watchdogTimer: Timer?
        private var transitionFallbackTimer: Timer?

        private var requestedPausedByEngine: Bool = false
        private var isInFullScreenTransition: Bool = false
        private var appliedViewPausedState: Bool = false
        private var appliedTargetFPS: Int = RenderFrameRateCap.fps60.rawValue
        private var appliedScreenMaxFPS: Int? = nil
        private var lastPerformanceSettings: RenderPerformanceSettings = .high

        /// Incremented whenever the coordinator restarts MTKView's display link (after full-screen or stall recovery).
        public private(set) var displayLinkRestartCount: Int = 0
        /// Stall threshold before restarting an unresponsive visible MTKView display link (seconds).
        public static let displayLinkStallThresholdSeconds: CFTimeInterval = 1.5

        init(engine: RideEngine) {
            self.renderer = MetalRideRenderer(engine: engine)
            engine.activeRenderer = self.renderer
            self.lastPerformanceSettings = engine.renderPerformance
        }

        deinit {
            for obs in windowObservers {
                NotificationCenter.default.removeObserver(obs)
            }
            watchdogTimer?.invalidate()
            transitionFallbackTimer?.invalidate()
        }

        public func attach(to view: MTKView) {
            attachedView = view
            startWatchdogIfNeeded()

            guard let window = view.window else {
                if observedWindow != nil {
                    detachWindowObservers()
                    observedWindow = nil
                }
                return
            }
            if observedWindow !== window {
                detachWindowObservers()
                observedWindow = window
                registerWindowObservers(for: window)
                // Re-resolve frame pacing now that the real screen refresh rate is known.
                syncPerformanceSettings(on: view, settings: lastPerformanceSettings, force: true)
            }
        }

        public func teardown() {
            detachWindowObservers()
            watchdogTimer?.invalidate()
            watchdogTimer = nil
            transitionFallbackTimer?.invalidate()
            transitionFallbackTimer = nil
            attachedView = nil
            observedWindow = nil
        }

        public func syncPerformanceSettings(
            on view: MTKView,
            settings: RenderPerformanceSettings,
            force: Bool = false,
            screenMaxFPSOverride: Int? = nil
        ) {
            lastPerformanceSettings = settings
            let targetFPS = settings.maxFPS.rawValue
            let screenMaxFPS = screenMaxFPSOverride ?? view.window?.screen?.maximumFramesPerSecond
            guard force || appliedTargetFPS != targetFPS || appliedScreenMaxFPS != screenMaxFPS else { return }

            appliedTargetFPS = targetFPS
            appliedScreenMaxFPS = screenMaxFPS

            if let screenMaxFPS {
                let pacing = MetalRideRenderer.resolveFramePacing(targetFPS: targetFPS, screenMaxFPS: screenMaxFPS)
                view.preferredFramesPerSecond = pacing.mtkViewFPS
                renderer?.configureFramePacing(mtkViewFPS: pacing.mtkViewFPS, softwareInterval: pacing.softwareInterval)
            } else {
                view.preferredFramesPerSecond = targetFPS
                renderer?.configureFramePacing(mtkViewFPS: targetFPS, softwareInterval: 0)
            }
        }

        public func syncFreezeState(on view: MTKView, isFrozen: Bool, force: Bool = false) {
            syncRenderPausedState(on: view, isPaused: isFrozen, force: force)
        }

        public func syncRenderPausedState(on view: MTKView, isPaused: Bool, force: Bool = false) {
            attachedView = view
            requestedPausedByEngine = isPaused
            applyEffectivePauseState(on: view, force: force)
        }

        /// Pauses MTKView during macOS full-screen enter/exit animations so ~40 intermediate window sizes
        /// do not churn 4K HDR render targets or race CAMetalLayer Direct-to-Display handoff.
        public func handleFullScreenTransitionStarted() {
            isInFullScreenTransition = true
            if let view = attachedView {
                applyEffectivePauseState(on: view, force: true)
            }
            // Safety fallback in case macOS cancels a full-screen transition without posting didEnter/didExit.
            transitionFallbackTimer?.invalidate()
            transitionFallbackTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isInFullScreenTransition else { return }
                    self.handleFullScreenTransitionFinished()
                }
            }
        }

        /// Resumes MTKView after full-screen transition completes and restarts its display link cleanly on the new Space.
        public func handleFullScreenTransitionFinished() {
            transitionFallbackTimer?.invalidate()
            transitionFallbackTimer = nil
            isInFullScreenTransition = false
            guard let view = attachedView else { return }
            syncPerformanceSettings(on: view, settings: lastPerformanceSettings, force: true)
            if requestedPausedByEngine {
                applyEffectivePauseState(on: view, force: true)
            } else {
                restartDisplayLink(on: view)
            }
        }

        /// Checks whether an active, visible MTKView has stopped receiving CVDisplayLink draw callbacks
        /// (e.g., after macOS Direct-to-Display menu-bar auto-hide) and restarts the render loop if stalled.
        @discardableResult
        public func checkDisplayLinkHealth(
            now: CFTimeInterval = CACurrentMediaTime(),
            assumeVisibleForTesting: Bool = false
        ) -> Bool {
            guard let view = attachedView,
                  let renderer,
                  !requestedPausedByEngine,
                  !isInFullScreenTransition,
                  !view.isPaused else {
                return false
            }
            if !assumeVisibleForTesting {
                guard let window = view.window,
                      window.occlusionState.contains(.visible),
                      !view.isHiddenOrHasHiddenAncestor else {
                    return false
                }
            }
            guard renderer.lastDrawCallbackMediaTime > 0,
                  (now - renderer.lastDrawCallbackMediaTime) >= Self.displayLinkStallThresholdSeconds else {
                return false
            }
            NSLog(
                "[Ride] MTKView render loop stalled for %.1fs; restarting display link",
                now - renderer.lastDrawCallbackMediaTime
            )
            syncPerformanceSettings(on: view, settings: lastPerformanceSettings, force: true)
            restartDisplayLink(on: view)
            return true
        }

        // MARK: - Private Helpers

        private func applyEffectivePauseState(on view: MTKView, force: Bool) {
            let effectivePaused = requestedPausedByEngine || isInFullScreenTransition
            guard force || appliedViewPausedState != effectivePaused else { return }
            let wasPaused = appliedViewPausedState
            appliedViewPausedState = effectivePaused
            if effectivePaused {
                view.isPaused = true
            } else {
                if wasPaused {
                    renderer?.prepareForUnfreeze()
                }
                view.isPaused = false
            }
        }

        private func restartDisplayLink(on view: MTKView) {
            renderer?.prepareForUnfreeze()
            view.needsLayout = true
            view.isPaused = true
            view.isPaused = false
            appliedViewPausedState = false
            displayLinkRestartCount += 1
        }

        private func startWatchdogIfNeeded() {
            guard watchdogTimer == nil else { return }
            watchdogTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    _ = self?.checkDisplayLinkHealth()
                }
            }
        }

        private func registerWindowObservers(for window: NSWindow) {
            let nc = NotificationCenter.default
            let names: [(Notification.Name, @MainActor (Coordinator) -> Void)] = [
                (NSWindow.willEnterFullScreenNotification, { $0.handleFullScreenTransitionStarted() }),
                (NSWindow.didEnterFullScreenNotification, { $0.handleFullScreenTransitionFinished() }),
                (NSWindow.willExitFullScreenNotification, { $0.handleFullScreenTransitionStarted() }),
                (NSWindow.didExitFullScreenNotification, { $0.handleFullScreenTransitionFinished() }),
                (NSWindow.didChangeScreenNotification, { coord in
                    guard let view = coord.attachedView else { return }
                    coord.syncPerformanceSettings(on: view, settings: coord.lastPerformanceSettings, force: true)
                    if !coord.requestedPausedByEngine && !coord.isInFullScreenTransition {
                        coord.restartDisplayLink(on: view)
                    }
                }),
                (NSWindow.didChangeOcclusionStateNotification, { coord in
                    guard let view = coord.attachedView,
                          let win = view.window,
                          win.occlusionState.contains(.visible),
                          !coord.requestedPausedByEngine,
                          !coord.isInFullScreenTransition else { return }
                    coord.checkDisplayLinkHealth()
                })
            ]

            for (name, handler) in names {
                let obs = nc.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        handler(self)
                    }
                }
                windowObservers.append(obs)
            }
        }

        private func detachWindowObservers() {
            let nc = NotificationCenter.default
            for obs in windowObservers {
                nc.removeObserver(obs)
            }
            windowObservers.removeAll()
        }
    }
}
