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
        view.isPaused = false
        context.coordinator.renderer?.configure(view: view)
        return view
    }

    public func updateNSView(_ nsView: MTKView, context: Context) {
        // Renderer reads live RideEngine state directly every frame
    }

    @MainActor
    public final class Coordinator {
        let renderer: MetalRideRenderer?

        init(engine: RideEngine) {
            self.renderer = MetalRideRenderer(engine: engine)
        }
    }
}
