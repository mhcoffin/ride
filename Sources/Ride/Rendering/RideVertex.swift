import Foundation
import simd

/// Interleaved vertex structure shared with Metal shaders.
public struct RideVertex {
    public var position: SIMD3<Float>
    public var normal: SIMD3<Float>
    public var color: SIMD4<Float>
    public var uv: SIMD2<Float>        // x = road/local U, y = course distance (meters)
    public var extra: SIMD4<Float>     // x = materialID, y = relHeight, z = powerFraction, w = emissive

    public init(
        position: SIMD3<Float>,
        normal: SIMD3<Float>,
        color: SIMD4<Float>,
        uv: SIMD2<Float>,
        extra: SIMD4<Float>
    ) {
        self.position = position
        self.normal = normal
        self.color = color
        self.uv = uv
        self.extra = extra
    }
}

public enum RideMaterialID: Float {
    case road = 0.0
    case terrain = 1.0
    case gate = 2.0
    case propTree = 3.0
    case propBollard = 4.0
    case rider = 5.0
    case water = 6.0
    case bridge = 7.0
    case wildlife = 8.0
}
