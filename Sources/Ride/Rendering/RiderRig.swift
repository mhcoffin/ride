import Foundation
import simd

/// Snapshot of the cyclist's biomechanical pose & lean for a single rendered frame.
public struct RiderPoseState: Sendable {
    /// Crank rotation angle in radians (0 = right crank at 12 o'clock TDC, pi/2 = 3 o'clock forward power stroke).
    public var crankAngle: Float
    /// Wheel spin angle in radians.
    public var wheelAngle: Float
    /// 0.0 = seated in saddle, 1.0 = standing out of saddle (cadence below configured standing threshold).
    public var standAmount: Float
    /// 0.0 = clipped in and riding, 1.0 = stopped and unclipped with right foot planted on the road.
    public var unclipAmount: Float
    /// Curve lean angle in radians (+ = lean right into right turn, - = lean left into left turn).
    public var curveLean: Float
    /// Cadence-synchronized bike rock in radians (bike tilts opposite the pushing foot).
    public var cadenceLean: Float
    /// Gentle resting lean toward the planted right foot when stopped and unclipped.
    public var unclipLean: Float
    /// Combined bike roll angle relative to road normal.
    public var totalBikeLean: Float { curveLean + cadenceLean + unclipLean }
    /// Subtle front-wheel / handlebar steer angle into curves (or relaxed turn when stopped).
    public var steerAngle: Float
    /// Normalized effort (%FTP) for subtle breathing and rock intensity.
    public var powerFraction: Float
    /// World visual clock (seconds) for subtle living idle breathing & head look-around while paused.
    public var idleTime: Float
    /// Smoothed user-controlled rider glance yaw in radians (- = look left, + = look right).
    public var lookYaw: Float

    public init(
        crankAngle: Float = 0,
        wheelAngle: Float = 0,
        standAmount: Float = 0,
        unclipAmount: Float = 0,
        curveLean: Float = 0,
        cadenceLean: Float = 0,
        unclipLean: Float = 0,
        steerAngle: Float = 0,
        powerFraction: Float = 0.75,
        idleTime: Float = 0,
        lookYaw: Float = 0
    ) {
        self.crankAngle = crankAngle
        self.wheelAngle = wheelAngle
        self.standAmount = standAmount
        self.unclipAmount = unclipAmount
        self.curveLean = curveLean
        self.cadenceLean = cadenceLean
        self.unclipLean = unclipLean
        self.steerAngle = steerAngle
        self.powerFraction = powerFraction
        self.idleTime = idleTime
        self.lookYaw = lookYaw
    }
}

/// Integrates trainer cadence, road speed, curve banking, cadence-synced rock, standing & unclipping transitions
/// smoothly across frames with zero phase jumps when live RPM fluctuates.
public final class RiderAnimator {
    /// Default active pedaling cadence strictly below which the rider stands out of the saddle.
    public static let standingCadenceThresholdRPM: Double = 60.0
    public static let wheelRadiusMeters: Float = Float(CyclingPhysics.wheelRadiusMeters)

    public private(set) var crankAngle: Float = 0.9
    public private(set) var wheelAngle: Float = 0.0
    public private(set) var standAmount: Float = 0.0
    public private(set) var unclipAmount: Float = 0.0
    public private(set) var smoothedCurveLean: Float = 0.0
    public private(set) var smoothedLookYaw: Float = 0.0
    /// Internal cascade states for exact frame-rate-independent 3rd-order critically-damped glance motion
    /// (`v(t) = 0.5 * w^3 * t^2 * exp(-w*t) * delta`: smooth bell-shaped ease-in / ease-out rotation rate!).
    private var lookStage1: Float = 0.0
    private var lookStage2: Float = 0.0
    private var smoothedCadence: Double = 85.0

    public init() {}

    /// Advances kinematics by `dt` seconds using live trainer telemetry and road curvature.
    /// - Parameter curvature: Signed horizontal road curvature `1 / R` in rad/m (+ = right curve, - = left curve).
    public func step(
        dt: Float,
        cadenceRPM: Double,
        speedMS: Double,
        curvature: Float,
        powerFraction: Double,
        isPaused: Bool,
        visualTime: Float = 0.0,
        lookYawTarget: Float = 0.0,
        standingCadenceThresholdRPM: Double = RiderAnimator.standingCadenceThresholdRPM
    ) -> RiderPoseState {
        let clampedDt = max(0, min(0.1, dt))
        let safeCadence = isPaused ? 0.0 : max(0, min(200, cadenceRPM))
        let effectiveSpeed = isPaused ? 0.0 : max(0, speedMS)

        // Smooth minor single-packet sensor noise slightly while preserving immediate RPM response
        let cadBlend = 1.0 - exp(-Double(clampedDt) * 8.0)
        smoothedCadence += (safeCadence - smoothedCadence) * cadBlend

        if !isPaused {
            let revsPerSec = Float(safeCadence / 60.0)
            crankAngle += clampedDt * revsPerSec * (.pi * 2.0)
            crankAngle = crankAngle.truncatingRemainder(dividingBy: .pi * 2.0)
            if crankAngle < 0 { crankAngle += .pi * 2.0 }

            let wheelOmega = Float(effectiveSpeed) / Self.wheelRadiusMeters
            wheelAngle += clampedDt * wheelOmega
            wheelAngle = wheelAngle.truncatingRemainder(dividingBy: .pi * 2.0)
        }

        // Smoothly unclip right foot onto the tarmac when paused or coasted to a standstill
        let shouldUnclip = isPaused || (effectiveSpeed < 0.35 && safeCadence < 3.0)
        let unclipTarget: Float = shouldUnclip ? 1.0 : 0.0
        let unclipRate: Float = shouldUnclip ? 3.2 : 4.8
        unclipAmount += (unclipTarget - unclipAmount) * (1.0 - exp(-clampedDt * unclipRate))
        if abs(unclipAmount - unclipTarget) < 0.002 { unclipAmount = unclipTarget }

        // Stand out of the saddle at slow grinding cadences (0.5 < RPM < threshold) when not stopped
        let effectiveStandingThreshold = standingCadenceThresholdRPM.isFinite
            ? standingCadenceThresholdRPM
            : Self.standingCadenceThresholdRPM
        let shouldStand = !shouldUnclip && (safeCadence > 0.5 && safeCadence < effectiveStandingThreshold)
        let standTarget: Float = shouldStand ? 1.0 : 0.0
        let standRate: Float = shouldStand ? 3.8 : 3.2
        standAmount += (standTarget - standAmount) * (1.0 - exp(-clampedDt * standRate))
        if abs(standAmount - standTarget) < 0.002 { standAmount = standTarget }

        // Physically grounded curve banking: tan(theta) = v^2 * curvature / g (straightens cleanly when stopped!)
        let targetCurveLean = Self.computeCurveLean(curvature: curvature, speedMS: effectiveSpeed)
        smoothedCurveLean += (targetCurveLean - smoothedCurveLean) * (1.0 - exp(-clampedDt * 5.2))

        // Exact analytical 3rd-order critically-damped glance integrator:
        // Rotation rate starts tangentially at 0, accelerates smoothly to peak at t = 2/w (~0.17 s),
        // and decelerates smoothly back to 0 with zero overshoot and seamless mid-turn reversal!
        let clampedLookTarget = max(-1.15, min(1.15, lookYawTarget))
        let lookOmega: Float = 12.0
        let h = lookOmega * clampedDt
        let decay = exp(-h)
        let y1 = lookStage1 - clampedLookTarget
        let y2 = lookStage2 - clampedLookTarget
        let y3 = smoothedLookYaw - clampedLookTarget
        lookStage1 = clampedLookTarget + y1 * decay
        lookStage2 = clampedLookTarget + (y2 + y1 * h) * decay
        smoothedLookYaw = clampedLookTarget + (y3 + y2 * h + 0.5 * y1 * h * h) * decay
        if abs(smoothedLookYaw) < 0.0005 && abs(lookStage1) < 0.0005 && abs(lookStage2) < 0.0005 && abs(clampedLookTarget) < 0.0005 {
            lookStage1 = 0.0
            lookStage2 = 0.0
            smoothedLookYaw = 0.0
        }

        let unSmooth = unclipAmount * unclipAmount * (3.0 - 2.0 * unclipAmount)
        let unclipLean = unSmooth * 0.095 // gentle ~5.4 deg resting lean onto planted right foot

        let cadenceLean = Self.computeCadenceLean(
            crankAngle: crankAngle,
            cadenceRPM: safeCadence,
            standAmount: standAmount,
            powerFraction: Float(powerFraction)
        ) * (1.0 - unSmooth)

        let steer = smoothedCurveLean * 0.24 * (1.0 - unSmooth) + 0.08 * unSmooth

        return RiderPoseState(
            crankAngle: crankAngle,
            wheelAngle: wheelAngle,
            standAmount: standAmount,
            unclipAmount: unclipAmount,
            curveLean: smoothedCurveLean,
            cadenceLean: cadenceLean,
            unclipLean: unclipLean,
            steerAngle: steer,
            powerFraction: Float(powerFraction),
            idleTime: visualTime,
            lookYaw: smoothedLookYaw
        )
    }

    /// Computes an immediate deterministic pose (for headless snapshot renders).
    public static func snapPose(
        cadenceRPM: Double,
        speedMS: Double,
        curvature: Float,
        powerFraction: Double,
        crankAngle: Float = 1.15,
        wheelAngle: Float = 0.4,
        isPaused: Bool = false,
        visualTime: Float = 0.0,
        lookYaw: Float = 0.0,
        standingCadenceThresholdRPM: Double = RiderAnimator.standingCadenceThresholdRPM
    ) -> RiderPoseState {
        let unclip: Float = (isPaused || (speedMS < 0.35 && cadenceRPM < 3.0)) ? 1.0 : 0.0
        let effectiveSpeed = isPaused ? 0.0 : speedMS
        let effectiveCadence = isPaused ? 0.0 : cadenceRPM
        let effectiveStandingThreshold = standingCadenceThresholdRPM.isFinite
            ? standingCadenceThresholdRPM
            : Self.standingCadenceThresholdRPM
        let stand: Float = (unclip < 0.5 && effectiveCadence > 0.5 && effectiveCadence < effectiveStandingThreshold) ? 1.0 : 0.0
        let curveLean = computeCurveLean(curvature: curvature, speedMS: effectiveSpeed)
        let cadenceLean = computeCadenceLean(
            crankAngle: crankAngle,
            cadenceRPM: effectiveCadence,
            standAmount: stand,
            powerFraction: Float(powerFraction)
        ) * (1.0 - unclip)
        let unclipLean = unclip * 0.095
        let steer = curveLean * 0.24 * (1.0 - unclip) + 0.08 * unclip
        return RiderPoseState(
            crankAngle: crankAngle,
            wheelAngle: wheelAngle,
            standAmount: stand,
            unclipAmount: unclip,
            curveLean: curveLean,
            cadenceLean: cadenceLean,
            unclipLean: unclipLean,
            steerAngle: steer,
            powerFraction: Float(powerFraction),
            idleTime: visualTime,
            lookYaw: max(-1.15, min(1.15, lookYaw))
        )
    }

    /// Physically grounded bicycle cornering lean angle:
    /// `atan((v^2 / (g * R)) * clarityScale) = atan((v^2 * curvature / 9.81) * 1.35)`
    /// Depends quadratically on forward speed and inversely on curve radius `R = 1 / |curvature|`,
    /// staying nearly upright at low speeds and banking naturally on fast descents.
    public static func computeCurveLean(curvature: Float, speedMS: Double) -> Float {
        let v = Float(max(0.0, speedMS))
        let g: Float = 9.81
        let lateralG = (v * v * curvature / g) * 1.35
        let lean = atan(lateralG)
        return max(-0.32, min(0.32, lean)) // capped at ~18.3 deg realistic road-tire grip limit
    }

    /// Bike subtly rocks opposite each pedal downstroke:
    /// right downstroke (sin(crankAngle) > 0) tilts bike slightly left (< 0);
    /// left downstroke (sin(crankAngle) < 0) tilts bike slightly right (> 0).
    public static func computeCadenceLean(
        crankAngle: Float,
        cadenceRPM: Double,
        standAmount: Float,
        powerFraction: Float
    ) -> Float {
        let activePedal = Float(min(1.0, max(0.0, cadenceRPM / 18.0)))
        let effortBoost = 0.85 + 0.35 * max(0, min(1.2, powerFraction - 0.45))
        let seatedAmp: Float = 0.022 * effortBoost       // ~1.2–1.6 deg subtle seated cadence sway
        let standingAmp: Float = 0.085 * effortBoost     // ~4.8–6.0 deg out-of-saddle climbing rock
        let amp = (seatedAmp + (standingAmp - seatedAmp) * standAmount) * activePedal
        return -sin(crankAngle) * amp
    }
}

/// Builds a smooth-shaded, anatomically proportioned human cyclist and detailed road/gravel bicycle
/// driven by real-time 2-bone Inverse Kinematics for legs and arms.
/// Local coordinate space: +X = right, +Y = up (road contact at y = 0), -Z = forward, +Z = rear.
public enum RiderMeshBuilder {
    // Material hint stored in `extra.w` for matID == 5 (rider):
    // 0.00 = matte rubber / carbon / bar tape / saddle / hair
    // 0.10 = technical Lycra bib shorts (satin knit micro-weave + seam sheen)
    // 0.25 = natural skin (dual-lobe subsurface wrap + subtle specular)
    // 0.40 = brushed metallic alloy (cassette, derailleur, disc rotors, spokes, chain, saddle rails, BOA dials)
    // 0.54 = clearcoat carbon / gloss painted frame / vented aero helmet / cycling shoes / sunglasses
    // 0.75 = pro cycling jersey (micro-knit cloth + folds, tinted dynamically by active zone or custom photo atlas)
    // 1.00 = bright emissive accent (rear LED taillight)
    private static let matMatte: Float  = 0.00
    private static let matBib: Float    = 0.10
    private static let matSkin: Float   = 0.25
    private static let matMetal: Float  = 0.40
    private static let matGloss: Float  = 0.54
    private static let matJersey: Float = 0.75
    private static let matAccent: Float = 1.00

    /// Overall heroic scale factor so rider details read clearly from the chase camera.
    private static let riderScale: Float = 1.16

    /// Full world-space wingspan (meters) of the Sky Islands Gossamer human-powered airplane.
    /// Shared with `SkyIslandsField` (5-10x island diameter scaling) and `SkyFlightController` (wingtip shear margin).
    public static let gossamerWingspanMeters: Float = 10.0

