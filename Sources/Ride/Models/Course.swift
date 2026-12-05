import Foundation
import simd

public struct CourseSample: Sendable {
    public let time: TimeInterval          // seconds from start
    public let distance: Double            // meters along road
    public let physicalElevation: Double   // true elevation in meters
    public let position: SIMD3<Float>      // 3D world position (with visual vertical exaggeration)
    public let tangent: SIMD3<Float>       // normalized forward vector
    public let right: SIMD3<Float>         // normalized horizontal right vector
    public let up: SIMD3<Float>            // normalized road normal
    public let grade: Double               // physical slope fraction (e.g., 0.08 = +8.0%)
    public let speed: Double               // expected speed in m/s
    public let powerFraction: Double       // target %FTP
    public let zone: PowerZone
    public let mountainScale: Float        // procedural terrain drama multiplier (0.5..2.0)
}

public struct CourseGate: Identifiable, Sendable {
    public let id: Int
    public let time: TimeInterval
    public let distance: Double
    public let position: SIMD3<Float>
    public let tangent: SIMD3<Float>
    public let right: SIMD3<Float>
    public let label: String
    public let zone: PowerZone
    public let nextZone: PowerZone
    public let isSummit: Bool
    public let isFinish: Bool
    public let targetPowerFraction: Double
    public let nextStartPowerFraction: Double
    public let nextEndPowerFraction: Double
    public let nextDuration: TimeInterval

    /// True when the upcoming interval is a power ramp (start and end power differ meaningfully).
    public var isRamp: Bool {
        !isFinish && abs(nextEndPowerFraction - nextStartPowerFraction) >= 0.015
    }

    public func nextPowerWatts(ftp: Double, intensityBias: Double = 1.0) -> (start: Int, end: Int) {
        let scale = max(1.0, ftp) * max(0.5, intensityBias)
        let sW = Int((nextStartPowerFraction * scale).rounded())
        let eW = Int((nextEndPowerFraction * scale).rounded())
        return (sW, eW)
    }

    public func formattedSignPower(ftp: Double, intensityBias: Double = 1.0) -> String {
        if isFinish { return "FINISH" }
        let (sW, eW) = nextPowerWatts(ftp: ftp, intensityBias: intensityBias)
        if isRamp && sW != eW {
            return "\(sW)→\(eW)W"
        }
        return "\(sW)W"
    }

