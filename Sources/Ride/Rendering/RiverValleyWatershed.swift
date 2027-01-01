import Foundation
import simd

/// Fixed geography in metres, independent of workout duration. Discharge is a fraction
/// of the 38 m³/s outlet flow; every split partitions exactly that same catchment.
enum RiverValleyWatershed {
    static var rangeDistance: Float { 48_280.32 }
    static var rangeWidth: Float { 48_280.32 }
    static var outletDischarge: Float { 38 }

    struct BranchSpec {
        let id: Int
        let uStart: Float
        let uEnd: Float
        let discharge: Float
        let sourceOffset: Float
        let parentID: Int?
        let isTrunk: Bool
        let maxHalfW: Float
    }

    static func routeAxisX(at u: Float) -> Float {
        // The route follows the eastern tributary at each junction, with a connected
        // bank all the way through. No crossing or interactive fork control is needed.
        let approach: Float = max(0, u)
        let bend: Float = 0.5 * (approach - 1_500 + 1_500 * exp(-approach / 1_500))
        return bend + sin(u * 0.00135 + 0.30) * 14
            + sin(u * 0.00052 - 0.85) * 10
    }

    static func mountainProgress(at u: Float) -> Float {
        let t = max(0, min(1, u / rangeDistance))
        return t * t * (3 - 2 * t)
    }

    static func isWithinDetailedReach(_ position: SIMD2<Float>) -> Bool {
        abs(position.x - routeAxisX(at: -position.y)) <= 1_400
    }

    static func specs(continuationEnd: Float) -> [BranchSpec] {
        let head = rangeDistance
        let farWest = -rangeWidth
        return [
            BranchSpec(id: 0, uStart: -96, uEnd: 420, discharge: 1, sourceOffset: -4, parentID: nil, isTrunk: true, maxHalfW: 19),
            BranchSpec(id: 1, uStart: 420, uEnd: 11_000, discharge: 0.56, sourceOffset: 0, parentID: 0, isTrunk: false, maxHalfW: 11),
            BranchSpec(id: 2, uStart: 420, uEnd: 20_000, discharge: 0.44, sourceOffset: -15_000, parentID: 0, isTrunk: false, maxHalfW: 10),
            BranchSpec(id: 3, uStart: 11_000, uEnd: 28_000, discharge: 0.33, sourceOffset: 0, parentID: 1, isTrunk: false, maxHalfW: 8.8),
            BranchSpec(id: 4, uStart: 11_000, uEnd: head, discharge: 0.23, sourceOffset: -19_000, parentID: 1, isTrunk: false, maxHalfW: 7),
            BranchSpec(id: 5, uStart: 20_000, uEnd: 36_000, discharge: 0.24, sourceOffset: -25_000, parentID: 2, isTrunk: false, maxHalfW: 7.2),
            BranchSpec(id: 6, uStart: 20_000, uEnd: head, discharge: 0.20, sourceOffset: farWest, parentID: 2, isTrunk: false, maxHalfW: 6.8),
            BranchSpec(id: 7, uStart: 28_000, uEnd: max(head, continuationEnd), discharge: 0.19, sourceOffset: 0, parentID: 3, isTrunk: false, maxHalfW: 6.5),
            BranchSpec(id: 8, uStart: 28_000, uEnd: head, discharge: 0.14, sourceOffset: -8_000, parentID: 3, isTrunk: false, maxHalfW: 5.8),
            BranchSpec(id: 9, uStart: 36_000, uEnd: head, discharge: 0.13, sourceOffset: -31_000, parentID: 5, isTrunk: false, maxHalfW: 5.6),
            BranchSpec(id: 10, uStart: 36_000, uEnd: head, discharge: 0.11, sourceOffset: -39_000, parentID: 5, isTrunk: false, maxHalfW: 5.4)
        ]
    }

    static func laneOffset(spec: BranchSpec, anchorOffset: Float, at u: Float) -> Float {
        let t = max(0, min(1, (u - spec.uStart) / max(1, spec.uEnd - spec.uStart)))
        // C1 fan-out, with a small initial divergence so banks separate promptly
        // around the junction, then broad tributary valleys across the foothills.
        let fan = t * (0.75 + 0.25 * t)
        let swing = sin(u * 0.0021 + Float(spec.id)) * 3 * sin(.pi * t)
        return anchorOffset + (spec.sourceOffset - anchorOffset) * fan + swing
    }

    static func hydraulicGeometry(discharge: Float, slope: Float, maxHalfW: Float) -> (halfWidth: Float, depth: Float) {
        let slopeScale = max(0.58, min(1.42, pow(0.022 / max(0.005, slope), 0.28)))
        let halfWidth = max(3.4, min(maxHalfW, (2.4 + 10.8 * pow(discharge, 0.52)) * slopeScale))
        // Running water gets shallower on a steep chute. Low-gradient reaches
        // retain deep pools; scour must not inflate the running cross-section.
        let poolDepth: Float = 1.1 + 1.3 * pow(discharge, 0.45)
        let depth: Float = max(0.60, poolDepth * pow(0.006 / max(0.006, slope), 0.35))
        return (halfWidth, depth)
    }

    /// Integrates the rendered channel section: flat bed to 0.78 bankfull
    /// half-width, then a quadratic bank rising 0.12 m above the waterline.
    static func flowArea(halfWidth: Float, depth: Float) -> Float {
        let submergedBank = sqrt(depth / (depth + 0.12))
        return halfWidth * depth * (1.56 + (0.88 / 3) * submergedBank)
    }

    static func velocity(of node: RiverValleyTerrain.StreamNode) -> Float {
        let area = flowArea(halfWidth: node.halfW, depth: node.waterY - node.bedY)
        return node.discharge * outletDischarge / max(0.01, area)
    }
}
