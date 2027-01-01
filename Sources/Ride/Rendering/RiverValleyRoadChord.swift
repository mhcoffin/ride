import simd

/// Height error of the actual horizontal road bench, including the normal's
/// longitudinal component during turns (arc-length fractions cannot capture it).
enum RiverValleyRoadChord {
    static func patch(a: CourseSample, b: CourseSample, terrain: RiverValleyTerrain) -> [SIMD3<Float>] {
        var vertices: [SIMD3<Float>] = []
        for sample in [a, b] {
            for side: Float in [-1, 1] {
                for lateral: Float in [0, 2.25, 3.5, 6] {
                    let direction = side < 0 ? sample.right : RiverValleyTerrain.terrainLateralDir(sampleRight: sample.right, lat: lateral)
                    vertices.append(terrain.evaluate(sample: sample, side: side, lateralDist: lateral, lateralDir: direction).position)
                }
            }
        }
        return vertices
    }

    static func error(patch: [SIMD3<Float>], sample: CourseSample) -> Float {
        var worst: Float = 0
        for lateral: Float in [-2.25, 0, 2.25] {
            let point = sample.position + sample.right * lateral
            var found: Float?
            for side in 0..<2 {
                for band in 0..<3 {
                    let index = side * 4 + band
                    let a = patch[index], b = patch[index + 1]
                    let c = patch[index + 9], d = patch[index + 8]
                    // The indexed terrain alternates its diagonal by strip.
                    // Bound both triangulations before that strip index is known.
                    let heights = [height(at: point, a: a, b: b, c: c), height(at: point, a: a, b: c, c: d),
                                   height(at: point, a: a, b: b, c: d), height(at: point, a: b, b: c, c: d)]
                    for y in heights.compactMap({ $0 }) {
                        let error = abs(y - (sample.position.y - RiverValleyTrailPlan.groundClearance))
                        found = max(found ?? 0, error)
                    }
                }
            }
            if let found { worst = max(worst, found) }
            else { worst = max(worst, 0.5) }
        }
        return worst
    }

    private static func height(at point: SIMD3<Float>, a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>) -> Float? {
        let ab = SIMD2<Float>(b.x - a.x, b.z - a.z)
        let ac = SIMD2<Float>(c.x - a.x, c.z - a.z)
        let ap = SIMD2<Float>(point.x - a.x, point.z - a.z)
        let determinant = ab.x * ac.y - ac.x * ab.y
        guard abs(determinant) > 0.000001 else { return nil }
        let v = (ap.x * ac.y - ac.x * ap.y) / determinant
        let w = (ab.x * ap.y - ap.x * ab.y) / determinant
        guard v >= -0.0001, w >= -0.0001, v + w <= 1.0001 else { return nil }
        return a.y + v * (b.y - a.y) + w * (c.y - a.y)
    }
}
