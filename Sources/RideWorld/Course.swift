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

    package init(
        time: TimeInterval, distance: Double, physicalElevation: Double, position: SIMD3<Float>, tangent: SIMD3<Float>,
        right: SIMD3<Float>, up: SIMD3<Float>, grade: Double, speed: Double, powerFraction: Double, zone: PowerZone,
        mountainScale: Float
    ) {
        self.time = time
        self.distance = distance
        self.physicalElevation = physicalElevation
        self.position = position
        self.tangent = tangent
        self.right = right
        self.up = up
        self.grade = grade
        self.speed = speed
        self.powerFraction = powerFraction
        self.zone = zone
        self.mountainScale = mountainScale
    }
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
    public let nextSegmentDistance: Double

    package init(
        id: Int, time: TimeInterval, distance: Double, position: SIMD3<Float>, tangent: SIMD3<Float>, right: SIMD3<Float>,
        label: String, zone: PowerZone, nextZone: PowerZone, isSummit: Bool, isFinish: Bool, targetPowerFraction: Double,
        nextStartPowerFraction: Double, nextEndPowerFraction: Double, nextDuration: TimeInterval, nextSegmentDistance: Double
    ) {
        self.id = id
        self.time = time
        self.distance = distance
        self.position = position
        self.tangent = tangent
        self.right = right
        self.label = label
        self.zone = zone
        self.nextZone = nextZone
        self.isSummit = isSummit
        self.isFinish = isFinish
        self.targetPowerFraction = targetPowerFraction
        self.nextStartPowerFraction = nextStartPowerFraction
        self.nextEndPowerFraction = nextEndPowerFraction
        self.nextDuration = nextDuration
        self.nextSegmentDistance = nextSegmentDistance
    }

    /// True when the upcoming interval is a power ramp (start and end power differ meaningfully).
    public var isRamp: Bool {
        !isFinish && abs(nextEndPowerFraction - nextStartPowerFraction) >= 0.015
    }

    public func effectiveNextZone(ftp: Double, intensityBias: Double = 1.0) -> PowerZone {
        guard !isFinish else { return nextZone }
        let avgFrac = 0.5 * (nextStartPowerFraction + nextEndPowerFraction)
        let bias = intensityBias.isFinite ? max(0.5, min(2.0, intensityBias)) : 1.0
        let floorFrac = 30.0 / max(1.0, ftp)
        return PowerZone.from(ftpFraction: max(floorFrac, avgFrac * bias))
    }

    public func nextPowerWatts(ftp: Double, intensityBias: Double = 1.0) -> (start: Int, end: Int) {
        let bias = intensityBias.isFinite ? max(0.5, min(2.0, intensityBias)) : 1.0
        let safeFTP = max(1.0, ftp)
        let sW = max(30, Int((nextStartPowerFraction * safeFTP * bias).rounded()))
        let eW = max(30, Int((nextEndPowerFraction * safeFTP * bias).rounded()))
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

    public var formattedSignDistance: String {
        formattedSignDistance(unitSystem: .metric)
    }

    public func formattedSignDistance(unitSystem: MeasurementUnitSystem) -> String {
        if isFinish { return "WORKOUT COMPLETE" }
        return unitSystem.formatSignDistance(meters: max(10, nextSegmentDistance))
    }
}

/// Physical road segment corresponding to one structured `WorkoutInterval` (used for location-based Soft-ERG goals!).
public struct CourseSegment: Identifiable, Sendable {
    public let id: Int
    public let interval: WorkoutInterval
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let startDistance: Double
    public let endDistance: Double

    public var length: Double { max(1.0, endDistance - startDistance) }
    public var duration: TimeInterval { max(1.0, endTime - startTime) }

    /// Interpolates target %FTP strictly by physical progress along the segment (0 -> 1).
    public func targetPowerFraction(atDistance dist: Double) -> Double {
        let frac = max(0.0, min(1.0, (dist - startDistance) / length))
        return interval.startPowerFraction + (interval.endPowerFraction - interval.startPowerFraction) * frac
    }

    /// Maps a physical distance within this segment back to equivalent timeline position on the profile scrubber.
    public func equivalentTimelineTime(atDistance dist: Double) -> TimeInterval {
        let frac = max(0.0, min(1.0, (dist - startDistance) / length))
        return startTime + frac * duration
    }
}

