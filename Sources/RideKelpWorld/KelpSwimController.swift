import Foundation
import simd
import RideWorld

/// Immutable per-frame 3D underwater swim telemetry snapshot passed to the renderer and HUD.
package struct KelpSwimRenderState: Sendable, Equatable {
    package var isInitialized: Bool
    /// Manta ray 3D position in toroidal ocean coordinates (XZ wrapped in `[-1600, +1600)`, `Y < 0`).
    package var worldPosition: SIMD3<Float>
    /// Horizontal yaw heading in radians (`0` = `-Z`, increasing turns RIGHT toward `+X`).
    package var headingRadians: Float
    /// Pilot-selected bank trim notch in `-3...3` (`-30°, -20°, -10°, 0°, +10°, +20°, +30°`).
    package var bankTrimNotch: Int
    /// Cumulative horizontal distance swum through Kelp World (meters).
    package var swimDistanceMeters: Double
    /// Positive depth below `seaSurfaceY = 0.0` (meters, `== -worldPosition.y`).
    package var depthMeters: Float
    /// Manta ray world Y coordinate (meters, identical to `worldPosition.y`).
    package var worldY: Float
    /// Current vertical climb/dive rate (m/s; positive = ascending, negative = diving).
    package var verticalSpeedMS: Float
    /// Active visual speed multiplier from ocean jet currents (`1.0` nominal, up to `~1.75` in currents).
    package var currentSpeedMultiplier: Float
    /// Normalized ocean jet current immersion `[0...1]`.
    package var currentIntensity: Float
    /// Active vertical current sign: `+1` hydrothermal vent updraft, `-1` cold downwelling, `0` none.
    package var activeVerticalCurrent: Int
    /// Smoothly eased bank/roll angle in radians (`+` bank right, `-` bank left).
    package var bankAngle: Float
    /// Swim pitch angle in radians (`+` nose up, `-` nose down).
    package var pitchAngle: Float
    /// Hydrodynamic shear deflection intensity `[0...1]` when gliding near solid obstacles/seabed.
    package var shearIntensity: Float
    /// Signed direction of shear push (`-1` pushed left, `+1` pushed right, `0` none).
    package var shearDirection: Float
    /// Live vertical clearance above the local seabed (meters).
    package var seabedClearanceMeters: Float

    package init(
        isInitialized: Bool,
        worldPosition: SIMD3<Float>,
        headingRadians: Float,
        bankTrimNotch: Int,
        swimDistanceMeters: Double,
        depthMeters: Float,
        worldY: Float,
        verticalSpeedMS: Float,
        currentSpeedMultiplier: Float,
        currentIntensity: Float,
        activeVerticalCurrent: Int,
        bankAngle: Float,
        pitchAngle: Float,
        shearIntensity: Float,
        shearDirection: Float,
        seabedClearanceMeters: Float
    ) {
        self.isInitialized = isInitialized
        self.worldPosition = worldPosition
        self.headingRadians = headingRadians
        self.bankTrimNotch = bankTrimNotch
        self.swimDistanceMeters = swimDistanceMeters
        self.depthMeters = depthMeters
        self.worldY = worldY
        self.verticalSpeedMS = verticalSpeedMS
        self.currentSpeedMultiplier = currentSpeedMultiplier
        self.currentIntensity = currentIntensity
        self.activeVerticalCurrent = activeVerticalCurrent
        self.bankAngle = bankAngle
        self.pitchAngle = pitchAngle
        self.shearIntensity = shearIntensity
        self.shearDirection = shearDirection
        self.seabedClearanceMeters = seabedClearanceMeters
    }

    package var targetBankDegrees: Float {
        Float(bankTrimNotch) * KelpSwimController.bankDegreesPerNotch
    }

    package static let `default`: KelpSwimRenderState = KelpSwimRenderState(
        isInitialized: false,
        worldPosition: SIMD3<Float>(0, KelpOceanField.defaultSpawnY, 0),
        headingRadians: 0.0,
        bankTrimNotch: 0,
        swimDistanceMeters: 0.0,
        depthMeters: -KelpOceanField.defaultSpawnY,
        worldY: KelpOceanField.defaultSpawnY,
        verticalSpeedMS: 0.0,
        currentSpeedMultiplier: 1.0,
        currentIntensity: 0.0,
        activeVerticalCurrent: 0,
        bankAngle: 0.0,
        pitchAngle: 0.0,
        shearIntensity: 0.0,
        shearDirection: 0.0,
        seabedClearanceMeters: 16.0
    )
}

