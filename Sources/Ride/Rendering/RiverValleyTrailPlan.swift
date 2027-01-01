import Foundation
import simd

/// River-only path scale and steering. Up-valley progress stays positive even
/// through the opposing traverses, giving every terrain ring a unique station.
enum RiverValleyTrailPlan {
    private static func ease(_ low: Float, _ high: Float, _ value: Float) -> Float {
        let t = max(0, min(1, (value - low) / (high - low)))
        return t * t * (3 - 2 * t)
    }

    static var halfWidth: Float { 1.5 }
    static var shoulder: Float { 2.25 }

    static func edgeHalfWidth(distance: Float, side: Float) -> Float {
        // Centimetre-scale, continuous wear along each edge; the riding surface
        // stays nominally 3 m wide and the outer shoulder seam stays connected.
        return halfWidth + sin(distance * 0.045 + side * 1.7) * 0.07
            + sin(distance * 0.17 - side * 0.8) * 0.03
    }

    static func heading(distance: Double, step: Double, x: Double, u: Double,
                        targetOffset: Float, previous: Double, complexityScale: Double) -> Double {
        let phase = distance.truncatingRemainder(dividingBy: 8_000 * complexityScale)
        let relative = x - Double(RiverValleyTerrain.valleyCenterX(at: Float(u)))
        let inner: Double = max(110.0, Double(targetOffset) - 20)
        let inTraverses = phase >= 900 && phase < 1_850
        let desired: Double
        let curvature: Double
        if inTraverses {
            // Rounded opposing traverses: 154 degree heading changes, R >=29 m.
            // Thresholds allow for turn overshoot while staying on the dry bank.
            if relative > inner + 45 { desired = -1.34 }
            else if relative < inner { desired = 1.34 }
            else { desired = previous >= 0 ? 1.34 : -1.34 }
            curvature = 0.034
        } else {
            let sweep = sin(distance * 0.007 / complexityScale) * 18 + sin(distance * 0.019 / complexityScale + 0.4) * 7
            let lookU = Float(u + 42)
            let target = Double(RiverValleyTerrain.valleyCenterX(at: lookU) + max(80, targetOffset)) + sweep
            desired = atan2(target - x, 42)
            curvature = 0.018
        }
        // Early recovery out of an inward traverse also guards its final turn.
        let guarded: Double = relative < 98 ? max(0.85, desired) : desired
        let maxDelta: Double = (relative < 120 ? 0.034 : curvature) * step
        let delta: Double = max(-maxDelta, min(maxDelta, guarded - previous))
        return max(-1.34, min(1.34, previous + delta))
    }

    static func streamMeander(u: Float, start: Float, end: Float, slope: Float) -> Float {
        let envelope = ease(start, start + 600, u) * (1 - ease(end - 600, end, u))
        let meadow = 1 - ease(0.006, 0.045, slope)
        // All branches share phase, so their ordered fan-out remains ordered.
        // Meanders explore the broad meadow west of the selected trail bank.
        let wave: Float = 0.5 + 0.5 * sin(u * 0.006 - 0.8)
        return -80 * meadow * envelope * wave
    }

    static func narrowPostPerches(_ data: WildlifeCourseData, course: Course) -> WildlifeCourseData {
        var instances = data.instances
        // Generic wildlife uses the generic cedar-post geometry. Translate
        // only birds anchored exactly to those posts; tree/shrub perches stay put.
        for species: WildlifeSpecies in [.roostedBird, .bluebird] {
            guard var birds = instances[species] else { continue }
            for index in birds.indices {
                let sample = course.sample(atDistance: Double(birds[index].motionParams.w))
                let p = birds[index].positionAndScale
                let delta = SIMD3<Float>(p.x, p.y, p.z) - sample.position
                let lateral = simd_dot(delta, sample.right)
                guard abs(abs(lateral) - 5.18) < 0.02, abs(delta.y - 0.62) < 0.02 else { continue }
                let shift: SIMD3<Float> = sample.right * ((lateral < 0 ? -1 : Float(1)) * (2.05 - 5.18))
                birds[index].positionAndScale += SIMD4<Float>(shift.x, shift.y, shift.z, 0)
            }
            instances[species] = birds
        }
        return WildlifeCourseData(instances: instances, flockPlans: data.flockPlans,
            walkerPlans: data.walkerPlans, terrainQuery: data.terrainQuery)
    }

    static func narrowGeometry(_ vertices: inout [RideVertex], course: Course) {
        for index in vertices.indices {
            var vertex = vertices[index]
            let material = vertex.extra.x
            let sample = course.sample(atDistance: Double(vertex.uv.y))
            let lateral = simd_dot(vertex.position - sample.position, sample.right)
            let sign: Float = lateral < 0 ? -1 : 1
            let newLateral: Float
            if material == RideMaterialID.road.rawValue {
                newLateral = abs(lateral) > 5 ? sign * shoulder : lateral * edgeHalfWidth(distance: vertex.uv.y, side: sign) / 4.45
                if abs(lateral) > 5 { vertex.normal = simd_normalize(sample.up + sample.right * (sign * 0.34 / 0.75)) }
            } else if material == RideMaterialID.propBollard.rawValue {
                newLateral = lateral + sign * (2.05 - 5.18)
            } else if material == RideMaterialID.gate.rawValue {
                newLateral = vertex.extra.w < 0.5 ? lateral + sign * (2.4 - 5.35) : lateral * 2.4 / 5.35
            } else { continue }
            vertex.position += sample.right * (newLateral - lateral)
            vertices[index] = vertex
        }
    }
}