public struct Course: Sendable {
    public let workout: Workout
    public let sampleStep: TimeInterval
    public let samples: [CourseSample]
    public let gates: [CourseGate]
    /// Physical road segments matching each `WorkoutInterval` in order.
    public let segments: [CourseSegment]
    /// Full generated road distance including post-finish scenic extension (meters).
    public let totalDistance: Double
    /// Distance to the structured workout Finish marker (meters).
    public let workoutEndDistance: Double
    /// Final timestamp available in `samples` (includes post-finish extension + horizon runoff).
    public let maxSampleTime: TimeInterval
    /// Horizon runoff duration reserved past `maxSafeRideTime` so the 3D world extends well ahead even on slow climbs.
    public let horizonRunoffTime: TimeInterval
    public let totalElevationGain: Double
    public let minElevation: Double
    public let maxElevation: Double

    public init(
        workout: Workout,
        sampleStep: TimeInterval,
        samples: [CourseSample],
        gates: [CourseGate],
        segments: [CourseSegment],
        totalDistance: Double,
        workoutEndDistance: Double,
        maxSampleTime: TimeInterval,
        horizonRunoffTime: TimeInterval = 60.0,
        totalElevationGain: Double,
        minElevation: Double,
        maxElevation: Double
    ) {
        self.workout = workout
        self.sampleStep = sampleStep
        self.samples = samples
        self.gates = gates
        self.segments = segments
        self.totalDistance = totalDistance
        self.workoutEndDistance = workoutEndDistance
        self.maxSampleTime = maxSampleTime
        self.horizonRunoffTime = max(60.0, horizonRunoffTime)
        self.totalElevationGain = totalElevationGain
        self.minElevation = minElevation
        self.maxElevation = maxElevation
    }

    /// Safe upper time bound for live riding before wrapping (leaves full scenic horizon ahead even on slow climbs).
    public var maxSafeRideTime: TimeInterval {
        max(workout.totalDuration, maxSampleTime - horizonRunoffTime)
    }

