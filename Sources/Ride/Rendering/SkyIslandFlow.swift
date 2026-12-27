import simd

/// Both sides of the spillway carry the same surface coordinates at the crest.
/// Keep the original UVs for channel geometry and the waterfall's mist envelope.
enum SkyIslandFlow {
    struct Row {
        let left, center, right: RideVertex

        init(left: SIMD3<Float>, center: SIMD3<Float>, right: SIMD3<Float>,
             normal: SIMD3<Float>, v: Float, extra: SIMD4<Float>,
             meters: Float, transverse: SIMD2<Float>, fallTravel: SIMD3<Float> = .zero) {
            // Use physical lateral distance where the channel narrows. Uniform
            // UV spacing squeezes the foam into stripes along tucked banks.
            func lateral(_ p: SIMD3<Float>) -> Float {
                simd_dot(SIMD2(p.x - center.x, p.z - center.z), transverse)
            }
            let width = abs(lateral(right) - lateral(left))
            func vertex(_ p: SIMD3<Float>, _ across: Float, _ travel: Float) -> RideVertex {
                // The whole row enters the mist together (x). Only the moving
                // texture follows stretched banks (−w). Side falls retain w = 1.
                let flow = SIMD4<Float>(meters, lateral(p), width, -travel)
                return RideVertex(position: p, normal: normal, color: flow, uv: SIMD2(across, v), extra: extra)
            }
            self.left = vertex(left, 0, fallTravel.x)
            self.center = vertex(center, 0.5, fallTravel.y)
            self.right = vertex(right, 1, fallTravel.z)
        }

        func connect(to next: Row, into out: inout [RideVertex]) {
            out.append(left)
            out.append(next.left)
            out.append(center)
            out.append(center)
            out.append(next.left)
            out.append(next.center)
            out.append(center)
            out.append(next.center)
            out.append(right)
            out.append(right)
            out.append(next.center)
            out.append(next.right)
        }
    }
}
