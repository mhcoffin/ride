import Foundation

/// A single valid front-chainring × rear-cassette gear combination.
public struct BicycleGear: Equatable, Hashable, Codable, Sendable {
    public let frontTeeth: Int
    public let rearTeeth: Int

    public init(frontTeeth: Int, rearTeeth: Int) {
        self.frontTeeth = max(1, frontTeeth)
        self.rearTeeth = max(1, rearTeeth)
    }

    /// Dimensionless drivetrain ratio (`frontTeeth / rearTeeth`, wheel revolutions per crank revolution).
    public var ratio: Double {
        Double(frontTeeth) / Double(rearTeeth)
    }

    /// Distance traveled per crank revolution (meters) for a given wheel circumference.
    public func developmentMeters(wheelCircumferenceMeters: Double = CyclingPhysics.wheelCircumferenceMeters) -> Double {
        ratio * wheelCircumferenceMeters
    }

    /// Compact display label such as `"50×17"` or `"34×34"`.
    public var label: String {
        "\(frontTeeth)×\(rearTeeth)"
    }
}

/// User-selectable bicycle drivetrain preset (single choice: Road vs Climbing).
public enum DrivetrainPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case road = "road"
    case climbing = "climbing"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .road: return "Road"
        case .climbing: return "Climbing"
        }
    }

    public var shortSpec: String {
        switch self {
        case .road: return "50/34 · 11–34"
        case .climbing: return "46/30 · 11–36"
        }
    }

    public var detailDescription: String {
        switch self {
        case .road:
            return "Compact 50/34T crankset with 11–34T 12-speed cassette (1.00–4.55 gear ratio)."
        case .climbing:
            return "Sub-compact 46/30T crankset with 11–36T 12-speed cassette (0.83–4.18 gear ratio)."
        }
    }

    /// Front chainrings ordered `[small, large]`.
    public var chainrings: [Int] {
        switch self {
        case .road: return [34, 50]
        case .climbing: return [30, 46]
        }
    }

    /// 12-speed rear cassette cogs ordered smallest to largest.
    public var cassette: [Int] {
        switch self {
        case .road: return [11, 12, 13, 14, 15, 17, 19, 21, 24, 27, 30, 34]
        case .climbing: return [11, 12, 13, 14, 15, 17, 19, 21, 24, 28, 32, 36]
        }
    }

    /// Usable non-extreme-cross-chain gears sorted from easiest (lowest ratio) to hardest (highest ratio).
    public var usableGears: [BicycleGear] {
        let smallRing = chainrings[0]
        let bigRing = chainrings[1]
        var list: [BicycleGear] = []
        list.reserveCapacity(20)
        // Small ring: skip the two smallest cogs to avoid small-small cross-chaining.
        for cog in cassette.dropFirst(2) {
            list.append(BicycleGear(frontTeeth: smallRing, rearTeeth: cog))
        }
        // Big ring: skip the two largest cogs to avoid big-big cross-chaining.
        for cog in cassette.dropLast(2) {
            list.append(BicycleGear(frontTeeth: bigRing, rearTeeth: cog))
        }
        list.sort { lhs, rhs in
            if abs(lhs.ratio - rhs.ratio) > 1e-9 {
                return lhs.ratio < rhs.ratio
            }
            return lhs.frontTeeth < rhs.frontTeeth
        }
        return list
    }

    public var lowestGear: BicycleGear {
        BicycleGear(frontTeeth: chainrings[0], rearTeeth: cassette[cassette.count - 1])
    }

    public var highestGear: BicycleGear {
        BicycleGear(frontTeeth: chainrings[1], rearTeeth: cassette[0])
    }

    public var minGearRatio: Double { lowestGear.ratio }
    public var maxGearRatio: Double { highestGear.ratio }

    /// Speed (m/s) produced at a given cadence (RPM) in a specific gear (no coasting).
    public func speedMS(cadenceRPM: Double, gear: BicycleGear) -> Double {
        CyclingPhysics.speedMS(cadenceRPM: cadenceRPM, gearRatio: gear.ratio)
    }

    /// Pedaling cadence (RPM) required to match a given road speed (m/s) in a specific gear.
    public func cadenceRPM(speedMS: Double, gear: BicycleGear) -> Double {
        CyclingPhysics.cadenceRPM(speedMS: speedMS, gearRatio: gear.ratio)
    }

    /// Minimum nominal course speed (m/s) so climbs neither drop below 3 mph nor force an unreasonably low cadence in the lowest gear.
    public var minCourseSpeedMS: Double {
        max(
            CyclingPhysics.minimumSpeedMS,
            CyclingPhysics.speedMS(cadenceRPM: CyclingPhysics.minCourseClimbCadenceRPM, gearRatio: minGearRatio)
        )
    }

    /// Maximum nominal course speed (m/s) so recovery descents do not spin out the highest gear.
    public var maxCourseSpeedMS: Double {
        CyclingPhysics.speedMS(cadenceRPM: CyclingPhysics.maxCourseDescentCadenceRPM, gearRatio: maxGearRatio)
    }

    /// Selects the gear whose cadence at `speedMS` is closest to `preferredCadenceRPM`.
    /// When `currentGear` is provided:
    /// - Keeps `currentGear` while its cadence stays within `hysteresisRPM` of `preferredCadenceRPM`.
    /// - When shifting, prefers staying on the same front chainring if a gear on that ring is within `sameRingBonusRPM`
    ///   of the best overall gear to avoid repeated chainring chatter across overlapping mid-range ratios.
    public func selectGear(
        forSpeedMS speedMS: Double,
        preferredCadenceRPM: Double,
        currentGear: BicycleGear? = nil,
        hysteresisRPM: Double = 0.0,
        sameRingBonusRPM: Double = 3.0
    ) -> BicycleGear {
        let gears = usableGears
        guard let first = gears.first else { return lowestGear }
        let safeSpeed = max(0.0, speedMS)
        let targetCad = max(30.0, min(140.0, preferredCadenceRPM))

        if let currentGear, hysteresisRPM > 0, gears.contains(currentGear) {
            let currentCad = cadenceRPM(speedMS: safeSpeed, gear: currentGear)
            if abs(currentCad - targetCad) <= hysteresisRPM {
                return currentGear
            }
        }

        var best = first
        var bestErr = abs(cadenceRPM(speedMS: safeSpeed, gear: first) - targetCad)
        for gear in gears.dropFirst() {
            let err = abs(cadenceRPM(speedMS: safeSpeed, gear: gear) - targetCad)
            if err < bestErr {
                best = gear
                bestErr = err
            }
        }

        if let currentGear, sameRingBonusRPM > 0, best.frontTeeth != currentGear.frontTeeth {
            var bestSameRing: BicycleGear? = nil
            var bestSameRingErr = Double.greatestFiniteMagnitude
            for gear in gears where gear.frontTeeth == currentGear.frontTeeth {
                let err = abs(cadenceRPM(speedMS: safeSpeed, gear: gear) - targetCad)
                if err < bestSameRingErr {
                    bestSameRing = gear
                    bestSameRingErr = err
                }
            }
            if let sameRing = bestSameRing, bestSameRingErr <= bestErr + sameRingBonusRPM {
                return sameRing
            }
        }

        return best
    }

    /// Finds the gear in this drivetrain that best matches a live `(speedMS, actualCadenceRPM)` pair.
    /// When `currentGear` is provided with `hysteresisRatioFraction > 0`, keeps `currentGear` unless another gear
    /// improves the relative ratio error by more than the hysteresis margin (preventing ±1 RPM sensor flicker).
    public func matchingGear(
        forSpeedMS speedMS: Double,
        actualCadenceRPM: Double,
        currentGear: BicycleGear? = nil,
        hysteresisRatioFraction: Double = 0.0
    ) -> BicycleGear {
        let safeSpeed = max(0.0, speedMS)
        guard actualCadenceRPM >= 5.0 else {
            return selectGear(forSpeedMS: safeSpeed, preferredCadenceRPM: 85.0, currentGear: currentGear, hysteresisRPM: 6.0)
        }
        let impliedRatio = safeSpeed / ((actualCadenceRPM / 60.0) * CyclingPhysics.wheelCircumferenceMeters)
        let gears = usableGears
        guard let first = gears.first else { return lowestGear }

        var best = first
        var bestErr = abs(first.ratio - impliedRatio)
        for gear in gears.dropFirst() {
            let err = abs(gear.ratio - impliedRatio)
            if err < bestErr {
                best = gear
                bestErr = err
            }
        }

        if let currentGear, hysteresisRatioFraction > 0, gears.contains(currentGear) {
            let curErr = abs(currentGear.ratio - impliedRatio)
            let margin = max(0.02, impliedRatio * hysteresisRatioFraction)
            if curErr <= bestErr + margin {
                return currentGear
            }
        }

        return best
    }
}