    public var formattedSignDuration: String {
        if isFinish { return "WORKOUT COMPLETE" }
        let total = max(0, Int(nextDuration.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

public struct Course: Sendable {
    public let workout: Workout
    public let sampleStep: TimeInterval
    public let samples: [CourseSample]
    public let gates: [CourseGate]
    /// Full generated road distance including post-finish scenic extension (meters).
    public let totalDistance: Double
    /// Distance to the structured workout Finish marker (meters).
    public let workoutEndDistance: Double
    /// Final timestamp available in `samples` (includes post-finish extension + horizon runoff).
    public let maxSampleTime: TimeInterval
    public let totalElevationGain: Double
    public let minElevation: Double
    public let maxElevation: Double

    /// Safe upper time bound for live riding before wrapping (leaves 60s of full scenic horizon ahead!).
    public var maxSafeRideTime: TimeInterval {
        max(workout.totalDuration, maxSampleTime - 60.0)
    }

    /// Maps unbounded extended-ride elapsed time cleanly into the live scenic course corridor.
    public func rideCourseTime(forElapsed elapsed: TimeInterval) -> TimeInterval {
        if elapsed <= 0 { return 0 }
        let limit = maxSafeRideTime
        if elapsed > limit && limit > 1.0 {
            return elapsed.truncatingRemainder(dividingBy: limit)
        }
        return min(maxSampleTime, elapsed)
    }

    /// O(1) interpolated sample for live riding (handles unbounded extended post-workout rides seamlessly).
    public func sampleForRide(atElapsed elapsed: TimeInterval) -> CourseSample {
        sample(atTime: rideCourseTime(forElapsed: elapsed))
    }

    /// O(1) monotonic interpolated sample at any generated course timestamp (`0 ... maxSampleTime`).
    public func sample(atTime t: TimeInterval) -> CourseSample {
        guard !samples.isEmpty else {
            return CourseSample(
                time: 0, distance: 0, physicalElevation: 0,
                position: .zero, tangent: SIMD3<Float>(0, 0, -1),
                right: SIMD3<Float>(1, 0, 0), up: SIMD3<Float>(0, 1, 0),
                grade: 0, speed: 10, powerFraction: 0.5, zone: .recovery, mountainScale: 0.8
            )
        }
        let effectiveTime = max(0, min(maxSampleTime, t))
        let exactIdx = effectiveTime / sampleStep
        let i0 = min(samples.count - 1, max(0, Int(floor(exactIdx))))
        let i1 = min(samples.count - 1, i0 + 1)
        let frac = Float(exactIdx - Double(i0))

        if i0 == i1 { return samples[i0] }

        let a = samples[i0]
        let b = samples[i1]
        let f = Double(frac)

        let pos = simd_mix(a.position, b.position, SIMD3<Float>(repeating: frac))
        let tan = simd_normalize(simd_mix(a.tangent, b.tangent, SIMD3<Float>(repeating: frac)))
        let worldUp = SIMD3<Float>(0, 1, 0)
        var rightVec = simd_cross(tan, worldUp)
        if simd_length_squared(rightVec) < 1e-6 {
            rightVec = SIMD3<Float>(1, 0, 0)
        } else {
            rightVec = simd_normalize(rightVec)
        }
        let upVec = simd_normalize(simd_cross(rightVec, tan))

        let pFrac = a.powerFraction + (b.powerFraction - a.powerFraction) * f
        return CourseSample(
            time: effectiveTime,
            distance: a.distance + (b.distance - a.distance) * f,
            physicalElevation: a.physicalElevation + (b.physicalElevation - a.physicalElevation) * f,
            position: pos,
            tangent: tan,
            right: rightVec,
            up: upVec,
            grade: a.grade + (b.grade - a.grade) * f,
            speed: a.speed + (b.speed - a.speed) * f,
            powerFraction: pFrac,
            zone: PowerZone.from(ftpFraction: pFrac),
            mountainScale: a.mountainScale + (b.mountainScale - a.mountainScale) * frac
        )
    }

    /// Interpolated sample by forward distance (used for lookahead camera and props).
    public func sample(atDistance dist: Double) -> CourseSample {
        guard !samples.isEmpty else { return sample(atTime: 0) }
        if dist <= 0 { return samples[0] }
        if dist >= totalDistance { return samples[samples.count - 1] }

        var lo = 0
        var hi = samples.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if samples[mid].distance <= dist {
                lo = mid
            } else {
                hi = mid
            }
        }
        let a = samples[lo]
        let b = samples[hi]
        let span = max(1e-6, b.distance - a.distance)
        let frac = (dist - a.distance) / span
        let t = a.time + (b.time - a.time) * frac
        return sample(atTime: t)
    }
}

public enum CourseGenerator {
    /// Visual vertical scale factor so grades feel dramatic on screen while HUD shows true % grade.
    public static let visualVerticalExaggeration: Double = 1.85

    /// Maps target %FTP to physical road grade fraction (-0.045 to +0.145).
    public static func grade(forFTPFraction p: Double) -> Double {
        let clamped = max(0.30, min(1.50, p))
        switch clamped {
        case ..<0.55:
            // Recovery: smooth downhill (-4.5% at 0.35 -> -1.2% at 0.55)
            let t = (clamped - 0.35) / 0.20
            return -0.045 + max(0, min(1, t)) * 0.033
        case 0.55..<0.75:
            // Endurance: gentle rolling (-0.5% to +2.2%)
            let t = (clamped - 0.55) / 0.20
            return -0.005 + t * 0.027
        case 0.75..<0.88:
            // Tempo: rising foothills (+2.2% to +5.0%)
            let t = (clamped - 0.75) / 0.13
            return 0.022 + t * 0.028
        case 0.88..<0.96:
            // Sweet spot: alpine pass (+5.0% to +7.2%)
            let t = (clamped - 0.88) / 0.08
            return 0.050 + t * 0.022
        case 0.96..<1.06:
            // Threshold: steep climb (+7.2% to +9.5%)
            let t = (clamped - 0.96) / 0.10
            return 0.072 + t * 0.023
        case 1.06..<1.22:
            // VO2 Max: dramatic mountain wall (+9.5% to +12.5%)
            let t = (clamped - 1.06) / 0.16
            return 0.095 + t * 0.030
        default:
            // Anaerobic kicker (+12.5% to +14.8%)
            let t = min(1, (clamped - 1.22) / 0.25)
            return 0.125 + t * 0.023
        }
    }

    /// Computes engaging arcade-realistic speed (m/s) from target %FTP and grade.
    public static func arcadeSpeed(forFTPFraction p: Double, grade: Double) -> Double {
        // Higher speed on descents, brisk engaging climb speed so terrain flows smoothly.
        if grade < 0 {
            return min(17.5, 12.0 + abs(grade) * 115.0)
        } else {
            let base = 11.5 - grade * 38.0 + (p - 0.7) * 1.4
            return max(7.2, min(14.0, base))
        }
    }

    public static func generate(from workout: Workout, sampleStep: TimeInterval = 0.5) -> Course {
        let totalDur = max(10, workout.totalDuration)
        // Generate 3 full minutes of continuous scenic post-finish road at the final ERG target
        // (including 60s of distant horizon runoff so continued riding never clips off into void!)
        let paddedDuration = totalDur + 180.0
        let count = Int(ceil(paddedDuration / sampleStep)) + 1

        // 1. Raw target power & raw grades at each time step
        var rawPower = [Double](repeating: 0.5, count: count)
        var rawGrade = [Double](repeating: 0.0, count: count)
        for i in 0..<count {
            let t = min(totalDur, Double(i) * sampleStep)
            let p = workout.targetPowerFraction(at: t)
            rawPower[i] = p
            rawGrade[i] = grade(forFTPFraction: p)
        }

        // 2. Smooth grade transitions (~3.5s Gaussian/box smoothing) so climbs & summits curve cleanly
        let smoothRadius = max(1, Int(round(3.5 / sampleStep)))
        var smoothGrade = [Double](repeating: 0.0, count: count)
        var smoothMountain = [Float](repeating: 1.0, count: count)
        for i in 0..<count {
            var sumG = 0.0
            var sumP = 0.0
            var wSum = 0.0
            for k in -smoothRadius...smoothRadius {
                let idx = max(0, min(count - 1, i + k))
                let u = Double(k) / Double(smoothRadius + 1)
                let w = 1.0 - u * u
                sumG += rawGrade[idx] * w
                sumP += rawPower[idx] * w
                wSum += w
            }
            smoothGrade[i] = sumG / wSum
            let avgP = sumP / wSum
            // Mountain height drama scales smoothly with effort intensity
            let drama = 0.55 + max(0.0, min(1.65, (avgP - 0.42) * 1.65))
            smoothMountain[i] = Float(drama)
        }

        // 3. Integrate 3D road path (distance, elevation, sweeping curves)
        var positions = [SIMD3<Float>](repeating: .zero, count: count)
        var distances = [Double](repeating: 0, count: count)
        var physElevs = [Double](repeating: 0, count: count)
        var speeds = [Double](repeating: 10, count: count)

        var x: Double = 0
        var yPhys: Double = 20 // start 20m above valley floor
        var z: Double = 0
        var dist: Double = 0
        var heading: Double = 0 // radians relative to -Z forward
        var elevGain: Double = 0
        var minElev = yPhys
        var maxElev = yPhys

        for i in 0..<count {
            let g = smoothGrade[i]
            let p = rawPower[i]
            let spd = arcadeSpeed(forFTPFraction: p, grade: g)
            speeds[i] = spd
            distances[i] = dist
            physElevs[i] = yPhys
            positions[i] = SIMD3<Float>(
                Float(x),
                Float(yPhys * visualVerticalExaggeration),
                Float(z)
            )

            if i < count - 1 {
                let ds = spd * sampleStep
                // Gentle sweeping curves — tighter switchback feel on steep climbs, sweeping bends in valleys
                let curveFreq1 = 0.0042
                let curveFreq2 = 0.0017
                let climbCurveBoost = g > 0.05 ? 1.45 : 0.85
                let curvature = (sin(dist * curveFreq1) * 0.0022 + cos(dist * curveFreq2 + 1.1) * 0.0014) * climbCurveBoost
                heading += curvature * ds
                // Keep general forward drift bounded so horizon sun stays framed nicely!
                heading = max(-0.58, min(0.58, heading))

                let dy = ds * g
                let horizDs = sqrt(max(0.01, ds * ds - dy * dy))

                x += sin(heading) * horizDs
                z -= cos(heading) * horizDs
                yPhys += dy
                dist += ds

                let tCurrent = Double(i) * sampleStep
                if tCurrent <= totalDur {
                    if dy > 0 { elevGain += dy }
                    minElev = min(minElev, yPhys)
                    maxElev = max(maxElev, yPhys)
                }
            }
        }

        // 4. Compute smooth tangents, right, up vectors
        var samples: [CourseSample] = []
        samples.reserveCapacity(count)
        let worldUp = SIMD3<Float>(0, 1, 0)

        for i in 0..<count {
            let prev = positions[max(0, i - 1)]
            let next = positions[min(count - 1, i + 1)]
            var tan = next - prev
            if simd_length_squared(tan) < 1e-6 {
                tan = SIMD3<Float>(0, 0, -1)
            } else {
                tan = simd_normalize(tan)
            }
            var rightVec = simd_cross(tan, worldUp)
            if simd_length_squared(rightVec) < 1e-6 {
                rightVec = SIMD3<Float>(1, 0, 0)
            } else {
                rightVec = simd_normalize(rightVec)
            }
            let upVec = simd_normalize(simd_cross(rightVec, tan))

            samples.append(CourseSample(
                time: Double(i) * sampleStep,
                distance: distances[i],
                physicalElevation: physElevs[i],
                position: positions[i],
                tangent: tan,
                right: rightVec,
                up: upVec,
                grade: smoothGrade[i],
                speed: speeds[i],
                powerFraction: rawPower[i],
                zone: PowerZone.from(ftpFraction: rawPower[i]),
                mountainScale: smoothMountain[i]
            ))
        }

        // 5. Place interval transition gates / summit arches
        var gates: [CourseGate] = []
        var cursor: TimeInterval = 0
        for (idx, interval) in workout.intervals.enumerated() {
            if idx > 0 {
                let sampleIdx = min(samples.count - 1, max(0, Int(round(cursor / sampleStep))))
                let s = samples[sampleIdx]
                let prevInterval = workout.intervals[idx - 1]
                let isSummit = prevInterval.endPowerFraction >= 0.85 && interval.startPowerFraction <= prevInterval.endPowerFraction - 0.12
                gates.append(CourseGate(
                    id: idx,
                    time: cursor,
                    distance: s.distance,
                    position: s.position,
                    tangent: s.tangent,
                    right: s.right,
                    label: isSummit ? "SUMMIT · \(interval.name)" : interval.name,
                    zone: isSummit ? prevInterval.zone : interval.zone,
                    nextZone: interval.zone,
                    isSummit: isSummit,
                    isFinish: false,
                    targetPowerFraction: interval.startPowerFraction,
                    nextStartPowerFraction: interval.startPowerFraction,
                    nextEndPowerFraction: interval.endPowerFraction,
                    nextDuration: interval.duration
                ))
            }
            cursor += interval.duration
        }

        // Finish arch at workout end
        let endIdx = min(samples.count - 1, max(0, Int(round(totalDur / sampleStep))))
        let endSample = samples[endIdx]
        gates.append(CourseGate(
            id: workout.intervals.count,
            time: totalDur,
            distance: endSample.distance,
            position: endSample.position,
            tangent: endSample.tangent,
            right: endSample.right,
            label: "FINISH",
            zone: .anaerobic,
            nextZone: .anaerobic,
            isSummit: true,
            isFinish: true,
            targetPowerFraction: 0.5,
            nextStartPowerFraction: 0.5,
            nextEndPowerFraction: 0.5,
            nextDuration: 0
        ))

        let workoutEndDistance = endSample.distance
        let fullCourseDistance = distances.last ?? workoutEndDistance
        let maxTime = samples.last?.time ?? totalDur

        return Course(
            workout: workout,
            sampleStep: sampleStep,
            samples: samples,
            gates: gates,
            totalDistance: fullCourseDistance,
            workoutEndDistance: workoutEndDistance,
            maxSampleTime: maxTime,
            totalElevationGain: elevGain,
            minElevation: minElev,
            maxElevation: maxElev
        )
    }
}