    public static func build(
        pose: RiderPoseState,
        appearance: RiderAppearanceSettings = .default,
        gliderWings: Bool = false,
        wingFlex: Float = 0.0,
        cadenceRPM: Float = 85.0,
        into out: inout [RideVertex]
    ) {
        if gliderWings {
            buildGossamerAirplane(
                pose: pose,
                appearance: appearance,
                wingFlex: wingFlex,
                cadenceRPM: cadenceRPM,
                into: &out
            )
            return
        }
        out.removeAll(keepingCapacity: true)
        let appearance = appearance.clamped()

        // Physically calibrated sRGB colors for crisp rear-view contrast & material separation
        let tireCol      = SIMD4<Float>(0.11, 0.11, 0.12, 1.0)
        let rimCol       = SIMD4<Float>(0.21, 0.23, 0.27, 1.0)
        let rimAccentCol = SIMD4<Float>(0.62, 0.65, 0.70, 1.0)
        let spokeCol     = SIMD4<Float>(0.76, 0.78, 0.82, 1.0)
        let frameCol     = SIMD4<Float>(0.24, 0.28, 0.34, 1.0) // satin metallic gunmetal-slate carbon
        let frameAccent  = SIMD4<Float>(0.42, 0.47, 0.54, 1.0)
        let metalCol     = SIMD4<Float>(0.78, 0.80, 0.84, 1.0) // brushed alloy drivetrain & rotors
        let darkMetalCol = SIMD4<Float>(0.36, 0.38, 0.42, 1.0)
        let barTapeCol   = SIMD4<Float>(0.13, 0.13, 0.15, 1.0)
        let saddleCol    = SIMD4<Float>(0.15, 0.15, 0.17, 1.0)
        let bottleCol    = SIMD4<Float>(0.84, 0.87, 0.90, 1.0)
        let taillightCol = SIMD4<Float>(0.98, 0.16, 0.14, 1.0)

        let bibCol       = appearance.bibColor.simd4
        let bibLum       = bibCol.x * 0.2126 + bibCol.y * 0.7152 + bibCol.z * 0.0722
        let bibCuffCol: SIMD4<Float> = bibLum < 0.22
            ? SIMD4<Float>(min(1.0, bibCol.x + 0.025), min(1.0, bibCol.y + 0.03), min(1.0, bibCol.z + 0.04), 1.0)
            : SIMD4<Float>(bibCol.x * 0.80, bibCol.y * 0.80, bibCol.z * 0.82, 1.0)
        let zoneBaseCol  = SIMD4<Float>(0.95, 0.95, 0.95, 1.0) // tinted by active zone in shader
        let jerseyCol    = appearance.useCustomJerseyColor ? appearance.jerseyColor.simd4 : zoneBaseCol
        let jerseyTrim   = SIMD4<Float>(0.18, 0.20, 0.24, 1.0)
        let skinCol      = appearance.skinColor.simd4
        let sockCol      = appearance.sockColor.simd4
        let shoeCol      = appearance.shoeColor.simd4
        let shoeSoleCol  = SIMD4<Float>(0.15, 0.16, 0.18, 1.0)
        let gloveCol     = SIMD4<Float>(0.16, 0.17, 0.20, 1.0)
        let helmetCol    = SIMD4<Float>(0.93, 0.94, 0.96, 1.0)
        let helmetCradle = SIMD4<Float>(0.16, 0.17, 0.20, 1.0)
        let hairCol      = appearance.hairColor.simd4
        let visorCol     = SIMD4<Float>(0.12, 0.16, 0.22, 1.0)

        // Smooth ease on standAmount & unclipAmount for natural biomechanics
        let st = pose.standAmount * pose.standAmount * (3.0 - 2.0 * pose.standAmount)
        let un = pose.unclipAmount * pose.unclipAmount * (3.0 - 2.0 * pose.unclipAmount)
        let rideMask = 1.0 - un
        let thetaR = pose.crankAngle
        let thetaL = pose.crankAngle + .pi

        // ============================================================
        // 1. BICYCLE GEOMETRY (Wheelbase 1.04m, 700c R=0.35m)
        // ============================================================
        let wheelR: Float = RiderAnimator.wheelRadiusMeters
        let rearAxle  = SIMD3<Float>(0, wheelR, 0.51)
        let frontAxle = SIMD3<Float>(0, wheelR, -0.53)
        let bb        = SIMD3<Float>(0, 0.28, 0.08)
        let seatCluster = SIMD3<Float>(0, 0.78, 0.22)
        let saddleCenter = SIMD3<Float>(0, 0.97, 0.28)
        let headBot   = SIMD3<Float>(0, 0.70, -0.37)
        let headTop   = SIMD3<Float>(0, 0.85, -0.33)
        let stemEnd   = SIMD3<Float>(0, 0.91, -0.43)

        // Subtle front-end steering around head tube axis when leaning into curves
        let steerYaw = pose.steerAngle
        let steerPivot = SIMD3<Float>(0, 0.78, -0.35)
        func steerPoint(_ p: SIMD3<Float>) -> SIMD3<Float> {
            let d = p - steerPivot
            let c = cos(steerYaw), s = sin(steerYaw)
            return steerPivot + SIMD3<Float>(d.x * c + d.z * s, d.y, -d.x * s + d.z * c)
        }

        // Wheels (deep-section aero carbon rims + 16 crossed metallic spokes + rim decals)
        addRoadWheel(center: rearAxle, radius: wheelR, spinAngle: pose.wheelAngle, steerYaw: 0, tireCol: tireCol, rimCol: rimCol, rimAccentCol: rimAccentCol, spokeCol: spokeCol, into: &out)
        addRoadWheel(center: steerPoint(frontAxle), radius: wheelR, spinAngle: pose.wheelAngle, steerYaw: steerYaw, tireCol: tireCol, rimCol: rimCol, rimAccentCol: rimAccentCol, spokeCol: spokeCol, into: &out)

        // Rear hub shell + stepped 11-speed brushed-alloy cassette stack + rear derailleur cage & jockey pulleys
        addTube(from: rearAxle - SIMD3<Float>(0.068, 0, 0), to: rearAxle + SIMD3<Float>(0.068, 0, 0), rStart: 0.022, rEnd: 0.022, sides: 10, color: darkMetalCol, mat: matMetal, into: &out)
        // 5 concentric stepped cassette cogs on drive side (+X)
        let cogSpecs: [(x0: Float, x1: Float, r: Float)] = [
            (0.024, 0.030, 0.064),
            (0.031, 0.036, 0.055),
            (0.037, 0.042, 0.047),
            (0.043, 0.048, 0.039),
            (0.049, 0.055, 0.031)
        ]
        for cog in cogSpecs {
            addTube(from: rearAxle + SIMD3<Float>(cog.x0, 0, 0), to: rearAxle + SIMD3<Float>(cog.x1, 0, 0), rStart: cog.r, rEnd: cog.r, sides: 14, color: metalCol, mat: matMetal, into: &out)
        }
        // Rear derailleur hanger, body & twin jockey pulley cage (distinctive road-bike silhouette from behind!)
        let rdTop = rearAxle + SIMD3<Float>(0.072, -0.015, 0.008)
        let rdBody = rearAxle + SIMD3<Float>(0.068, -0.068, 0.022)
        let rdLower = rearAxle + SIMD3<Float>(0.058, -0.128, 0.006)
        addTube(from: rdTop, to: rdBody, rStart: 0.011, rEnd: 0.014, sides: 8, color: darkMetalCol, mat: matMetal, into: &out)
        addTube(from: rdBody, to: rdLower, rStart: 0.010, rEnd: 0.008, sides: 8, color: metalCol, mat: matMetal, into: &out)
        addTube(from: rdLower - SIMD3<Float>(0.006, 0, 0), to: rdLower + SIMD3<Float>(0.006, 0, 0), rStart: 0.019, rEnd: 0.019, sides: 10, color: darkMetalCol, mat: matMetal, into: &out)

        // Left-side rear & front metallic disc brake rotors + rear flat-mount caliper
        addTube(from: rearAxle + SIMD3<Float>(-0.048, 0, 0), to: rearAxle + SIMD3<Float>(-0.043, 0, 0), rStart: 0.074, rEnd: 0.074, sides: 16, color: metalCol, mat: matMetal, into: &out)
        addTube(from: rearAxle + SIMD3<Float>(-0.054, 0.048, -0.048), to: rearAxle + SIMD3<Float>(-0.036, 0.060, -0.072), rStart: 0.015, rEnd: 0.014, sides: 8, color: darkMetalCol, mat: matMetal, into: &out)
        let frontDiscCenter = steerPoint(frontAxle)
        let frontRight = SIMD3<Float>(cos(steerYaw), 0, -sin(steerYaw))
        addTube(from: frontDiscCenter - frontRight * 0.042, to: frontDiscCenter - frontRight * 0.037, rStart: 0.076, rEnd: 0.076, sides: 16, color: metalCol, mat: matMetal, into: &out)

        // Main aero carbon diamond frame tubes + brushed-alloy seatpost collar
        addTube(from: bb, to: seatCluster, rStart: 0.021, rEnd: 0.019, sides: 10, color: frameCol, mat: matGloss, into: &out)      // seat tube
        addTube(from: seatCluster, to: headTop, rStart: 0.018, rEnd: 0.019, sides: 10, color: frameAccent, mat: matGloss, into: &out) // sculpted top tube
        addTube(from: bb, to: headBot, rStart: 0.026, rEnd: 0.023, sides: 10, color: frameCol, mat: matGloss, into: &out)          // aero down tube
        addTube(from: headBot, to: headTop, rStart: 0.023, rEnd: 0.022, sides: 10, color: frameCol, mat: matGloss, into: &out)     // head tube
        addTube(from: seatCluster - SIMD3<Float>(0, 0.01, 0), to: seatCluster + SIMD3<Float>(0, 0.016, 0), rStart: 0.022, rEnd: 0.022, sides: 10, color: metalCol, mat: matMetal, into: &out) // alloy clamp
        addTube(from: seatCluster, to: saddleCenter - SIMD3<Float>(0, 0.028, 0), rStart: 0.015, rEnd: 0.015, sides: 10, color: barTapeCol, mat: matGloss, into: &out) // aero carbon seatpost

        // Twin water bottles (bidons) inside the frame triangle — classic cycling detail visible past the calves!
        let dtBottleA = simd_mix(bb, headBot, SIMD3<Float>(repeating: 0.24)) + SIMD3<Float>(0, 0.068, 0.01)
        let dtBottleB = simd_mix(bb, headBot, SIMD3<Float>(repeating: 0.62)) + SIMD3<Float>(0, 0.068, 0.01)
        addTube(from: dtBottleA, to: dtBottleB, rStart: 0.036, rEnd: 0.035, sides: 10, color: bottleCol, mat: matGloss, into: &out)
        let stBottleA = simd_mix(bb, seatCluster, SIMD3<Float>(repeating: 0.24)) + SIMD3<Float>(0, 0.02, -0.062)
        let stBottleB = simd_mix(bb, seatCluster, SIMD3<Float>(repeating: 0.60)) + SIMD3<Float>(0, 0.02, -0.062)
        addTube(from: stBottleA, to: stBottleB, rStart: 0.035, rEnd: 0.034, sides: 10, color: bottleCol, mat: matGloss, into: &out)

        // Twin dropped aero seatstays & chainstays (modern road frame silhouette!)
        for side: Float in [-1, 1] {
            let dropOut = rearAxle + SIMD3<Float>(side * 0.068, 0, 0)
            let bbSide = bb + SIMD3<Float>(side * 0.040, 0, 0)
            let seatSide = seatCluster + SIMD3<Float>(side * 0.020, -0.065, 0.022) // dropped aero seatstays
            addTube(from: bbSide, to: dropOut, rStart: 0.014, rEnd: 0.011, sides: 8, color: frameCol, mat: matGloss, into: &out)
            addTube(from: seatSide, to: dropOut, rStart: 0.010, rEnd: 0.009, sides: 8, color: frameAccent, mat: matGloss, into: &out)

            // Front fork blades (steered)
            let forkCrown = steerPoint(headBot + SIMD3<Float>(side * 0.026, -0.02, -0.01))
            let frontDrop = steerPoint(frontAxle + SIMD3<Float>(side * 0.052, 0, 0))
            addTube(from: forkCrown, to: frontDrop, rStart: 0.017, rEnd: 0.011, sides: 8, color: frameCol, mat: matGloss, into: &out)
        }

        // Visible brushed-steel chain (upper tension span + lower derailleur return span)
        let chainTopF = bb + SIMD3<Float>(0.052, 0.088, 0.0)
        let chainTopR = rearAxle + SIMD3<Float>(0.042, 0.048, 0.0)
        let chainBotF = bb + SIMD3<Float>(0.052, -0.088, 0.0)
        addTube(from: chainTopF, to: chainTopR, rStart: 0.0045, rEnd: 0.0045, sides: 6, color: metalCol, mat: matMetal, into: &out)
        addTube(from: chainBotF, to: rdLower, rStart: 0.0045, rEnd: 0.0045, sides: 6, color: metalCol, mat: matMetal, into: &out)

        // Ergonomic sculpted saddle + twin metallic saddle rails + sleek vertical aero LED taillight
        for side: Float in [-1, 1] {
            let railBack = saddleCenter + SIMD3<Float>(side * 0.030, -0.014, 0.068)
            let railClamp = saddleCenter + SIMD3<Float>(side * 0.022, -0.028, 0.004)
            let railNose = saddleCenter + SIMD3<Float>(side * 0.014, -0.014, -0.080)
            addTube(from: railBack, to: railClamp, rStart: 0.0045, rEnd: 0.0045, sides: 6, color: metalCol, mat: matMetal, into: &out)
            addTube(from: railClamp, to: railNose, rStart: 0.0045, rEnd: 0.0045, sides: 6, color: metalCol, mat: matMetal, into: &out)
        }
        addEllipsoid(
            center: saddleCenter,
            radii: SIMD3<Float>(0.072, 0.021, 0.138),
            forward: SIMD3<Float>(0, 0, -1),
            up: SIMD3<Float>(0, 1, 0),
            rings: 6, segs: 14,
            color: saddleCol, mat: matMatte, into: &out
        )
        addTube(
            from: SIMD3<Float>(0, 0.855, 0.258),
            to: SIMD3<Float>(0, 0.908, 0.272),
            rStart: 0.011, rEnd: 0.011, sides: 8,
            color: taillightCol, mat: matAccent, into: &out
        )

        // Stem, drop handlebars, and brake hoods (steered)
        let stemBase = steerPoint(headTop + SIMD3<Float>(0, 0.03, 0))
        let stemTip = steerPoint(stemEnd)
        addTube(from: steerPoint(headTop), to: stemBase, rStart: 0.017, rEnd: 0.016, sides: 7, color: barTapeCol, mat: matMatte, into: &out)
        addTube(from: stemBase, to: stemTip, rStart: 0.015, rEnd: 0.015, sides: 7, color: barTapeCol, mat: matMatte, into: &out)

        let hoodL = steerPoint(SIMD3<Float>(-0.215, 0.97, -0.505))
        let hoodR = steerPoint(SIMD3<Float>( 0.215, 0.97, -0.505))
        for side: Float in [-1, 1] {
            let barOuter = steerPoint(SIMD3<Float>(side * 0.210, 0.91, -0.43))
            let barFwd   = steerPoint(SIMD3<Float>(side * 0.215, 0.92, -0.51))
            let barDrop  = steerPoint(SIMD3<Float>(side * 0.215, 0.81, -0.49))
            let barTail  = steerPoint(SIMD3<Float>(side * 0.215, 0.79, -0.40))
            let hoodTop  = steerPoint(SIMD3<Float>(side * 0.215, 0.985, -0.525))

            addTube(from: stemTip, to: barOuter, rStart: 0.014, rEnd: 0.013, sides: 7, color: barTapeCol, mat: matMatte, into: &out)
            addTube(from: barOuter, to: barFwd, rStart: 0.013, rEnd: 0.013, sides: 7, color: barTapeCol, mat: matMatte, into: &out)
            addTube(from: barFwd, to: barDrop, rStart: 0.013, rEnd: 0.013, sides: 7, color: barTapeCol, mat: matMatte, into: &out)
            addTube(from: barDrop, to: barTail, rStart: 0.013, rEnd: 0.012, sides: 7, color: barTapeCol, mat: matMatte, into: &out)
            // Brake hood
            addTube(from: barFwd, to: hoodTop, rStart: 0.019, rEnd: 0.017, sides: 7, color: barTapeCol, mat: matMatte, into: &out)
        }

        // Bottom bracket shell, right-side alloy chainring, crank arms & pedals
        addTube(from: bb - SIMD3<Float>(0.045, 0, 0), to: bb + SIMD3<Float>(0.045, 0, 0), rStart: 0.025, rEnd: 0.025, sides: 10, color: frameCol, mat: matGloss, into: &out)
        addTube(from: bb + SIMD3<Float>(0.048, 0, 0), to: bb + SIMD3<Float>(0.056, 0, 0), rStart: 0.095, rEnd: 0.095, sides: 16, color: metalCol, mat: matMetal, into: &out)

        let crankLen: Float = 0.175
        let crankArmX: Float = 0.080
        let pedalX: Float = 0.125

        let pedalR = bb + SIMD3<Float>( pedalX, crankLen * cos(thetaR), -crankLen * sin(thetaR))
        let pedalL = bb + SIMD3<Float>(-pedalX, crankLen * cos(thetaL), -crankLen * sin(thetaL))

        for (side, theta, pedalPos) in [(Float(1), thetaR, pedalR), (Float(-1), thetaL, pedalL)] {
            let crankRoot = bb + SIMD3<Float>(side * crankArmX, 0, 0)
            let crankTip  = bb + SIMD3<Float>(side * crankArmX, crankLen * cos(theta), -crankLen * sin(theta))
            addTube(from: crankRoot, to: crankTip, rStart: 0.014, rEnd: 0.011, sides: 8, color: metalCol, mat: matMetal, into: &out)
            addTube(from: crankTip, to: pedalPos + SIMD3<Float>(side * 0.02, 0, 0), rStart: 0.010, rEnd: 0.010, sides: 6, color: barTapeCol, mat: matMatte, into: &out)
        }

        // ============================================================
        // 2. ARTICULATED HUMAN CYCLIST (Anatomical Sculpted Torso, Shoulders & Limbs)
        // ============================================================
        // Counter-balance: as the bike tilts left on right downstroke (cadenceLean < 0),
        // the rider's upper body stays steadier over the road by shifting opposite in bike-local X.
        let bodyCounterX = -pose.cadenceLean * (0.28 + 0.72 * st) * rideMask
        let hipSwayX = sin(thetaR) * (0.008 + 0.020 * st) * rideMask
        // Subtle vertical pumping bob twice per crank revolution (stronger when standing!)
        let pedalBobY = cos(thetaR * 2.0) * (0.006 + 0.022 * st) * rideMask
        // Slight hip tilt dropping toward the extended leg
        let hipDropY = -cos(thetaR) * (0.014 + 0.020 * st) * rideMask
        // Subtle living upper-torso counter-twist synced to the pedal stroke
        let torsoTwist = -sin(thetaR) * (0.020 + 0.048 * st) * rideMask
        // Gentle living chest breathing when stopped & unclipped
        let idleBreatheY = sin(pose.idleTime * 1.45) * 0.0065 * un

        // Pelvis center smoothly shifts UP/FORWARD when standing, or slides forward off the saddle nose over the top tube when unclipped!
        let pelvisSeated   = SIMD3<Float>(0, 1.005, 0.292)
        let pelvisStanding = SIMD3<Float>(0, 1.115, 0.015)
        let pelvisStopped  = SIMD3<Float>(0.055, 0.875, 0.055)
        let pelvisRiding   = simd_mix(pelvisSeated, pelvisStanding, SIMD3<Float>(repeating: st))
        let pelvisBase     = simd_mix(pelvisRiding, pelvisStopped, SIMD3<Float>(repeating: un))
        let pelvisCenter   = pelvisBase + SIMD3<Float>(bodyCounterX * 0.65 + hipSwayX, pedalBobY, 0)

        // Athletic cycling reach seated/standing, or relaxed upright breather over the hoods when unclipped
        let shouldersSeated   = SIMD3<Float>(0, 1.350, -0.145)
        let shouldersStanding = SIMD3<Float>(0, 1.545, -0.252)
        let shouldersStopped  = SIMD3<Float>(0.025, 1.385 + idleBreatheY, -0.155)
        let shouldersRiding   = simd_mix(shouldersSeated, shouldersStanding, SIMD3<Float>(repeating: st))
        let shouldersBase     = simd_mix(shouldersRiding, shouldersStopped, SIMD3<Float>(repeating: un))
        let shouldersCenter   = shouldersBase + SIMD3<Float>(bodyCounterX * 1.05, pedalBobY * 0.85, 0)

        // Anatomical torso basis with subtle natural pedal-stroke torsion
        let spineVec = shouldersCenter - pelvisCenter
        let spineLen = max(0.2, simd_length(spineVec))
        let spineDir = spineVec / spineLen
        let baseRight = SIMD3<Float>(1, 0, 0)
        let baseBack = simd_normalize(simd_cross(baseRight, spineDir)) // points out of cyclist's back (+Y/+Z)
        let cTw = cos(torsoTwist), sTw = sin(torsoTwist)
        let torsoRight = simd_normalize(baseRight * cTw + baseBack * sTw)
        let torsoBack  = simd_normalize(simd_cross(torsoRight, spineDir))

        // Neck rises naturally from C7/collar and angles forward into the skull base
        let neckBase = pelvisCenter + spineDir * (spineLen * 1.03) + torsoBack * 0.018
        let headSeatedOffset   = SIMD3<Float>(0, 0.116, -0.106)
        let headStandingOffset = SIMD3<Float>(0, 0.122, -0.082)
        let headCenter = neckBase + simd_mix(headSeatedOffset, headStandingOffset, SIMD3<Float>(repeating: st))

        // --- High-Resolution Anatomically Sculpted Pelvis, Bib Shorts, Torso, Trapezius & Cycling Jersey ---
        // Continuous 21-ring × 36-segment mesh seamlessly bridging the saddle-seated bib-short pelvis
        // (eliminating the old separate-sphere glute silhouette!) up through spinal furrow, dynamic cloth
        // creases, 3 sculpted rear jersey pockets, shoulder blades, sloped trapezius, and mock-neck collar!
        addSculptedAnatomicalTorso(
            pelvis: pelvisCenter,
            spineDir: spineDir,
            baseRight: baseRight,
            baseBack: baseBack,
            torsoTwist: torsoTwist,
            spineLen: spineLen,
            standAmount: st,
            hipDropY: hipDropY,
            bibCol: bibCol,
            jerseyCol: jerseyCol,
            jerseyTrim: jerseyTrim,
            into: &out
        )

        // --- Anatomical Neck, Head, Sculpted Modern Vented Aero Helmet & Sunglasses ---
        let neckStart = neckBase - spineDir * 0.025
        let neckEnd = headCenter - SIMD3<Float>(0, 0.022, -0.012)
        addLoftedLimb(
            stations: [
                (pos: neckStart, rx: 0.056, ry: 0.058, color: skinCol, mat: matSkin),
                (pos: simd_mix(neckStart, neckEnd, SIMD3<Float>(repeating: 0.50)), rx: 0.050, ry: 0.053, color: skinCol, mat: matSkin),
                (pos: neckEnd, rx: 0.052, ry: 0.056, color: skinCol, mat: matSkin)
            ],
            refUp: torsoBack,
            sides: 12,
            capStart: false,
            capEnd: true,
            into: &out
        )

        // Head looks slightly into curves while riding, gently glances around when unclipped, and turns smoothly
        // on demand when the user looks left/right (keyboard or future Zwift Click controllers)!
        let idleHeadYaw = sin(pose.idleTime * 0.55) * 0.34 * un
        let idleHeadPitch = (0.07 + 0.03 * sin(pose.idleTime * 0.38)) * un
        let activeLookBlend = min(1.0, abs(pose.lookYaw) * 2.5)
        let rawHeadYaw = pose.curveLean * 0.35 * rideMask * (1.0 - activeLookBlend * 0.7)
                       + idleHeadYaw * (1.0 - activeLookBlend)
                       + pose.lookYaw * 1.08
        let headYaw = max(-1.18, min(1.18, rawHeadYaw)) // comfortable human neck turn limit (~±68 deg)
        let glanceChinLift = min(0.06, abs(pose.lookYaw) * 0.065)
        let headFwd = simd_normalize(SIMD3<Float>(sin(headYaw), -0.07 + idleHeadPitch + glanceChinLift, -cos(headYaw)))
        let headUp  = simd_normalize(SIMD3<Float>(0, 1, 0) - headFwd * simd_dot(SIMD3<Float>(0, 1, 0), headFwd))
        let headRight = simd_normalize(simd_cross(headFwd, headUp))

        // Cranium & jaw (skin)
        addEllipsoid(
            center: headCenter,
            radii: SIMD3<Float>(0.080, 0.095, 0.092),
            forward: headFwd,
            up: headUp,
            rings: 6, segs: 14,
            color: skinCol, mat: matSkin, into: &out
        )
        // Subtle left/right ears (helps rear head silhouette read immediately as human!)
        for side: Float in [-1, 1] {
            addEllipsoid(
                center: headCenter + headRight * (side * 0.078) - headUp * 0.008 - headFwd * 0.008,
                radii: SIMD3<Float>(0.013, 0.026, 0.018),
                forward: headFwd,
                up: headUp,
                rings: 4, segs: 8,
                color: skinCol, mat: matSkin, into: &out
            )
        }
        // Back-of-head hair / nape
        addEllipsoid(
            center: headCenter - headFwd * 0.024 + headUp * 0.010,
            radii: SIMD3<Float>(0.079, 0.082, 0.082),
            forward: headFwd,
            up: headUp,
            rings: 5, segs: 12,
            color: hairCol, mat: matMatte, into: &out
        )
        // Sculpted modern vented aero road helmet with recessed rear exhaust channels, lower trim,
        // retention cradle dial, chin Y-straps, dorsal zone aero stripe (extra.z = 1.0), & wrap sunglasses!
        addSculptedAeroHelmet(
            headCenter: headCenter,
            headFwd: headFwd,
            headUp: headUp,
            headRight: headRight,
            helmetCol: helmetCol,
            helmetCradle: helmetCradle,
            jerseyCol: zoneBaseCol,
            visorCol: visorCol,
            into: &out
        )

        // --- Left & Right Anatomically Lofted Legs (2-Bone Analytic IK -> Exact Pedal Sync OR Unclipped Right Foot on Tarmac!) ---
        let thighLen: Float = 0.475
        let shinLen: Float  = 0.465

        for (side, theta, pedalPos) in [(Float(1), thetaR, pedalR), (Float(-1), thetaL, pedalL)] {
            let isUnclipLeg = (side > 0) && (un > 0.001)
            let hipJoint = pelvisCenter + SIMD3<Float>(side * 0.096, -0.028 + side * hipDropY, -0.008)

            // Realistic ankle flexion through the pedal stroke
            let footPitch: Float = -0.14 + 0.18 * cos(theta) - 0.10 * st
            let ankleClipped = pedalPos + SIMD3<Float>(0, 0.078 + 0.018 * sin(footPitch), 0.052)
            let shoeClipped  = pedalPos + SIMD3<Float>(0, 0.036, 0.005)
            let footFwdClipped = simd_normalize(SIMD3<Float>(0, sin(footPitch), -cos(footPitch)))
            let footUpClipped  = SIMD3<Float>(0, cos(footPitch), sin(footPitch))

            let ankleJoint: SIMD3<Float>
            let shoeCenter: SIMD3<Float>
            let footFwd: SIMD3<Float>
            let footUp: SIMD3<Float>
            let kneePole: SIMD3<Float>

            if isUnclipLeg {
                // Plant right cycling shoe flush on the road surface (y = 0), accounting for the bike's resting lean!
                let lean = pose.totalBikeLean
                let plantX: Float = 0.355
                let plantZ: Float = -0.020
                let groundY = plantX * tan(lean)
                let shoePlanted = SIMD3<Float>(plantX, groundY + 0.031, plantZ)
                let anklePlanted = shoePlanted + SIMD3<Float>(-0.008, 0.056, 0.048)

                // Subtle outward-and-up lift arc during the unclip/clip transition!
                let liftArc = sin(un * .pi) * SIMD3<Float>(0.055, 0.055, 0.015)
                shoeCenter = simd_mix(shoeClipped, shoePlanted, SIMD3<Float>(repeating: un)) + liftArc
                ankleJoint = simd_mix(ankleClipped, anklePlanted, SIMD3<Float>(repeating: un)) + liftArc

                // Align planted shoe flat with the tarmac road plane & angled slightly toe-out (~15 deg)
                let roadUpLocal = simd_normalize(SIMD3<Float>(sin(lean), cos(lean), 0))
                let toeOut: Float = 0.26
                let rawFwd = SIMD3<Float>(sin(toeOut), 0, -cos(toeOut))
                let plantedFwd = simd_normalize(rawFwd - roadUpLocal * simd_dot(rawFwd, roadUpLocal))

                footUp  = simd_normalize(simd_mix(footUpClipped, roadUpLocal, SIMD3<Float>(repeating: un)))
                footFwd = simd_normalize(simd_mix(footFwdClipped, plantedFwd, SIMD3<Float>(repeating: un)))
                kneePole = SIMD3<Float>(0.07 + 0.26 * un, 0.14, -1.0)
            } else {
                ankleJoint = ankleClipped
                shoeCenter = shoeClipped
                footFwd = footFwdClipped
                footUp = footUpClipped
                kneePole = SIMD3<Float>(side * 0.07, 0.14, -1.0)
            }

            let kneeJoint = solveTwoBoneIK(
                root: hipJoint,
                target: ankleJoint,
                len1: thighLen,
                len2: shinLen,
                poleDir: kneePole
            )

            // Smooth lofted thigh (bib short -> crisp gripper cuff -> muscular quad -> sculpted knee)
            let thighMid  = simd_mix(hipJoint, kneeJoint, SIMD3<Float>(repeating: 0.36))
            let bibEnd    = simd_mix(hipJoint, kneeJoint, SIMD3<Float>(repeating: 0.65))
            let cuffEnd   = simd_mix(hipJoint, kneeJoint, SIMD3<Float>(repeating: 0.71))
            let lowerQuad = simd_mix(hipJoint, kneeJoint, SIMD3<Float>(repeating: 0.86))
            let calfTop   = simd_mix(kneeJoint, ankleJoint, SIMD3<Float>(repeating: 0.14))
            let calfPeak  = simd_mix(kneeJoint, ankleJoint, SIMD3<Float>(repeating: 0.34))
            let calfTaper = simd_mix(kneeJoint, ankleJoint, SIMD3<Float>(repeating: 0.56))
            let sockTop   = simd_mix(kneeJoint, ankleJoint, SIMD3<Float>(repeating: 0.69))

            // 1. Bib short thigh section (technical Lycra micro-knit + laser-cut gripper cuff)
            addLoftedLimb(
                stations: [
                    (pos: hipJoint + SIMD3<Float>(0, 0.022, 0.012), rx: 0.089, ry: 0.095, color: bibCol, mat: matBib),
                    (pos: thighMid, rx: 0.080, ry: 0.086, color: bibCol, mat: matBib),
                    (pos: bibEnd, rx: 0.070, ry: 0.074, color: bibCol, mat: matBib),
                    (pos: cuffEnd, rx: 0.068, ry: 0.072, color: bibCuffCol, mat: matBib)
                ],
                refUp: SIMD3<Float>(0, 0, -1),
                sides: 16,
                capStart: true,
                capEnd: false,
                into: &out
            )
            // 2. Muscular bare leg (lower quad -> sculpted knee -> twin-headed calf -> crisp Achilles taper)
            addLoftedLimb(
                stations: [
                    (pos: cuffEnd, rx: 0.066, ry: 0.069, color: skinCol, mat: matSkin),
                    (pos: lowerQuad, rx: 0.058, ry: 0.060, color: skinCol, mat: matSkin),
                    (pos: kneeJoint, rx: 0.050, ry: 0.055, color: skinCol, mat: matSkin),
                    (pos: calfTop, rx: 0.051, ry: 0.054, color: skinCol, mat: matSkin),
                    (pos: calfPeak + SIMD3<Float>(0, 0, 0.010), rx: 0.058, ry: 0.063, color: skinCol, mat: matSkin),
                    (pos: calfTaper, rx: 0.043, ry: 0.046, color: skinCol, mat: matSkin),
                    (pos: sockTop, rx: 0.035, ry: 0.038, color: skinCol, mat: matSkin)
                ],
                refUp: SIMD3<Float>(0, 0, -1),
                sides: 16,
                capStart: false,
                capEnd: false,
                into: &out
            )
            // 3. Pro cycling sock with crisp top cuff down into shoe collar
            addLoftedLimb(
                stations: [
                    (pos: sockTop, rx: 0.038, ry: 0.041, color: sockCol, mat: matMatte),
                    (pos: simd_mix(sockTop, ankleJoint, SIMD3<Float>(repeating: 0.55)), rx: 0.036, ry: 0.039, color: sockCol, mat: matMatte),
                    (pos: ankleJoint, rx: 0.034, ry: 0.037, color: sockCol, mat: matMatte)
                ],
                refUp: SIMD3<Float>(0, 0, -1),
                sides: 14,
                capStart: false,
                capEnd: true,
                into: &out
            )

            // Cycling shoe + dark heel stabilizer cup + metallic BOA closure dial
            addEllipsoid(
                center: shoeCenter,
                radii: SIMD3<Float>(0.043, 0.035, 0.118),
                forward: footFwd,
                up: footUp,
                rings: 6, segs: 12,
                color: shoeCol, mat: matGloss, extraY: 2.0, into: &out
            )
            addEllipsoid(
                center: shoeCenter - footFwd * 0.088 + footUp * 0.008,
                radii: SIMD3<Float>(0.039, 0.031, 0.036),
                forward: footFwd,
                up: footUp,
                rings: 4, segs: 10,
                color: shoeSoleCol, mat: matGloss, into: &out
            )
            let shoeRight = simd_normalize(simd_cross(footFwd, footUp))
            addEllipsoid(
                center: shoeCenter + shoeRight * (side * 0.041) + footUp * 0.016 - footFwd * 0.012,
                radii: SIMD3<Float>(0.009, 0.012, 0.012),
                forward: footFwd,
                up: footUp,
                rings: 4, segs: 8,
                color: metalCol, mat: matMetal, into: &out
            )
            // Carbon shoe sole (clearly defines road contact under the white cycling shoe)
            addEllipsoid(
                center: shoeCenter - footUp * 0.023,
                radii: SIMD3<Float>(0.044, 0.015, 0.120),
                forward: footFwd,
                up: footUp,
                rings: 4, segs: 10,
                color: shoeSoleCol, mat: matMatte, into: &out
            )
        }

        // --- Left & Right Seamless Sculpted Shoulders, Deltoids & Lofted Arms (2-Bone IK!) ---
        // Eliminates the old "ball-socket" shoulder pads: each raglan sleeve emerges continuously
        // from inside the sloped upper-torso trapezius contour, flows smoothly over the deltoid,
        // tapers cleanly to a dark aero sleeve cuff, and flows down the bare muscular arm to the hoods!
        let upperArmLen: Float = 0.345
        let forearmLen: Float  = 0.335

        for (side, hoodPos) in [(Float(-1), hoodL), (Float(1), hoodR)] {
            // Smooth curved shoulder-to-deltoid arc so outer shoulder silhouette is a rounded athletic dome
            // rather than a sharp angular corner!
            let shoulderRoot = pelvisCenter
                + spineDir * (spineLen * 0.82)
                + torsoRight * (side * 0.105)
                + torsoBack * 0.018
            let shoulderJoint = pelvisCenter
                + spineDir * (spineLen * 0.80)
                + torsoRight * (side * 0.162)
                + torsoBack * 0.008
            let wristTarget = hoodPos + SIMD3<Float>(side * 0.004, 0.018, 0.024)

            // Experienced road-cyclist aero elbow tuck (closer to ribs, relaxed downward bend)
            let elbowPole = SIMD3<Float>(side * 0.18, -0.58, 0.80)
            let elbowJoint = solveTwoBoneIK(
                root: shoulderJoint,
                target: wristTarget,
                len1: upperArmLen,
                len2: forearmLen,
                poleDir: elbowPole
            )

            // Quadratic Bezier arc over the rounded deltoid cap connecting torso smoothly into upper arm
            let upperArmDir = simd_normalize(elbowJoint - shoulderJoint)
            let bezP0 = shoulderRoot
            let bezP1 = pelvisCenter
                + spineDir * (spineLen * 0.83)
                + torsoRight * (side * 0.174)
                + torsoBack * 0.014
            let bezP2 = shoulderJoint + upperArmDir * (upperArmLen * 0.34)
            func quadBez(_ u: Float) -> SIMD3<Float> {
                let mu = 1.0 - u
                return bezP0 * (mu * mu) + bezP1 * (2.0 * mu * u) + bezP2 * (u * u)
            }

            let sleeveMid  = simd_mix(shoulderJoint, elbowJoint, SIMD3<Float>(repeating: 0.50))
            let sleeveEnd  = simd_mix(shoulderJoint, elbowJoint, SIMD3<Float>(repeating: 0.67))
            let cuffEnd    = simd_mix(shoulderJoint, elbowJoint, SIMD3<Float>(repeating: 0.73))
            let upperArmLo = simd_mix(shoulderJoint, elbowJoint, SIMD3<Float>(repeating: 0.88))
            let foreHi     = simd_mix(elbowJoint, wristTarget, SIMD3<Float>(repeating: 0.26))
            let foreMid    = simd_mix(elbowJoint, wristTarget, SIMD3<Float>(repeating: 0.64))

            // 1. Seamless Raglan Jersey Sleeve with rounded curved deltoid dome -> bicep -> aero gripper cuff
            addLoftedLimb(
                stations: [
                    (pos: quadBez(0.00), rx: 0.068, ry: 0.072, color: jerseyCol, mat: matJersey),
                    (pos: quadBez(0.32), rx: 0.064, ry: 0.069, color: jerseyCol, mat: matJersey),
                    (pos: quadBez(0.62), rx: 0.059, ry: 0.063, color: jerseyCol, mat: matJersey),
                    (pos: quadBez(0.88), rx: 0.053, ry: 0.056, color: jerseyCol, mat: matJersey),
                    (pos: sleeveMid,     rx: 0.047, ry: 0.050, color: jerseyCol, mat: matJersey),
                    (pos: sleeveEnd,     rx: 0.044, ry: 0.046, color: jerseyCol, mat: matJersey)
                ],
                refUp: torsoBack,
                sides: 16,
                capStart: false,
                capEnd: false,
                jerseySleeveSide: side,
                into: &out
            )
            // Crisp dark aero sleeve gripper band (clean material split — no muddy blend!)
            addLoftedLimb(
                stations: [
                    (pos: sleeveEnd, rx: 0.0445, ry: 0.0465, color: jerseyTrim, mat: matMatte),
                    (pos: cuffEnd,   rx: 0.0435, ry: 0.0455, color: jerseyTrim, mat: matMatte)
                ],
                refUp: torsoBack,
                sides: 14,
                capStart: false,
                capEnd: false,
                into: &out
            )
            // 2. Bare muscular upper arm -> sculpted elbow -> tapered athletic forearm -> wrist
            addLoftedLimb(
                stations: [
                    (pos: cuffEnd, rx: 0.042, ry: 0.044, color: skinCol, mat: matSkin),
                    (pos: upperArmLo, rx: 0.039, ry: 0.041, color: skinCol, mat: matSkin),
                    (pos: elbowJoint, rx: 0.037, ry: 0.039, color: skinCol, mat: matSkin),
                    (pos: foreHi, rx: 0.039, ry: 0.041, color: skinCol, mat: matSkin),
                    (pos: foreMid, rx: 0.033, ry: 0.035, color: skinCol, mat: matSkin),
                    (pos: wristTarget, rx: 0.026, ry: 0.028, color: skinCol, mat: matSkin)
                ],
                refUp: torsoBack,
                sides: 12,
                capStart: false,
                capEnd: true,
                into: &out
            )

            // Gloved hand wrapping the brake hood
            addEllipsoid(
                center: hoodPos + SIMD3<Float>(0, 0.015, -0.005),
                radii: SIMD3<Float>(0.035, 0.031, 0.047),
                forward: SIMD3<Float>(0, -0.2, -0.98),
                up: SIMD3<Float>(0, 0.98, -0.2),
                rings: 4, segs: 8,
                color: gloveCol, mat: matMatte, into: &out
            )
        }

        // Apply uniform heroic scale around ground contact (0, 0, 0)
        if riderScale != 1.0 {
            for i in 0..<out.count {
                out[i].position *= riderScale
            }
        }
    }

