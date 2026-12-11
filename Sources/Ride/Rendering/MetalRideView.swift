import SwiftUI
import MetalKit

public struct MetalRideView: NSViewRepresentable {
    @ObservedObject var engine: RideEngine

    public init(engine: RideEngine) {
        self.engine = engine
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(engine: engine)
    }

    public func makeNSView(context: Context) -> MTKView {
        let view = MTKView()
        view.enableSetNeedsDisplay = false
        context.coordinator.renderer?.configure(view: view)
        context.coordinator.syncPerformanceSettings(on: view, settings: engine.renderPerformance, force: true)
        context.coordinator.syncRenderPausedState(on: view, isPaused: engine.isFrozen || engine.isSafeMode2D, force: true)
        return view
    }

    public func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.syncPerformanceSettings(on: nsView, settings: engine.renderPerformance)
        context.coordinator.syncRenderPausedState(on: nsView, isPaused: engine.isFrozen || engine.isSafeMode2D)
    }

    @MainActor
    public final class Coordinator {
        let renderer: MetalRideRenderer?
        private var appliedRenderPausedState: Bool = false
        private var appliedMaxFPS: Int = RenderFrameRateCap.fps60.rawValue

        init(engine: RideEngine) {
            self.renderer = MetalRideRenderer(engine: engine)
            engine.activeRenderer = self.renderer
        }

        public func syncPerformanceSettings(on view: MTKView, settings: RenderPerformanceSettings, force: Bool = false) {
            let targetFPS = settings.maxFPS.rawValue
            guard force || appliedMaxFPS != targetFPS else { return }
            appliedMaxFPS = targetFPS
            view.preferredFramesPerSecond = targetFPS
        }

        public func syncFreezeState(on view: MTKView, isFrozen: Bool, force: Bool = false) {
            syncRenderPausedState(on: view, isPaused: isFrozen, force: force)
        }

        public func syncRenderPausedState(on view: MTKView, isPaused: Bool, force: Bool = false) {
            guard force || appliedRenderPausedState != isPaused else { return }
            let wasPaused = appliedRenderPausedState
            appliedRenderPausedState = isPaused
            if isPaused {
                view.isPaused = true
            } else {
                if wasPaused {
                    renderer?.prepareForUnfreeze()
                }
                view.isPaused = false
            }
        }
    }
}