/// Open-3D toroidal underwater swim physics controller for Kelp World's giant manta ray.
/// Shares Sky Islands' tap-to-set bank trim & cadence-curve control model while scaling vertical
/// responsiveness (`0.45×`) for shallow-to-trench ocean depths and enforcing displacement-bounded clearance.
package struct KelpSwimController: Sendable {
    package static let minBankTrimNotch: Int = -3
    package static let maxBankTrimNotch: Int = 3
    package static let bankDegreesPerNotch: Float = 10.0
    /// Coordinated turn rate scale (`yawRate = turnRateScale * tan(bankAngle)`), tuned for agile 6 m manta turns.
    package static let turnRateScale: Float = 0.215
    /// Exponential smoothing time constant (seconds) for live cadence input.
    package static let cadenceSmoothingTauSeconds: Double = 0.40
    /// Hydrodynamic vertical rate multiplier over Sky Islands' `Free3DCadenceCurve` for controllable reef-to-trench depth.
    package static let hydrodynamicVerticalScale: Float = 0.45
    /// Maximum spatial displacement allowed per integration substep (meters) to prevent obstacle tunnelling.
    package static let maxStepDisplacementMeters: Float = 0.45
    /// Manta wingspan & body clearance dimensions (meters).
    package static let mantaHalfWingspanMeters: Float = 3.0
    package static let mantaClearanceWingRadius: Float = 3.5
    package static let mantaBodyHalfThickness: Float = 0.45
    package static let mantaBodyHalfLength: Float = 1.9
    package static let mantaMaxWingbeatTipAmp: Float = 0.85

    package private(set) var worldPosition: SIMD3<Float> = SIMD3<Float>(0, KelpOceanField.defaultSpawnY, 0)
    package private(set) var headingRadians: Float = 0.0
    package private(set) var bankTrimNotch: Int = 0
    package private(set) var swimDistanceMeters: Double = 0.0
    package private(set) var filteredTargetBank: Float = 0.0
    package private(set) var bankAngle: Float = 0.0
    package private(set) var bankVelocity: Float = 0.0
    package private(set) var pitchAngle: Float = 0.0
    package private(set) var smoothedCadenceClimbMS: Float = 0.0
    package private(set) var verticalVelocity: Float = 0.0
    package private(set) var currentSpeedMultiplier: Float = 1.0
    package private(set) var currentIntensity: Float = 0.0
    package private(set) var activeVerticalCurrent: Int = 0
    package private(set) var shearIntensity: Float = 0.0
    package private(set) var shearDirection: Float = 0.0
    package private(set) var lastSeabedClearanceMeters: Float = 16.0

    package init() {}

    @inline(__always)
    package static func clampedBankTrimNotch(_ notch: Int) -> Int {
        max(minBankTrimNotch, min(maxBankTrimNotch, notch))
    }

    @inline(__always)
    package static func targetBankAngleRadians(forNotch notch: Int) -> Float {
        Float(clampedBankTrimNotch(notch)) * (bankDegreesPerNotch * .pi / 180.0)
    }

    @inline(__always)
    package static func forwardVector(forHeading headingRadians: Float) -> SIMD3<Float> {
        SIMD3<Float>(sin(headingRadians), 0.0, -cos(headingRadians))
    }

    @inline(__always)
    package static func rightVector(forHeading headingRadians: Float) -> SIMD3<Float> {
        SIMD3<Float>(cos(headingRadians), 0.0, sin(headingRadians))
    }

    @inline(__always)
    package static func normalizeAngle(_ radians: Float) -> Float {
        guard radians.isFinite else { return 0.0 }
        let twoPi = Float.pi * 2.0
        var r = (radians + .pi).truncatingRemainder(dividingBy: twoPi)
        if r < 0.0 { r += twoPi }
        if r >= twoPi { r -= twoPi }
        return r - .pi
    }

    /// Dynamic bank-, pitch-, and stroke-aware vertical half-extent enclosing the manta's body and wingtips.
    @inline(__always)
    package static func verticalHalfExtent(
        bankAngle: Float,
        pitchAngle: Float,
        wingbeatTipAmp: Float = mantaMaxWingbeatTipAmp
    ) -> Float {
        let safeBank = bankAngle.isFinite ? abs(bankAngle) : 0.0
        let safePitch = pitchAngle.isFinite ? abs(pitchAngle) : 0.0
        let safeAmp = wingbeatTipAmp.isFinite ? max(0.0, min(mantaMaxWingbeatTipAmp, wingbeatTipAmp)) : mantaMaxWingbeatTipAmp
        return mantaBodyHalfThickness
            + mantaHalfWingspanMeters * sin(safeBank)
            + mantaBodyHalfLength * sin(safePitch)
            + safeAmp
    }

    /// Dynamic maximum swim Y keeping even the banked, pitching, flapping dorsal wingtip strictly submerged (`<= -0.5 m`).
    @inline(__always)
    package static func maxSwimY(
        bankAngle: Float,
        pitchAngle: Float,
        wingbeatTipAmp: Float = mantaMaxWingbeatTipAmp
    ) -> Float {
        KelpOceanField.surfaceWaveMinY - verticalHalfExtent(
            bankAngle: bankAngle,
            pitchAngle: pitchAngle,
            wingbeatTipAmp: wingbeatTipAmp
        )
    }

    /// Hydrodynamically scaled cadence-to-vertical-rate curve (m/s) sharing Sky Islands' exact deadband & standing trigger.
    package static func cadenceClimbRateMS(
        cadenceRPM: Double,
        powerWatts: Double,
        ftpWatts: Double,
        preferredCadenceRPM: Double,
        standingThresholdRPM: Double
    ) -> Float {
        let raw = Free3DCadenceCurve.cadenceClimbRateMS(
            cadenceRPM: cadenceRPM,
            powerWatts: powerWatts,
            ftpWatts: ftpWatts,
            preferredCadenceRPM: preferredCadenceRPM,
            standingThresholdRPM: standingThresholdRPM
        )
        return raw * hydrodynamicVerticalScale
    }

    /// Effort-responsive visual underwater swim speed (m/s) that never alters ERG watts or Soft-ERG course distance.
    @inline(__always)
    package static func kelpSwimSpeedMS(
        roadSpeedMS: Float,
        workoutEffort: Float,
        transitionSwell: Float = 0.0
    ) -> Float {
        guard roadSpeedMS.isFinite && roadSpeedMS > 0.05 else { return 0.0 }
        let e = max(0.0, min(1.0, workoutEffort.isFinite ? workoutEffort : 0.0))
        let s = max(0.0, min(1.0, transitionSwell.isFinite ? transitionSwell : 0.0))
        let coastBlend = min(1.0, roadSpeedMS / 4.0)
        let effortCruise: Float = 6.5 + 5.3 * e + 0.8 * s
        return max(0.0, (effortCruise * 0.82 + roadSpeedMS * 0.18) * coastBlend)
    }

    package mutating func setBankTrimNotch(_ notch: Int) {
        bankTrimNotch = Self.clampedBankTrimNotch(notch)
    }

    package mutating func resetBank() {
        bankTrimNotch = 0
        filteredTargetBank = 0.0
        bankAngle = 0.0
        bankVelocity = 0.0
    }

    package mutating func resetCadenceSmoothing() {
        smoothedCadenceClimbMS = 0.0
    }

    /// Resets swim state into open, verified-clear water inside `[seabed + clearance, maxSwimY]`.
    package mutating func reset(
        field: KelpOceanField,
        startXZ: SIMD2<Float> = .zero,
        headingRadians initialHeading: Float = 0.0,
        initialY: Float = KelpOceanField.defaultSpawnY
    ) {
        headingRadians = Self.normalizeAngle(initialHeading)
        resetBank()
        swimDistanceMeters = 0.0
        pitchAngle = 0.0
        smoothedCadenceClimbMS = 0.0
        verticalVelocity = 0.0
        currentSpeedMultiplier = 1.0
        currentIntensity = 0.0
        activeVerticalCurrent = 0
        shearIntensity = 0.0
        shearDirection = 0.0

        var spawnXZ = KelpOceanField.wrapXZ(startXZ)
        let fwd3 = Self.forwardVector(forHeading: headingRadians)
        let right3 = Self.rightVector(forHeading: headingRadians)
        let fwd2 = SIMD2<Float>(fwd3.x, fwd3.z)
        let right2 = SIMD2<Float>(right3.x, right3.z)

        let vHalf = Self.verticalHalfExtent(bankAngle: 0.0, pitchAngle: 0.0)
        var floorY = field.conservativeFloorY(atWorldXZ: spawnXZ, wingRadius: Self.mantaClearanceWingRadius, forwardXZ: fwd2, rightXZ: right2)
        let minAllowedY = max(KelpOceanField.abyssFloorY, floorY + vHalf + 0.5)
        let maxAllowedY = Self.maxSwimY(bankAngle: 0.0, pitchAngle: 0.0)
        let desiredY = initialY.isFinite ? initialY : KelpOceanField.defaultSpawnY
        var clampedY = max(minAllowedY, min(maxAllowedY, desiredY))

        // Guarantee spawn is strictly clear of freestanding arches and volcanic chimneys
        for _ in 0..<6 {
            let pos = SIMD3<Float>(spawnXZ.x, clampedY, spawnXZ.y)
            let obs = field.evaluateSolidObstacleClearance(at: pos, queryRadius: Self.mantaClearanceWingRadius + 0.6)
            guard obs.signedClearance < 0.25 else { break }
            let push = obs.outwardNormal * (0.45 - obs.signedClearance)
            spawnXZ = KelpOceanField.wrapXZ(spawnXZ + SIMD2<Float>(push.x, push.z))
            floorY = field.conservativeFloorY(atWorldXZ: spawnXZ, wingRadius: Self.mantaClearanceWingRadius, forwardXZ: fwd2, rightXZ: right2)
            let minY = max(KelpOceanField.abyssFloorY, floorY + vHalf + 0.5)
            clampedY = max(minY, min(maxAllowedY, clampedY + push.y))
        }

        worldPosition = SIMD3<Float>(spawnXZ.x, clampedY, spawnXZ.y)
        lastSeabedClearanceMeters = max(0.0, clampedY - floorY)
    }

    package func makeRenderState() -> KelpSwimRenderState {
        KelpSwimRenderState(
            isInitialized: true,
            worldPosition: worldPosition,
            headingRadians: headingRadians,
            bankTrimNotch: bankTrimNotch,
            swimDistanceMeters: swimDistanceMeters,
            depthMeters: max(0.0, -worldPosition.y),
            worldY: worldPosition.y,
            verticalSpeedMS: verticalVelocity,
            currentSpeedMultiplier: currentSpeedMultiplier,
            currentIntensity: currentIntensity,
            activeVerticalCurrent: activeVerticalCurrent,
            bankAngle: bankAngle,
            pitchAngle: pitchAngle,
            shearIntensity: shearIntensity,
            shearDirection: shearDirection,
            seabedClearanceMeters: lastSeabedClearanceMeters
        )
    }

    /// Advances underwater swim physics by `dt` seconds using both time-bounded (`<= 0.05 s`)
    /// and displacement-bounded (`<= 0.45 m`) substeps so accelerated playback never tunnels.
    package mutating func step(
        dt: Float,
        baseForwardSpeedMS: Float,
        bankTrimNotch overrideNotch: Int? = nil,
        isPaused: Bool,
        field: KelpOceanField,
        cadenceRPM: Double? = nil,
        powerWatts: Double = 0.0,
        ftpWatts: Double = 260.0,
        preferredCadenceRPM: Double = 85.0,
        standingThresholdRPM: Double = 65.0
    ) {
        if let overrideNotch {
            bankTrimNotch = Self.clampedBankTrimNotch(overrideNotch)
        }
        var remaining = max(0.0, min(4.0, dt.isFinite ? dt : 0.0))
        if isPaused {
            smoothedCadenceClimbMS = 0.0
            let fwd3 = Self.forwardVector(forHeading: headingRadians)
            let right3 = Self.rightVector(forHeading: headingRadians)
            let floorY = field.conservativeFloorY(
                atWorldXZ: SIMD2<Float>(worldPosition.x, worldPosition.z),
                wingRadius: Self.mantaClearanceWingRadius,
                forwardXZ: SIMD2<Float>(fwd3.x, fwd3.z),
                rightXZ: SIMD2<Float>(right3.x, right3.z)
            )
            lastSeabedClearanceMeters = max(0.0, worldPosition.y - floorY)
            return
        }
        guard remaining > 0 else { return }

        let safeBaseSpeed = max(0.0, baseForwardSpeedMS.isFinite ? baseForwardSpeedMS : 0.0)
        while remaining > 1e-6 {
            let estSpeed = max(1.0, hypot(safeBaseSpeed * currentSpeedMultiplier, abs(verticalVelocity) + 5.0))
            let dispStep = Self.maxStepDisplacementMeters / estSpeed
            let h = min(0.05, min(dispStep, remaining))
            stepSubstep(
                dt: h,
                baseForwardSpeedMS: safeBaseSpeed,
                field: field,
                cadenceRPM: cadenceRPM,
                powerWatts: powerWatts,
                ftpWatts: ftpWatts,
                preferredCadenceRPM: preferredCadenceRPM,
                standingThresholdRPM: standingThresholdRPM
            )
            remaining -= h
        }
    }

    private mutating func stepSubstep(
        dt clampedDt: Float,
        baseForwardSpeedMS: Float,
        field: KelpOceanField,
        cadenceRPM: Double?,
        powerWatts: Double,
        ftpWatts: Double,
        preferredCadenceRPM: Double,
        standingThresholdRPM: Double
    ) {
        // 0. Ocean Jet Currents: accelerate visual swim speed smoothly without altering ERG or workout timers
        let jetEval = field.evaluateJetCurrent(at: worldPosition)
        let jetRate: Float = jetEval.speedMultiplier > currentSpeedMultiplier ? 2.8 : 1.35
        currentSpeedMultiplier += (jetEval.speedMultiplier - currentSpeedMultiplier) * (1.0 - exp(-clampedDt * jetRate))
        currentIntensity += (jetEval.intensity - currentIntensity) * (1.0 - exp(-clampedDt * 4.0))
        if jetEval.intensity < 1e-4 && currentIntensity < 1e-4 { currentIntensity = 0.0 }

        let effectiveSpeed = baseForwardSpeedMS * currentSpeedMultiplier

        // 1. Cascaded 1st-order filter + 2nd-order critically-damped roll spring (silky S-curve bank onset, zero overshoot)
        let maxBankRad: Float = 0.56
        let trimTargetBank = Self.targetBankAngleRadians(forNotch: bankTrimNotch)
        let desiredTargetBank = max(-maxBankRad, min(maxBankRad, trimTargetBank + shearDirection * 0.08))
        let targetFilterAlpha = 1.0 - exp(-clampedDt * 5.5)
        filteredTargetBank += (desiredTargetBank - filteredTargetBank) * targetFilterAlpha
        if abs(desiredTargetBank) < 1e-5 && abs(filteredTargetBank) < 1e-5 {
            filteredTargetBank = 0.0
        }

        let bankOmega: Float = 7.5
        let bankX0 = bankAngle - filteredTargetBank
        let bankDecay = exp(-clampedDt * bankOmega)
        let bankB = bankVelocity + bankOmega * bankX0
        let unclampedBank = filteredTargetBank + (bankX0 + bankB * clampedDt) * bankDecay
        bankVelocity = (bankVelocity - bankOmega * bankB * clampedDt) * bankDecay
        if unclampedBank > maxBankRad {
            bankAngle = maxBankRad
            if bankVelocity > 0 { bankVelocity = 0.0 }
        } else if unclampedBank < -maxBankRad {
            bankAngle = -maxBankRad
            if bankVelocity < 0 { bankVelocity = 0.0 }
        } else {
            bankAngle = unclampedBank
        }
        if abs(desiredTargetBank) < 1e-5 && abs(filteredTargetBank) < 1e-5 && abs(bankAngle) < 1e-5 && abs(bankVelocity) < 1e-5 {
            bankAngle = 0.0
            bankVelocity = 0.0
        }

        // 2. Coordinated bank-to-turn yaw & midpoint horizontal integration
        let speedTurnScale = min(1.0, effectiveSpeed / 2.2)
        let yawRate = Self.turnRateScale * tan(bankAngle) * speedTurnScale
        let midHeading = Self.normalizeAngle(headingRadians + 0.5 * yawRate * clampedDt)
        headingRadians = Self.normalizeAngle(headingRadians + yawRate * clampedDt)

        let fwd = Self.forwardVector(forHeading: midHeading)
        let right = Self.rightVector(forHeading: midHeading)
        let fwd2 = SIMD2<Float>(fwd.x, fwd.z)
        let right2 = SIMD2<Float>(right.x, right.z)
        let moveDist = effectiveSpeed * clampedDt
        var nextXZ = KelpOceanField.wrapXZ(SIMD2<Float>(
            worldPosition.x + fwd.x * moveDist,
            worldPosition.z + fwd.z * moveDist
        ))
        swimDistanceMeters += Double(moveDist)

        // 3. Hydrothermal updrafts + cold downwellings + hydrodynamically scaled cadence climb/dive drive
        let vertCurrentEval = field.evaluateVerticalCurrent(at: worldPosition)
        activeVerticalCurrent = vertCurrentEval.activeKind

        let cadenceClimbMS: Float
        if let rawCadence = cadenceRPM, rawCadence.isFinite {
            let clampedCadence = max(0.0, min(200.0, rawCadence))
            let rawRate = Self.cadenceClimbRateMS(
                cadenceRPM: clampedCadence,
                powerWatts: powerWatts,
                ftpWatts: ftpWatts,
                preferredCadenceRPM: preferredCadenceRPM,
                standingThresholdRPM: standingThresholdRPM
            )
            let alpha = Float(1.0 - exp(-Double(clampedDt) / Self.cadenceSmoothingTauSeconds))
            smoothedCadenceClimbMS += (rawRate - smoothedCadenceClimbMS) * alpha
            if abs(rawRate) < 1e-4 && abs(smoothedCadenceClimbMS) < 1e-4 {
                smoothedCadenceClimbMS = 0.0
            }
            cadenceClimbMS = smoothedCadenceClimbMS
        } else {
            smoothedCadenceClimbMS = 0.0
            cadenceClimbMS = 0.0
        }

        // 4. Seabed floor + forward slope lookahead + arch tunnel awareness + dynamic surface ceiling
        let vHalf = Self.verticalHalfExtent(bankAngle: bankAngle, pitchAngle: pitchAngle)
        let obsAtCand = field.evaluateSolidObstacleClearance(
            at: SIMD3<Float>(nextXZ.x, worldPosition.y, nextXZ.y),
            queryRadius: Self.mantaClearanceWingRadius
        )
        let curFloorY = field.conservativeFloorY(
            atWorldXZ: nextXZ,
            wingRadius: Self.mantaClearanceWingRadius,
            forwardXZ: fwd2,
            rightXZ: right2
        )
        var aheadFloorY = curFloorY
        var lookDistNearest: Float = 28.0
        for ld: Float in [4.0, 10.0, 18.0, 28.0] {
            let probeXZ = KelpOceanField.wrapXZ(nextXZ + fwd2 * ld)
            let py = field.conservativeFloorY(
                atWorldXZ: probeXZ,
                wingRadius: Self.mantaClearanceWingRadius,
                forwardXZ: fwd2,
                rightXZ: right2
            )
            if py > aheadFloorY {
                aheadFloorY = py
                lookDistNearest = min(lookDistNearest, ld)
            }
        }

        let hardFloorY = max(KelpOceanField.abyssFloorY, curFloorY + vHalf + 0.35)
        let surfaceMaxY = Self.maxSwimY(bankAngle: bankAngle, pitchAngle: pitchAngle)
        let archCeilLimitY: Float = obsAtCand.archCeilingY.map { $0 - vHalf - 0.55 } ?? surfaceMaxY
        let effectiveMaxY = min(surfaceMaxY, archCeilLimitY)
        let heightAboveFloor = worldPosition.y - hardFloorY
        let distBelowCeiling = effectiveMaxY - worldPosition.y

        var targetVertVel: Float = vertCurrentEval.verticalSpeedMS + cadenceClimbMS
        if distBelowCeiling < 5.0 && targetVertVel > 0.0 {
            let ceilFrac = max(0.0, min(1.0, distBelowCeiling / 5.0))
            targetVertVel *= ceilFrac * ceilFrac
        }
        // Reduce ground-effect cushion inside arch tunnels so floor lift never pushes manta upward into an arch lintel
        let floorCushionBand: Float = obsAtCand.insideArchTunnel ? 2.5 : 5.5
        if heightAboveFloor < floorCushionBand && targetVertVel < 0.0 {
            let floorFrac = max(0.0, min(1.0, heightAboveFloor / floorCushionBand))
            targetVertVel *= floorFrac * floorFrac
        }
        // Smooth ridge-lift over rising reef slopes ahead (capped cleanly below any overhead arch lintel)
        let aheadClearance = (worldPosition.y - vHalf) - aheadFloorY
        var shearPeak: Float = 0.0
        var shearSigned: Float = 0.0
        if aheadClearance < 4.5 && effectiveSpeed > 0.5 && !obsAtCand.insideArchTunnel {
            let neededClimb = max(0.0, (aheadFloorY + vHalf + 1.8) - worldPosition.y)
            let timeToContact = max(0.7, lookDistNearest / max(3.0, effectiveSpeed))
            let liftRate = min(6.0, neededClimb / timeToContact)
            if liftRate > targetVertVel {
                targetVertVel = liftRate
            }
            shearPeak = max(shearPeak, max(0.0, min(1.0, (4.5 - max(0.0, aheadClearance)) / 4.5)) * 0.45)
        }
        if abs(targetVertVel) < 0.03 {
            targetVertVel = 0.0
        }

        let hasVertDrive = abs(cadenceClimbMS) > 0.05 || abs(vertCurrentEval.verticalSpeedMS) > 0.1
        let vertResponse: Float = hasVertDrive ? 3.2 : 2.2
        verticalVelocity += (targetVertVel - verticalVelocity) * (1.0 - exp(-clampedDt * vertResponse))

        var nextY = worldPosition.y + verticalVelocity * clampedDt

        // 5. Hydrodynamic Solid-Obstacle Deflection (freestanding reef arch pillars/lintels + volcanic chimneys)
        //    Includes soft boundary shear (10 m envelope) + hard swept/multi-probe clearance for wingspan AND whip tail!
        let softMargin: Float = 10.0
        let obsSoft = field.evaluateSolidObstacleClearance(
            at: SIMD3<Float>(nextXZ.x, nextY, nextXZ.y),
            queryRadius: Self.mantaClearanceWingRadius
        )
        if obsSoft.signedClearance < softMargin {
            let prox = max(0.0, min(1.0, (softMargin - max(0.0, obsSoft.signedClearance)) / softMargin))
            let smoothProx = prox * prox * (3.0 - 2.0 * prox)
            let outN = obsSoft.outwardNormal
            let horizN = SIMD2<Float>(outN.x, outN.z)
            let horizLen = simd_length(horizN)
            if obsSoft.isOverheadLintel && outN.y < -0.35 {
                // Smooth downward glide-under deflection beneath an overhead arch lintel
                if verticalVelocity > -1.5 {
                    let downPush = -(2.8 + effectiveSpeed * 0.35) * smoothProx
                    verticalVelocity += (downPush - verticalVelocity) * (1.0 - exp(-clampedDt * 8.0))
                    nextY = min(nextY, worldPosition.y + verticalVelocity * clampedDt)
                }
                shearPeak = max(shearPeak, smoothProx * 0.75)
            } else if horizLen > 0.25 {
                let pushDir = horizN / horizLen
                let pushSign: Float = simd_dot(pushDir, right2) >= 0.0 ? 1.0 : -1.0
                var pushV = pushDir * ((6.5 + effectiveSpeed * 1.10) * smoothProx)
                // Bound opposing back-push so head-on chimney/pillar approach slides smoothly around without freezing!
                let back = simd_dot(pushV, fwd2)
                let backCap = -0.60 * effectiveSpeed
                if back < backCap {
                    pushV += fwd2 * (backCap - back)
                }
                nextXZ = KelpOceanField.wrapXZ(nextXZ + pushV * clampedDt)
                let headOn = -simd_dot(fwd2, pushDir)
                if headOn > 0.02 && effectiveSpeed > 0.5 {
                    headingRadians = Self.normalizeAngle(headingRadians + pushSign * (0.48 + 0.55 * headOn) * smoothProx * clampedDt)
                }
                if smoothProx > shearPeak {
                    shearPeak = smoothProx
                    shearSigned = pushSign * smoothProx
                }
            }
        }

        // Hard multi-probe + pitched whip-tail projection (continuous 3D capsule SDF prevents any wingtip/tail intrusion with zero boundary snap!)
        let hardQueryRadius = max(Self.mantaClearanceWingRadius + 0.20, vHalf + 0.25)
        let postDeflectFwd = Self.forwardVector(forHeading: headingRadians)
        let postDeflectFwd2 = SIMD2<Float>(postDeflectFwd.x, postDeflectFwd.z)
        let cosPitch = cos(pitchAngle)
        let sinPitch = sin(pitchAngle)
        for _ in 0..<3 {
            let centerPos = SIMD3<Float>(nextXZ.x, nextY, nextXZ.y)
            let obsCenter = field.evaluateSolidObstacleClearance(at: centerPos, queryRadius: hardQueryRadius)
            if obsCenter.signedClearance < 0.0 {
                let corr = obsCenter.outwardNormal * (-obsCenter.signedClearance + 0.08)
                nextXZ = KelpOceanField.wrapXZ(nextXZ + SIMD2<Float>(corr.x, corr.z))
                nextY += corr.y
                if obsCenter.outwardNormal.y < -0.35 {
                    verticalVelocity = min(0.0, verticalVelocity)
                } else if obsCenter.outwardNormal.y > 0.35 {
                    verticalVelocity = max(0.0, verticalVelocity)
                }
                shearPeak = max(shearPeak, 0.85)
                continue
            }
            // Trailing whip-tail probes along pitched aft axis (mid-tail 2.4 m and tip 4.2 m aft, radius 0.68 m)
            var hitTail = false
            for aftDist: Float in [2.4, 4.2] {
                let tailXZ = KelpOceanField.wrapXZ(nextXZ - postDeflectFwd2 * (aftDist * cosPitch))
                let tailY = nextY - aftDist * sinPitch
                let obsTail = field.evaluateSolidObstacleClearance(
                    at: SIMD3<Float>(tailXZ.x, tailY, tailXZ.y),
                    queryRadius: 0.68
                )
                if obsTail.signedClearance < 0.0 {
                    let corr = obsTail.outwardNormal * (-obsTail.signedClearance + 0.06)
                    nextXZ = KelpOceanField.wrapXZ(nextXZ + SIMD2<Float>(corr.x, corr.z))
                    nextY += corr.y
                    hitTail = true
                    break
                }
            }
            if hitTail { continue }
            break
        }

        // Priority constraint resolution: vertical bounds (re-sampled at final `nextXZ`).
        // Arch lintel clearance is already enforced continuously by the 3D capsule projection above;
        // positional clamping applies strictly to the sea surface ceiling and seabed floor so entering
        // an arch footprint never causes a discontinuous downward snap!
        let finalCurFwd = Self.forwardVector(forHeading: headingRadians)
        let finalCurRight = Self.rightVector(forHeading: headingRadians)
        let finalFloorY = field.conservativeFloorY(
            atWorldXZ: nextXZ,
            wingRadius: Self.mantaClearanceWingRadius,
            forwardXZ: SIMD2<Float>(finalCurFwd.x, finalCurFwd.z),
            rightXZ: SIMD2<Float>(finalCurRight.x, finalCurRight.z)
        )
        let prePitchHardFloorY = max(KelpOceanField.abyssFloorY, finalFloorY + vHalf + 0.35)
        if nextY < prePitchHardFloorY {
            nextY = prePitchHardFloorY
            verticalVelocity = max(0.0, verticalVelocity)
            shearPeak = max(shearPeak, 0.35)
        }
        if nextY > surfaceMaxY {
            nextY = surfaceMaxY
            verticalVelocity = min(0.0, verticalVelocity)
        }

        // Smooth pitch angle driven by swim path angle
        let desiredPitch: Float = effectiveSpeed > 0.5
            ? max(-0.34, min(0.36, atan2(verticalVelocity, max(3.5, effectiveSpeed))))
            : 0.0
        pitchAngle += (desiredPitch - pitchAngle) * (1.0 - exp(-clampedDt * 4.5))

        // Re-enforce dynamic surface ceiling AND seabed floor after pitch update
        let finalVHalf = Self.verticalHalfExtent(bankAngle: bankAngle, pitchAngle: pitchAngle)
        let finalMaxY = KelpOceanField.surfaceWaveMinY - finalVHalf
        let finalHardFloorY = max(KelpOceanField.abyssFloorY, finalFloorY + finalVHalf + 0.35)
        if nextY > finalMaxY {
            nextY = finalMaxY
            verticalVelocity = min(0.0, verticalVelocity)
        }
        if nextY < finalHardFloorY {
            nextY = finalHardFloorY
            verticalVelocity = max(0.0, verticalVelocity)
        }

        let shearAlpha = 1.0 - exp(-clampedDt * 6.0)
        shearIntensity += (shearPeak - shearIntensity) * shearAlpha
        if shearIntensity < 1e-4 && shearPeak < 1e-4 { shearIntensity = 0.0 }
        shearDirection += (shearSigned - shearDirection) * shearAlpha
        if abs(shearDirection) < 1e-4 && abs(shearSigned) < 1e-4 { shearDirection = 0.0 }

        worldPosition = SIMD3<Float>(nextXZ.x, nextY, nextXZ.y)
        lastSeabedClearanceMeters = max(0.0, nextY - finalFloorY)
    }
}