    // MARK: - Gossamer Human-Powered Airplane (Sky Islands)

    /// Unscaled local pusher-propeller hub position (behind the high parasol wing trailing edge & reclining pilot).
    private static let gossamerPropHub = SIMD3<Float>(0, 1.12, 0.78)
    /// Unscaled pusher-propeller blade radius (scaled diameter ~1.25 m).
    private static let gossamerPropRadius: Float = 0.54

    /// Evaluates a point on the broad, high-aspect-ratio cambered Gossamer wing in unscaled local space.
    /// - Parameters:
    ///   - side: `-1` left wing, `+1` right wing.
    ///   - u: Span fraction `0` (centerline spar) ... `1` (upturned wingtip).
    ///   - v: Chord fraction `0` (leading edge) ... `1` (trailing edge).
    private static func gossamerWingPoint(side: Float, u: Float, v: Float, wingFlex: Float) -> SIMD3<Float> {
        let clampedFlex = max(-1.0, min(1.0, wingFlex))
        let tipX: Float = (gossamerWingspanMeters * 0.5) / riderScale // 10.0m world span => ±4.3103m unscaled
        let xMag = tipX * u

        // Graceful high-aspect Gossamer polyhedral dihedral + gentle wingtip flare + elastic thermal/bank flex
        let dihedral = 0.14 * u + 0.42 * pow(u, 1.85) + pow(u, 4.5) * 0.16
        let flexLift = pow(u, 1.9) * clampedFlex * 0.30
        // Classic Lissaman low-Reynolds-number human-powered aircraft cambered airfoil section
        let camber = sin(v * .pi) * 0.082 * (1.0 - 0.38 * u) + sin(v * .pi * 2.0) * 0.014 * (1.0 - 0.5 * u)
        let y = 1.48 + dihedral + flexLift + camber

        // Broad root chord (1.12m unscaled => 1.30m world) tapering gracefully toward elliptical tips (0.48m unscaled)
        let leadZ = -0.58 + u * 0.16 + pow(u, 2.2) * 0.18
        let chord = 1.12 * (1.0 - 0.57 * pow(u, 1.18))
        let z = leadZ + v * chord
        return SIMD3<Float>(side * xMag, y, z)
    }

