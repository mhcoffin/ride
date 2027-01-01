import Foundation
import simd

/// The strip's stations follow upstream progress, while its trail can point
/// across the valley. Select a full spatial neighbourhood before GPU culling.
enum RiverValleyDrawWindows {
    static func visibleRange(course: Course, u: Float, radius: Float, minimumBehind: Float,
                             forward: SIMD3<Float>, coneHalfAngle: Float) -> ClosedRange<Float> {
        // A cone through the frustum corners encloses every visible ray.
        // Its furthest downstream direction includes camera pitch and glances.
        let z: Float = max(-1, min(1, forward.z))
        let cosine = cos(coneHalfAngle)
        let edge: Float = z * cosine + sqrt(max(0, 1 - z * z)) * sin(coneHalfAngle)
        let rearFraction: Float = z >= cosine ? 1 : max(0, edge)
        let behind: Float = max(minimumBehind, radius * rearFraction + 24)
        return range(course: course, u: u, radius: radius, behind: behind)
    }

    static func range(course: Course, u: Float, radius: Float, behind: Float? = nil) -> ClosedRange<Float> {
        func distance(at value: Float) -> Float {
            let samples = course.samples
            guard let first = samples.first, let last = samples.last else { return 0 }
            if value <= -first.position.z { return Float(first.distance) }
            if value >= -last.position.z { return Float(last.distance) }
            var low = 0
            var high = samples.count - 1
            while high - low > 1 {
                let mid = (low + high) / 2
                if -samples[mid].position.z < value { low = mid } else { high = mid }
            }
            let a = samples[low], b = samples[high]
            let fraction: Float = (value + a.position.z) / max(0.0001, a.position.z - b.position.z)
            return Float(a.distance) + Float(b.distance - a.distance) * fraction
        }
        return distance(at: u - (behind ?? radius))...distance(at: u + radius)
    }
}
