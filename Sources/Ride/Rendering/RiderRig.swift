import Foundation
import simd

/// Snapshot of the cyclist's biomechanical pose & lean for a single rendered frame.
public struct RiderPoseState: Sendable {
    /// Crank rotation angle in radians (0 = right crank at 12 o'clock TDC, pi/2 = 3 o'clock forward power stroke).
    public var crankAngle: Float
    /// Wheel spin angle in radians.
    public var wheelAngle: Float
    /// 0.0 = seated in saddle, 1.0 = standing out of saddle (cadence < 50 RPM).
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
    /// Active pedaling cadences strictly below this threshold trigger out-of-the-saddle standing posture.
    public static let standingCadenceThresholdRPM: Double = 50.0
    public static let wheelRadiusMeters: Float = 0.35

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
        lookYawTarget: Float = 0.0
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

        // Stand out of the saddle at slow grinding cadences (0.5 < RPM < 50) when not stopped
        let shouldStand = !shouldUnclip && (safeCadence > 0.5 && safeCadence < Self.standingCadenceThresholdRPM)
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
        lookYaw: Float = 0.0
    ) -> RiderPoseState {
        let unclip: Float = (isPaused || (speedMS < 0.35 && cadenceRPM < 3.0)) ? 1.0 : 0.0
        let effectiveSpeed = isPaused ? 0.0 : speedMS
        let effectiveCadence = isPaused ? 0.0 : cadenceRPM
        let stand: Float = (unclip < 0.5 && effectiveCadence > 0.5 && effectiveCadence < standingCadenceThresholdRPM) ? 1.0 : 0.0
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
    // 0.00 = matte fabric / rubber / carbon / bib shorts
    // 0.25 = natural skin (soft wrap diffuse)
    // 0.50 = gloss paint / metallic frame / helmet / shoes
    // 0.75 = pro cycling jersey (tinted dynamically by active training zone)
    // 1.00 = bright accent (rear LED taillight / helmet dorsal stripe)
    private static let matMatte: Float = 0.0
    private static let matSkin: Float = 0.25
    private static let matGloss: Float = 0.50
    private static let matJersey: Float = 0.75
    private static let matAccent: Float = 1.0

    /// Overall heroic scale factor so rider details read clearly from the chase camera.
    private static let riderScale: Float = 1.16

    public static func build(pose: RiderPoseState, into out: inout [RideVertex]) {
        out.removeAll(keepingCapacity: true)

        // Colors
        let tireCol      = SIMD4<Float>(0.10, 0.10, 0.11, 1.0)
        let rimCol       = SIMD4<Float>(0.24, 0.26, 0.29, 1.0)
        let spokeCol     = SIMD4<Float>(0.58, 0.60, 0.64, 1.0)
        let frameCol     = SIMD4<Float>(0.19, 0.22, 0.26, 1.0)
        let metalCol     = SIMD4<Float>(0.68, 0.70, 0.74, 1.0)
        let barTapeCol   = SIMD4<Float>(0.13, 0.13, 0.15, 1.0)
        let saddleCol    = SIMD4<Float>(0.12, 0.12, 0.14, 1.0)
        let taillightCol = SIMD4<Float>(0.96, 0.16, 0.14, 1.0)

        let bibCol       = SIMD4<Float>(0.13, 0.14, 0.17, 1.0)
        let jerseyCol    = SIMD4<Float>(0.95, 0.95, 0.95, 1.0) // tinted by active zone in shader
        let jerseyTrim   = SIMD4<Float>(0.16, 0.18, 0.22, 1.0)
        let skinCol      = SIMD4<Float>(0.83, 0.66, 0.54, 1.0)
        let sockCol      = SIMD4<Float>(0.93, 0.94, 0.95, 1.0)
        let shoeCol      = SIMD4<Float>(0.91, 0.92, 0.94, 1.0)
        let shoeSoleCol  = SIMD4<Float>(0.14, 0.15, 0.17, 1.0)
        let gloveCol     = SIMD4<Float>(0.15, 0.16, 0.19, 1.0)
        let helmetCol    = SIMD4<Float>(0.92, 0.93, 0.95, 1.0)
        let helmetCradle = SIMD4<Float>(0.16, 0.17, 0.20, 1.0)
        let hairCol      = SIMD4<Float>(0.22, 0.17, 0.13, 1.0)
        let visorCol     = SIMD4<Float>(0.12, 0.15, 0.20, 1.0)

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

        // Wheels (spoked torus wheels spinning with road speed)
        addRoadWheel(center: rearAxle, radius: wheelR, spinAngle: pose.wheelAngle, steerYaw: 0, tireCol: tireCol, rimCol: rimCol, spokeCol: spokeCol, into: &out)
        addRoadWheel(center: steerPoint(frontAxle), radius: wheelR, spinAngle: pose.wheelAngle, steerYaw: steerYaw, tireCol: tireCol, rimCol: rimCol, spokeCol: spokeCol, into: &out)

        // Rear cassette + hub
        addTube(from: rearAxle - SIMD3<Float>(0.065, 0, 0), to: rearAxle + SIMD3<Float>(0.065, 0, 0), rStart: 0.024, rEnd: 0.024, sides: 8, color: metalCol, mat: matGloss, into: &out)
        addTube(from: rearAxle + SIMD3<Float>(0.025, 0, 0), to: rearAxle + SIMD3<Float>(0.055, 0, 0), rStart: 0.068, rEnd: 0.042, sides: 10, color: metalCol, mat: matGloss, into: &out)

        // Main diamond frame tubes
        addTube(from: bb, to: seatCluster, rStart: 0.020, rEnd: 0.018, sides: 8, color: frameCol, mat: matGloss, into: &out)       // seat tube
        addTube(from: seatCluster, to: headTop, rStart: 0.017, rEnd: 0.018, sides: 8, color: frameCol, mat: matGloss, into: &out)  // top tube
        addTube(from: bb, to: headBot, rStart: 0.024, rEnd: 0.022, sides: 8, color: frameCol, mat: matGloss, into: &out)           // down tube
        addTube(from: headBot, to: headTop, rStart: 0.022, rEnd: 0.021, sides: 8, color: frameCol, mat: matGloss, into: &out)      // head tube
        addTube(from: seatCluster, to: saddleCenter - SIMD3<Float>(0, 0.02, 0), rStart: 0.014, rEnd: 0.014, sides: 8, color: barTapeCol, mat: matMatte, into: &out) // seatpost

        // Twin chainstays & seatstays
        for side: Float in [-1, 1] {
            let dropOut = rearAxle + SIMD3<Float>(side * 0.065, 0, 0)
            let bbSide = bb + SIMD3<Float>(side * 0.038, 0, 0)
            let seatSide = seatCluster + SIMD3<Float>(side * 0.018, -0.02, 0.01)
            addTube(from: bbSide, to: dropOut, rStart: 0.013, rEnd: 0.010, sides: 6, color: frameCol, mat: matGloss, into: &out)
            addTube(from: seatSide, to: dropOut, rStart: 0.010, rEnd: 0.009, sides: 6, color: frameCol, mat: matGloss, into: &out)

            // Front fork blades (steered)
            let forkCrown = steerPoint(headBot + SIMD3<Float>(side * 0.025, -0.02, -0.01))
            let frontDrop = steerPoint(frontAxle + SIMD3<Float>(side * 0.052, 0, 0))
            addTube(from: forkCrown, to: frontDrop, rStart: 0.016, rEnd: 0.011, sides: 7, color: frameCol, mat: matGloss, into: &out)
        }

        // Ergonomic sculpted saddle + glowing red rear taillight
        addEllipsoid(
            center: saddleCenter,
            radii: SIMD3<Float>(0.072, 0.024, 0.135),
            forward: SIMD3<Float>(0, 0, -1),
            up: SIMD3<Float>(0, 1, 0),
            rings: 5, segs: 10,
            color: saddleCol, mat: matMatte, into: &out
        )
        addEllipsoid(
            center: SIMD3<Float>(0, 0.89, 0.275),
            radii: SIMD3<Float>(0.018, 0.024, 0.016),
            forward: SIMD3<Float>(0, 0, -1),
            up: SIMD3<Float>(0, 1, 0),
            rings: 4, segs: 8,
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

        // Bottom bracket shell, right-side chainring, crank arms & pedals
        addTube(from: bb - SIMD3<Float>(0.045, 0, 0), to: bb + SIMD3<Float>(0.045, 0, 0), rStart: 0.025, rEnd: 0.025, sides: 8, color: frameCol, mat: matGloss, into: &out)
        addTube(from: bb + SIMD3<Float>(0.048, 0, 0), to: bb + SIMD3<Float>(0.056, 0, 0), rStart: 0.095, rEnd: 0.095, sides: 14, color: metalCol, mat: matGloss, into: &out)

        let crankLen: Float = 0.175
        let crankArmX: Float = 0.080
        let pedalX: Float = 0.125

        let pedalR = bb + SIMD3<Float>( pedalX, crankLen * cos(thetaR), -crankLen * sin(thetaR))
        let pedalL = bb + SIMD3<Float>(-pedalX, crankLen * cos(thetaL), -crankLen * sin(thetaL))

        for (side, theta, pedalPos) in [(Float(1), thetaR, pedalR), (Float(-1), thetaL, pedalL)] {
            let crankRoot = bb + SIMD3<Float>(side * crankArmX, 0, 0)
            let crankTip  = bb + SIMD3<Float>(side * crankArmX, crankLen * cos(theta), -crankLen * sin(theta))
            addTube(from: crankRoot, to: crankTip, rStart: 0.014, rEnd: 0.011, sides: 6, color: metalCol, mat: matGloss, into: &out)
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

        // --- Pelvis / Sculpted Glutes (Bib Shorts) ---
        addEllipsoid(
            center: pelvisCenter + SIMD3<Float>(0, -0.004, 0.010),
            radii: SIMD3<Float>(0.138, 0.092, 0.115),
            forward: spineDir,
            up: torsoBack,
            rings: 6, segs: 14,
            color: bibCol, mat: matMatte, into: &out
        )
        // Left & right contoured glute muscles bridging pelvis seamlessly into each pedaling thigh
        for (side, theta) in [(Float(1), thetaR), (Float(-1), thetaL)] {
            let legLift = max(0, cos(theta)) * 0.012
            let gluteCenter = pelvisCenter
                + torsoRight * (side * 0.066)
                + torsoBack * (0.044 + legLift * 0.4)
                + spineDir * (-0.028)
                + SIMD3<Float>(0, side * hipDropY * 0.5, 0)
            addEllipsoid(
                center: gluteCenter,
                radii: SIMD3<Float>(0.082, 0.074, 0.094),
                forward: spineDir,
                up: torsoBack,
                rings: 5, segs: 12,
                color: bibCol, mat: matMatte, into: &out
            )
        }

        // --- High-Resolution Anatomically Sculpted Torso, Trapezius & Cycling Jersey ---
        // Features smooth 3D central-difference normals, spinal furrow, erector spinae,
        // shoulder blades, sloped trapezius into neck collar, forward shoulder protraction,
        // crisp jersey hem, and 3 sculpted rear jersey pockets!
        addSculptedAnatomicalTorso(
            pelvis: pelvisCenter,
            spineDir: spineDir,
            baseRight: baseRight,
            baseBack: baseBack,
            torsoTwist: torsoTwist,
            spineLen: spineLen,
            standAmount: st,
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
        // Sleek sculpted aero road cycling helmet shell
        addEllipsoid(
            center: headCenter + headUp * 0.044 - headFwd * 0.014,
            radii: SIMD3<Float>(0.099, 0.074, 0.142),
            forward: headFwd,
            up: headUp,
            rings: 7, segs: 16,
            color: helmetCol, mat: matGloss, into: &out
        )
        // Tapered aero rear helmet tail
        addEllipsoid(
            center: headCenter + headUp * 0.042 - headFwd * 0.082,
            radii: SIMD3<Float>(0.068, 0.046, 0.078),
            forward: headFwd,
            up: headUp,
            rings: 5, segs: 12,
            color: helmetCol, mat: matGloss, into: &out
        )
        // Zone-colored center helmet aero rib
        addEllipsoid(
            center: headCenter + headUp * 0.066 - headFwd * 0.018,
            radii: SIMD3<Float>(0.026, 0.054, 0.136),
            forward: headFwd,
            up: headUp,
            rings: 5, segs: 12,
            color: jerseyCol, mat: matJersey, into: &out
        )
        // Twin dark rear exhaust vents + retention cradle dial
        for side: Float in [-1, 1] {
            addEllipsoid(
                center: headCenter + headUp * 0.036 - headFwd * 0.118 + headRight * (side * 0.034),
                radii: SIMD3<Float>(0.020, 0.022, 0.024),
                forward: headFwd,
                up: headUp,
                rings: 4, segs: 8,
                color: helmetCradle, mat: matMatte, into: &out
            )
        }
        addEllipsoid(
            center: headCenter + headUp * 0.002 - headFwd * 0.084,
            radii: SIMD3<Float>(0.058, 0.022, 0.032),
            forward: headFwd,
            up: headUp,
            rings: 4, segs: 10,
            color: helmetCradle, mat: matMatte, into: &out
        )
        // Wrap-around cycling sunglasses
        addEllipsoid(
            center: headCenter + headFwd * 0.076 + headUp * 0.006,
            radii: SIMD3<Float>(0.076, 0.025, 0.028),
            forward: headFwd,
            up: headUp,
            rings: 4, segs: 10,
            color: visorCol, mat: matGloss, into: &out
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

            // 1. Bib short thigh section (matte black Lycra)
            addLoftedLimb(
                stations: [
                    (pos: hipJoint + SIMD3<Float>(0, 0.02, 0.01), rx: 0.088, ry: 0.094, color: bibCol, mat: matMatte),
                    (pos: thighMid, rx: 0.080, ry: 0.086, color: bibCol, mat: matMatte),
                    (pos: bibEnd, rx: 0.070, ry: 0.074, color: bibCol, mat: matMatte),
                    (pos: cuffEnd, rx: 0.068, ry: 0.072, color: jerseyTrim, mat: matMatte)
                ],
                refUp: SIMD3<Float>(0, 0, -1),
                sides: 12,
                capStart: true,
                capEnd: false,
                into: &out
            )
            // 2. Muscular bare leg (lower quad -> sculpted knee -> twin-headed calf -> Achilles)
            addLoftedLimb(
                stations: [
                    (pos: cuffEnd, rx: 0.066, ry: 0.069, color: skinCol, mat: matSkin),
                    (pos: lowerQuad, rx: 0.058, ry: 0.060, color: skinCol, mat: matSkin),
                    (pos: kneeJoint, rx: 0.050, ry: 0.055, color: skinCol, mat: matSkin),
                    (pos: calfTop, rx: 0.050, ry: 0.053, color: skinCol, mat: matSkin),
                    (pos: calfPeak + SIMD3<Float>(0, 0, 0.008), rx: 0.056, ry: 0.061, color: skinCol, mat: matSkin),
                    (pos: calfTaper, rx: 0.044, ry: 0.047, color: skinCol, mat: matSkin),
                    (pos: sockTop, rx: 0.036, ry: 0.039, color: skinCol, mat: matSkin)
                ],
                refUp: SIMD3<Float>(0, 0, -1),
                sides: 12,
                capStart: false,
                capEnd: false,
                into: &out
            )
            // 3. Pro cycling sock down into shoe collar
            addLoftedLimb(
                stations: [
                    (pos: sockTop, rx: 0.038, ry: 0.041, color: sockCol, mat: matMatte),
                    (pos: simd_mix(sockTop, ankleJoint, SIMD3<Float>(repeating: 0.55)), rx: 0.036, ry: 0.039, color: sockCol, mat: matMatte),
                    (pos: ankleJoint, rx: 0.034, ry: 0.037, color: sockCol, mat: matMatte)
                ],
                refUp: SIMD3<Float>(0, 0, -1),
                sides: 10,
                capStart: false,
                capEnd: true,
                into: &out
            )

            // Cycling shoe (clipped onto pedal, or planted flat on the tarmac when unclipped!)
            addEllipsoid(
                center: shoeCenter,
                radii: SIMD3<Float>(0.043, 0.035, 0.118),
                forward: footFwd,
                up: footUp,
                rings: 5, segs: 10,
                color: shoeCol, mat: matGloss, into: &out
            )
            // Carbon shoe sole (clearly defines road contact under the white cycling shoe)
            addEllipsoid(
                center: shoeCenter - footUp * 0.023,
                radii: SIMD3<Float>(0.044, 0.015, 0.120),
                forward: footFwd,
                up: footUp,
                rings: 4, segs: 8,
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
        spokeCol: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let rightAxis = SIMD3<Float>(cos(steerYaw), 0, -sin(steerYaw))
        let fwdAxis   = SIMD3<Float>(-sin(steerYaw), 0, -cos(steerYaw))
        let upAxis    = SIMD3<Float>(0, 1, 0)

        // 1. Torus rubber tire + inner aero rim
        let majorSegs = 20
        let minorSegs = 6
        let tireMinorR: Float = 0.020
        let tireMajorR: Float = radius - tireMinorR
        let rimMajorR: Float  = radius - 0.044
        let rimMinorR: Float  = 0.015

        func addTorus(majorR: Float, minorR: Float, xStretch: Float, color: SIMD4<Float>, mat: Float) {
            for i in 0..<majorSegs {
                let a0 = Float(i) / Float(majorSegs) * (.pi * 2.0)
                let a1 = Float(i + 1) / Float(majorSegs) * (.pi * 2.0)
                let rad0 = upAxis * cos(a0) + fwdAxis * sin(a0)
                let rad1 = upAxis * cos(a1) + fwdAxis * sin(a1)
                let c0 = center + rad0 * majorR
                let c1 = center + rad1 * majorR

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
                    appendSmoothQuad(p00, p10, p11, p01, n00, n10, n11, n01, color: color, extra: ex, into: &out)
                }
            }
        }

        addTorus(majorR: tireMajorR, minorR: tireMinorR, xStretch: 0.85, color: tireCol, mat: matMatte)
        addTorus(majorR: rimMajorR, minorR: rimMinorR, xStretch: 0.62, color: rimCol, mat: matGloss)

        // 2. Rotating thin spoke blades so wheel spin is visible
        let spokeCount = 8
        let spokeOuterR = rimMajorR - 0.005
        let spokeHalfW: Float = 0.0045
        for k in 0..<spokeCount {
            let a = spinAngle + Float(k) / Float(spokeCount) * (.pi * 2.0)
            let radial = upAxis * cos(a) + fwdAxis * sin(a)
            let tang = -upAxis * sin(a) + fwdAxis * cos(a)
            let hubFlange = center + rightAxis * ((k % 2 == 0 ? 1.0 : -1.0) * 0.022)
            let rimPt = center + radial * spokeOuterR
            let w = tang * spokeHalfW
            let ex = SIMD4<Float>(RideMaterialID.rider.rawValue, 0.5, 1.0, matGloss)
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

    /// Anatomically sculpted 16-ring × 28-segment pro cyclist torso with true 3D central-difference normals,
    /// spinal furrow, erector spinae ridges, shoulder blades, sloped trapezius into neck collar,
    /// forward-protracted shoulder stance, crisp jersey hem, and 3 sculpted rear jersey pockets!
    private static func addSculptedAnatomicalTorso(
        pelvis: SIMD3<Float>,
        spineDir: SIMD3<Float>,
        baseRight: SIMD3<Float>,
        baseBack: SIMD3<Float>,
        torsoTwist: Float,
        spineLen: Float,
        standAmount: Float,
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
            RingSpec(t: -0.02, archBack: 0.002 * archScale, rx: 0.136, ry: 0.090), // 0: pelvis base (bib)
            RingSpec(t:  0.06, archBack: 0.012 * archScale, rx: 0.134, ry: 0.091), // 1: lower waist (bib)
            RingSpec(t:  0.14, archBack: 0.026 * archScale, rx: 0.130, ry: 0.091), // 2: waist seam (bib -> hem)
            RingSpec(t:  0.17, archBack: 0.032 * archScale, rx: 0.132, ry: 0.092), // 3: elastic jersey hem
            RingSpec(t:  0.24, archBack: 0.045 * archScale, rx: 0.136, ry: 0.095), // 4: lower back / pockets bottom
            RingSpec(t:  0.34, archBack: 0.060 * archScale, rx: 0.145, ry: 0.100), // 5: pocket top band
            RingSpec(t:  0.46, archBack: 0.072 * archScale, rx: 0.156, ry: 0.106), // 6: mid-back / ribcage
            RingSpec(t:  0.58, archBack: 0.078 * archScale, rx: 0.168, ry: 0.110), // 7: lower lats
            RingSpec(t:  0.69, archBack: 0.075 * archScale, rx: 0.168, ry: 0.109), // 8: mid scapulae
            RingSpec(t:  0.78, archBack: 0.065 * archScale, rx: 0.172, ry: 0.103), // 9: upper back -> meets rounded deltoids seamlessly
            RingSpec(t:  0.85, archBack: 0.052 * archScale, rx: 0.158, ry: 0.095), // 10: smooth trapezius onset
            RingSpec(t:  0.91, archBack: 0.038 * archScale, rx: 0.132, ry: 0.084), // 11: sloped trapezius mid
            RingSpec(t:  0.96, archBack: 0.026 * archScale, rx: 0.100, ry: 0.074), // 12: upper trapezius -> neck base
            RingSpec(t:  1.01, archBack: 0.018 * archScale, rx: 0.072, ry: 0.066), // 13: jersey collar base
            RingSpec(t:  1.06, archBack: 0.015 * archScale, rx: 0.064, ry: 0.062)  // 14: mock-neck collar top
        ]

        let ringCount = specs.count
        let segs = 28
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

            let waistToNeck = smoothstepRider(0.06, 0.24, sp.t) * (1.0 - smoothstepRider(0.86, 1.00, sp.t))
            let scapulaEnv = exp(-pow((sp.t - 0.73) / 0.14, 2.0))
            let protractEnv = exp(-pow((sp.t - 0.80) / 0.14, 2.0))
            let pocketEnv = smoothstepRider(0.18, 0.22, sp.t) * (1.0 - smoothstepRider(0.32, 0.36, sp.t))
            let trapRidgeEnv = exp(-pow((sp.t - 0.90) / 0.09, 2.0))

            for s in 0..<segs {
                let phi = Float(s) / Float(segs) * (.pi * 2.0) // 0 = right, +pi/2 = center back, -pi/2 = center chest
                let ca = cos(phi)
                let sa = sin(phi)
                let backMask = max(0.0, sa)
                let chestMask = max(0.0, -sa)

                // Squircle flattening so back & chest aren't bloated cylindrical balloons
                let flatBack: Float = 1.0 - 0.12 * pow(backMask, 2.0) * waistToNeck
                let flatChest: Float = 1.0 - 0.16 * pow(chestMask, 2.0) * waistToNeck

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
                let pocketDivider = 0.65 + 0.35 * cos(ca * 9.5) // 3 distinct gentle pocket bays
                let pocketBump: Float = 0.0075 * pocketSpan * pocketDivider

                let xDisp = ca * sp.rx
                let bDisp = sa * sp.ry * flatBack * flatChest + spineGroove + erector + scapula + protractForward + trapLift + pocketBump
                gridPos[r * segs + s] = center + rAxis * xDisp + bAxis * bDisp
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
            let isBibBand = (r <= 1)
            let isHemBand = (r == 2)
            let isCollarBand = (r == ringCount - 2)

            for s in 0..<segs {
                let s1 = (s + 1) % segs
                let phiMid = (Float(s) + 0.5) / Float(segs) * (.pi * 2.0)
                let isBackCenter = sin(phiMid) > 0.45 && abs(cos(phiMid)) < 0.62
                let isPocketTopLip = (r == 4 && isBackCenter)

                let bandColor: SIMD4<Float>
                let bandMat: Float
                if isBibBand {
                    bandColor = bibCol
                    bandMat = matMatte
                } else if isHemBand || isCollarBand {
                    bandColor = jerseyTrim
                    bandMat = matMatte
                } else if isPocketTopLip {
                    // Subtle darker jersey shade on the pocket panel for authentic cycling kit realism
                    bandColor = jerseyCol * SIMD4<Float>(0.86, 0.86, 0.88, 1.0)
                    bandMat = matJersey
                } else {
                    bandColor = jerseyCol
                    bandMat = matJersey
                }

                let i00 = r * segs + s
                let i01 = r * segs + s1
                let i10 = (r + 1) * segs + s
                let i11 = (r + 1) * segs + s1

                // Seamless jersey torso UVs:
                // - Horizontal: phi = pi (rider left) -> 0.0, phi = pi/2 (center back) -> 0.5, phi = 0 (rider right) -> 1.0;
                //   front mirrors continuously across side seams with zero UV wraparound jump!
                // - Vertical: t = 1.01 (collar) -> 0.0 (image top), t = 0.17 (hem) -> 1.0 (image bottom).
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
                let jerseyTexChannel: Float = (bandMat == matJersey) ? 2.0 : 1.0
                let ex = SIMD4<Float>(RideMaterialID.rider.rawValue, specs[r].t, jerseyTexChannel, bandMat)

                let v00 = RideVertex(position: gridPos[i00], normal: gridNorm[i00], color: bandColor, uv: uv00, extra: ex)
                let v01 = RideVertex(position: gridPos[i01], normal: gridNorm[i01], color: bandColor, uv: uv01, extra: ex)
                let v10 = RideVertex(position: gridPos[i10], normal: gridNorm[i10], color: bandColor, uv: uv10, extra: ex)
                let v11 = RideVertex(position: gridPos[i11], normal: gridNorm[i11], color: bandColor, uv: uv11, extra: ex)

                out.append(v00); out.append(v01); out.append(v11)
                out.append(v00); out.append(v11); out.append(v10)
            }
        }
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
        into out: inout [RideVertex]
    ) {
        let f = simd_normalize(forward)
        let r = simd_normalize(simd_cross(f, up))
        let u = simd_normalize(simd_cross(r, f))
        let ex = SIMD4<Float>(RideMaterialID.rider.rawValue, 0.5, 1.0, mat)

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
