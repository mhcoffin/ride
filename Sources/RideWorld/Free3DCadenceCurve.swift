import Foundation

/// Pure stateless cadence-to-vertical-rate curve shared by open-3D worlds (Sky Islands and Kelp World).
/// Always anchored to the rider's `preferredCadenceRPM` (never workout interval `targetCadence`),
/// with a C1-smooth ±2.5 RPM deadband, coasting roll-off to level glide, and a power-gated
/// +10.5 m/s standing climb boost when actively pedaling below `standEdge`.
package enum Free3DCadenceCurve {
    @inline(__always)
    private static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let t = max(0.0, min(1.0, (x - edge0) / max(1e-9, edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    package static func cadenceClimbRateMS(
        cadenceRPM: Double,
        powerWatts: Double,
        ftpWatts: Double,
        preferredCadenceRPM: Double,
        standingThresholdRPM: Double
    ) -> Float {
        guard cadenceRPM.isFinite, preferredCadenceRPM.isFinite, standingThresholdRPM.isFinite else {
            return 0.0
        }
        let safePower = powerWatts.isFinite ? max(0.0, powerWatts) : 0.0
        let safeFTP = (ftpWatts.isFinite && ftpWatts > 0.0) ? ftpWatts : 260.0

        let standEdge = min(standingThresholdRPM, preferredCadenceRPM - 10.0)

        // 1. C1-smooth seated climb / descent with ±2.5 RPM deadband around preferredCadenceRPM
        let delta = cadenceRPM - preferredCadenceRPM
        let u = max(0.0, abs(delta) - 2.5)
        let eff = u * (u / (u + 1.5))
        let vSeated: Double = delta >= 0.0
            ? 10.0 * tanh(eff / 8.5)
            : -8.5 * tanh(eff / 9.0)

        // 2. Coasting roll-off so stopping / coasting at 0 RPM glides level instead of climbing or diving
        let activePedal = smoothstep(12.0, 28.0, cadenceRPM)

        // 3. Standing climb boost (+10.5 m/s plateau below standEdge, gated on real power)
        let transW = max(4.0, min(8.0, 0.42 * (preferredCadenceRPM - standEdge - 2.5)))
        let inStanding = 1.0 - smoothstep(standEdge, standEdge + transW, cadenceRPM)
        let powerGate = smoothstep(max(25.0, safeFTP * 0.15), max(45.0, safeFTP * 0.25), safePower)
        let standWeight = activePedal * inStanding * powerGate

        let seatedScaled = vSeated * activePedal
        let v = seatedScaled + (10.5 - seatedScaled) * standWeight
        return Float(v)
    }
}