/// First-principles road cycling physics engine (Martin et al. power balance + inertia + drivetrain kinematics).
///
/// Models:
/// 1. Rider + bike mass (`riderWeightKg + bikeAndGearMassKg`)
/// 2. Power output at the crank with drivetrain efficiency (`eta`)
/// 3. Exact road grade trigonometry (`sin(atan(grade))`, `cos(atan(grade))`)
/// 4. Still-air aerodynamic drag (`0.5 * rho * CdA(weight) * v^2`)
/// 5. Tire rolling resistance (`Crr * m * g * cos(theta)`)
/// 6. Translational inertia (`m * dv/dt = F_drive - F_grav - F_roll - F_aero`)
/// 7. Drivetrain gearing & cadence kinematics (`v = (rpm / 60) * G * C_wheel`)
public enum CyclingPhysics {
    /// Standard gravitational acceleration (m/s^2).
    public static let gravity: Double = 9.80665
    /// Standard sea-level dry air density at 15 °C (kg/m^3).
    public static let airDensity: Double = 1.225
    /// Modern road tire rolling resistance coefficient on smooth asphalt.
    public static let rollingResistanceCoefficient: Double = 0.0040
    /// Nominal road bike + bottles + shoes/helmet mass (kg).
    public static let bikeAndGearMassKg: Double = 8.5
    /// Mechanical drivetrain efficiency (chain/pulley/bearing losses).
    public static let drivetrainEfficiency: Double = 0.975
    /// Reference rider body mass (kg) for nominal frontal area scaling.
    public static let referenceRiderWeightKg: Double = 75.0
    /// Nominal effective frontal area CdA (m^2) on the hoods for a 75 kg rider.
    public static let referenceCdA: Double = 0.34
    /// Standard 700×28c road wheel radius (m) -> 2.1363 m circumference.
    public static let wheelRadiusMeters: Double = 0.340
    /// Standard 700×28c road wheel circumference (m).
    public static let wheelCircumferenceMeters: Double = 2.0 * Double.pi * wheelRadiusMeters