    /// Returns the exact outer trailing wingtip position (scaled aircraft-local meters) for wingtip airflow slipstreams.
    public static func gossamerWingtipLocalPosition(side: Float, wingFlex: Float) -> SIMD3<Float> {
        gossamerWingPoint(side: side >= 0.0 ? 1.0 : -1.0, u: 0.99, v: 0.80, wingFlex: wingFlex) * riderScale
    }

    /// Builds a complete Gossamer human-powered aircraft with a reclining pedaling pilot, minimalist carbon-tube
    /// fuselage & flying wires, broad 10 m parasol wing structure, tail empennage, and pedal-driven pusher propeller.
    private static func buildGossamerAirplane(
        pose: RiderPoseState,
        appearance: RiderAppearanceSettings,
        wingFlex: Float,
        cadenceRPM: Float,
        into out: inout [RideVertex]
    ) {
        out.removeAll(keepingCapacity: true)
        let appearance = appearance.clamped()

        let carbonCol   = SIMD4<Float>(0.20, 0.23, 0.28, 1.0)
        let carbonLight = SIMD4<Float>(0.38, 0.42, 0.48, 1.0)
        let alloyCol    = SIMD4<Float>(0.80, 0.82, 0.86, 1.0)
        let darkAlloy   = SIMD4<Float>(0.34, 0.37, 0.42, 1.0)
        let seatMeshCol = SIMD4<Float>(0.15, 0.16, 0.19, 1.0)
        let propWoodCol = SIMD4<Float>(0.84, 0.77, 0.64, 1.0) // pale birch/carbon gossamer propeller blades

        let bibCol      = appearance.bibColor.simd4
        let bibLum      = bibCol.x * 0.2126 + bibCol.y * 0.7152 + bibCol.z * 0.0722
        let bibCuffCol: SIMD4<Float> = bibLum < 0.22
            ? SIMD4<Float>(min(1.0, bibCol.x + 0.025), min(1.0, bibCol.y + 0.03), min(1.0, bibCol.z + 0.04), 1.0)
            : SIMD4<Float>(bibCol.x * 0.80, bibCol.y * 0.80, bibCol.z * 0.82, 1.0)
        let zoneBaseCol = SIMD4<Float>(0.95, 0.95, 0.95, 1.0)
        let jerseyCol   = appearance.useCustomJerseyColor ? appearance.jerseyColor.simd4 : zoneBaseCol
        let jerseyTrim  = SIMD4<Float>(0.18, 0.20, 0.24, 1.0)
        let skinCol     = appearance.skinColor.simd4
        let sockCol     = appearance.sockColor.simd4
        let shoeCol     = appearance.shoeColor.simd4
        let shoeSoleCol = SIMD4<Float>(0.15, 0.16, 0.18, 1.0)
        let gloveCol    = SIMD4<Float>(0.16, 0.17, 0.20, 1.0)
        let helmetCol   = SIMD4<Float>(0.93, 0.94, 0.96, 1.0)
        let helmetCradle = SIMD4<Float>(0.16, 0.17, 0.20, 1.0)
        let hairCol     = appearance.hairColor.simd4
        let visorCol    = SIMD4<Float>(0.12, 0.16, 0.22, 1.0)

        let thetaR = pose.crankAngle
        let thetaL = pose.crankAngle + .pi
        let activePedalMask: Float = max(0.0, min(1.0, cadenceRPM / 18.0)) * (1.0 - pose.unclipAmount * 0.85)
        let idleBreatheY = sin(pose.idleTime * 1.45) * 0.0055 * (1.0 - activePedalMask * 0.6)

        // ============================================================
        // 1. MINIMALIST GOSSAMER CARBON FUSELAGE, KEEL & TAIL BOOM
        // ============================================================
        let noseTip      = SIMD3<Float>(0, 0.50, -1.56)
        let bb           = SIMD3<Float>(0, 0.50, -0.84) // forward recumbent bottom bracket
        let keelUnder    = SIMD3<Float>(0, 0.32, -0.08)
        let keelRear     = SIMD3<Float>(0, 0.36, 0.44)  // strictly behind reclining seatback & headrest!
        let boomDip      = SIMD3<Float>(0, 0.44, 0.86)  // dips cleanly below pusher propeller arc
        let tailRoot     = SIMD3<Float>(0, 0.72, 2.38)
        let wingRootLead = gossamerWingPoint(side: 1, u: 0.0, v: 0.0, wingFlex: wingFlex)
        let wingRootMain = gossamerWingPoint(side: 1, u: 0.0, v: 0.28, wingFlex: wingFlex)
        let wingRootRear = gossamerWingPoint(side: 1, u: 0.0, v: 1.0, wingFlex: wingFlex)
        let pylonTop     = SIMD3<Float>(0, wingRootRear.y + 0.02, 0.44) // directly behind headrest (z=0.37)
        let kingpostTop  = wingRootMain + SIMD3<Float>(0, 0.44, -0.02)
        let propHub      = Self.gossamerPropHub
        let propMount    = SIMD3<Float>(0, 1.12, 0.44)

        // Primary longitudinal keel & slender tail boom
        addTube(from: noseTip, to: bb, rStart: 0.011, rEnd: 0.020, sides: 8, color: carbonCol, mat: matGloss, into: &out)
        addTube(from: bb, to: keelUnder, rStart: 0.021, rEnd: 0.022, sides: 10, color: carbonCol, mat: matGloss, into: &out)
        addTube(from: keelUnder, to: keelRear, rStart: 0.022, rEnd: 0.021, sides: 10, color: carbonCol, mat: matGloss, into: &out)
        addTube(from: keelRear, to: boomDip, rStart: 0.019, rEnd: 0.017, sides: 8, color: carbonCol, mat: matGloss, into: &out)
        addTube(from: boomDip, to: tailRoot, rStart: 0.017, rEnd: 0.012, sides: 8, color: carbonLight, mat: matGloss, into: &out)

        // Vertical wing-pylon mast rising strictly behind the reclined seat & headrest up to the overhead wing spine!
        addTube(from: keelRear, to: pylonTop, rStart: 0.020, rEnd: 0.018, sides: 10, color: carbonCol, mat: matGloss, into: &out)
        addTube(from: pylonTop, to: wingRootMain, rStart: 0.017, rEnd: 0.016, sides: 9, color: carbonCol, mat: matGloss, into: &out)
        addTube(from: pylonTop, to: wingRootRear, rStart: 0.014, rEnd: 0.010, sides: 8, color: carbonLight, mat: matGloss, into: &out)
        addTube(from: wingRootMain, to: kingpostTop, rStart: 0.013, rEnd: 0.008, sides: 8, color: alloyCol, mat: matMetal, into: &out)

        // Swept forward Gossamer nose canopy bow curving well clear above the reclining pilot up to the wing leading edge
        let bowMid1 = SIMD3<Float>(0, 0.96, -1.24)
        let bowMid2 = SIMD3<Float>(0, 1.34, -0.94)
        addTube(from: noseTip, to: bowMid1, rStart: 0.010, rEnd: 0.011, sides: 8, color: carbonLight, mat: matGloss, into: &out)
        addTube(from: bowMid1, to: bowMid2, rStart: 0.011, rEnd: 0.011, sides: 8, color: carbonLight, mat: matGloss, into: &out)
        addTube(from: bowMid2, to: wingRootLead, rStart: 0.011, rEnd: 0.012, sides: 8, color: carbonLight, mat: matGloss, into: &out)

        // Contoured recumbent mesh bucket seat & twin side cockpit rails + flight control sticks
        let gripL = SIMD3<Float>(-0.29, 0.56 + pose.steerAngle * 0.04, -0.14 - pose.steerAngle * 0.05)
        let gripR = SIMD3<Float>( 0.29, 0.56 - pose.steerAngle * 0.04, -0.14 + pose.steerAngle * 0.05)
        for side: Float in [-1, 1] {
            let railNose  = SIMD3<Float>(side * 0.24, 0.48, -1.16)
            let railFront = SIMD3<Float>(side * 0.26, 0.44, -0.78)
            let railMid   = SIMD3<Float>(side * 0.27, 0.42, -0.08)
            let railRear  = SIMD3<Float>(side * 0.20, 0.84, 0.40)
            addTube(from: noseTip + SIMD3<Float>(side * 0.04, 0, 0), to: railNose, rStart: 0.008, rEnd: 0.009, sides: 6, color: carbonCol, mat: matGloss, into: &out)
            addTube(from: railNose, to: railFront, rStart: 0.009, rEnd: 0.010, sides: 6, color: carbonCol, mat: matGloss, into: &out)
            addTube(from: railFront, to: railMid, rStart: 0.010, rEnd: 0.011, sides: 6, color: carbonCol, mat: matGloss, into: &out)
            addTube(from: railMid, to: railRear, rStart: 0.011, rEnd: 0.010, sides: 6, color: carbonCol, mat: matGloss, into: &out)
            addTube(from: railRear, to: SIMD3<Float>(0, 0.88, 0.42), rStart: 0.010, rEnd: 0.009, sides: 6, color: carbonCol, mat: matGloss, into: &out)

            // Side-stick flight control lever rising cleanly from cockpit rail to pilot's hand
            let stickBase = SIMD3<Float>(side * 0.27, 0.42, -0.14)
            let stickTop = side < 0 ? gripL : gripR
            addTube(from: stickBase, to: stickTop, rStart: 0.008, rEnd: 0.011, sides: 6, color: darkAlloy, mat: matMetal, into: &out)
        }
        // Recumbent ergonomic seat pan & reclined backrest cushion
        addEllipsoid(
            center: SIMD3<Float>(0, 0.37, -0.10),
            radii: SIMD3<Float>(0.19, 0.032, 0.20),
            forward: SIMD3<Float>(0, 0.12, -0.99),
            up: SIMD3<Float>(0, 0.99, 0.12),
            rings: 5, segs: 12,
            color: seatMeshCol, mat: matMatte, into: &out
        )
        addEllipsoid(
            center: SIMD3<Float>(0, 0.62, 0.18),
            radii: SIMD3<Float>(0.18, 0.028, 0.28),
            forward: SIMD3<Float>(0, 0.72, 0.69),
            up: SIMD3<Float>(0, 0.69, -0.72),
            rings: 5, segs: 12,
            color: seatMeshCol, mat: matMatte, into: &out
        )
        // Minimalist padded headrest behind pilot's nape
        addEllipsoid(
            center: SIMD3<Float>(0, 0.90, 0.37),
            radii: SIMD3<Float>(0.085, 0.048, 0.036),
            forward: SIMD3<Float>(0, 0, -1),
            up: SIMD3<Float>(0, 1, 0),
            rings: 4, segs: 10,
            color: seatMeshCol, mat: matMatte, into: &out
        )

        // ============================================================
        // 2. RECUMBENT CRANKSET, PEDAL DRIVE TRANSMISSION & PUSHER PROPELLER
        // ============================================================
        addTube(from: bb - SIMD3<Float>(0.048, 0, 0), to: bb + SIMD3<Float>(0.048, 0, 0), rStart: 0.022, rEnd: 0.022, sides: 10, color: carbonCol, mat: matGloss, into: &out)
        addTube(from: bb + SIMD3<Float>(0.050, 0, 0), to: bb + SIMD3<Float>(0.058, 0, 0), rStart: 0.088, rEnd: 0.088, sides: 16, color: alloyCol, mat: matMetal, into: &out)

        // Slender metallic drive chain/belt running from recumbent chainring -> rear transfer pulley -> pusher prop hub!
        let xferHub = SIMD3<Float>(0.052, 0.42, 0.44)
        addTube(from: bb + SIMD3<Float>(0.054, 0.068, 0), to: xferHub + SIMD3<Float>(0, 0.032, 0), rStart: 0.004, rEnd: 0.004, sides: 6, color: alloyCol, mat: matMetal, into: &out)
        addTube(from: bb + SIMD3<Float>(0.054, -0.068, 0), to: xferHub + SIMD3<Float>(0, -0.032, 0), rStart: 0.004, rEnd: 0.004, sides: 6, color: alloyCol, mat: matMetal, into: &out)
        addTube(from: xferHub - SIMD3<Float>(0.010, 0, 0), to: xferHub + SIMD3<Float>(0.012, 0, 0), rStart: 0.036, rEnd: 0.036, sides: 12, color: alloyCol, mat: matMetal, into: &out)
        // Vertical drive belt/shaft rising cleanly up the rear pylon to the pusher propeller gearbox
        addTube(from: xferHub, to: propMount + SIMD3<Float>(0.032, 0, 0), rStart: 0.005, rEnd: 0.005, sides: 6, color: alloyCol, mat: matMetal, into: &out)
        addTube(from: propMount, to: propHub, rStart: 0.018, rEnd: 0.015, sides: 10, color: carbonCol, mat: matGloss, into: &out)
        // Forward diagonal brace stabilizing the propeller nacelle strictly forward of the z=0.78 propeller sweep plane!
        addTube(from: SIMD3<Float>(0, 0.66, 0.44), to: propHub - SIMD3<Float>(0, 0.02, 0.14), rStart: 0.008, rEnd: 0.007, sides: 6, color: carbonLight, mat: matGloss, into: &out)
        // Streamlined metallic propeller spinner cone
        addEllipsoid(
            center: propHub + SIMD3<Float>(0, 0, 0.028),
            radii: SIMD3<Float>(0.036, 0.036, 0.068),
            forward: SIMD3<Float>(0, 0, 1),
            up: SIMD3<Float>(0, 1, 0),
            rings: 5, segs: 12,
            color: alloyCol, mat: matMetal, into: &out
        )

        // Two ultra-slender, subtly twisted gossamer propeller blades coupled at exact 3:1 integer ratio to pedal crankAngle!
        // Integer multiplier guarantees C-infinity continuity across crankAngle 2*pi wraparound.
        let propAngle = pose.crankAngle * 3.0
        for bladeIdx in 0..<2 {
            let ang = propAngle + Float(bladeIdx) * .pi
            let radDir = SIMD3<Float>(cos(ang), sin(ang), 0)
            let tanDir = SIMD3<Float>(-sin(ang), cos(ang), 0)
            let bRoot = propHub + radDir * 0.035 + SIMD3<Float>(0, 0, 0.015)
            let bMid  = propHub + radDir * (Self.gossamerPropRadius * 0.56) + tanDir * 0.016 + SIMD3<Float>(0, 0, 0.020)
            let bTip  = propHub + radDir * Self.gossamerPropRadius + tanDir * 0.008 + SIMD3<Float>(0, 0, 0.012)
            // Subtle tapered airfoil blades with sleek dark carbon tip band
            addTube(from: bRoot, to: bMid, rStart: 0.013, rEnd: 0.021, sides: 6, color: propWoodCol, mat: matGloss, into: &out)
            addTube(from: bMid, to: bTip, rStart: 0.021, rEnd: 0.006, sides: 6, color: carbonLight, mat: matGloss, into: &out)
        }

        // Recumbent cranks & pedals
        let crankLen: Float = 0.165
        let crankArmX: Float = 0.080
        let pedalX: Float = 0.125
        let pedalR = bb + SIMD3<Float>( pedalX, crankLen * cos(thetaR), -crankLen * sin(thetaR))
        let pedalL = bb + SIMD3<Float>(-pedalX, crankLen * cos(thetaL), -crankLen * sin(thetaL))
        for (side, theta, pedalPos) in [(Float(1), thetaR, pedalR), (Float(-1), thetaL, pedalL)] {
            let crankRoot = bb + SIMD3<Float>(side * crankArmX, 0, 0)
            let crankTip  = bb + SIMD3<Float>(side * crankArmX, crankLen * cos(theta), -crankLen * sin(theta))
            addTube(from: crankRoot, to: crankTip, rStart: 0.013, rEnd: 0.010, sides: 8, color: alloyCol, mat: matMetal, into: &out)
            addTube(from: crankTip, to: pedalPos + SIMD3<Float>(side * 0.018, 0, 0), rStart: 0.009, rEnd: 0.009, sides: 6, color: seatMeshCol, mat: matMatte, into: &out)
        }

        // ============================================================
        // 3. BROAD 10m GOSSAMER PARASOL WING STRUCTURE & EMPENNAGE
        // ============================================================
        let wingSpanSegs = 14
        for side: Float in [-1, 1] {
            // Continuous leading-edge D-box spar, main carbon spar, and gossamer trailing wire
            for i in 0..<wingSpanSegs {
                let u0 = Float(i) / Float(wingSpanSegs)
                let u1 = Float(i + 1) / Float(wingSpanSegs)
                let l0 = gossamerWingPoint(side: side, u: u0, v: 0.0, wingFlex: wingFlex)
                let l1 = gossamerWingPoint(side: side, u: u1, v: 0.0, wingFlex: wingFlex)
                let rLead0: Float = 0.017 * (1.0 - u0 * 0.56)
                let rLead1: Float = 0.017 * (1.0 - u1 * 0.56)
                addTube(from: l0, to: l1, rStart: rLead0, rEnd: rLead1, sides: 8, color: carbonCol, mat: matGloss, into: &out)

                let m0 = gossamerWingPoint(side: side, u: u0, v: 0.28, wingFlex: wingFlex)
                let m1 = gossamerWingPoint(side: side, u: u1, v: 0.28, wingFlex: wingFlex)
                addTube(from: m0, to: m1, rStart: rLead0 * 0.82, rEnd: rLead1 * 0.82, sides: 7, color: alloyCol, mat: matMetal, into: &out)

                let t0 = gossamerWingPoint(side: side, u: u0, v: 1.0, wingFlex: wingFlex)
                let t1 = gossamerWingPoint(side: side, u: u1, v: 1.0, wingFlex: wingFlex)
                addTube(from: t0, to: t1, rStart: 0.0045, rEnd: 0.0040, sides: 5, color: carbonLight, mat: matMetal, into: &out)
            }

            // 8 delicate cambered airfoil ribs per wing (16 across the full 10m span!)
            for rIdx in 1...8 {
                let u = Float(rIdx) / 8.5
                let p0 = gossamerWingPoint(side: side, u: u, v: 0.0, wingFlex: wingFlex)
                let p1 = gossamerWingPoint(side: side, u: u, v: 0.34, wingFlex: wingFlex)
                let p2 = gossamerWingPoint(side: side, u: u, v: 0.68, wingFlex: wingFlex)
                let p3 = gossamerWingPoint(side: side, u: u, v: 1.0, wingFlex: wingFlex)
                addTube(from: p0, to: p1, rStart: 0.0065, rEnd: 0.0055, sides: 5, color: carbonLight, mat: matGloss, into: &out)
                addTube(from: p1, to: p2, rStart: 0.0055, rEnd: 0.0045, sides: 5, color: carbonLight, mat: matGloss, into: &out)
                addTube(from: p2, to: p3, rStart: 0.0045, rEnd: 0.0035, sides: 5, color: carbonLight, mat: matGloss, into: &out)
            }

            // Classic Gossamer flying wires & kingpost rigging stays bracing the high-aspect wing
            let wireInner = gossamerWingPoint(side: side, u: 0.42, v: 0.28, wingFlex: wingFlex)
            let wireOuter = gossamerWingPoint(side: side, u: 0.72, v: 0.28, wingFlex: wingFlex)
            let wireUpper = gossamerWingPoint(side: side, u: 0.50, v: 0.28, wingFlex: wingFlex)
            addTube(from: keelUnder, to: wireInner, rStart: 0.0042, rEnd: 0.0036, sides: 5, color: alloyCol, mat: matMetal, into: &out)
            addTube(from: keelUnder, to: wireOuter, rStart: 0.0034, rEnd: 0.0030, sides: 5, color: alloyCol, mat: matMetal, into: &out)
            addTube(from: kingpostTop, to: wireUpper, rStart: 0.0034, rEnd: 0.0030, sides: 5, color: alloyCol, mat: matMetal, into: &out)

            // Broad gossamer horizontal stabilizer spars at the tail boom end
            let stabLead = SIMD3<Float>(side * 0.92, 0.74 + wingFlex * 0.03, 2.24)
            let stabTrail = SIMD3<Float>(side * 0.78, 0.73 + wingFlex * 0.03, 2.54)
            addTube(from: tailRoot + SIMD3<Float>(0, 0, -0.22), to: stabLead, rStart: 0.0085, rEnd: 0.005, sides: 6, color: carbonCol, mat: matGloss, into: &out)
            addTube(from: tailRoot + SIMD3<Float>(0, 0, 0.16), to: stabTrail, rStart: 0.0055, rEnd: 0.0038, sides: 5, color: carbonLight, mat: matGloss, into: &out)
            addTube(from: stabLead, to: stabTrail, rStart: 0.0045, rEnd: 0.0038, sides: 5, color: carbonLight, mat: matGloss, into: &out)
        }
        // Center wing rib + graceful vertical tail fin spar
        let finTopLead = SIMD3<Float>(0, 1.46, 2.34)
        let finTopRear = SIMD3<Float>(0, 1.40, 2.58)
        let finBaseLead = tailRoot + SIMD3<Float>(0, 0, -0.26)
        let finBaseRear = tailRoot + SIMD3<Float>(0, 0, 0.18)
        addTube(from: wingRootLead, to: wingRootRear, rStart: 0.011, rEnd: 0.008, sides: 7, color: carbonCol, mat: matGloss, into: &out)
        addTube(from: finBaseLead, to: finTopLead, rStart: 0.009, rEnd: 0.006, sides: 6, color: carbonCol, mat: matGloss, into: &out)
        addTube(from: finTopLead, to: finTopRear, rStart: 0.006, rEnd: 0.0045, sides: 5, color: carbonLight, mat: matGloss, into: &out)
        addTube(from: finTopRear, to: finBaseRear, rStart: 0.0045, rEnd: 0.0055, sides: 5, color: carbonLight, mat: matGloss, into: &out)

        // ============================================================
        // 4. RECLINING ARTICULATED HUMAN PILOT (Recumbent Pedaling!)
        // ============================================================
        let hipSwayX = sin(thetaR) * 0.006 * activePedalMask
        let hipDropY = -cos(thetaR) * 0.008 * activePedalMask
        let torsoTwist = -sin(thetaR) * 0.014 * activePedalMask

        // Reclined ~46 deg back in the recumbent sling seat (back resting toward +Z, chest facing up-and-forward -Z/+Y)
        let pelvisCenter    = SIMD3<Float>(hipSwayX, 0.44, -0.10)
        let shouldersCenter = SIMD3<Float>(0, 0.80 + idleBreatheY, 0.28)

        let spineVec = shouldersCenter - pelvisCenter
        let spineLen = max(0.2, simd_length(spineVec))
        let spineDir = spineVec / spineLen
        let baseRight = SIMD3<Float>(1, 0, 0)
        let baseBack = simd_normalize(simd_cross(baseRight, spineDir)) // points down-and-back out of reclining pilot's back!
        let cTw = cos(torsoTwist), sTw = sin(torsoTwist)
        let torsoRight = simd_normalize(baseRight * cTw + baseBack * sTw)
        let torsoBack  = simd_normalize(simd_cross(torsoRight, spineDir))

        // Neck rises from reclined collar and tilts forward so the pilot gazes comfortably ahead over the nose!
        let neckBase = pelvisCenter + spineDir * (spineLen * 1.02) + torsoBack * 0.010
        let headCenter = neckBase + SIMD3<Float>(0, 0.145, -0.028)

        addSculptedAnatomicalTorso(
            pelvis: pelvisCenter,
            spineDir: spineDir,
            baseRight: baseRight,
            baseBack: baseBack,
            torsoTwist: torsoTwist,
            spineLen: spineLen,
            standAmount: 0.0,
            hipDropY: hipDropY,
            bibCol: bibCol,
            jerseyCol: jerseyCol,
            jerseyTrim: jerseyTrim,
            into: &out
        )

        let neckStart = neckBase - spineDir * 0.020
        let neckEnd = headCenter - SIMD3<Float>(0, 0.022, 0.006)
        addLoftedLimb(
            stations: [
                (pos: neckStart, rx: 0.056, ry: 0.058, color: skinCol, mat: matSkin),
                (pos: simd_mix(neckStart, neckEnd, SIMD3<Float>(repeating: 0.50)), rx: 0.050, ry: 0.053, color: skinCol, mat: matSkin),
                (pos: neckEnd, rx: 0.052, ry: 0.056, color: skinCol, mat: matSkin)
            ],
            refUp: SIMD3<Float>(0, 0, 1),
            sides: 12,
            capStart: false,
            capEnd: true,
            into: &out
        )

        let headYaw = max(-0.85, min(0.85, pose.lookYaw * 0.95 + pose.steerAngle * 0.45))
        let headFwd = simd_normalize(SIMD3<Float>(sin(headYaw), -0.04, -cos(headYaw)))
        let headUp  = simd_normalize(SIMD3<Float>(0, 1, 0) - headFwd * simd_dot(SIMD3<Float>(0, 1, 0), headFwd))
        let headRight = simd_normalize(simd_cross(headFwd, headUp))

        addEllipsoid(
            center: headCenter,
            radii: SIMD3<Float>(0.080, 0.095, 0.092),
            forward: headFwd,
            up: headUp,
            rings: 6, segs: 14,
            color: skinCol, mat: matSkin, into: &out
        )
        for side: Float in [-1, 1] {
            addEllipsoid(
                center: headCenter + headRight * (side * 0.078) - headUp * 0.008 - headFwd * 0.008,
                radii: SIMD3<Float>(0.013, 0.026, 0.018),
                forward: headFwd,
                up: headUp,
                rings: 4, segs: 8,
                color: skinCol, mat: matSkin, into: &out
            )
        }
        addEllipsoid(
            center: headCenter - headFwd * 0.024 + headUp * 0.010,
            radii: SIMD3<Float>(0.079, 0.082, 0.082),
            forward: headFwd,
            up: headUp,
            rings: 5, segs: 12,
            color: hairCol, mat: matMatte, into: &out
        )
        addSculptedAeroHelmet(
            headCenter: headCenter,
            headFwd: headFwd,
            headUp: headUp,
            headRight: headRight,
            helmetCol: helmetCol,
            helmetCradle: helmetCradle,
            jerseyCol: zoneBaseCol,
            visorCol: visorCol,
            into: &out
        )

        // Recumbent pedaling legs extending forward toward the nose crankset (knees pump upward +Y!)
        let thighLen: Float = 0.475
        let shinLen: Float  = 0.465
        for (side, theta, pedalPos) in [(Float(1), thetaR, pedalR), (Float(-1), thetaL, pedalL)] {
            let hipJoint = pelvisCenter + SIMD3<Float>(side * 0.096, 0.012 + side * hipDropY, -0.055)
            // Recumbent ankle flexion: foot upright on forward pedal, toes pointing up-and-slightly-forward
            let ankleTilt: Float = 0.24 + 0.16 * sin(theta)
            let footFwd = simd_normalize(SIMD3<Float>(0, cos(ankleTilt), -sin(ankleTilt))) // heel -> toe
            let footUp  = simd_normalize(SIMD3<Float>(0, sin(ankleTilt),  cos(ankleTilt))) // sole -> instep (facing back)
            let shoeCenter = pedalPos + footUp * 0.036 + footFwd * 0.015
            let ankleJoint = pedalPos + footUp * 0.078 - footFwd * 0.045

            let kneeJoint = solveTwoBoneIK(
                root: hipJoint,
                target: ankleJoint,
                len1: thighLen,
                len2: shinLen,
                poleDir: SIMD3<Float>(side * 0.08, 1.0, -0.22)
            )

            let thighMid  = simd_mix(hipJoint, kneeJoint, SIMD3<Float>(repeating: 0.36))
            let bibEnd    = simd_mix(hipJoint, kneeJoint, SIMD3<Float>(repeating: 0.65))
            let cuffEnd   = simd_mix(hipJoint, kneeJoint, SIMD3<Float>(repeating: 0.71))
            let lowerQuad = simd_mix(hipJoint, kneeJoint, SIMD3<Float>(repeating: 0.86))
            let calfTop   = simd_mix(kneeJoint, ankleJoint, SIMD3<Float>(repeating: 0.14))
            let calfPeak  = simd_mix(kneeJoint, ankleJoint, SIMD3<Float>(repeating: 0.34))
            let calfTaper = simd_mix(kneeJoint, ankleJoint, SIMD3<Float>(repeating: 0.56))
            let sockTop   = simd_mix(kneeJoint, ankleJoint, SIMD3<Float>(repeating: 0.69))

            addLoftedLimb(
                stations: [
                    (pos: hipJoint + SIMD3<Float>(0, 0.012, 0.018), rx: 0.089, ry: 0.095, color: bibCol, mat: matBib),
                    (pos: thighMid, rx: 0.080, ry: 0.086, color: bibCol, mat: matBib),
                    (pos: bibEnd, rx: 0.070, ry: 0.074, color: bibCol, mat: matBib),
                    (pos: cuffEnd, rx: 0.068, ry: 0.072, color: bibCuffCol, mat: matBib)
                ],
                refUp: SIMD3<Float>(0, 1, 0),
                sides: 16,
                capStart: true,
                capEnd: false,
                into: &out
            )
            addLoftedLimb(
                stations: [
                    (pos: cuffEnd, rx: 0.066, ry: 0.069, color: skinCol, mat: matSkin),
                    (pos: lowerQuad, rx: 0.058, ry: 0.060, color: skinCol, mat: matSkin),
                    (pos: kneeJoint, rx: 0.050, ry: 0.055, color: skinCol, mat: matSkin),
                    (pos: calfTop, rx: 0.051, ry: 0.054, color: skinCol, mat: matSkin),
                    (pos: calfPeak + SIMD3<Float>(0, -0.008, 0.004), rx: 0.058, ry: 0.063, color: skinCol, mat: matSkin),
                    (pos: calfTaper, rx: 0.043, ry: 0.046, color: skinCol, mat: matSkin),
                    (pos: sockTop, rx: 0.035, ry: 0.038, color: skinCol, mat: matSkin)
                ],
                refUp: SIMD3<Float>(0, 1, 0),
                sides: 16,
                capStart: false,
                capEnd: false,
                into: &out
            )
            addLoftedLimb(
                stations: [
                    (pos: sockTop, rx: 0.038, ry: 0.041, color: sockCol, mat: matMatte),
                    (pos: simd_mix(sockTop, ankleJoint, SIMD3<Float>(repeating: 0.55)), rx: 0.036, ry: 0.039, color: sockCol, mat: matMatte),
                    (pos: ankleJoint, rx: 0.034, ry: 0.037, color: sockCol, mat: matMatte)
                ],
                refUp: SIMD3<Float>(0, 1, 0),
                sides: 14,
                capStart: false,
                capEnd: true,
                into: &out
            )
            addEllipsoid(
                center: shoeCenter,
                radii: SIMD3<Float>(0.043, 0.035, 0.118),
                forward: footFwd,
                up: footUp,
                rings: 6, segs: 12,
                color: shoeCol, mat: matGloss, extraY: 2.0, into: &out
            )
            addEllipsoid(
                center: shoeCenter - footUp * 0.023,
                radii: SIMD3<Float>(0.044, 0.015, 0.120),
                forward: footFwd,
                up: footUp,
                rings: 4, segs: 10,
                color: shoeSoleCol, mat: matMatte, into: &out
            )
        }

        // Reclining pilot arms gripping the twin gossamer side-control sticks
        let upperArmLen: Float = 0.345
        let forearmLen: Float  = 0.335
        for (side, gripPos) in [(Float(-1), gripL), (Float(1), gripR)] {
            let shoulderRoot = pelvisCenter
                + spineDir * (spineLen * 0.82)
                + torsoRight * (side * 0.105)
                + torsoBack * 0.016
            let shoulderJoint = pelvisCenter
                + spineDir * (spineLen * 0.80)
                + torsoRight * (side * 0.162)
                + torsoBack * 0.008
            let wristTarget = gripPos + SIMD3<Float>(0, 0.010, 0.024)

            let elbowJoint = solveTwoBoneIK(
                root: shoulderJoint,
                target: wristTarget,
                len1: upperArmLen,
                len2: forearmLen,
                poleDir: SIMD3<Float>(side * 0.45, -0.78, 0.42)
            )
            let upperArmDir = simd_normalize(elbowJoint - shoulderJoint)
            let bezP0 = shoulderRoot
            let bezP1 = pelvisCenter
                + spineDir * (spineLen * 0.83)
                + torsoRight * (side * 0.174)
                + torsoBack * 0.014
            let bezP2 = shoulderJoint + upperArmDir * (upperArmLen * 0.34)
            func quadBez(_ u: Float) -> SIMD3<Float> {
                let mu = 1.0 - u
                return bezP0 * (mu * mu) + bezP1 * (2.0 * mu * u) + bezP2 * (u * u)
            }

            let sleeveMid  = simd_mix(shoulderJoint, elbowJoint, SIMD3<Float>(repeating: 0.50))
            let sleeveEnd  = simd_mix(shoulderJoint, elbowJoint, SIMD3<Float>(repeating: 0.67))
            let cuffEnd    = simd_mix(shoulderJoint, elbowJoint, SIMD3<Float>(repeating: 0.73))
            let upperArmLo = simd_mix(shoulderJoint, elbowJoint, SIMD3<Float>(repeating: 0.88))
            let foreHi     = simd_mix(elbowJoint, wristTarget, SIMD3<Float>(repeating: 0.26))
            let foreMid    = simd_mix(elbowJoint, wristTarget, SIMD3<Float>(repeating: 0.64))

            addLoftedLimb(
                stations: [
                    (pos: quadBez(0.00), rx: 0.068, ry: 0.072, color: jerseyCol, mat: matJersey),
                    (pos: quadBez(0.32), rx: 0.064, ry: 0.069, color: jerseyCol, mat: matJersey),
                    (pos: quadBez(0.62), rx: 0.059, ry: 0.063, color: jerseyCol, mat: matJersey),
                    (pos: quadBez(0.88), rx: 0.053, ry: 0.056, color: jerseyCol, mat: matJersey),
                    (pos: sleeveMid,     rx: 0.047, ry: 0.050, color: jerseyCol, mat: matJersey),
                    (pos: sleeveEnd,     rx: 0.044, ry: 0.046, color: jerseyCol, mat: matJersey)
                ],
                refUp: SIMD3<Float>(0, 1, 0),
                sides: 16,
                capStart: false,
                capEnd: false,
                jerseySleeveSide: side,
                into: &out
            )
            addLoftedLimb(
                stations: [
                    (pos: sleeveEnd, rx: 0.0445, ry: 0.0465, color: jerseyTrim, mat: matMatte),
                    (pos: cuffEnd,   rx: 0.0435, ry: 0.0455, color: jerseyTrim, mat: matMatte)
                ],
                refUp: SIMD3<Float>(0, 1, 0),
                sides: 14,
                capStart: false,
                capEnd: false,
                into: &out
            )
            addLoftedLimb(
                stations: [
                    (pos: cuffEnd, rx: 0.042, ry: 0.044, color: skinCol, mat: matSkin),
                    (pos: upperArmLo, rx: 0.039, ry: 0.041, color: skinCol, mat: matSkin),
                    (pos: elbowJoint, rx: 0.037, ry: 0.039, color: skinCol, mat: matSkin),
                    (pos: foreHi, rx: 0.039, ry: 0.041, color: skinCol, mat: matSkin),
                    (pos: foreMid, rx: 0.033, ry: 0.035, color: skinCol, mat: matSkin),
                    (pos: wristTarget, rx: 0.026, ry: 0.028, color: skinCol, mat: matSkin)
                ],
                refUp: SIMD3<Float>(0, 1, 0),
                sides: 12,
                capStart: false,
                capEnd: true,
                into: &out
            )
            addEllipsoid(
                center: gripPos + SIMD3<Float>(0, 0.008, -0.005),
                radii: SIMD3<Float>(0.035, 0.031, 0.047),
                forward: SIMD3<Float>(0, 0.1, -0.99),
                up: SIMD3<Float>(0, 0.99, 0.1),
                rings: 4, segs: 8,
                color: gloveCol, mat: matMatte, into: &out
            )
        }

        // Apply uniform heroic scale around origin
        if riderScale != 1.0 {
            for i in 0..<out.count {
                out[i].position *= riderScale
            }
        }
    }

