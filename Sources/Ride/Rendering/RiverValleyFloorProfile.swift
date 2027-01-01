import Foundation
import simd

/// Fixed world-space samples shared with Metal. Stored inline in RideUniforms;
/// the four matrices contain 64 column-major height values, with no pointers.
struct RiverValleyFloorProfile {
    // x/y: origin and spacing; z: conservative maximum absolute floor gradient.
    var originAndStep = SIMD4<Float>(0, 1, 0, 0)
    var height0 = simd_float4x4(diagonal: .zero)
    var height1 = simd_float4x4(diagonal: .zero)
    var height2 = simd_float4x4(diagonal: .zero)
    var height3 = simd_float4x4(diagonal: .zero)

    func height(at u: Float) -> Float {
        let coordinate = (u - originAndStep.x) / originAndStep.y
        let index = max(0, min(62, Int(floor(coordinate))))
        let t = coordinate - Float(index)
        return value(at: index) + (value(at: index + 1) - value(at: index)) * t
    }

    private func value(at index: Int) -> Float {
        let matrix: simd_float4x4
        switch index / 16 {
        case 0: matrix = height0
        case 1: matrix = height1
        case 2: matrix = height2
        default: matrix = height3
        }
        return matrix[(index % 16) / 4][index % 4]
    }
}

extension RiverValleyFloorProfile {
    init(terrain: RiverValleyTerrain) {
        self.init()
        let origin: Float = -120
        let courseEnd = -(terrain.adaptedCourse.samples.last?.position.z ?? 0)
        let end = max(RiverValleyWatershed.rangeDistance, courseEnd) + 20_000
        let step = (end - origin) / 63
        originAndStep = SIMD4<Float>(origin, step, 0, 0)
        var values: [Float] = []
        for index in 0..<64 { values.append(terrain.valleyFloorY(at: origin + Float(index) * step)) }
        var maxGradient: Float = 0
        for index in 1..<64 {
            maxGradient = max(maxGradient, abs(values[index] - values[index - 1]) / step)
        }
        originAndStep.z = maxGradient + 0.00001
        height0 = Self.matrix(values, offset: 0)
        height1 = Self.matrix(values, offset: 16)
        height2 = Self.matrix(values, offset: 32)
        height3 = Self.matrix(values, offset: 48)
    }

    private static func matrix(_ values: [Float], offset: Int) -> simd_float4x4 {
        var result = simd_float4x4(diagonal: .zero)
        for column in 0..<4 {
            let base = offset + column * 4
            result[column] = SIMD4<Float>(values[base], values[base + 1], values[base + 2], values[base + 3])
        }
        return result
    }
}