    /// Absolute minimum active riding speed floor (3.0 mph = 1.34112 m/s).
    public static let minimumSpeedMPH: Double = 3.0
    public static let minimumSpeedMS: Double = minimumSpeedMPH * 0.44704
    /// Safety upper cap on simulated road speed (~53.7 mph / 86.4 km/h).
    public static let maximumSpeedMS: Double = 24.0
    /// Maximum wheel-contact driving force near standstill (N) to prevent P/v singularity at v -> 0.
    public static let maxDriveForceNewtons: Double = 450.0

    /// Minimum nominal climbing cadence (RPM) used when constraining extreme course grades in the drivetrain's lowest gear.
    public static let minCourseClimbCadenceRPM: Double = 55.0
    /// Maximum nominal descending cadence (RPM) used when constraining steep descent grades in the drivetrain's highest gear.
    public static let maxCourseDescentCadenceRPM: Double = 105.0

    /// Clamps rider weight to the supported range [35, 180] kg.
    public static func clampedRiderWeightKg(_ riderWeightKg: Double) -> Double {
        guard riderWeightKg.isFinite else { return referenceRiderWeightKg }
        return max(35.0, min(180.0, riderWeightKg))
    }

    /// Total moving mass (rider + bike & kit) in kg.
    public static func totalMassKg(riderWeightKg: Double) -> Double {
        clampedRiderWeightKg(riderWeightKg) + bikeAndGearMassKg
    }