    /// Builds the translucent backlit Gossamer Mylar wing, tail empennage, sheer nose fairing,
    /// subtle pedal-driven spinning pusher-propeller motion-blur disc, and kingpost silk tell-tale streamer
    /// (`effectKind = 4.0` sails, `5.0` prop blur, `11.0` aviation silk tell-tale ribbon).
    public static func buildGliderWingSails(
        wingFlex: Float = 0.0,
        crankAngle: Float = 0.0,
        cadenceRPM: Float = 85.0,
        isPaused: Bool = false,
        workoutEffort: Float = 0.0,
        visualTime: Float = 0.0,
        wispPhaseOffset: Float = 0.0,
        into out: inout [RideVertex]
    ) {
        out.removeAll(keepingCapacity: true)
        let sailCol = SIMD4<Float>(0.99, 0.96, 0.89, 1.0) // luminous pearl-cream gossamer Mylar film
        let wingExtra = SIMD4<Float>(4.0, 0.0, 0.0, 1.0)  // extra.y = 0 => full wing sail with ribs
        let tailExtra = SIMD4<Float>(4.0, 0.35, 0.0, 1.0) // extra.y = 0.35 => lighter empennage film
        let canopyExtra = SIMD4<Float>(4.0, 1.0, 0.0, 1.0) // extra.y = 1.0 => ultra-sheer cockpit Mylar windscreen
        let spanSegs = 20
        let chordSegs = 6

        for side: Float in [-1, 1] {
            // 1. Broad 10m Gossamer Mylar main wing membrane
            for i in 0..<spanSegs {
                let u0 = Float(i) / Float(spanSegs)
                let u1 = Float(i + 1) / Float(spanSegs)
                for j in 0..<chordSegs {
                    let v0 = Float(j) / Float(chordSegs)
                    let v1 = Float(j + 1) / Float(chordSegs)

                    let p00 = gossamerWingPoint(side: side, u: u0, v: v0, wingFlex: wingFlex) * riderScale
                    let p10 = gossamerWingPoint(side: side, u: u1, v: v0, wingFlex: wingFlex) * riderScale
                    let p01 = gossamerWingPoint(side: side, u: u0, v: v1, wingFlex: wingFlex) * riderScale
                    let p11 = gossamerWingPoint(side: side, u: u1, v: v1, wingFlex: wingFlex) * riderScale

                    var n = simd_cross(p01 - p00, p10 - p00)
                    if n.y < 0 { n = -n }
                    let nLen = simd_length(n)
                    n = nLen > 1e-6 ? (n / nLen) : SIMD3<Float>(0, 1, 0)

                    out.append(RideVertex(position: p00, normal: n, color: sailCol, uv: SIMD2(u0, v0), extra: wingExtra))
                    out.append(RideVertex(position: p01, normal: n, color: sailCol, uv: SIMD2(u0, v1), extra: wingExtra))
                    out.append(RideVertex(position: p10, normal: n, color: sailCol, uv: SIMD2(u1, v0), extra: wingExtra))
                    out.append(RideVertex(position: p10, normal: n, color: sailCol, uv: SIMD2(u1, v0), extra: wingExtra))
                    out.append(RideVertex(position: p01, normal: n, color: sailCol, uv: SIMD2(u0, v1), extra: wingExtra))
                    out.append(RideVertex(position: p11, normal: n, color: sailCol, uv: SIMD2(u1, v1), extra: wingExtra))
                }
            }

            // 2. Horizontal tail elevator gossamer membrane
            let tailRoot = SIMD3<Float>(0, 0.72, 2.38)
            let h00 = (tailRoot + SIMD3<Float>(0, 0, -0.22)) * riderScale
            let h01 = (tailRoot + SIMD3<Float>(0, 0,  0.16)) * riderScale
            let h10 = SIMD3<Float>(side * 0.92, 0.74 + wingFlex * 0.03, 2.24) * riderScale
            let h11 = SIMD3<Float>(side * 0.78, 0.73 + wingFlex * 0.03, 2.54) * riderScale
            var hn = simd_cross(h01 - h00, h10 - h00)
            if hn.y < 0 { hn = -hn }
            let hnLen = simd_length(hn)
            hn = hnLen > 1e-6 ? (hn / hnLen) : SIMD3<Float>(0, 1, 0)
            out.append(RideVertex(position: h00, normal: hn, color: sailCol, uv: SIMD2(0, 0), extra: tailExtra))
            out.append(RideVertex(position: h01, normal: hn, color: sailCol, uv: SIMD2(0, 1), extra: tailExtra))
            out.append(RideVertex(position: h10, normal: hn, color: sailCol, uv: SIMD2(1, 0), extra: tailExtra))
            out.append(RideVertex(position: h10, normal: hn, color: sailCol, uv: SIMD2(1, 0), extra: tailExtra))
            out.append(RideVertex(position: h01, normal: hn, color: sailCol, uv: SIMD2(0, 1), extra: tailExtra))
            out.append(RideVertex(position: h11, normal: hn, color: sailCol, uv: SIMD2(1, 1), extra: tailExtra))

            // 3. Whisper-sheer gossamer Mylar nose & side cockpit fairing (clears pedaling shoes & keeps pilot clear from behind!)
            let nose = SIMD3<Float>(0, 0.50, -1.56) * riderScale
            let bow1 = SIMD3<Float>(0, 0.96, -1.24) * riderScale
            let bow2 = SIMD3<Float>(0, 1.34, -0.94) * riderScale
            let rNose  = SIMD3<Float>(side * 0.24, 0.48, -1.16) * riderScale
            let rFront = SIMD3<Float>(side * 0.26, 0.44, -0.78) * riderScale
            let rMid   = SIMD3<Float>(side * 0.27, 0.42, -0.08) * riderScale
            let nSide  = simd_normalize(SIMD3<Float>(side, 0.35, -0.35))
            out.append(RideVertex(position: nose,   normal: nSide, color: sailCol, uv: SIMD2(0.0, 0.0), extra: canopyExtra))
            out.append(RideVertex(position: bow1,   normal: nSide, color: sailCol, uv: SIMD2(0.4, 0.0), extra: canopyExtra))
            out.append(RideVertex(position: rNose,  normal: nSide, color: sailCol, uv: SIMD2(0.3, 1.0), extra: canopyExtra))
            out.append(RideVertex(position: bow1,   normal: nSide, color: sailCol, uv: SIMD2(0.4, 0.0), extra: canopyExtra))
            out.append(RideVertex(position: rFront, normal: nSide, color: sailCol, uv: SIMD2(0.6, 1.0), extra: canopyExtra))
            out.append(RideVertex(position: rNose,  normal: nSide, color: sailCol, uv: SIMD2(0.3, 1.0), extra: canopyExtra))
            out.append(RideVertex(position: bow1,   normal: nSide, color: sailCol, uv: SIMD2(0.4, 0.0), extra: canopyExtra))
            out.append(RideVertex(position: bow2,   normal: nSide, color: sailCol, uv: SIMD2(1.0, 0.2), extra: canopyExtra))
            out.append(RideVertex(position: rFront, normal: nSide, color: sailCol, uv: SIMD2(0.6, 1.0), extra: canopyExtra))
            out.append(RideVertex(position: bow2,   normal: nSide, color: sailCol, uv: SIMD2(1.0, 0.2), extra: canopyExtra))
            out.append(RideVertex(position: rMid,   normal: nSide, color: sailCol, uv: SIMD2(1.0, 1.0), extra: canopyExtra))
            out.append(RideVertex(position: rFront, normal: nSide, color: sailCol, uv: SIMD2(0.6, 1.0), extra: canopyExtra))
        }

        // 4. Vertical tail rudder gossamer membrane
        let tailRoot = SIMD3<Float>(0, 0.72, 2.38)
        let f00 = (tailRoot + SIMD3<Float>(0, 0, -0.26)) * riderScale
        let f01 = (tailRoot + SIMD3<Float>(0, 0,  0.18)) * riderScale
        let f10 = SIMD3<Float>(0, 1.46, 2.34) * riderScale
        let f11 = SIMD3<Float>(0, 1.40, 2.58) * riderScale
        let fn = SIMD3<Float>(1, 0, 0)
        out.append(RideVertex(position: f00, normal: fn, color: sailCol, uv: SIMD2(0, 0), extra: tailExtra))
        out.append(RideVertex(position: f01, normal: fn, color: sailCol, uv: SIMD2(0, 1), extra: tailExtra))
        out.append(RideVertex(position: f10, normal: fn, color: sailCol, uv: SIMD2(1, 0), extra: tailExtra))
        out.append(RideVertex(position: f10, normal: fn, color: sailCol, uv: SIMD2(1, 0), extra: tailExtra))
        out.append(RideVertex(position: f01, normal: fn, color: sailCol, uv: SIMD2(0, 1), extra: tailExtra))
        out.append(RideVertex(position: f11, normal: fn, color: sailCol, uv: SIMD2(1, 1), extra: tailExtra))

        // 5. Subtle pedal-driven spinning pusher-propeller motion-blur halo disc (`effectKind = 5.0`)
        let spinStrength: Float = isPaused ? 0.0 : max(0.0, min(1.0, (cadenceRPM - 6.0) / 62.0))
        if spinStrength > 0.01 {
            let propCenter = (Self.gossamerPropHub + SIMD3<Float>(0, 0, 0.016)) * riderScale
            let propR = Self.gossamerPropRadius * riderScale
            let propAngle = crankAngle * 3.0
            let propExtra = SIMD4<Float>(5.0, spinStrength, propAngle, 1.0)
            let propCol = SIMD4<Float>(0.98, 0.95, 0.88, 1.0)
            let pNorm = SIMD3<Float>(0, 0, 1)
            let discSegs = 28
            for i in 0..<discSegs {
                let a0 = Float(i) / Float(discSegs) * (.pi * 2.0)
                let a1 = Float(i + 1) / Float(discSegs) * (.pi * 2.0)
                let p0 = propCenter + SIMD3<Float>(cos(a0) * propR, sin(a0) * propR, 0)
                let p1 = propCenter + SIMD3<Float>(cos(a1) * propR, sin(a1) * propR, 0)
                out.append(RideVertex(position: propCenter, normal: pNorm, color: propCol, uv: SIMD2(0.5, 0.5), extra: propExtra))
                out.append(RideVertex(position: p0,         normal: pNorm, color: propCol, uv: SIMD2(0.5 + 0.5 * cos(a0), 0.5 + 0.5 * sin(a0)), extra: propExtra))
                out.append(RideVertex(position: p1,         normal: pNorm, color: propCol, uv: SIMD2(0.5 + 0.5 * cos(a1), 0.5 + 0.5 * sin(a1)), extra: propExtra))
            }
        }

        // 6. Classic glider kingpost silk tell-tale wind streamer (`effectKind = 11.0`):
        //    crossed `+` ribbon geometry (vertical + horizontal strips) so it stays crisply readable from directly
        //    behind at all bank angles, uses monotonic integrated flutter phase (zero transition thrashing), and
        //    preserves frozen `visualTime` when paused!
        let clampedEffort = max(0.0, min(1.0, workoutEffort.isFinite ? workoutEffort : 0.0))
        let safeT = visualTime.isFinite ? visualTime : 0.0
        let safeWisp = wispPhaseOffset.isFinite ? wispPhaseOffset : 0.0
        let flutterPhase: Float = safeT * 4.2 + safeWisp * 22.0
        let wingRootMain = gossamerWingPoint(side: 1, u: 0.0, v: 0.28, wingFlex: wingFlex)
        let ribbonAnchor = (wingRootMain + SIMD3<Float>(0, 0.44, -0.02)) * riderScale
        let ribbonLen: Float = (0.72 + 0.26 * clampedEffort) * riderScale
        let ribbonSegs = 10
        let waveSpatial: Float = 4.6 + 6.4 * clampedEffort
        let waveAmpX: Float = (0.028 + 0.085 * clampedEffort) * riderScale
        let waveAmpY: Float = (0.014 + 0.042 * clampedEffort) * riderScale
        let droopMag: Float = (0.20 - 0.185 * clampedEffort) * riderScale
        let ribbonCol = SIMD4<Float>(0.96, 0.24, 0.12, 1.0)
        let ribbonExtra = SIMD4<Float>(11.0, clampedEffort, safeWisp, 1.0)

        var prevTop = SIMD3<Float>.zero
        var prevBot = SIMD3<Float>.zero
        var prevLeft = SIMD3<Float>.zero
        var prevRight = SIMD3<Float>.zero
        var prevU: Float = 0.0
        let rNormV = SIMD3<Float>(1, 0, 0)
        let rNormH = SIMD3<Float>(0, 1, 0)
        for i in 0...ribbonSegs {
            let u = Float(i) / Float(ribbonSegs)
            let env = u * u
            let flutterX = sin(u * waveSpatial - flutterPhase) * waveAmpX * env
            let flutterY = cos(u * (waveSpatial * 1.25) - flutterPhase * 1.18) * waveAmpY * env
            let center = ribbonAnchor + SIMD3<Float>(
                flutterX,
                -droopMag * env + flutterY,
                u * ribbonLen
            )
            // Tapered silk pennant (crossed `+` strip keeps clean visual width even when viewed dead-astern at 0° bank!)
            let halfH = (0.044 * (1.0 - 0.56 * u) + 0.012) * riderScale
            let halfW = halfH * 0.72
            let topP = center + SIMD3<Float>(0, halfH, 0)
            let botP = center - SIMD3<Float>(0, halfH, 0)
            let leftP = center - SIMD3<Float>(halfW, 0, 0)
            let rightP = center + SIMD3<Float>(halfW, 0, 0)
            if i > 0 {
                // Vertical ribbon plane
                out.append(RideVertex(position: prevTop, normal: rNormV, color: ribbonCol, uv: SIMD2(0.0, prevU), extra: ribbonExtra))
                out.append(RideVertex(position: topP,    normal: rNormV, color: ribbonCol, uv: SIMD2(0.0, u),     extra: ribbonExtra))
                out.append(RideVertex(position: prevBot, normal: rNormV, color: ribbonCol, uv: SIMD2(1.0, prevU), extra: ribbonExtra))
                out.append(RideVertex(position: prevBot, normal: rNormV, color: ribbonCol, uv: SIMD2(1.0, prevU), extra: ribbonExtra))
                out.append(RideVertex(position: topP,    normal: rNormV, color: ribbonCol, uv: SIMD2(0.0, u),     extra: ribbonExtra))
                out.append(RideVertex(position: botP,    normal: rNormV, color: ribbonCol, uv: SIMD2(1.0, u),     extra: ribbonExtra))
                // Crossed horizontal ribbon plane
                out.append(RideVertex(position: prevLeft,  normal: rNormH, color: ribbonCol, uv: SIMD2(0.0, prevU), extra: ribbonExtra))
                out.append(RideVertex(position: leftP,     normal: rNormH, color: ribbonCol, uv: SIMD2(0.0, u),     extra: ribbonExtra))
                out.append(RideVertex(position: prevRight, normal: rNormH, color: ribbonCol, uv: SIMD2(1.0, prevU), extra: ribbonExtra))
                out.append(RideVertex(position: prevRight, normal: rNormH, color: ribbonCol, uv: SIMD2(1.0, prevU), extra: ribbonExtra))
                out.append(RideVertex(position: leftP,     normal: rNormH, color: ribbonCol, uv: SIMD2(0.0, u),     extra: ribbonExtra))
                out.append(RideVertex(position: rightP,    normal: rNormH, color: ribbonCol, uv: SIMD2(1.0, u),     extra: ribbonExtra))
            }
            prevTop = topP
            prevBot = botP
            prevLeft = leftP
            prevRight = rightP
            prevU = u
        }
    }

