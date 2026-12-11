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
        context.coordinator.syncFreezeState(on: view, isFrozen: engine.isFrozen, force: true)
        return view
    }

    public func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.syncPerformanceSettings(on: nsView, settings: engine.renderPerformance)
        context.coordinator.syncFreezeState(on: nsView, isFrozen: engine.isFrozen)
    }

    @MainActor
    public final class Coordinator {
        let renderer: MetalRideRenderer?
        private var appliedFrozenState: Bool = false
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
            guard force || appliedFrozenState != isFrozen else { return }
            let wasFrozen = appliedFrozenState
            appliedFrozenState = isFrozen
            if isFrozen {
                view.isPaused = true
            } else {
                if wasFrozen {
                    renderer?.prepareForUnfreeze()
                }
                view.isPaused = false
            }
        }
    }
}