    /// Effective aerodynamic drag area CdA (m^2) scaled gently with rider size (~m^0.40, matching body surface area scaling).
    public static func effectiveCdA(riderWeightKg: Double) -> Double {
        let w = clampedRiderWeightKg(riderWeightKg)
        return referenceCdA * pow(w / referenceRiderWeightKg, 0.40)
    }

    /// Road speed (m/s) for a given cadence (RPM) and gear ratio (`front / rear`).
    public static func speedMS(cadenceRPM: Double, gearRatio: Double) -> Double {
        guard cadenceRPM.isFinite, gearRatio.isFinite, cadenceRPM > 0, gearRatio > 0 else { return 0.0 }
        return (cadenceRPM / 60.0) * gearRatio * wheelCircumferenceMeters
    }

    /// Pedaling cadence (RPM) for a given road speed (m/s) and gear ratio (`front / rear`).
    public static func cadenceRPM(speedMS: Double, gearRatio: Double) -> Double {
        guard speedMS.isFinite, gearRatio.isFinite, speedMS > 0, gearRatio > 0 else { return 0.0 }
        return (speedMS / (gearRatio * wheelCircumferenceMeters)) * 60.0
    }

    /// Total resistive force (N) opposing forward motion at speed `speedMS` (m/s) on physical slope `grade` (`rise / run`).
    public static func resistiveForceNewtons(
        speedMS: Double,
        grade: Double,
        riderWeightKg: Double = referenceRiderWeightKg
    ) -> Double {
        let v = max(0.0, speedMS.isFinite ? speedMS : 0.0)
        let g = grade.isFinite ? max(-0.25, min(0.30, grade)) : 0.0
        let mass = totalMassKg(riderWeightKg: riderWeightKg)
        let theta = atan(g)
        let fGravity = mass * gravity * sin(theta)
        let fRolling = rollingResistanceCoefficient * mass * gravity * cos(theta)
        let fAero = 0.5 * airDensity * effectiveCdA(riderWeightKg: riderWeightKg) * v * v
        return fGravity + fRolling + fAero
    }

    /// Crank power (W) required to hold steady-state `speedMS` (m/s) on physical slope `grade`.
    /// Returns `0` when gravity alone exceeds rolling + aerodynamic drag (coasting descent).
    public static func requiredPowerWatts(
        speedMS: Double,
        grade: Double,
        riderWeightKg: Double = referenceRiderWeightKg
    ) -> Double {
        let v = max(0.0, speedMS.isFinite ? speedMS : 0.0)
        let fResist = resistiveForceNewtons(speedMS: v, grade: grade, riderWeightKg: riderWeightKg)
        let wheelPower = fResist * v
        guard wheelPower > 0 else { return 0.0 }
        return wheelPower / drivetrainEfficiency
    }