    // MARK: - 2-Bone Analytic IK Solver

    public static func solveTwoBoneIK(
        root: SIMD3<Float>,
        target: SIMD3<Float>,
        len1: Float,
        len2: Float,
        poleDir: SIMD3<Float>
    ) -> SIMD3<Float> {
        let delta = target - root
        let rawDist = simd_length(delta)
        let minD = abs(len1 - len2) + 0.008
        let maxD = (len1 + len2) - 0.006
        let d = max(minD, min(maxD, rawDist))
        let dir = rawDist > 1e-5 ? (delta / rawDist) : SIMD3<Float>(0, -1, 0)

        let x = (len1 * len1 - len2 * len2 + d * d) / (2.0 * d)
        let h = sqrt(max(0, len1 * len1 - x * x))

        var perp = poleDir - dir * simd_dot(poleDir, dir)
        let pLen = simd_length(perp)
        if pLen > 1e-5 {
            perp /= pLen
        } else {
            perp = SIMD3<Float>(0, 0, -1)
        }
        return root + dir * x + perp * h
    }

    // MARK: - Smooth-Shaded Procedural Primitives

    private static func addRoadWheel(
        center: SIMD3<Float>,
        radius: Float,
        spinAngle: Float,
        steerYaw: Float,
        tireCol: SIMD4<Float>,
        rimCol: SIMD4<Float>,
        rimAccentCol: SIMD4<Float>,
        spokeCol: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let rightAxis = SIMD3<Float>(cos(steerYaw), 0, -sin(steerYaw))
        let fwdAxis   = SIMD3<Float>(-sin(steerYaw), 0, -cos(steerYaw))
        let upAxis    = SIMD3<Float>(0, 1, 0)

        // 1. Smooth 28-segment rubber tire + deep-section 45mm aero carbon rim + subtle rim decal accents
        let majorSegs = 28
        let minorSegs = 8
        let tireMinorR: Float = 0.019
        let tireMajorR: Float = radius - tireMinorR
        let rimMajorR: Float  = radius - 0.052
        let rimMinorR: Float  = 0.022

        func addTorus(majorR: Float, minorR: Float, xStretch: Float, color: SIMD4<Float>, accentColor: SIMD4<Float>?, mat: Float) {
            for i in 0..<majorSegs {
                let a0 = spinAngle + Float(i) / Float(majorSegs) * (.pi * 2.0)
                let a1 = spinAngle + Float(i + 1) / Float(majorSegs) * (.pi * 2.0)
                let rad0 = upAxis * cos(a0) + fwdAxis * sin(a0)
                let rad1 = upAxis * cos(a1) + fwdAxis * sin(a1)
                let c0 = center + rad0 * majorR
                let c1 = center + rad1 * majorR
                let isDecal = (accentColor != nil) && ((i % 14 == 0) || (i % 14 == 1))
                let segCol = isDecal ? (accentColor ?? color) : color

                for j in 0..<minorSegs {
                    let b0 = Float(j) / Float(minorSegs) * (.pi * 2.0)
                    let b1 = Float(j + 1) / Float(minorSegs) * (.pi * 2.0)

                    let n00 = simd_normalize(rad0 * cos(b0) + rightAxis * (sin(b0) * xStretch))
                    let n01 = simd_normalize(rad0 * cos(b1) + rightAxis * (sin(b1) * xStretch))
                    let n10 = simd_normalize(rad1 * cos(b0) + rightAxis * (sin(b0) * xStretch))
                    let n11 = simd_normalize(rad1 * cos(b1) + rightAxis * (sin(b1) * xStretch))

                    let p00 = c0 + (rad0 * cos(b0) + rightAxis * (sin(b0) * xStretch)) * minorR
                    let p01 = c0 + (rad0 * cos(b1) + rightAxis * (sin(b1) * xStretch)) * minorR
                    let p10 = c1 + (rad1 * cos(b0) + rightAxis * (sin(b0) * xStretch)) * minorR
                    let p11 = c1 + (rad1 * cos(b1) + rightAxis * (sin(b1) * xStretch)) * minorR

                    let ex = SIMD4<Float>(RideMaterialID.rider.rawValue, 0.5, 1.0, mat)
                    appendSmoothQuad(p00, p10, p11, p01, n00, n10, n11, n01, color: segCol, extra: ex, into: &out)
                }
            }
        }

        addTorus(majorR: tireMajorR, minorR: tireMinorR, xStretch: 0.85, color: tireCol, accentColor: nil, mat: matMatte)
        addTorus(majorR: rimMajorR, minorR: rimMinorR, xStretch: 0.46, color: rimCol, accentColor: rimAccentCol, mat: matGloss)

        // 2. 16 fine bladed brushed-alloy spokes (alternating hub flanges with tangential lacing!)
        let spokeCount = 16
        let spokeOuterR = rimMajorR - 0.012
        let spokeHalfW: Float = 0.0026
        for k in 0..<spokeCount {
            let a = spinAngle + Float(k) / Float(spokeCount) * (.pi * 2.0)
            let radial = upAxis * cos(a) + fwdAxis * sin(a)
            let tang = -upAxis * sin(a) + fwdAxis * cos(a)
            let flangeSign: Float = (k % 2 == 0) ? 1.0 : -1.0
            let laceShift: Float = ((k % 4) < 2 ? 1.0 : -1.0) * 0.018
            let hubFlange = center + rightAxis * (flangeSign * 0.024) + tang * laceShift
            let rimPt = center + radial * spokeOuterR
            let w = tang * spokeHalfW
            let ex = SIMD4<Float>(RideMaterialID.rider.rawValue, 0.5, 1.0, matMetal)
            appendSmoothQuad(
                hubFlange - w, hubFlange + w, rimPt + w, rimPt - w,
                rightAxis, rightAxis, rightAxis, rightAxis,
                color: spokeCol, extra: ex, into: &out
            )
        }
    }