    /// Safe upper distance bound for live riding before wrapping (leaves 60s of full scenic horizon ahead!).
    public var maxSafeRideDistance: Double {
        sample(atTime: maxSafeRideTime).distance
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

    /// Maps unbounded physical ride distance cleanly into the live scenic course corridor.
    public func rideCourseDistance(forDistance dist: Double) -> Double {
        if dist <= 0 { return 0 }
        let limit = maxSafeRideDistance
        if dist > limit && limit > 1.0 {
            return dist.truncatingRemainder(dividingBy: limit)
        }
        return min(totalDistance, dist)
    }

    /// O(1) interpolated sample for live riding (handles unbounded extended post-workout rides seamlessly).
    public func sampleForRide(atElapsed elapsed: TimeInterval) -> CourseSample {
        sample(atTime: rideCourseTime(forElapsed: elapsed))
    }

    /// O(log N) interpolated sample by physical road distance (handles unbounded extended post-workout rides seamlessly).
    public func sampleForRide(atDistance dist: Double) -> CourseSample {
        sample(atDistance: rideCourseDistance(forDistance: dist))
    }

    /// Finds the active structured workout segment at a physical road distance (nil if past finish).
    public func segment(atDistance dist: Double) -> CourseSegment? {
        guard !segments.isEmpty else { return nil }
        if dist < 0 { return segments.first }
        for seg in segments {
            if dist < seg.endDistance {
                return seg
            }
        }
        return nil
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
    /// Default nominal FTP (W) used when generating standalone preview/test courses.
    public static let defaultFTP: Double = 260.0
    /// Default rider weight (kg) used when generating standalone preview/test courses.
    public static let defaultRiderWeightKg: Double = CyclingPhysics.referenceRiderWeightKg
    /// Minimum post-ride scenic horizon distance (m) so far mountains & trees never clip off during slow climbs.
    public static let minimumHorizonRunoffMeters: Double = 750.0

    /// Maps target %FTP to base physical road grade fraction (-0.045 to +0.148).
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

    /// Maps target %FTP to physical road grade constrained only at extremes so computed speed stays >= 3 mph
    /// and nominal cadence stays within comfortable limits for the chosen drivetrain.
    public static func constrainedGrade(
        forFTPFraction p: Double,
        ftp: Double = defaultFTP,
        riderWeightKg: Double = defaultRiderWeightKg,
        drivetrain: DrivetrainPreset = .road
    ) -> Double {
        let safeFTP = max(50.0, min(600.0, ftp.isFinite ? ftp : defaultFTP))
        let nominalWatts = max(30.0, p * safeFTP)
        return CyclingPhysics.constrainedCourseGrade(
            baseGrade: grade(forFTPFraction: p),
            nominalWatts: nominalWatts,
            riderWeightKg: riderWeightKg,
            drivetrain: drivetrain
        )
    }

    public static func generate(
        from workout: Workout,
        ftp: Double = defaultFTP,
        riderWeightKg: Double = defaultRiderWeightKg,
        drivetrain: DrivetrainPreset = .road,
        sampleStep: TimeInterval = 0.5
    ) -> Course {
        let safeFTP = max(50.0, min(600.0, ftp.isFinite ? ftp : defaultFTP))
        let safeWeight = CyclingPhysics.clampedRiderWeightKg(riderWeightKg)
        let totalDur = max(10, workout.totalDuration)

        // Size post-finish horizon runoff so continued riding always has >= 120s of playable extension
        // AND >= 60s / >= 750m of distant horizon road ahead (even when finishing on a slow climb).
        let finalFrac = workout.targetPowerFraction(at: totalDur)
        let finalWatts = max(30.0, finalFrac * safeFTP)
        let finalGrade = constrainedGrade(forFTPFraction: finalFrac, ftp: safeFTP, riderWeightKg: safeWeight, drivetrain: drivetrain)
        let finalSteadySpeed = max(
            CyclingPhysics.minimumSpeedMS,
            CyclingPhysics.steadyStateSpeedMS(watts: finalWatts, grade: finalGrade, riderWeightKg: safeWeight)
        )
        let horizonRunoffTime = max(60.0, min(600.0, ceil(minimumHorizonRunoffMeters / finalSteadySpeed)))
        let paddedDuration = totalDur + 120.0 + horizonRunoffTime
        let count = Int(ceil(paddedDuration / sampleStep)) + 1

        // 1. Raw nominal target power (ignoring intensityBias) & rider-independent base grades
        var rawPower = [Double](repeating: 0.5, count: count)
        var rawWatts = [Double](repeating: 130.0, count: count)
        var rawBaseGrade = [Double](repeating: 0.0, count: count)
        for i in 0..<count {
            let t = min(totalDur, Double(i) * sampleStep)
            let p = workout.targetPowerFraction(at: t)
            rawPower[i] = p
            rawWatts[i] = max(30.0, p * safeFTP)
            rawBaseGrade[i] = grade(forFTPFraction: p)
        }

        // 2. Smooth the rider-independent base grade profile using a common reference rider (260 W, 75 kg)
        //    with both a time minimum (~3.5s) and road-distance minimum (~28m), so unconstrained riders
        //    share identical road grades at every timestamp without sharp terrain chord kinks.
        //    Then apply rider/drivetrain rideability constraints AFTER smoothing so interval transitions
        //    also stay within the 3 mph speed floor and comfortable cadence bounds.
        var refDist = [Double](repeating: 0.0, count: count)
        var refSpeed = [Double](repeating: 10.0, count: count)
        for i in 0..<count {
            let refWatts = max(30.0, rawPower[i] * defaultFTP)
            let vRef = max(
                CyclingPhysics.minimumSpeedMS,
                CyclingPhysics.steadyStateSpeedMS(watts: refWatts, grade: rawBaseGrade[i], riderWeightKg: defaultRiderWeightKg)
            )
            refSpeed[i] = vRef
            if i > 0 {
                refDist[i] = refDist[i - 1] + 0.5 * (refSpeed[i - 1] + vRef) * sampleStep
            }
        }
        let minSmoothDistanceMeters = 28.0
        var smoothGrade = [Double](repeating: 0.0, count: count)
        var smoothMountain = [Float](repeating: 1.0, count: count)
        for i in 0..<count {
            let radiusMeters = max(minSmoothDistanceMeters, refSpeed[i] * 3.5)
            let centerD = refDist[i]
            var sumG = rawBaseGrade[i]
            var sumP = rawPower[i]
            var wSum = 1.0
            var j = i - 1
            while j >= 0 {
                let dOff = centerD - refDist[j]
                if dOff >= radiusMeters { break }
                let u = dOff / radiusMeters
                let w = 1.0 - u * u
                sumG += rawBaseGrade[j] * w
                sumP += rawPower[j] * w
                wSum += w
                j -= 1
            }
            j = i + 1
            while j < count {
                let dOff = refDist[j] - centerD
                if dOff >= radiusMeters { break }
                let u = dOff / radiusMeters
                let w = 1.0 - u * u
                sumG += rawBaseGrade[j] * w
                sumP += rawPower[j] * w
                wSum += w
                j += 1
            }
            smoothGrade[i] = sumG / wSum
            let avgP = sumP / wSum
            // Mountain height drama scales smoothly with effort intensity
            let drama = 0.55 + max(0.0, min(1.65, (avgP - 0.42) * 1.65))
            smoothMountain[i] = Float(drama)
        }

        // 2b. Check whether the rider's dynamic physics speed on the reference-smoothed profile ever
        //     violates the drivetrain's rideable speed/cadence window [minCourseSpeedMS, maxCourseSpeedMS].
        //     Unconstrained riders keep the exact reference-smoothed profile untouched; riders hitting
        //     an extreme have only the extreme samples constrained + slope-rate-limited (<= 5%/s) so
        //     both transition cadences (>= 55 RPM) and 3D vertical terrain curves stay smooth.
        let minAllowedSpeed = drivetrain.minCourseSpeedMS
        let maxAllowedSpeed = drivetrain.maxCourseSpeedMS
        var probeSpeed = max(
            CyclingPhysics.minimumSpeedMS,
            CyclingPhysics.steadyStateSpeedMS(watts: rawWatts[0], grade: smoothGrade[0], riderWeightKg: safeWeight)
        )
        var violatesWindow = (probeSpeed < minAllowedSpeed - 1e-4 || probeSpeed > maxAllowedSpeed + 1e-4)
        if !violatesWindow {
            for i in 0..<(count - 1) {
                probeSpeed = CyclingPhysics.stepSpeedMS(
                    currentSpeedMS: probeSpeed,
                    watts: rawWatts[i],
                    grade: smoothGrade[i],
                    riderWeightKg: safeWeight,
                    dt: sampleStep,
                    maintainActiveSpeedFloor: true
                )
                if probeSpeed < minAllowedSpeed - 1e-4 || probeSpeed > maxAllowedSpeed + 1e-4 {
                    violatesWindow = true
                    break
                }
            }
        }
        if violatesWindow {
            for i in 0..<count {
                smoothGrade[i] = CyclingPhysics.constrainedCourseGrade(
                    baseGrade: smoothGrade[i],
                    nominalWatts: rawWatts[i],
                    riderWeightKg: safeWeight,
                    drivetrain: drivetrain
                )
            }
            let maxGradeStep = 0.05 * sampleStep
            if count >= 2 {
                for i in stride(from: count - 2, through: 0, by: -1) {
                    if smoothGrade[i] > 0 && smoothGrade[i] > smoothGrade[i + 1] + maxGradeStep {
                        smoothGrade[i] = smoothGrade[i + 1] + maxGradeStep
                    } else if smoothGrade[i] < 0 && smoothGrade[i] < smoothGrade[i + 1] - maxGradeStep {
                        smoothGrade[i] = smoothGrade[i + 1] - maxGradeStep
                    }
                }
                for i in 1..<count {
                    if smoothGrade[i] > 0 && smoothGrade[i] > smoothGrade[i - 1] + maxGradeStep {
                        smoothGrade[i] = smoothGrade[i - 1] + maxGradeStep
                    } else if smoothGrade[i] < 0 && smoothGrade[i] < smoothGrade[i - 1] - maxGradeStep {
                        smoothGrade[i] = smoothGrade[i - 1] - maxGradeStep
                    }
                }
            }
        }

        // 3. Integrate 3D road path with realistic cycling physics (weight, power, grade, aero, Crr, inertia)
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
        var currentSpeed = max(
            CyclingPhysics.minimumSpeedMS,
            CyclingPhysics.steadyStateSpeedMS(watts: rawWatts[0], grade: smoothGrade[0], riderWeightKg: safeWeight)
        )

        for i in 0..<count {
            let g = smoothGrade[i]
            speeds[i] = currentSpeed
            distances[i] = dist
            physElevs[i] = yPhys
            positions[i] = SIMD3<Float>(
                Float(x),
                Float(yPhys * visualVerticalExaggeration),
                Float(z)
            )

            if i < count - 1 {
                let nextSpeed = CyclingPhysics.stepSpeedMS(
                    currentSpeedMS: currentSpeed,
                    watts: rawWatts[i],
                    grade: g,
                    riderWeightKg: safeWeight,
                    dt: sampleStep,
                    maintainActiveSpeedFloor: true
                )
                let ds = 0.5 * (currentSpeed + nextSpeed) * sampleStep
                // Gentle sweeping curves — tighter switchback feel on steep climbs, sweeping bends in valleys
                let curveFreq1 = 0.0042
                let curveFreq2 = 0.0017
                let climbCurveBoost = g > 0.05 ? 1.45 : 0.85
                let curvature = (sin(dist * curveFreq1) * 0.0022 + cos(dist * curveFreq2 + 1.1) * 0.0014) * climbCurveBoost
                heading += curvature * ds
                // Keep general forward drift bounded so horizon sun stays framed nicely!
                heading = max(-0.58, min(0.58, heading))

                let theta = atan(g)
                let dy = ds * sin(theta)
                let horizDs = ds * cos(theta)

                x += sin(heading) * horizDs
                z -= cos(heading) * horizDs
                yPhys += dy
                dist += ds
                currentSpeed = nextSpeed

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

        // 5. Build physical road segments & place interval transition gates / summit arches
        var segments: [CourseSegment] = []
        var gates: [CourseGate] = []
        var cursor: TimeInterval = 0
        for (idx, interval) in workout.intervals.enumerated() {
            let startIdx = min(samples.count - 1, max(0, Int(round(cursor / sampleStep))))
            let segEndTime = cursor + interval.duration
            let endSegIdx = min(samples.count - 1, max(0, Int(round(segEndTime / sampleStep))))
            let sStart = samples[startIdx]
            let sEnd = samples[endSegIdx]
            let segLen = max(1.0, sEnd.distance - sStart.distance)

            segments.append(CourseSegment(
                id: idx,
                interval: interval,
                startTime: cursor,
                endTime: segEndTime,
                startDistance: sStart.distance,
                endDistance: sEnd.distance
            ))

            if idx > 0 {
                let prevInterval = workout.intervals[idx - 1]
                let isSummit = prevInterval.endPowerFraction >= 0.85 && interval.startPowerFraction <= prevInterval.endPowerFraction - 0.12
                gates.append(CourseGate(
                    id: idx,
                    time: cursor,
                    distance: sStart.distance,
                    position: sStart.position,
                    tangent: sStart.tangent,
                    right: sStart.right,
                    label: isSummit ? "SUMMIT · \(interval.name)" : interval.name,
                    zone: isSummit ? prevInterval.zone : interval.zone,
                    nextZone: interval.zone,
                    isSummit: isSummit,
                    isFinish: false,
                    targetPowerFraction: interval.startPowerFraction,
                    nextStartPowerFraction: interval.startPowerFraction,
                    nextEndPowerFraction: interval.endPowerFraction,
                    nextDuration: interval.duration,
                    nextSegmentDistance: segLen
                ))
            }
            cursor = segEndTime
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
            nextDuration: 0,
            nextSegmentDistance: 0
        ))

        let workoutEndDistance = endSample.distance
        let fullCourseDistance = distances.last ?? workoutEndDistance
        let maxTime = samples.last?.time ?? totalDur

        return Course(
            workout: workout,
            sampleStep: sampleStep,
            samples: samples,
            gates: gates,
            segments: segments,
            totalDistance: fullCourseDistance,
            workoutEndDistance: workoutEndDistance,
            maxSampleTime: maxTime,
            horizonRunoffTime: horizonRunoffTime,
            totalElevationGain: elevGain,
            minElevation: minElev,
            maxElevation: maxElev
        )
    }
}