    /// Solves the exact steady-state road speed (m/s) for a given crank power (W), physical road grade (`rise / run`),
    /// and rider body weight (kg) in still air:
    /// `0.5 * rho * CdA * v^3 + (F_grav + F_roll) * v - eta * P = 0`.
    public static func steadyStateSpeedMS(
        watts: Double,
        grade: Double,
        riderWeightKg: Double = referenceRiderWeightKg
    ) -> Double {
        let p = (watts.isFinite && watts > 0) ? watts : 0.0
        let g = grade.isFinite ? max(-0.25, min(0.30, grade)) : 0.0
        let mass = totalMassKg(riderWeightKg: riderWeightKg)
        let theta = atan(g)
        let fConst = mass * gravity * (sin(theta) + rollingResistanceCoefficient * cos(theta))
        let aeroK = 0.5 * airDensity * effectiveCdA(riderWeightKg: riderWeightKg)
        let pWheel = drivetrainEfficiency * p

        if pWheel <= 1e-9 {
            // Coasting: zero speed on flat/uphill; terminal velocity on descents steeper than -Crr.
            if fConst >= 0 {
                return 0.0
            }
            return min(maximumSpeedMS, sqrt(-fConst / aeroK))
        }

        // f(v) = aeroK * v^3 + fConst * v - pWheel has a unique positive root.
        // For fConst < 0 (descent), the unique positive root strictly exceeds sqrt(-fConst / aeroK).
        var lo: Double = fConst < 0 ? sqrt(-fConst / aeroK) : 0.0
        var hi: Double = max(lo + 1.0, cbrt(pWheel / aeroK) + 1.0)
        while aeroK * hi * hi * hi + fConst * hi - pWheel < 0 && hi < maximumSpeedMS * 2.0 {
            hi *= 1.5
        }

        for _ in 0..<48 {
            let mid = 0.5 * (lo + hi)
            if aeroK * mid * mid * mid + fConst * mid - pWheel < 0 {
                lo = mid
            } else {
                hi = mid
            }
        }
        return min(maximumSpeedMS, 0.5 * (lo + hi))
    }

    /// Advances bicycle speed by `dt` seconds using real translational inertia (`m * dv/dt = F_drive - F_resist`)
    /// with sub-stepped RK2 (midpoint) integration for smooth, unconditionally stable momentum across grade & power changes.
    ///
    /// - Parameters:
    ///   - currentSpeedMS: Current road speed (m/s).
    ///   - watts: Active crank power (W). Pass `0` when coasting / not pedaling.
    ///   - grade: Physical road slope (`rise / run`).
    ///   - riderWeightKg: Rider body weight (kg).
    ///   - dt: Time step in seconds.
    ///   - maintainActiveSpeedFloor: When `true` and actively pedaling (`watts > 0`) while already rolling at or above
    ///     `minimumSpeedMS`, prevents speed from dropping below `minimumSpeedMS` (3.0 mph). Starting from standstill
    ///     still accelerates smoothly from 0 m/s, and coasting (`watts == 0`) decelerates naturally to 0 m/s.
    public static func stepSpeedMS(
        currentSpeedMS: Double,
        watts: Double,
        grade: Double,
        riderWeightKg: Double = referenceRiderWeightKg,
        dt: Double,
        maintainActiveSpeedFloor: Bool = false
    ) -> Double {
        let v0 = max(0.0, currentSpeedMS.isFinite ? currentSpeedMS : 0.0)
        guard dt.isFinite, dt > 0 else { return min(maximumSpeedMS, v0) }

        let p = (watts.isFinite && watts > 0) ? watts : 0.0
        let g = grade.isFinite ? max(-0.25, min(0.30, grade)) : 0.0
        let mass = totalMassKg(riderWeightKg: riderWeightKg)
        let theta = atan(g)
        let fConst = mass * gravity * (sin(theta) + rollingResistanceCoefficient * cos(theta))
        let aeroK = 0.5 * airDensity * effectiveCdA(riderWeightKg: riderWeightKg)
        let pWheel = drivetrainEfficiency * p

        func accel(at speed: Double) -> Double {
            let v = max(0.0, speed)
            let fDrive: Double
            if pWheel > 0 {
                fDrive = min(maxDriveForceNewtons, pWheel / max(0.5, v))
            } else {
                fDrive = 0.0
            }
            let fResist = fConst + aeroK * v * v
            return (fDrive - fResist) / mass
        }

        let maxSubstep = 0.05
        let steps = max(1, Int(ceil(dt / maxSubstep)))
        let h = dt / Double(steps)
        var v = min(maximumSpeedMS, v0)

        for _ in 0..<steps {
            let vStart = v
            let a1 = accel(at: vStart)
            let vMid = max(0.0, vStart + 0.5 * h * a1)
            let a2 = accel(at: vMid)
            var nextV = max(0.0, min(maximumSpeedMS, vStart + h * a2))
            if maintainActiveSpeedFloor && pWheel > 0 {
                if vStart < minimumSpeedMS {
                    // Bounded climb-start assist based on substep starting speed, capped at the 3.0 mph floor
                    // so active pedaling never stalls below 3 mph and never oscillates across the RK2 midpoint.
                    let assistAccel = min(1.2, max(0.35, (minimumSpeedMS - vStart) * 1.5))
                    let minAssistedV = min(minimumSpeedMS, vStart + h * assistAccel)
                    nextV = max(nextV, minAssistedV)
                } else {
                    nextV = max(minimumSpeedMS, nextV)
                }
            }
            v = nextV
        }

        return v
    }