    private static func addTube(
        from a: SIMD3<Float>,
        to b: SIMD3<Float>,
        rStart: Float,
        rEnd: Float,
        sides: Int,
        color: SIMD4<Float>,
        mat: Float,
        into out: inout [RideVertex]
    ) {
        let axis = b - a
        let len = simd_length(axis)
        guard len > 1e-5 else { return }
        let dir = axis / len
        let (u, v) = orthonormalBasis(for: dir)
        let ex = SIMD4<Float>(RideMaterialID.rider.rawValue, 0.5, 1.0, mat)

        for i in 0..<sides {
            let a0 = Float(i) / Float(sides) * (.pi * 2.0)
            let a1 = Float(i + 1) / Float(sides) * (.pi * 2.0)
            let n0 = u * cos(a0) + v * sin(a0)
            let n1 = u * cos(a1) + v * sin(a1)
            let p00 = a + n0 * rStart
            let p01 = a + n1 * rStart
            let p10 = b + n0 * rEnd
            let p11 = b + n1 * rEnd
            appendSmoothQuad(p00, p01, p11, p10, n0, n1, n1, n0, color: color, extra: ex, into: &out)
        }
    }

    /// Sweeps a smooth oval anatomical cross-section along curved 3D stations with parallel-transported
    /// frames and true 3D central-difference surface normals (zero sphere-joint lumps or cylinder creases!).
    private static func addLoftedLimb(
        stations: [(pos: SIMD3<Float>, rx: Float, ry: Float, color: SIMD4<Float>, mat: Float)],
        refUp: SIMD3<Float>,
        sides: Int,
        capStart: Bool,
        capEnd: Bool,
        jerseySleeveSide: Float? = nil,
        into out: inout [RideVertex]
    ) {
        let ringCount = stations.count
        guard ringCount >= 2 else { return }

        // Build smooth parallel-transported frames (right, up, tang) at each station
        var tangs = [SIMD3<Float>](repeating: SIMD3<Float>(0, 1, 0), count: ringCount)
        var rights = [SIMD3<Float>](repeating: SIMD3<Float>(1, 0, 0), count: ringCount)
        var ups = [SIMD3<Float>](repeating: SIMD3<Float>(0, 0, 1), count: ringCount)

        for i in 0..<ringCount {
            let prev = stations[max(0, i - 1)].pos
            let next = stations[min(ringCount - 1, i + 1)].pos
            let d = next - prev
            let len = simd_length(d)
            let tang = len > 1e-5 ? (d / len) : SIMD3<Float>(0, -1, 0)
            tangs[i] = tang

            let seedUp: SIMD3<Float>
            if i == 0 {
                var u = refUp - tang * simd_dot(refUp, tang)
                if simd_length_squared(u) < 1e-5 {
                    let fallback = abs(tang.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
                    u = fallback - tang * simd_dot(fallback, tang)
                }
                seedUp = simd_normalize(u)
            } else {
                // Parallel transport previous up vector onto new tangent plane (prevents twisting!)
                var u = ups[i - 1] - tang * simd_dot(ups[i - 1], tang)
                if simd_length_squared(u) < 1e-5 {
                    u = refUp - tang * simd_dot(refUp, tang)
                }
                seedUp = simd_normalize(u)
            }
            ups[i] = seedUp
            rights[i] = simd_normalize(simd_cross(tang, seedUp))
        }

        // Compute 3D surface grid positions
        var gridPos = [SIMD3<Float>](repeating: .zero, count: ringCount * sides)
        for r in 0..<ringCount {
            let st = stations[r]
            let rAxis = rights[r]
            let uAxis = ups[r]
            for s in 0..<sides {
                let a = Float(s) / Float(sides) * (.pi * 2.0)
                let p = st.pos + rAxis * (cos(a) * st.rx) + uAxis * (sin(a) * st.ry)
                gridPos[r * sides + s] = p
            }
        }

        // Compute true smooth 3D central-difference normals across the lofted surface
        var gridNorm = [SIMD3<Float>](repeating: SIMD3<Float>(0, 1, 0), count: ringCount * sides)
        for r in 0..<ringCount {
            let rPrev = max(0, r - 1)
            let rNext = min(ringCount - 1, r + 1)
            for s in 0..<sides {
                let sPrev = (s + sides - 1) % sides
                let sNext = (s + 1) % sides
                let pLong = gridPos[rNext * sides + s] - gridPos[rPrev * sides + s]
                let pCirc = gridPos[r * sides + sNext] - gridPos[r * sides + sPrev]
                var n = simd_cross(pCirc, pLong)
                let len2 = simd_length_squared(n)
                if len2 > 1e-10 {
                    n /= sqrt(len2)
                    // Ensure normal points outward from station centerline
                    if simd_dot(n, gridPos[r * sides + s] - stations[r].pos) < 0 { n = -n }
                } else {
                    let radial = gridPos[r * sides + s] - stations[r].pos
                    n = simd_length_squared(radial) > 1e-8 ? simd_normalize(radial) : ups[r]
                }
                gridNorm[r * sides + s] = n
            }
        }

        for r in 0..<(ringCount - 1) {
            let st0 = stations[r]
            let st1 = stations[r + 1]
            let z0: Float = (jerseySleeveSide != nil && st0.mat == matJersey) ? 2.0 : 1.0
            let z1: Float = (jerseySleeveSide != nil && st1.mat == matJersey) ? 2.0 : 1.0
            let ex0 = SIMD4<Float>(RideMaterialID.rider.rawValue, 0.5, z0, st0.mat)
            let ex1 = SIMD4<Float>(RideMaterialID.rider.rawValue, 0.5, z1, st1.mat)
            let vNorm0 = Float(r) / Float(max(1, ringCount - 1))
            let vNorm1 = Float(r + 1) / Float(max(1, ringCount - 1))
            for s in 0..<sides {
                let s1 = (s + 1) % sides
                let i00 = r * sides + s
                let i01 = r * sides + s1
                let i10 = (r + 1) * sides + s
                let i11 = (r + 1) * sides + s1

                let uv00: SIMD2<Float>
                let uv01: SIMD2<Float>
                let uv10: SIMD2<Float>
                let uv11: SIMD2<Float>
                if let sleeveSide = jerseySleeveSide {
                    // Fold circumferential UV smoothly 0 -> 1 -> 0 so sleeves have zero seam wraparound jump
                    let f0 = Float(s) / Float(sides)
                    let f1 = Float(s1) / Float(sides)
                    let u0 = f0 <= 0.5 ? (f0 * 2.0) : (2.0 - f0 * 2.0)
                    let u1 = f1 <= 0.5 ? (f1 * 2.0) : (2.0 - f1 * 2.0)
                    uv00 = CustomJerseyAtlas.sleeveUV(side: sleeveSide, uNorm: u0, vNorm: vNorm0)
                    uv01 = CustomJerseyAtlas.sleeveUV(side: sleeveSide, uNorm: u1, vNorm: vNorm0)
                    uv10 = CustomJerseyAtlas.sleeveUV(side: sleeveSide, uNorm: u0, vNorm: vNorm1)
                    uv11 = CustomJerseyAtlas.sleeveUV(side: sleeveSide, uNorm: u1, vNorm: vNorm1)
                } else {
                    uv00 = .zero; uv01 = .zero; uv10 = .zero; uv11 = .zero
                }

                let v00 = RideVertex(position: gridPos[i00], normal: gridNorm[i00], color: st0.color, uv: uv00, extra: ex0)
                let v01 = RideVertex(position: gridPos[i01], normal: gridNorm[i01], color: st0.color, uv: uv01, extra: ex0)
                let v10 = RideVertex(position: gridPos[i10], normal: gridNorm[i10], color: st1.color, uv: uv10, extra: ex1)
                let v11 = RideVertex(position: gridPos[i11], normal: gridNorm[i11], color: st1.color, uv: uv11, extra: ex1)
                out.append(v00); out.append(v01); out.append(v11)
                out.append(v00); out.append(v11); out.append(v10)
            }
        }

        func addCap(idx: Int, poleSign: Float) {
            let st = stations[idx]
            let rAxis = rights[idx]
            let uAxis = ups[idx]
            let poleDir = tangs[idx] * poleSign
            let capR = 0.5 * (st.rx + st.ry)
            let ex = SIMD4<Float>(RideMaterialID.rider.rawValue, 0.5, 1.0, st.mat)
            let capRings = 2
            for cr in 0..<capRings {
                let lat0 = Float(cr) / Float(capRings) * (.pi * 0.5)
                let lat1 = Float(cr + 1) / Float(capRings) * (.pi * 0.5)
                let c0 = cos(lat0), s0 = sin(lat0)
                let c1 = cos(lat1), s1 = sin(lat1)
                for s in 0..<sides {
                    let a0 = Float(s) / Float(sides) * (.pi * 2.0)
                    let a1 = Float(s + 1) / Float(sides) * (.pi * 2.0)
                    let rad0 = rAxis * (cos(a0) * st.rx) + uAxis * (sin(a0) * st.ry)
                    let rad1 = rAxis * (cos(a1) * st.rx) + uAxis * (sin(a1) * st.ry)
                    let p00 = st.pos + rad0 * c0 + poleDir * (capR * s0)
                    let p01 = st.pos + rad1 * c0 + poleDir * (capR * s0)
                    let p10 = st.pos + rad0 * c1 + poleDir * (capR * s1)
                    let p11 = st.pos + rad1 * c1 + poleDir * (capR * s1)
                    let n00 = simd_normalize(p00 - st.pos)
                    let n01 = simd_normalize(p01 - st.pos)
                    let n10 = simd_normalize(p10 - st.pos)
                    let n11 = simd_normalize(p11 - st.pos)
                    appendSmoothQuad(p00, p01, p11, p10, n00, n01, n11, n10, color: st.color, extra: ex, into: &out)
                }
            }
        }
        if capStart { addCap(idx: 0, poleSign: -1.0) }
        if capEnd { addCap(idx: ringCount - 1, poleSign: 1.0) }
    }

    /// Anatomically sculpted 21-ring × 36-segment continuous pelvis, bib shorts, torso & jersey mesh.
    /// Eliminates separate-sphere glute seams, adds subtle dynamic lumbar/scapula cloth stretch creases,
    /// spinal furrow, erector spinae, shoulder blades, sloped trapezius, crisp hem, and 3 sculpted rear pockets!
    private static func addSculptedAnatomicalTorso(
        pelvis: SIMD3<Float>,
        spineDir: SIMD3<Float>,
        baseRight: SIMD3<Float>,
        baseBack: SIMD3<Float>,
        torsoTwist: Float,
        spineLen: Float,
        standAmount: Float,
        hipDropY: Float,
        bibCol: SIMD4<Float>,
        jerseyCol: SIMD4<Float>,
        jerseyTrim: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        struct RingSpec {
            let t: Float
            let archBack: Float
            let rx: Float
            let ry: Float
        }

        // More rounded thoracic arch when seated aero; slightly straighter when climbing out of saddle
        let archScale: Float = 1.0 - standAmount * 0.22
        let specs: [RingSpec] = [
            RingSpec(t: -0.15, archBack: -0.022,              rx: 0.088, ry: 0.056), // 0: saddle contact cap (bib)
            RingSpec(t: -0.10, archBack: -0.008,              rx: 0.132, ry: 0.086), // 1: lower glute / saddle seat (bib)
            RingSpec(t: -0.04, archBack:  0.004 * archScale,  rx: 0.146, ry: 0.098), // 2: mid pelvis / hip flare (bib)
            RingSpec(t:  0.02, archBack:  0.010 * archScale,  rx: 0.144, ry: 0.096), // 3: upper hip (bib)
            RingSpec(t:  0.08, archBack:  0.018 * archScale,  rx: 0.136, ry: 0.092), // 4: lower waist (bib)
            RingSpec(t:  0.14, archBack:  0.027 * archScale,  rx: 0.130, ry: 0.091), // 5: waist seam (bib -> hem)
            RingSpec(t:  0.17, archBack:  0.032 * archScale,  rx: 0.133, ry: 0.093), // 6: elastic jersey hem
            RingSpec(t:  0.22, archBack:  0.042 * archScale,  rx: 0.136, ry: 0.095), // 7: lower pocket base
            RingSpec(t:  0.28, archBack:  0.052 * archScale,  rx: 0.141, ry: 0.098), // 8: mid rear pockets
            RingSpec(t:  0.34, archBack:  0.060 * archScale,  rx: 0.146, ry: 0.101), // 9: pocket top lip
            RingSpec(t:  0.42, archBack:  0.069 * archScale,  rx: 0.153, ry: 0.104), // 10: lower ribcage
            RingSpec(t:  0.50, archBack:  0.075 * archScale,  rx: 0.161, ry: 0.108), // 11: mid back
            RingSpec(t:  0.59, archBack:  0.078 * archScale,  rx: 0.168, ry: 0.110), // 12: lower lats
            RingSpec(t:  0.69, archBack:  0.075 * archScale,  rx: 0.169, ry: 0.109), // 13: mid scapulae
            RingSpec(t:  0.78, archBack:  0.065 * archScale,  rx: 0.172, ry: 0.103), // 14: upper back -> deltoids
            RingSpec(t:  0.85, archBack:  0.052 * archScale,  rx: 0.158, ry: 0.095), // 15: trapezius onset
            RingSpec(t:  0.91, archBack:  0.038 * archScale,  rx: 0.132, ry: 0.084), // 16: sloped trapezius mid
            RingSpec(t:  0.96, archBack:  0.026 * archScale,  rx: 0.100, ry: 0.074), // 17: upper trapezius -> neck
            RingSpec(t:  1.01, archBack:  0.018 * archScale,  rx: 0.072, ry: 0.066), // 18: jersey collar base
            RingSpec(t:  1.06, archBack:  0.015 * archScale,  rx: 0.064, ry: 0.062)  // 19: mock-neck collar top
        ]

        let ringCount = specs.count
        let segs = 36
        var gridPos = [SIMD3<Float>](repeating: .zero, count: ringCount * segs)
        var ringCenters = [SIMD3<Float>](repeating: .zero, count: ringCount)

        for r in 0..<ringCount {
            let sp = specs[r]
            // Graduated torso twist: pelvis anchored (0), ribcage/shoulders counter-twist naturally
            let tw = torsoTwist * smoothstepRider(0.15, 0.85, sp.t)
            let cT = cos(tw), sT = sin(tw)
            let rAxis = simd_normalize(baseRight * cT + baseBack * sT)
            let bAxis = simd_normalize(simd_cross(rAxis, spineDir))

            let center = pelvis + spineDir * (spineLen * sp.t) + bAxis * sp.archBack
            ringCenters[r] = center

            let pelvisEnv = (1.0 - smoothstepRider(-0.02, 0.14, sp.t)) * smoothstepRider(-0.16, -0.07, sp.t)
            let waistToNeck = smoothstepRider(0.06, 0.24, sp.t) * (1.0 - smoothstepRider(0.86, 1.00, sp.t))
            let scapulaEnv = exp(-pow((sp.t - 0.73) / 0.14, 2.0))
            let protractEnv = exp(-pow((sp.t - 0.80) / 0.14, 2.0))
            let pocketEnv = smoothstepRider(0.18, 0.22, sp.t) * (1.0 - smoothstepRider(0.32, 0.36, sp.t))
            let trapRidgeEnv = exp(-pow((sp.t - 0.90) / 0.09, 2.0))
            let foldEnv = smoothstepRider(0.28, 0.44, sp.t) * (1.0 - smoothstepRider(0.76, 0.90, sp.t))

            for s in 0..<segs {
                let phi = Float(s) / Float(segs) * (.pi * 2.0) // 0 = right, +pi/2 = center back, -pi/2 = center chest
                let ca = cos(phi)
                let sa = sin(phi)
                let backMask = max(0.0, sa)
                let chestMask = max(0.0, -sa)

                // Squircle flattening so back & chest aren't bloated cylindrical balloons
                let flatBack: Float = 1.0 - 0.12 * pow(backMask, 2.0) * waistToNeck
                let flatChest: Float = 1.0 - 0.16 * pow(chestMask, 2.0) * waistToNeck

                // Seamless athletic glute contour (subtle ergonomic dual-curve + center cleft, zero separate spheres!)
                let gluteLobe: Float = 0.016 * exp(-pow((abs(ca) - 0.44) / 0.32, 2.0)) * backMask * pelvisEnv
                let gluteCleft: Float = -0.011 * exp(-pow(ca / 0.16, 2.0)) * backMask * pelvisEnv
                let hipTilt: Float = ca * hipDropY * 0.45 * pelvisEnv

                // 1. Spinal furrow (center groove) + flanking erector spinae muscle ridges
                let spineGroove: Float = -0.012 * exp(-pow(ca / 0.21, 2.0)) * backMask * waistToNeck
                let erector: Float = 0.009 * exp(-pow((abs(ca) - 0.35) / 0.23, 2.0)) * backMask * waistToNeck

                // 2. Sculpted scapulae (shoulder blades) on upper back
                let scapula: Float = 0.011 * exp(-pow((abs(ca) - 0.48) / 0.26, 2.0)) * backMask * scapulaEnv

                // 3. Natural forward shoulder protraction (outer upper torso rolls subtly toward handlebars!)
                let protractForward: Float = -0.020 * pow(abs(ca), 2.2) * protractEnv

                // 4. Subtle trapezius fullness rising smoothly behind the neck
                let trapLift: Float = 0.008 * exp(-pow((abs(ca) - 0.26) / 0.26, 2.0)) * backMask * trapRidgeEnv

                // 5. Three sculpted rear cycling jersey pockets across lower back
                let pocketSpan = smoothstepRider(0.72, 0.42, abs(ca)) * backMask * pocketEnv
                let pocketDivider = 0.62 + 0.38 * cos(ca * 9.5) // 3 distinct gentle pocket bays
                let pocketBump: Float = 0.0085 * pocketSpan * pocketDivider

                // 6. Subtle dynamic jersey cloth folds radiating from mid-back under torso arch & twist
                let foldPhase = (sp.t * 26.0 + ca * 4.5 + torsoTwist * 18.0)
                let clothFold: Float = (sin(foldPhase) * 0.0022 + sin(sp.t * 42.0 - abs(ca) * 7.0) * 0.0014) * backMask * foldEnv

                let xDisp = ca * sp.rx
                let bDisp = sa * sp.ry * flatBack * flatChest + gluteLobe + gluteCleft + spineGroove + erector + scapula + protractForward + trapLift + pocketBump + clothFold
                gridPos[r * segs + s] = center + rAxis * xDisp + bAxis * bDisp + spineDir * hipTilt
            }
        }

        // Compute TRUE smooth 3D central-difference vertex normals across the entire torso surface!
        var gridNorm = [SIMD3<Float>](repeating: baseBack, count: ringCount * segs)
        for r in 0..<ringCount {
            let rPrev = max(0, r - 1)
            let rNext = min(ringCount - 1, r + 1)
            for s in 0..<segs {
                let sPrev = (s + segs - 1) % segs
                let sNext = (s + 1) % segs
                let pLong = gridPos[rNext * segs + s] - gridPos[rPrev * segs + s]
                let pCirc = gridPos[r * segs + sNext] - gridPos[r * segs + sPrev]
                var n = simd_cross(pCirc, pLong)
                let len2 = simd_length_squared(n)
                if len2 > 1e-10 {
                    n /= sqrt(len2)
                    if simd_dot(n, gridPos[r * segs + s] - ringCenters[r]) < 0 { n = -n }
                } else {
                    n = simd_normalize(gridPos[r * segs + s] - ringCenters[r])
                }
                gridNorm[r * segs + s] = n
            }
        }

        // Emit bands with CRISP garment boundaries (bib shorts -> dark elastic hem -> jersey -> pocket trim -> collar)!
        for r in 0..<(ringCount - 1) {
            let isBibBand = (r <= 4)
            let isHemBand = (r == 5)
            let isCollarBand = (r == ringCount - 2)

            for s in 0..<segs {
                let s1 = (s + 1) % segs
                let phiMid = (Float(s) + 0.5) / Float(segs) * (.pi * 2.0)
                let isBackCenter = sin(phiMid) > 0.45 && abs(cos(phiMid)) < 0.62
                let isPocketTopLip = (r == 8 && isBackCenter)

                let bandColor: SIMD4<Float>
                let bandMat: Float
                if isBibBand {
                    bandColor = bibCol
                    bandMat = matBib
                } else if isHemBand || isCollarBand {
                    bandColor = jerseyTrim
                    bandMat = matBib
                } else if isPocketTopLip {
                    // Subtle darker jersey piping on the pocket top lip
                    bandColor = jerseyCol * SIMD4<Float>(0.84, 0.84, 0.86, 1.0)
                    bandMat = matJersey
                } else {
                    bandColor = jerseyCol
                    bandMat = matJersey
                }

                let i00 = r * segs + s
                let i01 = r * segs + s1
                let i10 = (r + 1) * segs + s
                let i11 = (r + 1) * segs + s1

                // Seamless jersey torso UVs (100% compatible with CustomJerseyAtlas!)
                func torsoUNorm(_ idx: Int) -> Float {
                    let phi = Float(idx % segs) / Float(segs) * (.pi * 2.0)
                    return (phi <= .pi) ? (1.0 - phi / .pi) : ((phi - .pi) / .pi)
                }
                let vNorm0 = 1.0 - max(0.0, min(1.0, (specs[r].t - 0.17) / (1.01 - 0.17)))
                let vNorm1 = 1.0 - max(0.0, min(1.0, (specs[r + 1].t - 0.17) / (1.01 - 0.17)))
                let uNorm0 = torsoUNorm(s)
                let uNorm1 = torsoUNorm(s1)

                let uv00 = CustomJerseyAtlas.torsoUV(uNorm: uNorm0, vNorm: vNorm0)
                let uv01 = CustomJerseyAtlas.torsoUV(uNorm: uNorm1, vNorm: vNorm0)
                let uv10 = CustomJerseyAtlas.torsoUV(uNorm: uNorm0, vNorm: vNorm1)
                let uv11 = CustomJerseyAtlas.torsoUV(uNorm: uNorm1, vNorm: vNorm1)

                // extra.z == 2.0 marks UV-mapped jersey cloth (torso/sleeves) so helmet aero rib (1.0) stays zone-colored!
                // Interpolate normalized spine coordinate `t` per-vertex across each band so shader pocket seams & lip stay razor-crisp.
                let jerseyTexChannel: Float = (bandMat == matJersey) ? 2.0 : 1.0
                let ex0 = SIMD4<Float>(RideMaterialID.rider.rawValue, specs[r].t, jerseyTexChannel, bandMat)
                let ex1 = SIMD4<Float>(RideMaterialID.rider.rawValue, specs[r + 1].t, jerseyTexChannel, bandMat)

                let v00 = RideVertex(position: gridPos[i00], normal: gridNorm[i00], color: bandColor, uv: uv00, extra: ex0)
                let v01 = RideVertex(position: gridPos[i01], normal: gridNorm[i01], color: bandColor, uv: uv01, extra: ex0)
                let v10 = RideVertex(position: gridPos[i10], normal: gridNorm[i10], color: bandColor, uv: uv10, extra: ex1)
                let v11 = RideVertex(position: gridPos[i11], normal: gridNorm[i11], color: bandColor, uv: uv11, extra: ex1)

                out.append(v00); out.append(v01); out.append(v11)
                out.append(v00); out.append(v11); out.append(v10)
            }
        }
    }

    /// Sculpted modern vented aero road cycling helmet:
    /// Multi-ring lofted polycarbonate shell with sculpted longitudinal aero ribs, physically recessed
    /// rear exhaust vents exposing dark matte EPS foam, zone-colored central dorsal stripe (`extra.z = 1.0`),
    /// retention cradle dial, slim chin Y-straps, and wrap-around cycling sunglasses with side temples!
    private static func addSculptedAeroHelmet(
        headCenter: SIMD3<Float>,
        headFwd: SIMD3<Float>,
        headUp: SIMD3<Float>,
        headRight: SIMD3<Float>,
        helmetCol: SIMD4<Float>,
        helmetCradle: SIMD4<Float>,
        jerseyCol: SIMD4<Float>,
        visorCol: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let shellCenter = headCenter + headUp * 0.044 - headFwd * 0.016
        let latSteps = 10
        let lonSteps = 28
        var pos = [SIMD3<Float>](repeating: .zero, count: (latSteps + 1) * lonSteps)
        var isVentCell = [Bool](repeating: false, count: (latSteps + 1) * lonSteps)
        var isStripeCell = [Bool](repeating: false, count: (latSteps + 1) * lonSteps)
        var isTrimCell = [Bool](repeating: false, count: (latSteps + 1) * lonSteps)

        for ri in 0...latSteps {
            // Sweep from lower polycarbonate rim (-0.18 rad) over crown dome (+pi/2)
            let vFrac = Float(ri) / Float(latSteps)
            let elev = -0.22 + vFrac * (Float.pi * 0.5 + 0.22)
            let ce = cos(elev), se = sin(elev)

            for si in 0..<lonSteps {
                // phi = 0 (+headRight), +pi/2 (+headFwd nose), -pi/2 (-headFwd aero tail)
                let phi = Float(si) / Float(lonSteps) * (.pi * 2.0)
                let cp = cos(phi), sp = sin(phi)

                // Tapered modern aero profile: sleek nose (+fwd), wide temple guard, swept chamfered Kamm-tail rear!
                let isRear = max(0.0, -sp)
                let isFront = max(0.0, sp)
                let rx: Float = 0.098 * (1.0 - 0.16 * isRear * isRear - 0.06 * isFront)
                let ry: Float = 0.078 * (1.0 - 0.10 * isRear * (1.0 - se))
                let rz: Float = 0.144 + 0.032 * isRear * pow(max(0.0, ce), 1.4)

                // Sculpted longitudinal aero ridges + recessed twin rear exhaust vent channels & upper cooling ports
                let absX = abs(cp)
                let rearVentZone = isRear > 0.58 && vFrac > 0.16 && vFrac < 0.62
                let inInnerVent = rearVentZone && (absX > 0.18 && absX < 0.44)
                let inOuterVent = rearVentZone && (absX > 0.54 && absX < 0.74) && vFrac < 0.48
                let inVent = inInnerVent || inOuterVent
                let aeroRib: Float = (absX < 0.16 && vFrac > 0.15) ? 0.0055 : ((absX > 0.44 && absX < 0.54 && isRear > 0.35) ? 0.0045 : 0.0)
                let ventDepth: Float = inVent ? -0.011 : 0.0

                let lx = cp * ce * (rx + ventDepth * 0.5)
                let ly = se * (ry + aeroRib + ventDepth * 0.4)
                let lz = sp * ce * (rz + ventDepth)

                pos[ri * lonSteps + si] = shellCenter + headRight * lx + headUp * ly + headFwd * lz
                isVentCell[ri * lonSteps + si] = inVent
                isStripeCell[ri * lonSteps + si] = (absX < 0.16 && vFrac >= 0.12 && vFrac <= 0.96)
                isTrimCell[ri * lonSteps + si] = (ri <= 1)
            }
        }

        // Smooth central-difference normals across the aero shell
        var norms = [SIMD3<Float>](repeating: headUp, count: (latSteps + 1) * lonSteps)
        for ri in 0...latSteps {
            let r0 = max(0, ri - 1)
            let r1 = min(latSteps, ri + 1)
            for si in 0..<lonSteps {
                let s0 = (si + lonSteps - 1) % lonSteps
                let s1 = (si + 1) % lonSteps
                let dLat = pos[r1 * lonSteps + si] - pos[r0 * lonSteps + si]
                let dLon = pos[ri * lonSteps + s1] - pos[ri * lonSteps + s0]
                var n = simd_cross(dLon, dLat)
                let l2 = simd_length_squared(n)
                if l2 > 1e-10 {
                    n /= sqrt(l2)
                    if simd_dot(n, pos[ri * lonSteps + si] - shellCenter) < 0 { n = -n }
                } else {
                    n = headUp
                }
                norms[ri * lonSteps + si] = n
            }
        }

        for ri in 0..<latSteps {
            for si in 0..<lonSteps {
                let si1 = (si + 1) % lonSteps
                let i00 = ri * lonSteps + si
                let i01 = ri * lonSteps + si1
                let i10 = (ri + 1) * lonSteps + si
                let i11 = (ri + 1) * lonSteps + si1

                let vent = isVentCell[i00] || isVentCell[i01]
                let stripe = !vent && isStripeCell[i00] && isStripeCell[i10]
                let trim = isTrimCell[i00]

                let col: SIMD4<Float>
                let mat: Float
                if vent {
                    col = helmetCradle
                    mat = matMatte
                } else if trim {
                    col = helmetCradle
                    mat = matGloss
                } else if stripe {
                    col = jerseyCol
                    mat = matJersey
                } else {
                    col = helmetCol
                    mat = matGloss
                }
                // extra.z == 1.0 keeps helmet dorsal stripe on zone-color channel (distinct from custom jersey cloth 2.0!)
                let ex = SIMD4<Float>(RideMaterialID.rider.rawValue, 0.5, 1.0, mat)
                appendSmoothQuad(pos[i00], pos[i01], pos[i11], pos[i10], norms[i00], norms[i01], norms[i11], norms[i10], color: col, extra: ex, into: &out)
            }
        }

        // Occipital retention cradle band + micro-adjust dial at the nape
        let cradleCenter = headCenter + headUp * 0.002 - headFwd * 0.086
        addEllipsoid(
            center: cradleCenter,
            radii: SIMD3<Float>(0.056, 0.017, 0.024),
            forward: headFwd,
            up: headUp,
            rings: 4, segs: 12,
            color: helmetCradle, mat: matMatte, into: &out
        )
        addEllipsoid(
            center: cradleCenter - headFwd * 0.022,
            radii: SIMD3<Float>(0.014, 0.014, 0.010),
            forward: headFwd,
            up: headUp,
            rings: 4, segs: 10,
            color: SIMD4<Float>(0.68, 0.70, 0.74, 1.0), mat: matMetal, into: &out
        )

        // Slim matte helmet chin Y-straps framing the ears + wrap-around cycling sunglasses & side temples
        for side: Float in [-1, 1] {
            let strapRear = headCenter + headRight * (side * 0.084) + headUp * 0.024 - headFwd * 0.036
            let strapFront = headCenter + headRight * (side * 0.084) + headUp * 0.024 + headFwd * 0.020
            let strapJoin = headCenter + headRight * (side * 0.072) - headUp * 0.028 - headFwd * 0.004
            let strapChin = headCenter + headRight * (side * 0.034) - headUp * 0.080 + headFwd * 0.030
            addTube(from: strapRear, to: strapJoin, rStart: 0.0055, rEnd: 0.005, sides: 6, color: helmetCradle, mat: matMatte, into: &out)
            addTube(from: strapFront, to: strapJoin, rStart: 0.0055, rEnd: 0.005, sides: 6, color: helmetCradle, mat: matMatte, into: &out)
            addTube(from: strapJoin, to: strapChin, rStart: 0.0055, rEnd: 0.005, sides: 6, color: helmetCradle, mat: matMatte, into: &out)

            // Sunglasses side temple arm tucking over each ear
            let templeF = headCenter + headRight * (side * 0.076) + headUp * 0.010 + headFwd * 0.064
            let templeB = headCenter + headRight * (side * 0.083) + headUp * 0.014 - headFwd * 0.028
            addTube(from: templeF, to: templeB, rStart: 0.005, rEnd: 0.004, sides: 6, color: helmetCol, mat: matGloss, into: &out)
        }
        // Wrap-around mirrored lens shield
        addEllipsoid(
            center: headCenter + headFwd * 0.078 + headUp * 0.006,
            radii: SIMD3<Float>(0.078, 0.026, 0.028),
            forward: headFwd,
            up: headUp,
            rings: 5, segs: 12,
            color: visorCol, mat: matGloss, into: &out
        )
    }

    private static func smoothstepRider(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0, min(1, (x - edge0) / max(1e-5, edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    private static func addEllipsoid(
        center: SIMD3<Float>,
        radii: SIMD3<Float>,
        forward: SIMD3<Float>,
        up: SIMD3<Float>,
        rings: Int,
        segs: Int,
        color: SIMD4<Float>,
        mat: Float,
        extraY: Float = 0.5,
        into out: inout [RideVertex]
    ) {
        let f = simd_normalize(forward)
        let r = simd_normalize(simd_cross(f, up))
        let u = simd_normalize(simd_cross(r, f))
        let ex = SIMD4<Float>(RideMaterialID.rider.rawValue, extraY, 1.0, mat)

        for ri in 0..<rings {
            let v0 = -Float.pi * 0.5 + Float(ri) / Float(rings) * .pi
            let v1 = -Float.pi * 0.5 + Float(ri + 1) / Float(rings) * .pi
            let cv0 = cos(v0), sv0 = sin(v0)
            let cv1 = cos(v1), sv1 = sin(v1)

            for si in 0..<segs {
                let a0 = Float(si) / Float(segs) * (.pi * 2.0)
                let a1 = Float(si + 1) / Float(segs) * (.pi * 2.0)
                let ca0 = cos(a0), sa0 = sin(a0)
                let ca1 = cos(a1), sa1 = sin(a1)

                func pt(_ ca: Float, _ sa: Float, _ cv: Float, _ sv: Float) -> (SIMD3<Float>, SIMD3<Float>) {
                    let lx = ca * cv
                    let ly = sv
                    let lz = sa * cv
                    let p = center + r * (lx * radii.x) + u * (ly * radii.y) + f * (lz * radii.z)
                    let n = simd_normalize(
                        r * (lx / max(0.01, radii.x)) +
                        u * (ly / max(0.01, radii.y)) +
                        f * (lz / max(0.01, radii.z))
                    )
                    return (p, n)
                }

                let (p00, n00) = pt(ca0, sa0, cv0, sv0)
                let (p01, n01) = pt(ca1, sa1, cv0, sv0)
                let (p10, n10) = pt(ca0, sa0, cv1, sv1)
                let (p11, n11) = pt(ca1, sa1, cv1, sv1)

                appendSmoothQuad(p00, p01, p11, p10, n00, n01, n11, n10, color: color, extra: ex, into: &out)
            }
        }
    }

    private static func appendSmoothQuad(
        _ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>,
        _ n0: SIMD3<Float>, _ n1: SIMD3<Float>, _ n2: SIMD3<Float>, _ n3: SIMD3<Float>,
        color: SIMD4<Float>,
        extra: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let v0 = RideVertex(position: p0, normal: n0, color: color, uv: .zero, extra: extra)
        let v1 = RideVertex(position: p1, normal: n1, color: color, uv: .zero, extra: extra)
        let v2 = RideVertex(position: p2, normal: n2, color: color, uv: .zero, extra: extra)
        let v3 = RideVertex(position: p3, normal: n3, color: color, uv: .zero, extra: extra)
        out.append(v0); out.append(v1); out.append(v2)
        out.append(v0); out.append(v2); out.append(v3)
    }

    private static func orthonormalBasis(for dir: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>) {
        let ref = abs(dir.y) < 0.92 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let u = simd_normalize(simd_cross(dir, ref))
        let v = simd_normalize(simd_cross(dir, u))
        return (u, v)
    }
}
