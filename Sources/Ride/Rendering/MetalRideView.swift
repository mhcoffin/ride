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
        context.coordinator.syncFreezeState(on: view, isFrozen: engine.isFrozen, force: true)
        return view
    }

    public func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.syncFreezeState(on: nsView, isFrozen: engine.isFrozen)
    }

    @MainActor
    public final class Coordinator {
        let renderer: MetalRideRenderer?
        private var appliedFrozenState: Bool = false

        init(engine: RideEngine) {
            self.renderer = MetalRideRenderer(engine: engine)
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