    /// Exact physical road grade (`rise / run`) at which steady-state speed for `watts` equals `targetSpeedMS`.
    /// Solved analytically via `sin(theta) + Crr * cos(theta) = hypot(1, Crr) * sin(theta + atan(Crr))`.
    public static func gradeForSteadySpeed(
        watts: Double,
        targetSpeedMS: Double,
        riderWeightKg: Double = referenceRiderWeightKg
    ) -> Double {
        let p = (watts.isFinite && watts > 0) ? watts : 0.0
        let v = max(0.25, targetSpeedMS.isFinite ? targetSpeedMS : minimumSpeedMS)
        let mass = totalMassKg(riderWeightKg: riderWeightKg)
        let aeroK = 0.5 * airDensity * effectiveCdA(riderWeightKg: riderWeightKg)
        let fAvail = (drivetrainEfficiency * p) / v - aeroK * v * v
        let denom = mass * gravity * hypot(1.0, rollingResistanceCoefficient)
        let sinArg = max(-0.95, min(0.95, fAvail / denom))
        let theta = asin(sinArg) - atan(rollingResistanceCoefficient)
        return tan(theta)
    }

    /// Constrains a base course grade to avoid unrideable extremes for the rider's nominal power, weight, and drivetrain:
    /// - Climbs are capped only when steady-state speed would fall below `drivetrain.minCourseSpeedMS`
    ///   (>= 3.0 mph and >= 55 RPM in the lowest gear).
    /// - Descents are capped only when steady-state speed would exceed `drivetrain.maxCourseSpeedMS`
    ///   (<= 105 RPM in the highest gear).
    /// Base grades that already fall inside comfortable speed/cadence limits are returned unchanged.
    public static func constrainedCourseGrade(
        baseGrade: Double,
        nominalWatts: Double,
        riderWeightKg: Double = referenceRiderWeightKg,
        drivetrain: DrivetrainPreset = .road
    ) -> Double {
        let g = baseGrade.isFinite ? baseGrade : 0.0
        let p = max(30.0, nominalWatts.isFinite ? nominalWatts : 30.0)
        if g > 0 {
            let maxRideable = max(0.0, gradeForSteadySpeed(watts: p, targetSpeedMS: drivetrain.minCourseSpeedMS, riderWeightKg: riderWeightKg))
            return min(g, maxRideable)
        } else if g < 0 {
            let steepestDescent = min(0.0, gradeForSteadySpeed(watts: p, targetSpeedMS: drivetrain.maxCourseSpeedMS, riderWeightKg: riderWeightKg))
            return max(g, steepestDescent)
        }
        return 0.0
    }
}
